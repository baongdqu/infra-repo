param(
    [switch]$AutoApprove,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $ScriptDir "_common.ps1")

$paths = Get-Part2Paths -ScriptDir $ScriptDir

if (-not (Test-Path $paths.KeyBackup) -and -not $DryRun) {
    kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key *> $null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[+] Backing up Sealed Secrets master key before destroying AKS..."
        & $paths.SealScript backup-key
    } else {
        Write-Warning "No Sealed Secrets backup found at $($paths.KeyBackup) and cluster is unreachable."
    }
}

Assert-BackendConfig -BackendFile $paths.BackendFile -IsDryRun $DryRun.IsPresent

Write-Host "[1/2] Initializing Terraform backend..."
Invoke-Step "terraform -chdir=$($paths.TfDir) init -reconfigure -backend-config=backend.hcl" {
    terraform -chdir="$($paths.TfDir)" init -reconfigure -backend-config=backend.hcl
} -IsDryRun $DryRun.IsPresent

Write-Host "[2/2] Destroying ephemeral AKS & network resources (state backend remains intact)..."
if ($AutoApprove) {
    Invoke-Step "terraform -chdir=$($paths.TfDir) destroy -auto-approve" {
        terraform -chdir="$($paths.TfDir)" destroy -auto-approve
    } -IsDryRun $DryRun.IsPresent
} else {
    Invoke-Step "terraform -chdir=$($paths.TfDir) destroy" {
        terraform -chdir="$($paths.TfDir)" destroy
    } -IsDryRun $DryRun.IsPresent
}

Write-Host "[OK] Ephemeral AKS resources destroyed. Remote state backend is preserved (ADR 0002)."
