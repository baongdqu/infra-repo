# 🌐 Infrastructure, GitOps & AIOps Platform (`infra-repo`)

**Repository GitOps Trung Tâm — Terraform IaC (Azure AKS) · ArgoCD App-of-Apps · Kustomize Multi-Environment · Bitnami Sealed Secrets · Observability Stack · AIOps RCA Bot (Gemini 2.5 Flash)**

- **Môn học:** Công nghệ DevOps và Ứng dụng — NT548
- **Dự án:** Đồ án nền tảng Enterprise DevSecOps & GitOps
- **Nhóm thực hiện:** Nhóm 1 · Lớp NT548.R11
- **Repository:** [baongdqu/infra-repo](https://github.com/baongdqu/infra-repo)

---

## 0. Trạng Thái Kiểm Chứng Thực Tế (2026-12-23, AKS `eastasia`)

> Đây là kết quả của lần triển khai thật trên Azure for Students, không phải mô tả mong đợi. Minh chứng gốc của lần chạy mới nhất nằm tại [`docs/evidence/cloud-2026-12-23/`](docs/evidence/cloud-2026-12-23/README.md); lần chạy 2026-12-21 được giữ nguyên trong [`cloud-2026-12-21/`](docs/evidence/cloud-2026-12-21/README.md) để đối chiếu lịch sử.

- **Hạ tầng:** Terraform tạo mới AKS `aks-devsecops` tại `eastasia` (Kubernetes `v1.36.6`), 2 node `Standard_D2s_v3`, network plugin `azure`, network policy `azure`, Standard Load Balancer. Cụm được tạo khoảng 22:10 +07 và quota 4 vCPU DSv3 vừa đủ cho 2 node. Public IP của ingress là `20.255.129.96`. Terraform cũng tạo AKS/VNet/NSG; Helm release Argo CD được cài bằng Helm CLI (chart `10.20.13`, namespace `argocd`) vì provider Helm gặp lỗi cache trên Windows, sau đó được import vào state. Plan sau import: `0 add, 2 change in-place, 0 destroy` (Helm `create_namespace`, timeout) — chưa apply reconcile này.
- **Ứng dụng thật:** frontend React/Vite, backend Go, MySQL 8.4, Redis 7.4 triển khai qua Argo CD/Kustomize cho `dev` và `production`. Dev dùng `ghcr.io/baongdqu/app-repo/{fe,be}:sha-724aa9d`, production dùng `:sha-7b0bcb2`; không có pod ứng dụng nào restart. Migration Job `db-migrate` cả hai môi trường `succeeded=1`, log production ghi `1/u init`, `2/u seed`; dev log `no change`.
- **HTTPS thật:** `https://dev.20.255.129.96.sslip.io` và `https://prod.20.255.129.96.sslip.io` dùng chứng thư **Let's Encrypt** qua ACME HTTP-01, Certificate `app-tls` của cả hai `Ready=True`. Client Python xác thực CA mặc định (`ssl.create_default_context()`, không bỏ qua xác thực) nhận HTTP 200 cho `/healthz`, `/api/version`, `/api/products`; `/api/version` trả commit `sha-724aa9d` (dev) và `sha-7b0bcb2` (production). Production trả HSTS `max-age=31536000; includeSubDomains`; HTTP 80 của cả hai host trả `308` sang HTTPS. Chi tiết header/JSON/certificate ở [`01-public-https.txt`](docs/evidence/cloud-2026-12-23/01-public-https.txt).
- **GitOps:** `root-app` quản lý 11 child Application: `ingress-nginx`, `cert-manager`, `sealed-secrets`, `cert-manager-issuers`, `app-dev`, `app-production`, `monitoring-resources`, `kube-prometheus-stack`, `loki`, `promtail`, `aiops-bot`. Tại snapshot cuối 16:07 UTC, **11/12 application Synced/Healthy** (gồm toàn bộ workload, cert-manager, monitoring và bot). **`root-app` vẫn hiển thị `OutOfSync/Healthy`** dù operation `Succeeded`; resource duy nhất bị nó ghi `OutOfSync` là child `Application/cert-manager`, trong khi chính app `cert-manager` đã được xác nhận `Synced/Healthy` sau khi ignore các field server-owned. Refresh normal/hard và restart controller hai lần không xóa được trạng thái tổng hợp này; coi đây là hạn chế quan sát của Argo, không tuyên bố toàn bộ 12/12 đã Synced. Fix drift webhook ở `argocd/apps/02-cert-manager.yaml`: bỏ qua `caBundle` do cainjector ghi và các field AKS admission tự chèn (`namespaceSelector`, `objectSelector`, `service.port`, `scope`, `reinvocationPolicy`); có test hồi quy.
- **Sealed Secrets:** controller/CRD thật đã chạy; **3 SealedSecret** được commit (`dev/app-secrets` 5 key, `production/app-secrets` 5 key, `aiops/aiops-bot-secrets` 4 key), cả ba condition `Synced=True`, quan sát generation khớp. Secret giải mã có cùng số key (chỉ ghi tên/count, không ghi giá trị). Annotation `argocd.argoproj.io/sync-wave: "-2"` đặt sau khi kubeseal niêm phong để Secret tồn tại trước khi MySQL khởi động, tránh deadlock sync. Master key backup nằm ngoài Git tại `C:\Users\s3cr3t\.sealed-secrets-backup\master-key.yaml` (không đưa lên repo/log); script mã hóa ở `k8s/scripts/seal-secrets.{ps1,sh}`. Evidence: [`06-sealed-secrets-and-migrations.txt`](docs/evidence/cloud-2026-12-23/06-sealed-secrets-and-migrations.txt).
- **Observability & autoscaling:** Prometheus v3.17.0, Alertmanager 0.35.1; 21/21 target `up`, 143 alert rule tải thành công và **không rule nào unhealthy**. Các rule `PodCrashLoopBackOff`, `PodOOMKilled`, `PodImagePullBackOff`, `HighCpuUsage`, `HighMemoryUsage` đều `inactive/ok` sau dọn pod thử. Production có `be-hpa`, `fe-hpa` (min 2, max 4, target CPU 70%), `ScalingActive=True`, `ValidMetricFound`, current/desired 2 replica, CPU đo được 0% và 1%; dev không bật HPA theo thiết kế. **Chưa chạy stress test đủ lâu để chứng minh scale-up thật**, chỉ xác nhận cấu hình, metrics và khả năng tính replica của HPA. Trong lúc kiểm chứng có một lần Grafana rolling update bị pod mới `Pending` do 2 node đã dùng 95–97% CPU requests; đã xử lý bằng cách thay pod cũ, Grafana trở lại `3/3 Running`, `kube-prometheus-stack` `Synced/Healthy`. Chi tiết: [`03-monitoring-and-hpa.txt`](docs/evidence/cloud-2026-12-23/03-monitoring-and-hpa.txt).
- **AIOps thật, có giới hạn rõ:** bot deploy thật bằng ảnh `ghcr.io/baongdqu/infra-repo/aiops-bot:sha-d1f774e`; Alertmanager định tuyến các alert trọng yếu tới receiver `aiops-bot-webhook` (`http://aiops-bot.aiops.svc.cluster.local:8000/webhook`, `send_resolved=false`), route mặc định vẫn `null`. Đã bật pod lỗi `aiops-crash-demo`: rule `PodCrashLoopBackOff` chuyển `inactive → pending → firing` (activeAt `15:41:31.557Z`), Alertmanager ghi nhận active receiver `aiops-bot-webhook`, access log bot ghi POST thật từ IP Alertmanager `10.10.1.48` lúc `15:40:32Z` trả 200. Gửi lại trực tiếp cùng key trả `skipped_cooldown=1`, chứng minh key đã được xử lý trước đó. Một direct POST tổng hợp với pod name cô lập trả `processed=1`, `delivered=false`, `k8s_phase=NotFound` và RCA fallback `[Fallback RCA - Gemini API key not configured]`. **Không có credential Gemini/Telegram/Discord thật**: bot không gọi LLM ngoài và không gửi ChatOps thật; cooldown/fallback direct probe được tách khỏi POST thật của Alertmanager. Pod thử đã xóa. Chi tiết và log: [`07-aiops-alert-to-rca.txt`](docs/evidence/cloud-2026-12-23/07-aiops-alert-to-rca.txt).
- **CI/GitOps đã kiểm chứng:** commits mới `d1f774e`, `f41a378`, `2b1a8f5`, `6ce4102`, `5454933` đã push `origin/main`. Run **Infra CI (Terraform & IaC Security) `51374815545`** cho `5454933` success; `51369363707` cho `6ce4102` success; `51367927730` cho `2b1a8f5` success; `51367544821` cho `f41a378` success. `AIOps bot test and publish` run `51364044925` success tại `d1f774e`, tạo ảnh bot đã deploy. Test local `python -m pytest monitoring/tests aiops-bot/tests -q`: 32 passed trước fix và test manifest monitoring hiện hành 16 passed sau fix; xem evidence CI cuối.
- **Dọn dẹp Azure:** `terraform destroy -input=false -auto-approve` chạy thật lúc `16:07:49Z`, kết thúc **exit 0, 7 resources destroyed** (Helm release Argocd, AKS, subnet association, NSG, subnet, VNet, resource group); không cần fallback `az group delete`. Xác minh lúc `16:12:49–16:13:44Z`: `rg-devsecops-aks` và node RG đều không còn; toàn subscription có **0** AKS/VM/disk/public IP/LB/VNet/NSG/NIC. Remote state `tfstate/aks-platform.tfstate` giữ nguyên trên `rg-devsecops-tfstate` nhưng `terraform state list` rỗng, `terraform show` 0 resource/output. Temporary Service Principal đã xóa (không còn role assignment), app registration mồ côi đã xóa nốt và file credential tạm đã bỏ. Backup master key ngoài Git vẫn còn (7087 bytes). Chi tiết: [`08-final-state-and-cleanup.txt`](docs/evidence/cloud-2026-12-23/08-final-state-and-cleanup.txt).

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
│   ├── root-app.yaml                      # Application gốc điều phối 11 child Application
│   └── apps/                              # 8 tệp manifest chứa 11 ArgoCD Application CR
│       ├── 01-ingress-nginx.yaml          # NGINX Ingress Controller
│       ├── 02-cert-manager.yaml           # cert-manager v1.16+
│       ├── 03-sealed-secrets.yaml         # Bitnami Sealed Secrets Controller
│       ├── 04-cert-manager-issuers.yaml   # ClusterIssuer Let's Encrypt (Staging / Prod)
│       ├── 05-app-dev.yaml                # Môi trường Dev (Auto-Sync, Self-Healing)
│       ├── 06-app-production.yaml         # Môi trường Production (HPA 2–4 replica)
│       ├── 07-monitoring.yaml             # 4 Application: kube-prometheus-stack, loki, promtail, monitoring-resources
│       └── 08-aiops-bot.yaml              # AIOps bot (image bất biến + webhook Alertmanager)
├── k8s/                                   # Kubernetes Manifests (Kustomize Multi-Env)
│   ├── base/                              # Backend Go, Frontend React, MySQL, Redis, Ingress, NetworkPolicy
│   ├── overlays/
│   │   ├── dev/                           # Overlay Development (1 replica)
│   │   └── production/                    # Overlay Production (2–4 replica, HPA CPU 70%)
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
    ├── k8s/                               # Deployment/Service/NetworkPolicy/config cho bot (đã deploy thật)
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
   - **Bước 3:** Trước khi Argo CD đồng bộ phải có master key của Sealed Secrets (backup ngoài Git); các SealedSecret đã niêm phong được Argo tạo ở sync-wave `-2` để unseal trước MySQL. Lần chạy 2026-12-23 đã dùng SealedSecret thật cho cả dev, production và bot.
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

Hệ thống kích hoạt 11 ứng dụng thành phần thông qua `argocd/root-app.yaml`:

```mermaid
flowchart TD
    ROOT["🚀 ArgoCD Root App\n(argocd/root-app.yaml)"]
    ROOT --> APP1["1. Ingress NGINX"]
    ROOT --> APP2["2. Cert-Manager"]
    ROOT --> APP3["3. Sealed Secrets"]
    ROOT --> APP4["4. Cert Issuers"]
    ROOT --> APP5["5. App Dev (Auto-Sync)"]
    ROOT --> APP6["6. App Production (Manual/Tag)"]
    ROOT --> APP7["7. Monitoring resources"]
    ROOT --> APP8["8. kube-prometheus-stack"]
    ROOT --> APP9["9. Loki + Promtail"]
    ROOT --> APP10["10. AIOps Bot"]
```

### 4.1. Quy trình quản lý Bí mật (Sealed Secrets)
Khi dùng quy trình này, thông tin nhạy cảm (DB password, API Key, JWT secret) được mã hóa bằng `kubeseal` và lưu trữ dưới dạng `SealedSecret` trên Git. Lần chạy thật 2026-12-23 đã commit 3 SealedSecret; plaintext chỉ nằm trong file `.env` đã gitignore, không nằm trong lịch sử Git. Sau khi kubeseal tạo manifest, script thêm annotation `argocd.argoproj.io/sync-wave: "-2"`; thiếu bước này Argo có thể sync app trước khi Secret được giải mã và MySQL bị kẹt `CreateContainerConfigError`. Khi khôi phục cụm mới phải dùng đúng master key đã backup, nếu không controller không giải mã được các file đã commit.

```powershell
# Mã hóa file mẫu bí mật thành SealedSecret manifest
.\infra-repo\k8s\scripts\seal-secrets.ps1 -SecretFile k8s/scripts/secret.template.yaml -OutputFile k8s/base/sealed-secret.yaml
```

---

## 📊 5. Observability Stack & AIOps RCA Bot

### 5.1. Observability Stack
- **Prometheus (`kube-prometheus-stack`):** Thu thập metrics từ Node, Kubernetes API và Backend Go (`/metrics`). Lần chạy 2026-12-23 có 21/21 target `up`, gồm 1 pod backend dev và 2 pod production; 143 alert rule tải thành công, không rule unhealthy.
- **Grafana Loki (`SingleBinary`):** Gom log từ Promtail với chi phí lưu trữ tối ưu cho 2 node `D2s_v3`.
- **Grafana Dashboards:** Tích hợp 2 dashboard chính (`app-metrics-dashboard.json` và `loki-logs-dashboard.json`).

### 5.2. AIOps Root Cause Analysis Bot (Google Gemini)
Mã nguồn bot và unit test nằm trong `aiops-bot/`. Lần chạy cloud thật 2026-12-23 đã deploy bot, nối Alertmanager → bot webhook và kiểm chứng một alert `PodCrashLoopBackOff` thật tạo POST thật. **Lúc chạy cloud chưa cấu hình credential Gemini/Telegram/Discord**: luồng thực tế khi đó dùng RCA fallback, `delivered=false`; không có tin nhắn ChatOps thật nào được gửi. Sau đó bot được cấu hình và kiểm chứng **local** với model thật `google/gemini-3.6-flash` qua Kaggle Model Proxy (xem `aiops-bot/README.md` và [`minh chứng local`](docs/evidence/local-kaggle-gemini-2026-12-23.txt)); cụm Azure đã destroy nên không có bằng chứng cloud dùng LLM thật. Luồng đầy đủ khi có credential:

1. **Alertmanager Webhook:** Bắn sự cố (`PodCrashLoopBackOff`, `PodOOMKilled`, `PodImagePullBackOff`...) tới AIOps Bot.
2. **Cooldown Engine:** Lọc trùng lặp sự cố trong cửa sổ 15 phút (TTL Cache) để bảo vệ Quota AI.
3. **Log & Event Collector:** Bot tự động query **Loki API** (log 10 phút gần nhất) và **K8s Events API**.
4. **AI Reasoning:** Đẩy thông tin tới **Google Gemini** phân tích bằng tiếng Việt. Mặc định Google API là `gemini-2.5-flash`; local hiện dùng Kaggle Model Proxy (`google/gemini-3.6-flash`, credential ngắn hạn sinh từ CLI, không lưu khóa lâu dài).
5. **ChatOps Notifier:** Gửi báo cáo RCA chi tiết tới Telegram / Discord channel. Thiếu token/webhook thì bỏ qua an toàn và trả `delivered=false`.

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
