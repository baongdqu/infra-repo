# Compatibility entry point: all sealing logic lives in k8s/scripts/seal-secrets.ps1.
# Values are read from the gitignored aiops-bot/.env so they never appear in
# process arguments or shell history. Copy aiops-bot/.env.example first.
$ErrorActionPreference = "Stop"
$core = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) "k8s\scripts\seal-secrets.ps1"
& $core "seal-bot"
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
