param(
    [switch]$AutoApprove,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TfDir = Resolve-Path (Join-Path $ScriptDir "..")
$InfraRoot = Resolve-Path (Join-Path $TfDir "..")
$BackendFile = Join-Path $TfDir "backend.hcl"
$SealScript = Join-Path $InfraRoot "k8s\scripts\seal-secrets.ps1"
$KeyBackup = Join-Path $HOME ".sealed-secrets-backup\master-key.yaml"

function Invoke-Step {
    param([string]$CommandDisplay, [scriptblock]$Action)
    if ($DryRun) {
        Write-Host "[DRY-RUN] $CommandDisplay"
    } else {
        & $Action
        if ($LASTEXITCODE -ne 0) { throw "Command failed: $CommandDisplay" }
    }
}

if (-not (Test-Path $KeyBackup) -and -not $DryRun) {
    kubectl get secret -n sealed-secrets -l sealedsecrets.bitnami.com/sealed-secrets-key *> $null
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[+] Backing up Sealed Secrets master key before destroying AKS..."
        & $SealScript backup-key
    } else {
        Write-Warning "No Sealed Secrets backup found at $KeyBackup and cluster is unreachable."
    }
}

if (-not (Test-Path $BackendFile) -and -not $DryRun) {
    throw "Missing $BackendFile. Cannot initialize remote backend for destroy."
}

Write-Host "[1/2] Initializing Terraform backend..."
Invoke-Step "terraform -chdir=$TfDir init -reconfigure -backend-config=backend.hcl" {
    terraform -chdir="$TfDir" init -reconfigure -backend-config=backend.hcl
}

Write-Host "[2/2] Destroying ephemeral AKS & network resources (state backend remains intact)..."
if ($AutoApprove) {
    Invoke-Step "terraform -chdir=$TfDir destroy -auto-approve" {
        terraform -chdir="$TfDir" destroy -auto-approve
    }
} else {
    Invoke-Step "terraform -chdir=$TfDir destroy" {
        terraform -chdir="$TfDir" destroy
    }
}

Write-Host "[OK] Ephemeral AKS resources destroyed. Remote state backend is preserved (ADR 0002)."
