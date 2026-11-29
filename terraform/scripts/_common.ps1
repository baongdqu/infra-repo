# Shared helper for bootstrap.ps1 and destroy.ps1

function Get-Part2Paths {
    param([string]$ScriptDir)
    $tfDir = (Resolve-Path (Join-Path $ScriptDir "..")).Path
    $infraRoot = (Resolve-Path (Join-Path $tfDir "..")).Path
    return @{
        TfDir       = $tfDir
        InfraRoot   = $infraRoot
        BackendFile = Join-Path $tfDir "backend.hcl"
        SealScript  = Join-Path $infraRoot "k8s\scripts\seal-secrets.ps1"
        KeyBackup   = Join-Path $HOME ".sealed-secrets-backup\master-key.yaml"
    }
}

function Invoke-Step {
    param(
        [string]$CommandDisplay,
        [scriptblock]$Action,
        [bool]$IsDryRun = $false
    )
    if ($IsDryRun) {
        Write-Host "[DRY-RUN] $CommandDisplay"
    } else {
        & $Action
        if ($LASTEXITCODE -ne 0) { throw "Command failed: $CommandDisplay" }
    }
}

function Assert-BackendConfig {
    param([string]$BackendFile, [bool]$IsDryRun)
    if (-not (Test-Path $BackendFile) -and -not $IsDryRun) {
        throw "Missing $BackendFile. Run backend-bootstrap.ps1 first."
    }
}
