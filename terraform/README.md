# Terraform AKS & Platform Bootstrap Runbook (Part 2)

## 1. Architecture & Design Decisions

- **Ephemeral AKS, Permanent State Backend (ADR 0002):** `scripts/backend-bootstrap.*` creates a permanent Resource Group (`rg-devsecops-tfstate`) and Azure Storage Account with blob versioning and lease-based state locking outside Terraform's lifecycle. Running `destroy` tears down AKS and networking while preserving Terraform state.
- **Bootstrap Ordering (ADR 0003):** Terraform sets `apply_root_app = false` by default. The `scripts/bootstrap.*` script enforces the safe sequence:
  1. `terraform apply` (VNet, Subnet, NSG, 2×`Standard_D2s_v3` AKS with `azure` NetworkPolicy, ArgoCD Helm release)
  2. `az aks get-credentials`
  3. Restore Sealed Secrets master key (`k8s/scripts/seal-secrets.* restore-key`) **before** syncing apps
  4. `kubectl apply -f argocd/root-app.yaml`

---

## 2. Pre-Flight: Azure Quota, Region Check & Budget Alerts

Before your first apply on a `$100` Azure for Students subscription:

1. **Set Azure Budget Alerts:**
   - Azure Portal → **Cost Management + Billing** → **Budgets** → **Add**: create alerts at **$50** and **$80**.
2. **Verify CLI tools, quota & `Standard_D2s_v3` availability:**
   ```powershell
   .\infra-repo\terraform\scripts\check-env.ps1 -Location southeastasia
   ```
   *(Linux/macOS: `./infra-repo/terraform/scripts/check-env.sh southeastasia`)*  
   If `Standard_D2s_v3` is restricted in `southeastasia`, override `-var location=eastasia` (or `japaneast`) when running Terraform.

---

## 3. One-Time Setup: Permanent Remote State Backend

```powershell
az login
.\infra-repo\terraform\scripts\backend-bootstrap.ps1
```
*(Linux/macOS: `./infra-repo/terraform/scripts/backend-bootstrap.sh`)*

This creates `rg-devsecops-tfstate`, storage account `stdevsecops<hash>`, container `tfstate`, and generates gitignored `infra-repo/terraform/backend.hcl`.

---

## 4. Bootstrap Apply Runbook (Expected Duration: ~10–15 minutes)

1. **Run Bootstrap:**
   ```powershell
   .\infra-repo\terraform\scripts\bootstrap.ps1 -AutoApprove
   ```
   *(Linux/macOS: `./infra-repo/terraform/scripts/bootstrap.sh --auto-approve`)*
   - Network + AKS provisioning: ~6–8 minutes.
   - ArgoCD Helm install: ~2–3 minutes.
   - App-of-Apps sync (Ingress, Cert-Manager, Sealed Secrets, Monitoring, AIOps Bot, `app-dev`): ~3–5 minutes.

2. **First-Time Cluster Only (if no Sealed Secrets key backup existed yet):**
   Once the `sealed-secrets` pod is Running, seal secrets and back up the master key so future rebuilds decrypt automatically:
   ```powershell
   .\infra-repo\k8s\scripts\seal-secrets.ps1 seal
   .\infra-repo\k8s\scripts\seal-secrets.ps1 backup-key
   ```

3. **Verification Checklist:**
   ```powershell
   # 1. Confirm 2 AKS nodes are Ready
   kubectl get nodes

   # 2. Confirm ArgoCD Applications are Synced & Healthy
   kubectl get applications -n argocd

   # 3. Retrieve ArgoCD admin password (PowerShell)
   [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}')))
   # (Bash): kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

   # 4. Port-forward ArgoCD UI (http://localhost:8080, username: admin)
   kubectl -n argocd port-forward svc/argocd-server 8080:80
   ```
   - Also check `kubectl get svc -n ingress-nginx ingress-nginx-controller` for the LoadBalancer IP and update `REPLACE_LB_IP` in `k8s/overlays/{dev,production}/kustomization.yaml` (see `infra-repo/ingress/README.md`).

---

## 5. Teammate Access & Cost-Safe Destroy

- **Teammate cluster access:**
  ```bash
  az aks get-credentials --resource-group rg-devsecops-aks --name aks-devsecops --overwrite-existing
  ```
- **End-of-session one-command destroy (keeps state backend intact):**
  ```powershell
  .\infra-repo\terraform\scripts\destroy.ps1 -AutoApprove
  ```
  *(Linux/macOS: `./infra-repo/terraform/scripts/destroy.sh --auto-approve`)*  
  This backs up the Sealed Secrets master key if missing and destroys AKS/VNet/NSG while leaving `rg-devsecops-tfstate` untouched.

---

## 6. Trivy IaC Exception Triage (`.trivyignore`)

CI runs `trivy config` across `terraform/` and `k8s/` using `terraform/.trivyignore`. Any exception added to `terraform/.trivyignore` **must** document the Trivy rule ID, affected resource, justification (e.g., student budget trade-off vs Azure Bastion/OMS Agent), and review date.

---

## 7. End-to-End Demo Rehearsal Checklist

1. Confirm GHCR packages `app-repo/frontend` and `app-repo/backend` are **Public**.
2. Merge a change into `app-repo` `main` → verify Pipeline pushes `sha-<short>` and commits the new tag to `infra-repo/k8s/overlays/dev/kustomization.yaml`.
3. Verify ArgoCD `app-dev` auto-syncs and new pods become `Ready` in namespace `dev`.
4. Trigger `Promote to Production (PR)` in `app-repo`, merge the PR in `infra-repo`, and manually sync `app-production` in ArgoCD.
