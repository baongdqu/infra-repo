param(
    [switch]$AutoApprove,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $ScriptDir "_common.ps1")

$paths = Get-Part2Paths -ScriptDir $ScriptDir
Assert-BackendConfig -BackendFile $paths.BackendFile -IsDryRun $DryRun.IsPresent

Write-Host "[1/5] Initializing Terraform with remote Azure Blob backend..."
Invoke-Step "terraform -chdir=$($paths.TfDir) init -reconfigure -backend-config=backend.hcl" {
    terraform -chdir="$($paths.TfDir)" init -reconfigure -backend-config=backend.hcl
} -IsDryRun $DryRun.IsPresent

Write-Host "[2/5] Provisioning Azure network, AKS cluster, and ArgoCD via Terraform..."
if ($AutoApprove) {
    Invoke-Step "terraform -chdir=$($paths.TfDir) apply -auto-approve" {
        terraform -chdir="$($paths.TfDir)" apply -auto-approve
    } -IsDryRun $DryRun.IsPresent
} else {
    Invoke-Step "terraform -chdir=$($paths.TfDir) apply" {
        terraform -chdir="$($paths.TfDir)" apply
    } -IsDryRun $DryRun.IsPresent
}

if ($DryRun) {
    $RgName = "rg-devsecops-aks"
    $AksName = "aks-devsecops"
} else {
    $RgName = (terraform -chdir="$($paths.TfDir)" output -raw resource_group_name).Trim()
    $AksName = (terraform -chdir="$($paths.TfDir)" output -raw aks_cluster_name).Trim()
}

Write-Host "[3/5] Fetching AKS kubeconfig ($RgName/$AksName)..."
Invoke-Step "az aks get-credentials --resource-group $RgName --name $AksName --overwrite-existing" {
    az aks get-credentials --resource-group $RgName --name $AksName --overwrite-existing
} -IsDryRun $DryRun.IsPresent

Write-Host "[4/5] Restoring Sealed Secrets master key BEFORE applying root-app (ADR 0003)..."
if (Test-Path $paths.KeyBackup) {
    Invoke-Step "$($paths.SealScript) restore-key" {
        & $paths.SealScript restore-key
    } -IsDryRun $DryRun.IsPresent
} else {
    Write-Warning "No backup key at $($paths.KeyBackup). Skipping restore (expected on first-ever cluster)."
    Write-Host "         After ArgoCD deploys sealed-secrets, run:"
    Write-Host "         $($paths.SealScript) seal"
    Write-Host "         $($paths.SealScript) backup-key"
}

Write-Host "[5/5] Applying ArgoCD App-of-Apps root Application..."
$RootApp = Join-Path $paths.InfraRoot "argocd\root-app.yaml"
Invoke-Step "kubectl apply -f $RootApp" {
    kubectl apply -f $RootApp
} -IsDryRun $DryRun.IsPresent

Write-Host ""
Write-Host "[OK] Bootstrap completed!"
Write-Host "Verify cluster & ArgoCD sync:"
Write-Host "  kubectl get nodes"
Write-Host "  kubectl get applications -n argocd"
Write-Host "  [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}')))"
Write-Host "  kubectl -n argocd port-forward svc/argocd-server 8080:80"
