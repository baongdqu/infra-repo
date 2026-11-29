from pathlib import Path
import shutil
import subprocess
import sys

TERRAFORM_DIR = Path(__file__).resolve().parent.parent


def test_terraform_files_define_required_aks_and_backend_contracts():
    versions_tf = (TERRAFORM_DIR / "versions.tf").read_text(encoding="utf-8")
    variables_tf = (TERRAFORM_DIR / "variables.tf").read_text(encoding="utf-8")
    aks_tf = (TERRAFORM_DIR / "aks.tf").read_text(encoding="utf-8")
    main_tf = (TERRAFORM_DIR / "main.tf").read_text(encoding="utf-8")
    outputs_tf = (TERRAFORM_DIR / "outputs.tf").read_text(encoding="utf-8")

    assert 'backend "azurerm" {}' in versions_tf
    assert "locals {" in versions_tf
    assert 'default     = "Standard_D2s_v3"' in variables_tf
    assert "default     = 2" in variables_tf
    assert 'default     = "azure"' in variables_tf

    assert 'azurerm_kubernetes_cluster" "main"' in aks_tf
    assert "network_policy    = var.network_policy" in aks_tf
    assert 'helm_release" "argocd"' in main_tf

    for out_name in (
        "resource_group_name",
        "aks_cluster_name",
        "kubeconfig_command",
        "argocd_admin_password_command",
        "argocd_port_forward_command",
    ):
        assert f'output "{out_name}"' in outputs_tf


def test_backend_bootstrap_scripts_use_arm_key_auth_for_container_creation():
    for name in ("backend-bootstrap.sh", "backend-bootstrap.ps1"):
        content = (TERRAFORM_DIR / "scripts" / name).read_text(encoding="utf-8")
        assert "--auth-mode key" in content
        assert "use_azuread_auth" not in content


def test_bootstrap_ps1_dry_run_orders_key_restore_before_root_app():
    if sys.platform != "win32" or shutil.which("powershell") is None:
        return
    script = TERRAFORM_DIR / "scripts" / "bootstrap.ps1"
    proc = subprocess.run(
        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(script), "-DryRun"],
        capture_output=True,
        text=True,
        check=True,
    )
    out = proc.stdout
    assert "[1/5]" in out
    assert "[4/5]" in out
    assert "[5/5]" in out
    idx_restore = out.index("[4/5]")
    idx_root = out.index("root-app.yaml")
    assert idx_restore < idx_root


def test_destroy_ps1_dry_run_succeeds():
    if sys.platform != "win32" or shutil.which("powershell") is None:
        return
    script = TERRAFORM_DIR / "scripts" / "destroy.ps1"
    proc = subprocess.run(
        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(script), "-DryRun"],
        capture_output=True,
        text=True,
        check=True,
    )
    assert "terraform" in proc.stdout
    assert "destroy" in proc.stdout


def test_bootstrap_sh_enforces_adr0003_order():
    content = (TERRAFORM_DIR / "scripts" / "bootstrap.sh").read_text(encoding="utf-8")
    idx_apply = content.index("apply")
    idx_creds = content.index("az aks get-credentials")
    idx_restore = content.index("restore-key")
    idx_root = content.index("root-app.yaml")
    assert idx_apply < idx_creds < idx_restore < idx_root
