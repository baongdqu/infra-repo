# 🌐 Infrastructure, GitOps & AIOps Platform (`infra-repo`)

**Repository GitOps Trung Tâm — Terraform IaC (Azure AKS) · ArgoCD App-of-Apps · Kustomize Multi-Environment · Bitnami Sealed Secrets · Observability Stack · AIOps RCA Bot (Gemini 2.5 Flash)**

- **Môn học:** Công nghệ DevOps và Ứng dụng — NT548
- **Dự án:** Đồ án nền tảng Enterprise DevSecOps & GitOps
- **Nhóm thực hiện:** Nhóm 1 · Lớp NT548.R11
- **Repository:** [baongdqu/infra-repo](https://github.com/baongdqu/infra-repo)

---

## 📂 1. Cấu Trúc Repository

```text
infra-repo/
├── README.md                              # Tài liệu hướng dẫn vận hành GitOps & IaC này
├── .github/
│   ├── CODEOWNERS                         # Phân quyền sở hữu thư mục
│   └── workflows/terraform-ci.yml         # CI kiểm tra fmt, validate và Trivy IaC cho Terraform
├── terraform/                             # IaC khởi tạo Azure AKS & Bootstrap ArgoCD
│   ├── aks.tf                             # Cụm AKS (2× Standard_D2s_v3), Azure CNI / NetworkPolicy
│   ├── network.tf                         # Resource Group, VNet, Subnet, Network Security Group
│   ├── main.tf                            # Provider AzureRM & Helm (triển khai ArgoCD)
│   ├── variables.tf / outputs.tf / versions.tf
│   └── scripts/                           # Setups & Tear-down scripts (.ps1 / .sh)
│       ├── check-env.ps1 / check-env.sh   # Kiểm tra Azure CLI, quota vCPU & vị trí
│       ├── backend-bootstrap.*            # Khởi tạo S3 Remote State (rg-devsecops-tfstate)
│       ├── bootstrap.*                    # Tự động hóa Terraform Apply + ArgoCD Sync
│       └── destroy.*                      # Hủy hạ tầng an toàn, giữ nguyên Terraform State S3
├── argocd/                                # ArgoCD GitOps (Mô hình App-of-Apps)
│   ├── root-app.yaml                      # Application gốc điều phối toàn bộ 8 ứng dụng/add-ons
│   └── apps/                              # Danh sách 8 ArgoCD Application CR
│       ├── 01-ingress-nginx.yaml          # NGINX Ingress Controller
│       ├── 02-cert-manager.yaml           # cert-manager v1.16+
│       ├── 03-sealed-secrets.yaml         # Bitnami Sealed Secrets Controller
│       ├── 04-cert-manager-issuers.yaml   # ClusterIssuer Let's Encrypt (Staging / Prod)
│       ├── 05-app-dev.yaml                # Môi trường Dev (Auto-Sync, Self-Healing)
│       ├── 06-app-production.yaml         # Môi trường Production (Manual Sync / Tag release)
│       ├── 07-monitoring.yaml             # Prometheus + Grafana + Loki SingleBinary
│       └── 08-aiops-bot.yaml              # AIOps RCA Bot Service
├── k8s/                                   # Kubernetes Manifests (Kustomize Multi-Env)
│   ├── base/                              # Backend, Frontend, Postgres, Redis, Ingress, NetworkPolicy
│   ├── overlays/
│   │   ├── dev/                           # Overlay môi trường Development
│   │   └── production/                    # Overlay Production (HPA, patch replicas, resources)
│   └── scripts/                           # Script tạo & mã hóa Secret bằng Sealed Secrets
│       ├── seal-secrets.ps1 / .sh         # Mã hóa secret.template.yaml -> SealedSecret
│       └── .env.secrets.example
├── ingress/                               # Cấu hình Ingress & ClusterIssuer
│   ├── cluster-issuers.yaml               # ClusterIssuer Let's Encrypt
│   └── README.md
├── monitoring/                            # Stack giám sát Observability
│   ├── kube-prometheus-stack-values.yaml  # Helm values Prometheus & Grafana (tối ưu 2 nodes)
│   ├── loki-singlebinary-values.yaml      # Grafana Loki SingleBinary values
│   ├── promtail-values.yaml               # Promtail log collector values
│   ├── alert-rules.yaml                   # 5 PrometheusAlert Rules (CrashLoop, OOM, Latency, ...)
│   ├── servicemonitor-backend.yaml        # ServiceMonitor scrape metrics backend NestJS (/metrics)
│   └── grafana-dashboards/                # Dashboard JSON (App Metrics & Loki Logs)
└── aiops-bot/                             # Dịch vụ AIOps Phân Tích Nguyên Nhân Gốc Rễ (RCA)
    ├── app/                               # FastAPI app, Cooldown Cache, Gemini 2.5 Flash, Log Query
    ├── k8s/                               # Deployment, RBAC (read-only), Service, SealedSecret
    ├── scripts/send_mock_alert.py         # Kịch bản giả lập webhook Alertmanager thử nghiệm local
    ├── tests/                             # Pytest suite cho AIOps bot logic
    ├── Dockerfile & docker-compose.yml
    └── README.md
```

---

## 🏗️ 2. Hạ Tầng Cloud & IaC (Terraform Azure AKS)

### 2.1. Quyết định kiến trúc (ADR 0002 & ADR 0003)
1. **Remote State Bền Vững (ADR 0002):** State của Terraform được lưu trữ trong Azure Storage Account riêng biệt (`rg-devsecops-tfstate`), có tính năng versioning và blob lease locking. Chạy `destroy.ps1` chỉ hủy cụm AKS và VNet, giữ nguyên State Storage.
2. **Thứ tự Bootstrap Khép Kín (ADR 0003):**
   - **Bước 1:** `terraform apply` khởi tạo VNet, Subnet, NSG, cụm AKS (2× `Standard_D2s_v3`) và Helm Release ArgoCD.
   - **Bước 2:** Lấy credentials Kubernetes (`az aks get-credentials`).
   - **Bước 3:** Khôi phục Master Key cho Bitnami Sealed Secrets trước khi ArgoCD đồng bộ ứng dụng.
   - **Bước 4:** Áp dụng `argocd/root-app.yaml` kích hoạt mô hình App-of-Apps.

---

## 🚀 3. Hướng Dẫn Vận Hành Triển Khai (Runbook)

### 3.1. Đăng nhập & Kiểm tra điều kiện đầu vào
```powershell
# 1. Đăng nhập Azure CLI
az login

# 2. Kiểm tra vCPU quota và vị trí khả dụng cho Standard_D2s_v3 (mặc định: southeastasia)
.\infra-repo\terraform\scripts\check-env.ps1 -Location southeastasia
```

### 3.2. Khởi tạo Storage Account lưu State (Chỉ chạy 1 lần duy nhất)
```powershell
.\infra-repo\terraform\scripts\backend-bootstrap.ps1
```
*(Script tự động tạo Resource Group `rg-devsecops-tfstate`, Storage Account `stdevsecops<hash>`, container `tfstate` và sinh file `terraform/backend.hcl`)*.

### 3.3. Bootstrap toàn bộ Hạ tầng & ArgoCD Platform
```powershell
.\infra-repo\terraform\scripts\bootstrap.ps1 -AutoApprove
```

---

## 🔄 4. Mô Hình GitOps App-of-Apps & Multi-Environment

Hệ thống tự động kích hoạt 8 ứng dụng thành phần thông qua `argocd/root-app.yaml`:

```mermaid
flowchart TD
    ROOT["🚀 ArgoCD Root App\n(argocd/root-app.yaml)"]
    ROOT --> APP1["1. Ingress NGINX"]
    ROOT --> APP2["2. Cert-Manager"]
    ROOT --> APP3["3. Sealed Secrets"]
    ROOT --> APP4["4. Cert Issuers"]
    ROOT --> APP5["5. App Dev (Auto-Sync)"]
    ROOT --> APP6["6. App Production (Manual/Tag)"]
    ROOT --> APP7["7. Observability Stack"]
    ROOT --> APP8["8. AIOps Bot Service"]
```

### 4.1. Quy trình quản lý Bí mật (Sealed Secrets)
Toàn bộ thông tin nhạy cảm (DB password, API Key, JWT secret) được mã hóa bằng `kubeseal` và lưu trữ dưới dạng `SealedSecret` trên Git public:

```powershell
# Mã hóa file mẫu bí mật thành SealedSecret manifest
.\infra-repo\k8s\scripts\seal-secrets.ps1 -SecretFile k8s/scripts/secret.template.yaml -OutputFile k8s/base/sealed-secret.yaml
```

---

## 📊 5. Observability Stack & AIOps RCA Bot

### 5.1. Observability Stack
- **Prometheus (`kube-prometheus-stack`):** Thu thập metrics từ Node, Kubernetes API, và Backend NestJS (`/metrics`).
- **Grafana Loki (`SingleBinary`):** Gom log từ Promtail với chi phí lưu trữ tối ưu cho 2 node `D2s_v3`.
- **Grafana Dashboards:** Tích hợp 2 dashboard chính (`app-metrics-dashboard.json` và `loki-logs-dashboard.json`).

### 5.2. AIOps Root Cause Analysis Bot (Gemini 2.5 Flash)
Dịch vụ tự động phân tích sự cố và đề xuất hướng khắc phục (RCA) trong vòng 15 giây:

1. **Alertmanager Webhook:** Bắn sự cố (`PodCrashLoopBackOff`, `PodOOMKilled`, `PodImagePullBackOff`...) tới AIOps Bot.
2. **Cooldown Engine:** Lọc trùng lặp sự cố trong cửa sổ 15 phút (TTL Cache) để bảo vệ Quota AI.
3. **Log & Event Collector:** Bot tự động query **Loki API** (log 10 phút gần nhất) và **K8s Events API**.
4. **AI Reasoning:** Đẩy thông tin tới **Google Gemini (`gemini-2.5-flash`)** phân tích bằng tiếng Việt.
5. **ChatOps Notifier:** Gửi báo cáo RCA chi tiết tới Telegram / Discord channel.

```bash
# Chạy bộ unit tests cho AIOps Bot & Monitoring manifests
pytest infra-repo/monitoring/tests/ infra-repo/aiops-bot/tests/ -v
```

---

## 🧹 6. Dọn Dẹp Tài Nguyên (Clean Up)

Để giải phóng tài nguyên và tránh phát sinh chi phí Azure khi không sử dụng:

```powershell
.\infra-repo\terraform\scripts\destroy.ps1 -AutoApprove
```
*(Lệnh hủy cụm AKS và VNet nhưng **giữ nguyên Storage Account State** để có thể tái tạo nhanh bất cứ lúc nào)*.

---

## 📚 7. Tài Liệu Tham Khảo

- [ArgoCD Declarative Setup & App-of-Apps Pattern](https://argo-cd.readthedocs.io/en/stable/operator-manual/cluster-bootstrapping/)
- [Bitnami Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets)
- [Grafana Loki SingleBinary Deployment Guide](https://grafana.com/docs/loki/latest/setup/deploy/)
- [Google Gemini API Documentation](https://ai.google.dev/docs)
