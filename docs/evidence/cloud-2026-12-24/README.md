# 🧾 Minh chứng kiểm chứng live ngày 2026-12-23/24 (giờ Việt Nam)

Phạm vi: lần triển khai AKS `aks-devsecops` tại `eastasia` trong đêm 2026-12-23 → rạng sáng 2026-12-24 (+07). Đây là môi trường kiểm chứng tạm thời, không phải cụm chạy thường trực; kết quả destroy và dọn Azure nằm ở [`03-destroy-cleanup.txt`](03-destroy-cleanup.txt).

## 🎯 Kết quả chính

| Hạng mục | Kết quả đã quan sát | Giới hạn / ghi chú |
|---|---|---|
| AKS và GitOps | AKS `v1.36.6`, 2 node `Standard_D2s_v3`; Argo CD quản lý 12 Application gồm `root-app` và 11 child. Snapshot cuối `2026-12-23T18:09:55Z` (01:09:55 +07 ngày 24): **11 Synced/Healthy**, `root-app` Synced/Healthy tại revision `859dedc`, 50 pod chạy hoàn tất/đang chạy bình thường, 0 pod bất thường. | `app-production` là **OutOfSync/Missing có chủ đích** (manual gate, chưa tạo namespace `production`); lần chạy này **chưa deploy và chưa kiểm chứng production**. |
| Sửa lỗi Argo CD | `argocd-repo-server` từng OOM: request `100m/256Mi`, limit `800m/1Gi`; Helm release live được nâng lên 1Gi, pod mới 0 restart. Bỏ `respectIgnoreDifferences` khỏi `spec.syncPolicy` của `cert-manager` (CRD không hỗ trợ), giữ `ignoreDifferences` cho các field server-owned. Commit `514a64f`. | Destroy plan lúc `18:10Z` đọc state `helm_release.argocd` revision 2, repo-server request `100m/256Mi`, limit `800m/1Gi`, khớp fix live và code Terraform. Lần này không chạy plan/apply riêng trước destroy để tuyên bố drift đã reconcile; destroy plan: 0 add, 0 change, 7 destroy. State sau destroy rỗng. |
| HTTPS Let's Encrypt | Host mới `dev.4.144.1.221.sslip.io`; `Certificate/app-tls` **Ready=True**, Order `valid`; Python CA mặc định xác thực thành công, TLSv1.3, SAN đúng host, issuer Let's Encrypt; HTTP 80 trả 308; `/healthz`, `/api/version`, `/api/products` trả 200. `/api/version` = `sha-724aa9d`. | Ban đầu host hard-code IP cũ `20.255.129.96`, DNS không trỏ LB mới `4.144.1.221` nên challenge pending. Đã sửa overlay dev + production và push `859dedc`. host vẫn hard-code IP LB tạm thời; lần deploy sau phải cập nhật theo IP ingress mới. Production mới chỉ được sửa manifest, chưa chạy. |
| Sealed Secrets | Controller chạy; master key backup ngoài Git được khôi phục. SealedSecret override tạm `aiops/aiops-runtime-overrides` được controller giải mã thành Secret cùng tên với 3 khóa, bot đổi `/ready` sang model/test credential thành công. | Không lưu ciphertext, plaintext, token hay URL credential vào repo/log. Override **chỉ là runtime tạm**, không commit; đã xóa cả Secret và SealedSecret. |
| AIOps thật | Alertmanager thật gửi webhook `PodOOMKilled` của pod demo tới AIOps: Alertmanager active, receiver `aiops-bot-webhook`, IP pod `10.10.1.7`; access log AIOps `POST /webhook HTTP/1.1 200 OK` từ `10.10.1.7:38186` lúc `18:00:39Z`. Bot sống gọi model thật qua credential tạm: probe tổng hợp riêng trả RCA tiếng Việt trong 4,8s và 4,2s, không phải fallback. | **Không quan sát được response body** của request do Alertmanager thật gửi (chỉ có access log 200). Hai probe là direct loopback synthetic, alertname riêng, **không phải** request Alertmanager và không tính là bằng chứng alert thật sinh RCA. `delivered=false` vì chưa cấu hình Telegram/Discord; không có tin ChatOps thật nào được gửi. |
| Dọn dẹp live | Đã xóa pod `dev/aiops-crash-demo`, `dev/aiops-oom-demo`; xóa `Secret` và `SealedSecret aiops-runtime-overrides`; rollout lại AIOps. `/ready` trở về `{"model":"gemini-2.5-flash","credential_mode":"static","status":"ok",...}`; namespace `aiops` chỉ còn Secret tên `aiops-bot-secrets`. | Credential tạm hết hiệu lực cùng Secret/SealedSecret override; không còn plaintext trên đĩa hoặc commit. Các probe tổng hợp không để lại pod. |
| Destroy | `TF_EXIT=0`, `TEMP_SP_DELETE_EXIT=0`, `TEMP_APP_DELETE_EXIT=0`, **7 resources destroyed** lúc `2026-12-23T18:16:21Z` (01:16:21 +07 ngày 24). Kiểm tra sau destroy: 0 AKS, 0 VM/VMSS/disk/public IP/LB/VNet/NSG/NIC/NAT/route table/ACR; chỉ còn `NetworkWatcher_eastasia` và storage account giữ state; group `rg-devsecops-aks` không tồn tại; state list rỗng. | Minh chứng cloud chỉ là snapshot thời điểm ghi; cụm đã bị destroy sau khi chụp. Storage state `rg-devsecops-tfstate` và NetworkWatcher được giữ có chủ đích (không phải tài nguyên AKS đang chạy). Chi tiết xem file 03. |

## 🗂️ Minh chứng chi tiết

- [`01-platform-gitops-https.txt`](01-platform-gitops-https.txt) — fix host theo LB mới, Certificate/ACME, strict TLS verification, Argo CD snapshot cuối, cleanup object và billing-sensitive cluster state trước destroy.
- [`02-aiops-live-alert-and-model.txt`](02-aiops-live-alert-and-model.txt) — timeline OOMKilled có kiểm soát, alert metadata/receiver/IP, POST thật vào AIOps, probe model thật (gồm RCA OOM), limitations và cleanup.
- [`03-destroy-cleanup.txt`](03-destroy-cleanup.txt) — destroy, verify state/Azure/temporary SP sạch.

## 🧭 Ghi chú để bảo vệ

1. **Không nói quá:** delivery Alertmanager → AIOps là HTTP 200 quan sát ở access log; model live được chứng minh bằng các direct probe riêng sau đó. Không gộp hai loại bằng chứng thành "đã đọc RCA của alert Alertmanager thật".
2. **Không nói production đang chạy:** manual gate giữ production ở `OutOfSync/Missing`; /api/version 200 chỉ xác nhận dev. Overlay production đã đổi host theo LB mới nhưng chưa sync/test HTTPS lần này.
3. **Không tuyên bố ChatOps:** `delivered=false`, thiếu token/channel Telegram/Discord; bot chỉ trả/log nội bộ.
4. **Chi phí:** AKS đã destroy ngay sau khi chốt bằng chứng; cần nêu rõ cụm chỉ sống trong thời gian kiểm chứng và Azure/state đã được kiểm tra sạch theo file 03.
