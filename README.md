# 🌐 Infrastructure, GitOps & AIOps Platform (`infra-repo`)

**Repository GitOps Trung Tâm — Terraform IaC (Azure AKS) · ArgoCD App-of-Apps · Kustomize Multi-Environment · Bitnami Sealed Secrets · Observability Stack · AIOps RCA Bot (Gemini 2.5 Flash)**

- **Môn học:** Công nghệ DevOps và Ứng dụng — NT548
- **Dự án:** Đồ án nền tảng Enterprise DevSecOps & GitOps
- **Nhóm thực hiện:** Nhóm 1 · Lớp NT548.R11
- **Repository:** [baongdqu/infra-repo](https://github.com/baongdqu/infra-repo)

---

## 0. Trạng Thái Kiểm Chứng Thực Tế (2026-12-21, AKS `eastasia`)

> Đây là kết quả của lần triển khai thật trên Azure for Students, không phải mô tả mong đợi. Bằng chứng gốc được lưu tại [`docs/evidence/cloud-2026-12-21/`](docs/evidence/cloud-2026-12-21/README.md).

- **Hạ tầng:** AKS `aks-devsecops` ở `eastasia` (chính sách Azure for Students không cho `southeastasia`), Kubernetes server `v1.36.6`, 2 node `Standard_D2s_v3`, network plugin `azure`, Standard Load Balancer. Cụm được tạo khoảng 14:28 +07 và đã được hủy trước giới hạn 1 giờ.
- **Ứng dụng thật:** frontend React/Vite + backend Go + MySQL 8.4 + Redis 7.4 được triển khai qua ArgoCD/Kustomize cho cả `dev` và `production`. Ảnh GHCR công khai `ghcr.io/baongdqu/app-repo/{fe,be}:sha-8eb9b18` (dev) và `:sha-7b0bcb2` (production). Migration Job `db-migrate` và pod tương ứng đều `Complete`/`Completed` ở cả hai môi trường (`migrate/migrate:v4.18.3`, log `no change`).
- **HTTPS thật:** `https://dev.4.144.28.105.sslip.io` và `https://prod.4.144.28.105.sslip.io` dùng chứng thư **Let's Encrypt** cấp qua ACME HTTP-01; client Python xác thực CA mặc định (`CERT_REQUIRED`, không `-k`) nhận TLSv1.3, HSTS, HTTP 200 cho `/healthz`, `/api/version`, `/api/products`. HTTP 80 trả `308 Permanent Redirect` sang HTTPS. Nguyên nhân timeout ban đầu là Azure LB health probe mặc định gọi `/` (ingress trả 404/redirect); đã sửa bằng annotation `service.beta.kubernetes.io/azure-load-balancer-health-probe-request-path: /healthz` trong `argocd/apps/01-ingress-nginx.yaml`.
- **Autoscaling & giám sát:** production có `be-hpa`, `fe-hpa` (min 2, max 4, target CPU 70%), `ScalingActive=True`, `ValidMetricFound`, 2 replica thực tế; dev không bật HPA theo thiết kế. Prometheus `up{namespace=~"dev|production",service="be"}` trả 3 kết quả `up=1`; ServiceMonitor `be-servicemonitor` hoạt động. Alertmanager dùng receiver `"null"` (không gửi cảnh báo ra ngoài); **AIOps Bot không được deploy** trong lần chạy này.
- **Sealed Secrets & ArgoCD:** ArgoCD `argocd-application-controller-0` chạy ổn định sau khi nâng limit bộ nhớ lên 1Gi. Chart upstream `https://bitnami-labs.github.io/sealed-secrets` của bản cũ đã 404, nên `03-sealed-secrets.yaml` đã chuyển sang Git source `https://github.com/bitnami-labs/sealed-secrets.git`, tag `v0.41.2`, path `helm/sealed-secrets`; controller `1/1 Running` (image `0.40.0`) và CRD `sealedsecrets.bitnami.com` đã cài, app `Synced/Healthy`. Không có SealedSecret nào được tạo; `app-secrets` hiện là Kubernetes Secret thường.
- **Hạn chế đã ghi nhận, không che giấu:** (1) `cert-manager` hiển thị `OutOfSync` chỉ ở `ValidatingWebhookConfiguration/cert-manager-webhook` do `caBundle`/webhook do API server/cert-manager inject, các tài nguyên còn lại đã đồng bộ; (2) `kube-prometheus-stack` có bảng ArgoCD `Synced/Healthy` nhưng operation cuối báo `ComparisonError` schema `.status.terminatingReplicas` không có trong ArgoCD v2.13.2/K8s 1.36 (`retried 5 times`), trong khi toàn bộ pod monitoring vẫn `Running` và dữ liệu Prometheus/Alertmanager thực tế đã kiểm chứng; (3) `job/db-migrate` hiển thị là resource không có sync/health trong Argo (dạng hook/Job) dù Job `Complete`; (4) `curl.exe` Schannel trên máy kiểm thử lỗi phía client `SEC_E_NO_CREDENTIALS`, nên HTTPS được xác thực bằng client Python/OpenSSL CA-validating; (5) `terraform destroy` qua job nền bị mất khi phiên nối lại/đổi TEMP, nên đã hủy khẩn bằng `az group delete -n rg-devsecops-aks --yes --no-wait` lúc 15:18:32 +07; AKS đã biến mất lúc 15:22:55, resource group biến mất lúc 15:25:48, xác minh lúc 15:26–15:27 (`az aks/vm/public-ip/lb/vnet/nsg/disk list` đều rỗng). Remote state backend `rg-devsecops-tfstate` được giữ lại và state không được Terraform viết lại sau khi xóa bằng Azure CLI.
- **Dọn dẹp CI sau khi chụp minh chứng:** cảnh báo visibility GHCR và workflow chẩn đoán tạm đã được xử lý trong `app-repo` (`6b0aecb` xóa `diag-ghcr.yml`; `d545f34` bỏ bước PATCH visibility vì token workflow không đủ quyền, thay bằng quy trình kiểm tra/cấu hình thủ công; `724aa9d` nâng `actions/setup-go` lên `v7.1.0` pin SHA). Run CI cuối `50763310786` thành công cả 7 job, log không còn `##[warning]`/`##[error]`; `docker manifest inspect` cho ảnh mới `sha-724aa9d` của `fe`/`be` đều exit 0. Các commit CI này chỉ sinh ảnh/tag overlay mới, **không triển khai lại lên cluster** vì AKS đã hủy. Chi tiết: [`08-post-deploy-ci-cleanup.txt`](docs/evidence/cloud-2026-12-21/08-post-deploy-ci-cleanup.txt).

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
│   ├── root-app.yaml                      # Application gốc điều phối 7 ứng dụng/add-ons đang bật
│   └── apps/                              # Danh sách 7 ArgoCD Application CR
│       ├── 01-ingress-nginx.yaml          # NGINX Ingress Controller
│       ├── 02-cert-manager.yaml           # cert-manager v1.16+
│       ├── 03-sealed-secrets.yaml         # Bitnami Sealed Secrets Controller
│       ├── 04-cert-manager-issuers.yaml   # ClusterIssuer Let's Encrypt (Staging / Prod)
│       ├── 05-app-dev.yaml                # Môi trường Dev (Auto-Sync, Self-Healing)
│       ├── 06-app-production.yaml         # Môi trường Production (Manual Sync / Tag release)
│       └── 07-monitoring.yaml             # Prometheus + Grafana + Loki SingleBinary
├── k8s/                                   # Kubernetes Manifests (Kustomize Multi-Env)
│   ├── base/                              # Backend Go, Frontend React, MySQL, Redis, Ingress, NetworkPolicy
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
│   ├── servicemonitor-backend.yaml        # ServiceMonitor scrape metrics backend Go (/metrics)
│   └── grafana-dashboards/                # Dashboard JSON (App Metrics & Loki Logs)
└── aiops-bot/                             # Dịch vụ AIOps Phân Tích Nguyên Nhân Gốc Rễ (RCA)
    ├── app/                               # FastAPI app, Cooldown Cache, Gemini 2.5 Flash, Log Query
    ├── k8s/                               # Mã manifest tham chiếu (chưa bật trong lần deploy thật)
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
    - **Bước 3:** Nếu dùng SealedSecret, khôi phục Master Key cho Bitnami Sealed Secrets trước khi ArgoCD đồng bộ; lần chạy 2026-12-21 dùng Kubernetes Secret và chỉ cài controller/CRD.
   - **Bước 4:** Áp dụng `argocd/root-app.yaml` kích hoạt mô hình App-of-Apps.

---

## 🚀 3. Hướng Dẫn Vận Hành Triển Khai (Runbook)

### 3.1. Đăng nhập & Kiểm tra điều kiện đầu vào
```powershell
# 1. Đăng nhập Azure CLI
az login

# 2. Kiểm tra vCPU quota và vị trí khả dụng cho Standard_D2s_v3 (mặc định: eastasia)
.\infra-repo\terraform\scripts\check-env.ps1 -Location eastasia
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

Hệ thống tự động kích hoạt 7 ứng dụng thành phần thông qua `argocd/root-app.yaml`:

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
```

### 4.1. Quy trình quản lý Bí mật (Sealed Secrets)
Khi dùng quy trình này, thông tin nhạy cảm (DB password, API Key, JWT secret) được mã hóa bằng `kubeseal` và lưu trữ dưới dạng `SealedSecret` trên Git public. **Lưu ý:** lần triển khai thật 2026-12-21 chưa tạo SealedSecret nào; controller/CRD đã cài nhưng ứng dụng vẫn dùng Kubernetes Secret thường.

```powershell
# Mã hóa file mẫu bí mật thành SealedSecret manifest
.\infra-repo\k8s\scripts\seal-secrets.ps1 -SecretFile k8s/scripts/secret.template.yaml -OutputFile k8s/base/sealed-secret.yaml
```

---

## 📊 5. Observability Stack & AIOps RCA Bot

### 5.1. Observability Stack
- **Prometheus (`kube-prometheus-stack`):** Thu thập metrics từ Node, Kubernetes API, và Backend Go (`/metrics`; 3 pod dev/prod đã scrape `up=1` trong lần chạy thật).
- **Grafana Loki (`SingleBinary`):** Gom log từ Promtail với chi phí lưu trữ tối ưu cho 2 node `D2s_v3`.
- **Grafana Dashboards:** Tích hợp 2 dashboard chính (`app-metrics-dashboard.json` và `loki-logs-dashboard.json`).

### 5.2. AIOps Root Cause Analysis Bot (Gemini 2.5 Flash)
Mã nguồn bot và unit test nằm trong `aiops-bot/`, thiết kế để tự động phân tích sự cố và đề xuất hướng khắc phục (RCA). **Bot chưa được deploy và Alertmanager chưa nối webhook trong lần chạy thật 2026-12-21** (receiver đang là `"null"`); phần dưới mô tả kiến trúc dự kiến khi bật:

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
