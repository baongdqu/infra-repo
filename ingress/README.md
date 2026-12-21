# 🌐 Hướng Dẫn Bootstrap GitOps, Sealed Secrets & Ingress/TLS (Phần 3)

## 1. Thứ tự Bootstrap chuẩn sau `terraform apply` (Tránh lỗi Race Condition)
Mỗi lần dựng mới AKS cluster (hoặc sau khi `terraform destroy`), thực hiện đúng 3 bước sau:

1. **Khởi tạo hạ tầng AKS + cài ArgoCD** (Phần 2):
   ```powershell
   terraform apply
   az aks get-credentials --resource-group <RG> --name <AKS_NAME>
   ```
2. **Tạo Secret `app-secrets` cho MySQL/ứng dụng** *(trước lần sync đầu tiên)*:
   - Chạy `.\infra-repo\k8s\scripts\seal-secrets.ps1 seal` nếu đã cài `kubeseal`; hoặc
   - Tạo trực tiếp Secret trong namespace `dev` / `production` bằng `kubectl create secret generic app-secrets ...` (không commit plaintext Secret).
   - Các key bắt buộc: `MYSQL_ROOT_PASSWORD`, `MYSQL_DATABASE`, `MYSQL_USER`, `MYSQL_PASSWORD`, `DATABASE_URL` (dạng `shop:<password>@tcp(mysql:3306)/shop?parseTime=true`).
   - Nếu đã từng backup master key Sealed Secrets, chạy `seal-secrets.ps1 restore-key` trước khi apply SealedSecret.
3. **Kích hoạt ArgoCD App-of-Apps**:
   ```powershell
   kubectl apply -f infra-repo/argocd/root-app.yaml
   ```
   - `app-dev` tự động sync để chứng minh GitOps.
   - `app-production` được sync thủ công sau khi kiểm chứng bản dev.

---

## 2. Cấu hình Domain `sslip.io` (fallback `nip.io`) & Let's Encrypt TLS
1. Email ACME đã cấu hình trong [`cluster-issuers.yaml`](cluster-issuers.yaml) (`baongdqu@gmail.com`).
2. Sau khi `ingress-nginx` nhận External IP trên Azure LoadBalancer, lấy IP:
   ```powershell
   kubectl get svc -n ingress-nginx ingress-nginx-controller
   ```
3. Thay `REPLACE_LB_IP` trong:
   - `infra-repo/k8s/overlays/dev/kustomization.yaml` → `dev.<EXTERNAL_IP>.sslip.io`
   - `infra-repo/k8s/overlays/production/kustomization.yaml` → `prod.<EXTERNAL_IP>.sslip.io`
   - Nếu DNS `sslip.io` không phân giải, đổi sang `nip.io` với cùng định dạng.
4. Kiểm chứng chứng chỉ TLS (không chấp nhận chứng chỉ self-signed):
   ```powershell
   kubectl get certificate,clusterissuer -A
   curl -vk https://dev.<EXTERNAL_IP>.sslip.io/api/version
   curl -v https://prod.<EXTERNAL_IP>.sslip.io/api/version
   ```

---

## 3. Lưu ý GHCR Image Visibility
Workflow CI thử chuyển package `ghcr.io/baongdqu/app-repo/fe` và `ghcr.io/baongdqu/app-repo/be` sang **Public** sau khi push. Nếu tài khoản/token không đủ quyền đổi visibility, cần:
- Vào GitHub Packages của `app-repo/fe` và `app-repo/be` chuyển sang **Public**, hoặc
- Tạo `imagePullSecret` tên `ghcr-pull` trong từng namespace và khai báo trong Deployment (không commit token).
