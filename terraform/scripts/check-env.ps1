param(
    [string]$Location = "southeastasia",
    [string]$VmSize = "Standard_D2s_v3",
    [int]$RequiredVcpus = 4
)

$ErrorActionPreference = "Stop"

Write-Host "[+] Checking required CLI tools..."
foreach ($cmd in @("az", "terraform", "kubectl")) {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        throw "Missing required tool: $cmd"
    }
}

Write-Host "[+] Verifying active Azure subscription..."
az account show --query "{name:name, id:id, state:state}" -o table
if ($LASTEXITCODE -ne 0) { throw "Azure CLI not logged in. Run 'az login' first." }

Write-Host "[+] Checking availability of VM size '$VmSize' in '$Location'..."
$restrictions = az vm list-skus --location $Location --size $VmSize --query "[0].restrictions[].reasonCode" -o tsv 2>$null
if ($restrictions) {
    throw "VM size '$VmSize' has restrictions in '$Location': $restrictions. Try another region via -var location=<region>."
}
Write-Host "[OK] VM size '$VmSize' is available in '$Location'."

Write-Host "[+] Checking regional vCPU quota in '$Location' (need >= $RequiredVcpus vCPUs)..."
az vm list-usage --location $Location --query "[?contains(name.value, 'cores') || contains(name.value, 'standardDSv3Family')].{Name:name.localizedValue, Current:currentValue, Limit:limit}" -o table

Write-Host ""
Write-Host "[TIP] Set an Azure Budget Alert on your `$100 student subscription:"
Write-Host "      Azure Portal -> Cost Management + Billing -> Budgets -> Add (`$50 and `$80 alerts)."
