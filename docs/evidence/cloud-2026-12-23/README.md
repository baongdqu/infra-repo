# 📁 Minh chứng triển khai thật — 2026-12-23

> Toàn bộ số liệu dưới đây được ghi từ cụm Azure AKS `aks-devsecops` và CI thật trong ngày 2026-12-23 (giờ Việt Nam). Không lưu token, password, kubeconfig, private key hay nội dung Secret.

| Tệp | Nội dung đã kiểm chứng |
|---|---|
| [`01-public-https.txt`](01-public-https.txt) | HTTPS Let's Encrypt thật cho dev/production, HTTP 308 → HTTPS, xác thực CA mặc định, certificate SAN/hạn, `Certificate Ready=True`. |
| [`02-argocd-and-workloads.txt`](02-argocd-and-workloads.txt) | Snapshot Argo CD/workload lúc rolling Grafana, kèm addendum trạng thái cuối: 11/12 app Synced/Healthy, root-app còn OutOfSync do cache child `cert-manager` dù child thật đã Synced. |
| [`03-monitoring-and-hpa.txt`](03-monitoring-and-hpa.txt) | Prometheus targets/rules, HPA production, Alertmanager route/receiver và các alert built-in còn tồn. Không có stress test scale-up thật. |
| [`04-azure-aks.txt`](04-azure-aks.txt) | Metadata AKS từ Azure CLI: location, phiên bản, node pool, network, IP ingress. |
| [`05-ci-cd-gitops.txt`](05-ci-cd-gitops.txt) | Commit/run CI thật, ảnh bất biến đang chạy, test local và ghi chú Helm import Terraform. |
| [`06-sealed-secrets-and-migrations.txt`](06-sealed-secrets-and-migrations.txt) | 3 SealedSecret đã giải mã, chỉ tên/số key; migration job dev/production thành công; thứ tự sync-wave. |
| [`07-aiops-alert-to-rca.txt`](07-aiops-alert-to-rca.txt) | Alert thật `PodCrashLoopBackOff` → POST thật từ Alertmanager → cooldown; direct probe riêng cho thấy fallback RCA và `delivered=false` vì thiếu credential. |
| [`08-final-state-and-cleanup.txt`](08-final-state-and-cleanup.txt) | Destroy Terraform, xác minh Azure/State/Service Principal và các tài nguyên được giữ lại. |

## ⚠️ Giới hạn cần nêu trong báo cáo

- **AIOps:** không có Gemini/Telegram/Discord credential thật. Alert thật đã tới bot qua Alertmanager; bot dùng RCA mẫu (không gọi LLM ngoài) và không gửi ChatOps (`delivered=false`). Probe synthetic trực tiếp được tách riêng khỏi luồng Alertmanager.
- **HPA:** metrics và điều kiện HPA hợp lệ, replica hiện tại 2/2; chưa tạo tải đủ dài để scale lên 3–4.
- **Argo CD:** tại lần đọc cuối, 11/12 Application Synced/Healthy; `root-app` báo OutOfSync dù operation Succeeded và child duy nhất bị ghi OutOfSync (`cert-manager`) thực tế Synced/Healthy. Không tuyên bố 12/12 Synced.
- **Terraform:** Helm provider gặp lỗi cache Windows; Argo CD cài bằng Helm CLI rồi import state. Destroy được chạy bằng Terraform; xem kết quả thực ở tệp 08.
- **Minh chứng lịch sử:** thư mục `cloud-2026-12-21/` được giữ nguyên, không ghi đè.

> 🔄 **Bổ sung sau khi cụm đã destroy:** ngày 2026-12-23, bot được cấu hình dùng model thật `google/gemini-3.6-flash` qua Kaggle Model Proxy và kiểm chứng bằng synthetic webhook trên máy local. Xem [`local-kaggle-gemini-2026-12-23.txt`](../local-kaggle-gemini-2026-12-23.txt). Đây là kiểm chứng local, không thay đổi kết quả lịch sử của lần chạy cloud (khi đó Gemini chưa được cấu hình và bot trả fallback).
