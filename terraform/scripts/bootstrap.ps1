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

if (-not (Test-Path $BackendFile) -and -not $DryRun) {
    throw "Missing $BackendFile. Run $(Join-Path $ScriptDir 'backend-bootstrap.ps1') first."
}

Write-Host "[1/5] Initializing Terraform with remote Azure Blob backend..."
Invoke-Step "terraform -chdir=$TfDir init -reconfigure -backend-config=backend.hcl" {
    terraform -chdir="$TfDir" init -reconfigure -backend-config=backend.hcl
}

Write-Host "[2/5] Provisioning Azure network, AKS cluster, and ArgoCD via Terraform..."
if ($AutoApprove) {
    Invoke-Step "terraform -chdir=$TfDir apply -auto-approve" {
        terraform -chdir="$TfDir" apply -auto-approve
    }
} else {
    Invoke-Step "terraform -chdir=$TfDir apply" {
        terraform -chdir="$TfDir" apply
    }
}

if ($DryRun) {
    $RgName = "rg-devsecops-aks"
    $AksName = "aks-devsecops"
} else {
    $RgName = (terraform -chdir="$TfDir" output -raw resource_group_name).Trim()
    $AksName = (terraform -chdir="$TfDir" output -raw aks_cluster_name).Trim()
}

Write-Host "[3/5] Fetching AKS kubeconfig ($RgName/$AksName)..."
Invoke-Step "az aks get-credentials --resource-group $RgName --name $AksName --overwrite-existing" {
    az aks get-credentials --resource-group $RgName --name $AksName --overwrite-existing
}

Write-Host "[4/5] Restoring Sealed Secrets master key BEFORE applying root-app (ADR 0003)..."
if (Test-Path $KeyBackup) {
    Invoke-Step "$SealScript restore-key" {
        & $SealScript restore-key
    }
} else {
    Write-Warning "No backup key at $KeyBackup. Skipping restore (expected on first-ever cluster)."
    Write-Host "         After ArgoCD deploys sealed-secrets, run:"
    Write-Host "         $SealScript seal"
    Write-Host "         $SealScript backup-key"
}

Write-Host "[5/5] Applying ArgoCD App-of-Apps root Application..."
$RootApp = Join-Path $InfraRoot "argocd\root-app.yaml"
Invoke-Step "kubectl apply -f $RootApp" {
    kubectl apply -f $RootApp
}

Write-Host ""
Write-Host "[OK] Bootstrap completed!"
Write-Host "Verify cluster & ArgoCD sync:"
Write-Host "  kubectl get nodes"
Write-Host "  kubectl get applications -n argocd"
Write-Host "  [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}')))"
Write-Host "  kubectl -n argocd port-forward svc/argocd-server 8080:80"
