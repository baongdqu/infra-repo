param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("backup-key", "restore-key", "seal", "seal-bot")]
    [string]$Action
)

# Seals plaintext values in memory and writes only SealedSecret ciphertext.
# Requires a running sealed-secrets controller (for its public cert) except
# for backup-key/restore-key, which operate directly on Kubernetes.
$ErrorActionPreference = "Stop"
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Resolve-Path (Join-Path $ScriptDir "..\..")
$ToolsDir = Join-Path $HOME ".devsecops-tools"
$BackupDir = Join-Path $HOME ".sealed-secrets-backup"
$KeyFile = Join-Path $BackupDir "master-key.yaml"
$EnvSecretsFile = Join-Path $ScriptDir ".env.secrets"
$BotEnvFile = Join-Path $RepoRoot "aiops-bot\.env"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Resolve-Tool {
    param([Parameter(Mandatory = $true)][string]$Name)
    $command = Get-Command -Name $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    $local = Join-Path $ToolsDir "$Name.exe"
    if (Test-Path -LiteralPath $local -PathType Leaf) { return $local }
    throw "Required CLI '$Name' was not found on PATH or in $ToolsDir."
}

function Write-TextNoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text
    )
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8NoBom)
}

function Read-KeyValues {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing environment file: $Path. Copy the matching .example file and fill it in."
    }
    $values = @{}
    foreach ($rawLine in Get-Content -LiteralPath $Path -Encoding UTF8) {
        $line = $rawLine.Trim()
        if (-not $line -or $line.StartsWith("#")) { continue }
        $separator = $line.IndexOf("=")
        if ($separator -lt 1) { throw "Invalid KEY=VALUE line in $Path (line number hidden to protect secrets)." }
        $key = $line.Substring(0, $separator).Trim()
        $value = $line.Substring($separator + 1).Trim()
        if ($value.Length -ge 2 -and (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'")))) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        $values[$key] = $value
    }
    return $values
}

function Get-RequiredValue {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Values,
        [Parameter(Mandatory = $true)][string]$Key,
        [switch]$DatabaseCredential
    )
    if (-not $Values.ContainsKey($Key) -or [string]::IsNullOrWhiteSpace([string]$Values[$Key])) {
        throw "Required key '$Key' is missing or empty."
    }
    $value = [string]$Values[$Key]
    if ($DatabaseCredential -and $value -notmatch '^[A-Za-z0-9_]+$') {
        throw "$Key must use only letters, digits and underscores (URL-safe database credential)."
    }
    if ($value -match '[\r\n]') { throw "$Key must be a single-line value." }
    return $value
}

function Backup-MasterKey {
    $kubectl = Resolve-Tool "kubectl"
    $lines = & $kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml
    if ($LASTEXITCODE -ne 0) { throw "Could not read the sealed-secrets master key." }
    $text = (($lines -join "`n").Trim()) + "`n"
    if ($text -notmatch '(?m)^kind: (List|Secret)\s*$') {
        throw "Kubernetes returned no sealed-secrets key object; refusing to write an empty backup."
    }
    New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    Write-TextNoBom -Path $KeyFile -Text $text
    try {
        # The backup contains an RSA private key. Restrict it to the current
        # Windows account (outside any Git working tree).
        $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $acl = Get-Acl -LiteralPath $KeyFile
        $acl.SetAccessRuleProtection($true, $false)
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $identity, "FullControl", "Allow"
        )
        $acl.SetAccessRule($rule)
        Set-Acl -LiteralPath $KeyFile -AclObject $acl
    } catch {
        Remove-Item -LiteralPath $KeyFile -Force -ErrorAction SilentlyContinue
        throw "Could not restrict backup file ACL; backup was removed. $($_.Exception.Message)"
    }
    Write-Host "[OK] Sao luu master key tai $KeyFile (ngoai Git, chi tai khoan hien tai doc duoc)."
    Write-Host "[!] Hay giu ban sao an toan: mat key nay thi khong the giai ma cac SealedSecret da commit."
}

function Restore-MasterKey {
    if (-not (Test-Path -LiteralPath $KeyFile -PathType Leaf)) {
        throw "Missing backup: $KeyFile. Run backup-key before destroying the cluster."
    }
    $kubectl = Resolve-Tool "kubectl"
    Write-Host "[+] Khoi phuc master key truoc khi apply argocd/root-app.yaml ..."
    $nsYaml = & $kubectl create namespace sealed-secrets --dry-run=client -o yaml
    if ($LASTEXITCODE -ne 0 -or -not $nsYaml) { throw "Could not render namespace sealed-secrets." }
    $nsYaml | & $kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Could not create namespace sealed-secrets." }
    & $kubectl apply -f $KeyFile | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not apply the master-key backup." }
    $deployment = & $kubectl get deployment sealed-secrets -n sealed-secrets --ignore-not-found -o name
    if ($LASTEXITCODE -eq 0 -and $deployment) {
        & $kubectl rollout restart deployment/sealed-secrets -n sealed-secrets | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not restart sealed-secrets after key restore." }
        & $kubectl rollout status deployment/sealed-secrets -n sealed-secrets --timeout=120s | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "sealed-secrets did not become ready after key restore." }
    }
    Write-Host "[OK] Master key san sang trong namespace sealed-secrets."
}

function Seal-Payload {
    param(
        [Parameter(Mandatory = $true)][string]$Namespace,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][System.Collections.IDictionary]$Data,
        [Parameter(Mandatory = $true)][string]$OutFile
    )
    $kubeseal = Resolve-Tool "kubeseal"
    $secret = [ordered]@{
        apiVersion = "v1"
        kind       = "Secret"
        metadata   = [ordered]@{ name = $Name; namespace = $Namespace }
        type       = "Opaque"
        data       = [ordered]@{}
    }
    foreach ($key in $Data.Keys) {
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes([string]$Data[$key]))
        $secret.data[$key] = $encoded
    }
    $json = $secret | ConvertTo-Json -Depth 10 -Compress
    $sealedLines = $json | & $kubeseal --controller-name=sealed-secrets --controller-namespace=sealed-secrets --format yaml
    if ($LASTEXITCODE -ne 0) { throw "kubeseal failed for ${Namespace}/${Name}. Is the controller ready?" }
    $sealed = (($sealedLines -join "`n").Trim()) + "`n"
    if ($sealed -notmatch '(?m)^kind: SealedSecret\s*$') {
        throw "kubeseal did not return a SealedSecret for ${Namespace}/${Name}; refusing to overwrite $OutFile."
    }
    # The encrypted secret must exist before MySQL starts. Both are Secret/StatefulSet
    # consumers used by the application sync waves; without this annotation Argo CD
    # waits for MySQL (wave -1) to become healthy before creating the Secret (wave 0).
    if ($sealed -notmatch '(?m)^metadata:\s*$') { throw "kubeseal output has no metadata block." }
    $sealed = [regex]::Replace($sealed, '(?m)^metadata:\r?\n', "metadata:`n  annotations:`n    argocd.argoproj.io/sync-wave: `"-2`"`n", 1)
    Write-TextNoBom -Path $OutFile -Text $sealed
    Write-Host "[OK] Da ma hoa ${Namespace}/${Name} -> $OutFile"
}

function New-ApplicationSealedSecrets {
    $vars = Read-KeyValues -Path $EnvSecretsFile
    $targets = @(
        @{ Namespace = "dev"; Prefix = "DEV"; OutFile = (Join-Path $RepoRoot "k8s\overlays\dev\sealed-secret.yaml") },
        @{ Namespace = "production"; Prefix = "PROD"; OutFile = (Join-Path $RepoRoot "k8s\overlays\production\sealed-secret.yaml") }
    )
    foreach ($target in $targets) {
        $prefix = $target.Prefix
        $user = Get-RequiredValue -Values $vars -Key "${prefix}_MYSQL_USER" -DatabaseCredential
        $pass = Get-RequiredValue -Values $vars -Key "${prefix}_MYSQL_PASSWORD" -DatabaseCredential
        $rootPass = Get-RequiredValue -Values $vars -Key "${prefix}_MYSQL_ROOT_PASSWORD" -DatabaseCredential
        $database = Get-RequiredValue -Values $vars -Key "${prefix}_MYSQL_DATABASE" -DatabaseCredential
        $data = [ordered]@{
            MYSQL_ROOT_PASSWORD = $rootPass
            MYSQL_DATABASE      = $database
            MYSQL_USER          = $user
            MYSQL_PASSWORD      = $pass
            DATABASE_URL        = "${user}:${pass}@tcp(mysql:3306)/${database}?parseTime=true"
        }
        Seal-Payload -Namespace $target.Namespace -Name "app-secrets" -Data $data -OutFile $target.OutFile
    }
    Write-Host "[OK] app-secrets dev/production da duoc ma hoa; hai overlay da bat san cac file nay."
}

function New-BotSealedSecret {
    $vars = Read-KeyValues -Path $BotEnvFile
    $data = [ordered]@{}
    foreach ($key in @("GEMINI_API_KEY", "TELEGRAM_BOT_TOKEN", "TELEGRAM_CHAT_ID", "DISCORD_WEBHOOK_URL")) {
        if (-not $vars.ContainsKey($key)) { throw "Required key '$key' is missing from $BotEnvFile (an empty value is allowed for optional providers)." }
        $value = [string]$vars[$key]
        if ($value -match '[\r\n]') { throw "$key must be a single-line value." }
        $data[$key] = $value
    }
    $outFile = Join-Path $RepoRoot "aiops-bot\k8s\sealed-secret.yaml"
    Seal-Payload -Namespace "aiops" -Name "aiops-bot-secrets" -Data $data -OutFile $outFile
    Write-Host "[OK] aiops-bot-secrets da duoc ma hoa; kustomization da bat san file nay."
    Write-Host "[i] Gemini/Telegram/Discord de trong la hop le: bot se ghi ro che do fallback va bao delivered=false."
}

switch ($Action) {
    "backup-key"  { Backup-MasterKey }
    "restore-key" { Restore-MasterKey }
    "seal"        { New-ApplicationSealedSecrets }
    "seal-bot"    { New-BotSealedSecret }
}
