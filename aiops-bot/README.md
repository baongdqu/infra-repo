# 🤖 AIOps RCA Bot & Observability Stack (Part 4)

Dịch vụ phân tích nguyên nhân gốc rễ tự động (**AI-Powered Root Cause Analysis**) kết hợp **Prometheus Alertmanager**, **Grafana Loki (`SingleBinary`)**, **Kubernetes Events API**, và **Google Gemini**. Cấu hình local hiện dùng `google/gemini-3.6-flash` qua Kaggle Model Proxy; mặc định khi không có cấu hình vẫn là `gemini-2.5-flash` của Google Gemini API.

## 🔄 Luồng Hoạt Động

1. **Prometheus** phát hiện sự cố qua `PrometheusRule` (`PodCrashLoopBackOff`, `PodOOMKilled`, `PodImagePullBackOff`, `HighCpuUsage`, `HighMemoryUsage`).
2. **Alertmanager** gom nhóm cảnh báo (`group_wait: 30s`, `repeat_interval: 15m`) và bắn webhook nội bộ tới `http://aiops-bot.aiops.svc.cluster.local:8000/webhook`.
3. **AIOps Bot**:
   - Kiểm tra **Cooldown Cache (TTL 15 phút)** theo bộ khóa `(alertname, namespace, pod)` để chống bão cảnh báo và bảo vệ quota Gemini.
   - Truy vấn **Loki HTTP API** lấy log container 10 phút gần nhất.
   - Truy vấn **Kubernetes API** (qua `ServiceAccount` read-only) lấy trạng thái Pod, `waiting.reason`, `terminated.reason` (`OOMKilled`, `exit_code=137`) và các `Warning` Events.
   - Gọi **Google Gemini** (mặc định `gemini-2.5-flash`) phân tích RCA có cấu trúc bằng tiếng Việt và gửi báo cáo tới **Telegram / Discord**.

## 🔑 Cấu Hình Gemini Qua Kaggle Model Proxy (Local)

Bot giữ nguyên giao thức Gemini native (`/v1beta/models/{model}:generateContent`), nhưng cho phép đổi endpoint và model qua biến môi trường. Với chế độ local, bot gọi `kaggle -W benchmarks auth --yes --env-file <tệp-tạm>` để **xin khóa ngắn hạn** từ phiên đăng nhập Kaggle đã có trên máy. Khóa chỉ nằm trong RAM của tiến trình và trong tệp tạm bị xóa ngay; bot không đọc trực tiếp access token Kaggle, không ghi khóa vào log, phản hồi hay Git. Mỗi lần xử lý alert, bot xin credential mới qua CLI (Kaggle tự cache token đang hiệu lực); khi hết hạn, lần gọi kế tiếp tự lấy token mới. Token tiêu tốn quota Kaggle của chủ tài khoản.

Các biến trong `.env` local (file đã được `.gitignore`, không commit):

```dotenv
GEMINI_API_KEY=
GEMINI_MODEL=google/gemini-3.6-flash
KAGGLE_CLI_REFRESH=true
K8S_ENABLED=false
LOKI_URL=http://127.0.0.1:3100
```

Điều kiện: CLI `kaggle` (đã kiểm chứng với 2.2.5) có trong `PATH`, đã đăng nhập và tài khoản được dùng với Kaggle Benchmarks/Model Proxy. Không cần chép access token vào repo hay `.env`. `google/gemini-3.6-flash` là model Kaggle đã thử thật trong dự án; muốn model khác thì đổi `GEMINI_MODEL` theo slug Kaggle tương ứng.

Để dùng endpoint tương thích Gemini khác với credential tĩnh, đặt `KAGGLE_CLI_REFRESH=false`, `GEMINI_API_BASE_URL=<URL nền>/genai`, `GEMINI_API_KEY=<khóa>`; không đặt URL đầy đủ chứa `/v1beta/models`. Với Google Gemini API chính thức, xóa `GEMINI_API_BASE_URL` (hoặc đặt `https://generativelanguage.googleapis.com`), dùng khóa Google AI Studio và model không có tiền tố `google/` như `gemini-2.5-flash`.

> ⚠️ Khóa Model Proxy chỉ sống ngắn (CLI hiện báo hạn theo token đang cache, tối đa khoảng 2 giờ) và không phải khóa Google AI Studio dài hạn. Manifest Kubernetes vẫn giữ mặc định Google Gemini API và chưa chứa credential Kaggle; đừng đưa access token dài hạn của Kaggle vào image/manifest. Muốn bot trên cluster dùng Kaggle ổn định cần thiết kế cấp khóa riêng, phù hợp điều kiện sử dụng; chế độ CLI chỉ dành cho máy local đã đăng nhập.

## 🧪 Kiểm Thử Độc Lập Tại Local

```bash
# 1. Chạy bộ Unit & Integration Tests
pytest ../monitoring/tests/ tests/ -v

# 2. Khởi chạy stack local (AIOps Bot + Loki)
# `.env` local cần tồn tại; chép từ `.env.example` rồi điền cấu hình.
docker compose up --build -d

# 3. Giả lập bắn webhook từ Alertmanager vào Bot
python scripts/send_mock_alert.py --scenario crashloop
python scripts/send_mock_alert.py --scenario oom
python scripts/send_mock_alert.py --scenario imagepull
```

Lưu ý: container local không có phiên đăng nhập Kaggle của máy host. Muốn dùng chế độ `KAGGLE_CLI_REFRESH=true`, chạy bot trực tiếp trên máy đã đăng nhập: `cd aiops-bot && python -m uvicorn app.main:app --host 127.0.0.1 --port 8000`. Nếu chạy bằng `docker compose`, dùng credential tĩnh hợp lệ qua `.env` hoặc chạy bot local ngoài container. Các lỗi xin khóa/API được quy về fallback an toàn, chỉ nêu loại lỗi (không nêu khóa hay chi tiết credential).
