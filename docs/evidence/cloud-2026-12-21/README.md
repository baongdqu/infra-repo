# 🧾 Minh chứng triển khai AKS thật — 2026-12-21

Thời gian ghi nhận theo giờ Việt Nam (+07). Cụm AKS được tạo khoảng 14:28–14:29, giới hạn tuyệt đối 1 giờ khoảng 15:28–15:33; việc hủy bắt đầu lúc **15:18:32** (UTC 08:18:32) bằng `az group delete -n rg-devsecops-aks --yes --no-wait` và được kiểm chứng sạch trong [`07-destroy-verification.txt`](07-destroy-verification.txt).

> Các tệp `01`–`07` là bản chụp trạng thái tại thời điểm triển khai (15:12–15:14 +07) và lúc xác minh destroy (15:26–15:27 +07). [`08-post-deploy-ci-cleanup.txt`](08-post-deploy-ci-cleanup.txt) ghi nhận bổ sung việc dọn CI sau đó; không có tài nguyên Azure nào được tạo lại và không có lần triển khai runtime thứ hai.

## 🗂️ Danh mục tệp

| Tệp | Nội dung kiểm chứng |
|---|---|
| [`01-public-https.txt`](01-public-https.txt) | Chứng thư Let's Encrypt thật cho dev/prod (`sslip.io`), TLSv1.3, `verify_mode=2` (CERT_REQUIRED + kiểm tra hostname), HTTP 200/HSTS cho `/healthz`, `/api/version`, `/api/products`; HTTP 80 trả 308 sang HTTPS. |
| [`02-argocd-and-workloads.txt`](02-argocd-and-workloads.txt) | Trạng thái ArgoCD, drift và caveats; node v1.36.6; tài nguyên dev/production (Deployment, Pod, Service, Ingress, Certificate, Order, HPA, PVC, NetworkPolicy, Job). |
| [`03-monitoring-and-hpa.txt`](03-monitoring-and-hpa.txt) | Pod giám sát `Running`, ServiceMonitor `be-servicemonitor`, Prometheus `up=1` cho 3 backend pod, Alertmanager route receiver `"null"`, HPA production `ScalingActive=True`. |
| [`04-azure-aks.txt`](04-azure-aks.txt) | Thuộc tính AKS `eastasia`, 2 node `Standard_D2s_v3`, Azure CNI, Standard LB; public IP `4.144.28.105`; LB probe HTTP/HTTPS dùng `/healthz`; public IP egress. |
| [`05-ci-cd-gitops.txt`](05-ci-cd-gitops.txt) | Commit app-repo/infra-repo, lịch sử workflow (các lần fail do gate bảo mật/coverage và các lần success cuối), GHCR manifest public (`docker manifest inspect` exit 0). |
| [`06-sealed-secrets-and-migrations.txt`](06-sealed-secrets-and-migrations.txt) | Controller sealed-secrets `1/1 Running` (0.40.0), CRD `sealedsecrets.bitnami.com`; không có SealedSecret nào; migration Job dev/prod `1/1`, pod `Completed`, event `Job completed`, log `no change`. |
| [`07-destroy-verification.txt`](07-destroy-verification.txt) | Lệnh hủy, mốc thời gian, trạng thái tài nguyên Azure sau hủy và danh sách các thành phần còn lại (backend remote state được giữ lại). |
| [`08-post-deploy-ci-cleanup.txt`](08-post-deploy-ci-cleanup.txt) | Dọn workflow chẩn đoán tạm và cảnh báo visibility GHCR, nâng `setup-go` v7.1.0; run CI cuối `50763310786` xanh, không warning/error; kiểm tra lại ảnh GHCR mới và cập nhật overlay dev (chỉ repository, không deploy lại). |

## ✅ Kết quả chính

- **Hạ tầng:** AKS `aks-devsecops`, region `eastasia` (Azure for Students từ chối `southeastasia`), server `v1.36.6`, 2 node `Standard_D2s_v3` chạy `Ready`.
- **Ứng dụng:** React/Vite + Go + MySQL 8.4 + Redis 7.4, ảnh GHCR `ghcr.io/baongdqu/app-repo/{fe,be}:sha-8eb9b18` cho dev và `:sha-7b0bcb2` cho production. Dev 1 replica backend/frontend, production 2 replica backend/frontend; HPA production min 2/max 4 target CPU 70%.
- **HTTPS:** chứng thư Let's Encrypt cấp mới thành công sau khi sửa Azure LB probe về `/healthz`. Ứng dụng phản hồi dữ liệu thật `/api/products` (sản phẩm keycap đã seed/migrate) qua TLS xác thực CA.
- **Giám sát:** Prometheus, Alertmanager, Grafana, kube-state-metrics, node-exporter, operator, Loki, Promtail đều `Running`; Prometheus scrape 3 pod backend với `up=1`. Alertmanager cấu hình sinh ra chỉ có receiver `"null"`; không deploy AIOps Bot.
- **Sealed Secrets:** sau khi chuyển ArgoCD Application sang Git chart `v0.41.2`, controller Running và CRD đã đăng ký; app `Synced/Healthy`.

## ⚠️ Hạn chế và sự cố đã xử lý (báo cáo trung thực)

1. **Azure LB probe mặc định `/`:** gây timeout HTTP-01 làm cert-manager kẹt backoff. Đã thêm annotation probe `/healthz` qua GitOps (`a7a2c5d`), xóa các `Certificate`/`Order`/`Challenge` kẹt và resync. Sau đó Let's Encrypt cấp cert cho cả dev/prod trong vòng dưới một phút.
2. **ArgoCD controller OOM (exit 137, 4 restarts):** đã nâng limit bộ nhớ `512Mi → 1Gi` trong Terraform (`6fb62a4`), apply Helm release ArgoCD; controller chạy lại ổn định không còn restart.
3. **Chart repo sealed-secrets cũ 404:** `https://bitnami-labs.github.io/sealed-secrets/index.yaml` trả 404. Đã chuyển sang Git source `bitnami-labs/sealed-secrets`, tag `v0.41.2`, path `helm/sealed-secrets` (`5da448d`), sync thành công. Lần sync đầu thiếu namespace do thao tác thủ công không kèm `CreateNamespace`; đã tạo namespace và sync lại. Không có SealedSecret ứng dụng nào được tạo; credential ứng dụng là Kubernetes Secrets.
4. **`cert-manager` OutOfSync:** chỉ `ValidatingWebhookConfiguration/cert-manager-webhook` (do `caBundle` được API server/cert-manager inject), hành vi benign; operation đã thành công, các tài nguyên khác Synced.
5. **`kube-prometheus-stack`:** bảng ArgoCD hiển thị `Synced/Healthy` nhưng operation cuối có `ComparisonError` do schema `.status.terminatingReplicas` của K8s 1.36 chưa có trong ArgoCD v2.13.2 (retry 5 lần). Không nâng ArgoCD trong khung 1 giờ; đã xác minh trực tiếp toàn bộ pod monitoring Running và metric/Alertmanager thực tế hoạt động.
6. **Migration log:** `kubectl logs job/db-migrate` chỉ in `no change`, không có log chi tiết; trạng thái hoàn tất được chứng minh bằng Job `succeeded=1/1`, pod `Completed`, event `Job completed` và dữ liệu `/api/products` đọc được sau đó.
7. **CI/GHCR:** các run trước thất bại do gate coverage/SARIF/Trivy runtime; đã sửa và các run thành công (`50752244115`, `50753761798`) cùng run chẩn đoán visibility (`50753764117`). Tại lúc chụp, workflow chẩn đoán tạm `.github/workflows/diag-ghcr.yml` còn trong `app-repo` và bước visibility gọi endpoint sai tên package (`fe/be` thay vì `app-repo/fe`, `app-repo/be`). **Hậu xử lý:** đã xóa workflow tạm, sửa endpoint rồi bỏ hẳn bước PATCH vì token không đủ quyền, nâng `setup-go` và đạt run CI cuối sạch cảnh báo — xem mục 11 và [`08-post-deploy-ci-cleanup.txt`](08-post-deploy-ci-cleanup.txt).
8. **Client HTTPS:** `curl.exe` Schannel trên máy local lỗi `SEC_E_NO_CREDENTIALS` trước khi bắt tay TLS (lỗi phía client, không phải server). Kiểm chứng HTTPS dùng Python 3.12.14 `ssl.create_default_context()` với CA store mặc định, `CERT_REQUIRED`, kiểm tra hostname; không dùng `-k`.
9. **Region:** thực tế `eastasia` thay vì `southeastasia` trong tài liệu cũ do chính sách/subscription; đã cấu hình mặc định `eastasia`.
10. **Hủy khẩn và Terraform state:** lần chạy `terraform destroy` nền lúc 15:14:54 bị mất cùng tiến trình/phiên nối lại và đổi thư mục TEMP, log dừng ở bước refresh. Để không vượt giới hạn 1 giờ, lúc 15:18:32 đã dùng `az group delete -n rg-devsecops-aks --yes --no-wait`. Xem `07-destroy-verification.txt` cho kết quả xác minh và trạng thái remote state/backend. Resource group `rg-devsecops-tfstate` và storage account remote state được giữ lại theo thiết kế phục vụ lần chạy sau (chi phí nhỏ).
11. **Hậu xử lý CI (không thuộc cụm đã hủy):** `6b0aecb` xóa `diag-ghcr.yml` và sửa đường dẫn package; run `50761203901` vẫn cảnh báo khi PATCH `app-repo/fe` và `app-repo/be` vì token workflow không đổi được visibility. `d545f34` bỏ bước PATCH và ghi quy trình kiểm tra/cấu hình public thủ công; `724aa9d` nâng `actions/setup-go` lên `v7.1.0` (pin SHA) để hết cảnh báo Node 20 deprecated. Run cuối `50763310786` thành công cả 7 job; ảnh `sha-724aa9d` của `fe`/`be` vẫn public (`docker manifest inspect` exit 0). CI tự cập nhật tag dev overlay (`6e07c9d`) nhưng **không deploy lại** vì AKS đã bị xóa. Các ảnh đã triển khai thật vẫn là `sha-8eb9b18`/`sha-7b0bcb2`.

## 🕒 Mốc thời gian

| Giờ +07 | Sự kiện |
|---|---|
| ~14:28–14:29 | Bắt đầu tạo AKS thật (`rg-devsecops-aks`, `eastasia`, 2 node). |
| ~14:45–15:00 | ArgoCD sync nền tảng, ứng dụng, monitoring; phát hiện và sửa OOM controller, LB probe, sau đó cấp cert Let's Encrypt. |
| 15:04–15:06 | Xác thực HTTPS công khai bằng TLS client kiểm tra CA; kiểm chứng endpoint, HPA, Prometheus, Alertmanager. |
| 15:08–15:09 | Sửa ArgoCD `sealed-secrets` sang Git chart `v0.41.2`; controller Running, CRD đăng ký. |
| 15:12–15:14 | Chụp 6 tệp minh chứng; bổ sung spec ServiceMonitor/giờ máy TLS. |
| 15:14:54 | Cố gắng `terraform destroy` nền — job bị mất cùng phiên, log dừng ở refresh. |
| 15:18:32 | Bắt đầu `az group delete -n rg-devsecops-aks --yes --no-wait`. |
| 15:22:55 | `az aks list` trả 0 cụm: AKS đã bị xóa (trước giới hạn 1 giờ). |
| 15:25:48 | `az group show -n rg-devsecops-aks` trả ResourceGroupNotFound: RG và tài nguyên mạng/đĩa đã bị xóa. |
| 15:26:13–15:27:11 | Xác minh lần cuối: `az aks/vm/public-ip/lb/vnet/nsg/disk list` đều rỗng; ghi `07-destroy-verification.txt`. |
| 15:33–15:50 | Hậu xử lý CI trên GitHub (không tạo lại Azure): xóa workflow tạm, sửa rồi bỏ bước visibility, nâng `setup-go`; run cuối `50763310786` xanh, không warning/error; ghi `08-post-deploy-ci-cleanup.txt`. |

## 🧹 Kết quả destroy (xác minh 15:26–15:27 +07)

- Tài nguyên trong `rg-devsecops-aks` và node resource group `MC_rg-devsecops-aks_aks-devsecops_eastasia`: **0**.
- `az aks list`, `az vm list`, `az network public-ip list`, `az network lb list`, `az network vnet list`, `az network nsg list`, `az disk list`: **đều 0**.
- Chỉ còn `NetworkWatcherRG` (mặc định của Azure, ngoài phạm vi lab) và `rg-devsecops-tfstate` (remote state backend cố ý giữ lại, storage account `stdevsecopsd612d7e3`, trạng thái `Succeeded`).
- Vì hủy bằng `az group delete` nên remote Terraform state chưa được viết lại thành rỗng; đây là điểm cần lưu ý nếu chạy lại `terraform apply/destroy` trên cùng state, phải refresh hoặc dọn state trước.
