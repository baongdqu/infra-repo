param(
    [string]$Location = $(if ($env:TFSTATE_LOCATION) { $env:TFSTATE_LOCATION } else { "southeastasia" }),
    [string]$StorageLocation = $(if ($env:TFSTATE_STORAGE_LOCATION) { $env:TFSTATE_STORAGE_LOCATION } else { "eastasia" }),
    [string]$ResourceGroupName = $(if ($env:TFSTATE_RG_NAME) { $env:TFSTATE_RG_NAME } else { "rg-devsecops-tfstate" }),
    [string]$StorageAccountName = $env:TFSTATE_STORAGE_ACCOUNT,
    [string]$ContainerName = $(if ($env:TFSTATE_CONTAINER) { $env:TFSTATE_CONTAINER } else { "tfstate" }),
    [string]$StateKey = $(if ($env:TFSTATE_KEY) { $env:TFSTATE_KEY } else { "aks-platform.tfstate" })
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$TfDir = Resolve-Path (Join-Path $ScriptDir "..")

if (-not $StorageAccountName) {
    $subId = (az account show --query id -o tsv).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $subId) { throw "Azure CLI not logged in. Run 'az login' first." }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($subId)
    $hash = ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace "-", "").ToLower().Substring(0, 8)
    $StorageAccountName = "stdevsecops$hash"
}

Write-Host "[+] Ensuring permanent Terraform state resource group '$ResourceGroupName' in '$Location'..."
az group create `
    --name $ResourceGroupName `
    --location $Location `
    --tags project=devsecops-platform purpose=terraform-state destroy-exempt=true `
    -o none
if ($LASTEXITCODE -ne 0) { throw "Failed to create resource group $ResourceGroupName." }

Write-Host "[+] Ensuring storage account '$StorageAccountName' (TLS 1.2, private blob access)..."
$previousErrorAction = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$null = az storage account show --name $StorageAccountName --resource-group $ResourceGroupName 2>&1
$storageAccountExists = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = $previousErrorAction
if (-not $storageAccountExists) {
    az storage account create `
        --name $StorageAccountName `
        --resource-group $ResourceGroupName `
        --location $StorageLocation `
        --sku Standard_LRS `
        --kind StorageV2 `
        --min-tls-version TLS1_2 `
        --allow-blob-public-access false `
        -o none
    if ($LASTEXITCODE -ne 0) { throw "Failed to create storage account $StorageAccountName." }
}

Write-Host "[+] Enabling blob versioning and soft delete..."
az storage account blob-service-properties update `
    --account-name $StorageAccountName `
    --resource-group $ResourceGroupName `
    --enable-versioning true `
    --enable-delete-retention true `
    --delete-retention-days 7 `
    -o none
if ($LASTEXITCODE -ne 0) { throw "Failed to enable blob versioning." }

Write-Host "[+] Ensuring blob container '$ContainerName'..."
$accountKey = (az storage account keys list --account-name $StorageAccountName --resource-group $ResourceGroupName --query "[0].value" -o tsv).Trim()
if ($LASTEXITCODE -ne 0 -or -not $accountKey) { throw "Failed to retrieve storage account key." }
az storage container create `
    --name $ContainerName `
    --account-name $StorageAccountName `
    --account-key $accountKey `
    --auth-mode key `
    -o none
if ($LASTEXITCODE -ne 0) { throw "Failed to create container $ContainerName." }

$BackendFile = Join-Path $TfDir "backend.hcl"
@"
resource_group_name  = "$ResourceGroupName"
storage_account_name = "$StorageAccountName"
container_name       = "$ContainerName"
key                  = "$StateKey"
"@ | Set-Content -Path $BackendFile -Encoding UTF8

Write-Host "[OK] Remote state backend ready. Generated $BackendFile."
Write-Host "     This resource group ($ResourceGroupName) is excluded from 'terraform destroy' (ADR 0002)."
