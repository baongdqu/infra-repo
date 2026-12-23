# 📁 Minh chứng kiểm chứng thực tế

- [`cloud-2026-12-21/`](cloud-2026-12-21/README.md) — lần triển khai thật lên Azure AKS `eastasia` ngày 2026-12-21 (giờ Việt Nam): HTTPS Let's Encrypt, ArgoCD, workload dev/production, migration Job, HPA, Prometheus/Alertmanager, Azure LB probe, CI/GHCR, sealed-secrets và xác minh destroy.
- [`cloud-2026-12-23/`](cloud-2026-12-23/README.md) — lần triển khai mới ngày 2026-12-23: AKS tạo lại, HTTPS Let's Encrypt thật, SealedSecret thật + sync-wave, AIOps alert thật → webhook → cooldown → fallback RCA, sửa drift webhook cert-manager, CI và destroy.

Quy ước: chỉ lưu output đã lọc (không token, password, kubeconfig, private key, khóa Secret hay Terraform state); các tệp `.txt` là bản ghi gốc từ lệnh kiểm tra tại thời điểm ghi trong header.
