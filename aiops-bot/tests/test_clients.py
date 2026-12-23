import sys
from pathlib import Path
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from app.gemini_client import GeminiAnalyzer
from app.kaggle_proxy import KaggleModelProxyCredentials
from app.k8s_client import K8sClient
from app.loki_client import LokiClient
from app.models import AlertItem, K8sPodContext
from app.notifier import Notifier


@pytest.mark.asyncio
async def test_loki_client_returns_fallback_when_unreachable():
    client = LokiClient(base_url="http://127.0.0.1:59999", timeout=0.5)
    logs = await client.fetch_pod_logs("dev", "backend-imgpull")
    assert "No application logs" in logs or "unavailable" in logs.lower()


@pytest.mark.asyncio
async def test_loki_client_parses_streams_and_handles_empty():
    class FakeResponse:
        def __init__(self, payload: dict) -> None:
            self._payload = payload

        def raise_for_status(self) -> None:
            pass

        def json(self) -> dict:
            return self._payload

    client = LokiClient(base_url="http://loki:3100")
    parsed = client._extract_lines(
        {
            "data": {
                "result": [
                    {
                        "values": [
                            ["1700000002000000000", "ERROR: Database connection refused"],
                            ["1700000001000000000", "INFO: Starting NestJS server"],
                        ]
                    }
                ]
            }
        }
    )
    assert "INFO: Starting NestJS server" in parsed
    assert "ERROR: Database connection refused" in parsed
    assert parsed.index("INFO:") < parsed.index("ERROR:")

    empty_parsed = client._extract_lines({"data": {"result": []}})
    assert "No application logs found in Loki" in empty_parsed


def test_k8s_client_degrades_gracefully_outside_cluster():
    k8s = K8sClient(enabled=False)
    ctx = k8s.fetch_pod_context("dev", "backend-123")
    assert ctx.pod_phase == "Unknown"
    assert ctx.error is not None


@pytest.mark.asyncio
async def test_gemini_analyzer_fallback_on_missing_key_or_api_error():
    analyzer = GeminiAnalyzer(api_key="", model="gemini-2.5-flash")
    alert = AlertItem(
        status="firing",
        labels={
            "alertname": "PodOOMKilled",
            "namespace": "production",
            "pod": "backend-1",
            "severity": "critical",
        },
        annotations={"summary": "Pod production/backend-1 was OOMKilled"},
    )
    ctx = K8sPodContext(
        pod_phase="Running",
        terminated_reason="OOMKilled",
        exit_code=137,
        restart_count=3,
        events=["Warning BackOff: Back-off restarting failed container"],
    )
    rca = await analyzer.analyze_root_cause(
        alert, ctx, "FATAL ERROR: Reached heap limit Allocation failed"
    )
    assert "PodOOMKilled" in rca
    assert "OOMKilled" in rca
    assert "kubectl" in rca


def test_notifier_formats_and_truncates_within_telegram_limit():
    notifier = Notifier(
        telegram_token="",
        telegram_chat_id="",
        discord_webhook_url="",
    )
    alert = AlertItem(
        status="firing",
        labels={
            "alertname": "PodCrashLoopBackOff",
            "namespace": "dev",
            "pod": "backend-1",
            "severity": "critical",
        },
    )
    ctx = K8sPodContext(
        pod_phase="Running",
        waiting_reason="CrashLoopBackOff",
        restart_count=5,
        events=["Back-off restarting failed container"],
    )
    msg = notifier.format_message(
        alert,
        ctx,
        "ERROR_LINE_[unmatched*markdown_\n" * 400,
        "RCA_ANALYSIS_" * 400,
    )
    assert len(msg) <= 4000
    assert "PodCrashLoopBackOff" in msg
    assert "CrashLoopBackOff" in msg



@pytest.mark.asyncio
async def test_gemini_analyzer_does_not_leak_api_key_on_http_error_and_uses_log_tail(monkeypatch):
    import httpx

    secret_key = "AIzaSySECRET_KEY_DO_NOT_LEAK_12345"
    captured_headers = {}

    async def mock_post(self, url, **kwargs):
        captured_headers.update(kwargs.get("headers") or {})
        request = httpx.Request("POST", f"{url}?key={secret_key}")
        response = httpx.Response(429, request=request, text="Quota exceeded")
        raise httpx.HTTPStatusError(
            f"Client error '429 Too Many Requests' for url '{url}?key={secret_key}'",
            request=request,
            response=response,
        )

    monkeypatch.setattr(httpx.AsyncClient, "post", mock_post)
    analyzer = GeminiAnalyzer(api_key=secret_key, model="gemini-2.5-flash")
    alert = AlertItem(
        status="firing",
        labels={"alertname": "PodOOMKilled", "namespace": "production", "pod": "backend-1"},
    )
    ctx = K8sPodContext(pod_phase="Running", terminated_reason="OOMKilled", exit_code=137)
    long_logs = ("OLD_HEAD_LOG\n" * 40) + "TAIL_FATAL_OOM_SIGNATURE"

    rca = await analyzer.analyze_root_cause(alert, ctx, long_logs)
    assert secret_key not in rca
    assert captured_headers.get("x-goog-api-key") == secret_key
    assert "TAIL_FATAL_OOM_SIGNATURE" in rca


@pytest.mark.asyncio
async def test_gemini_analyzer_uses_model_proxy_endpoint(monkeypatch):
    import httpx

    captured = {}

    async def mock_post(self, url, **kwargs):
        captured["url"] = url
        captured["headers"] = kwargs.get("headers") or {}
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={
                "candidates": [
                    {"content": {"parts": [{"text": "RCA từ Kaggle Model Proxy"}]}}
                ]
            },
        )

    monkeypatch.setattr(httpx.AsyncClient, "post", mock_post)
    analyzer = GeminiAnalyzer(
        api_key="proxy-test-key",
        model="google/gemini-3.6-flash",
        base_url="https://mp.example/models/genai/",
    )
    alert = AlertItem(
        status="firing",
        labels={"alertname": "PodOOMKilled", "namespace": "production", "pod": "backend-1"},
    )
    ctx = K8sPodContext(pod_phase="Running", terminated_reason="OOMKilled", exit_code=137)

    rca = await analyzer.analyze_root_cause(alert, ctx, "FATAL ERROR: out of memory")
    assert rca == "RCA từ Kaggle Model Proxy"
    assert captured["url"] == (
        "https://mp.example/models/genai/v1beta/models/"
        "google/gemini-3.6-flash:generateContent"
    )
    assert captured["headers"]["x-goog-api-key"] == "proxy-test-key"


@pytest.mark.asyncio
async def test_gemini_analyzer_uses_minted_credentials(monkeypatch):
    import httpx

    captured_headers = {}

    async def fake_credentials():
        return "minted-proxy-key", "https://mp.example/models/genai/"

    async def mock_post(self, url, **kwargs):
        captured_headers.update(kwargs.get("headers") or {})
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={"candidates": [{"content": {"parts": [{"text": "RCA trực tiếp"}]}}]},
        )

    monkeypatch.setattr(httpx.AsyncClient, "post", mock_post)
    analyzer = GeminiAnalyzer(
        api_key="",
        model="google/gemini-3.6-flash",
        credential_provider=fake_credentials,
    )
    rca = await analyzer.analyze_root_cause(
        AlertItem(status="firing", labels={"alertname": "PodOOMKilled"}),
        K8sPodContext(pod_phase="Running", terminated_reason="OOMKilled"),
        "OOM",
    )
    assert rca == "RCA trực tiếp"
    assert captured_headers["x-goog-api-key"] == "minted-proxy-key"


@pytest.mark.asyncio
async def test_gemini_analyzer_credential_failure_is_safe_fallback(monkeypatch):
    import httpx

    called = False

    async def broken_credentials():
        raise RuntimeError("RAW_CREDENTIAL_DETAIL_DO_NOT_LEAK")

    async def unexpected_post(self, url, **kwargs):
        nonlocal called
        called = True
        raise AssertionError("HTTP must not be called without credentials")

    monkeypatch.setattr(httpx.AsyncClient, "post", unexpected_post)
    analyzer = GeminiAnalyzer(
        api_key="",
        model="google/gemini-3.6-flash",
        credential_provider=broken_credentials,
    )
    rca = await analyzer.analyze_root_cause(
        AlertItem(status="firing", labels={"alertname": "PodOOMKilled"}),
        K8sPodContext(pod_phase="Running", terminated_reason="OOMKilled"),
        "OOM",
    )
    assert called is False
    assert "Gemini credential error (RuntimeError)" in rca
    assert "RAW_CREDENTIAL_DETAIL_DO_NOT_LEAK" not in rca


@pytest.mark.asyncio
async def test_kaggle_proxy_credentials_mint_and_delete_temp_file():
    captured = {}

    def fake_runner(args, **kwargs):
        env_path = Path(args[args.index("--env-file") + 1])
        captured["args"] = args
        captured["env_path"] = env_path
        env_path.write_text(
            "MODEL_PROXY_URL=https://mp.example/models\n"
            "MODEL_PROXY_API_KEY=temp-key-with=padding\n"
            "MODEL_PROXY_EXPIRY_TIME=2026-12-23T17:00:00Z\n",
            encoding="utf-8",
        )

    provider = KaggleModelProxyCredentials(runner=fake_runner)
    key, base_url = await provider.get_credentials()
    assert key == "temp-key-with=padding"
    assert base_url == "https://mp.example/models/genai"
    assert captured["args"][:5] == ["kaggle", "-W", "benchmarks", "auth", "--yes"]
    assert captured["env_path"].exists() is False


def test_kaggle_proxy_credentials_reject_incomplete_output():
    def fake_runner(args, **kwargs):
        env_path = Path(args[args.index("--env-file") + 1])
        env_path.write_text("MODEL_PROXY_URL=https://mp.example/models\n", encoding="utf-8")

    provider = KaggleModelProxyCredentials(runner=fake_runner)
    with pytest.raises(RuntimeError, match="Incomplete Kaggle Model Proxy credentials"):
        provider._fetch()


def test_k8s_client_fetches_events_when_pod_not_found_and_prioritizes_warnings():
    class FakeEvent:
        def __init__(self, ev_type: str, reason: str, message: str) -> None:
            self.type = ev_type
            self.reason = reason
            self.message = message

    class FakeEventList:
        def __init__(self, items):
            self.items = items

    class FakeNotFoundError(Exception):
        status = 404

    class FakeCoreV1:
        def read_namespaced_pod(self, name: str, namespace: str, **kwargs):
            raise FakeNotFoundError("Pod not found")

        def list_namespaced_event(self, namespace: str, field_selector: str, **kwargs):
            return FakeEventList(
                [
                    FakeEvent("Normal", "Scheduled", "Successfully assigned"),
                    FakeEvent("Warning", "Failed", "Failed to pull image"),
                ]
            )

    k8s = K8sClient(enabled=True)
    k8s._core_v1 = FakeCoreV1()
    ctx = k8s.fetch_pod_context("dev", "deleted-pod-1")
    assert ctx.pod_phase == "NotFound"
    assert any("Failed to pull image" in e for e in ctx.events)
    assert ctx.events[0].startswith("[Warning]")


@pytest.mark.asyncio
async def test_notifier_discord_format_preserves_rca_section_and_sends(monkeypatch):
    import httpx

    sent_payloads = []

    async def mock_post(self, url, **kwargs):
        sent_payloads.append((url, kwargs.get("json", {})))
        return httpx.Response(204, request=httpx.Request("POST", url))

    monkeypatch.setattr(httpx.AsyncClient, "post", mock_post)
    notifier = Notifier(
        telegram_token="",
        telegram_chat_id="",
        discord_webhook_url="https://discord.com/api/webhooks/test/token",
    )
    alert = AlertItem(
        status="firing",
        labels={"alertname": "PodCrashLoopBackOff", "namespace": "dev", "pod": "backend-1"},
        annotations={"summary": "SUMMARY_" * 50},
    )
    ctx = K8sPodContext(
        pod_phase="Running",
        waiting_reason="CrashLoopBackOff",
        events=["EVENT_LINE_" * 30 for _ in range(4)],
    )
    ok = await notifier.send_report(
        alert,
        ctx,
        "LOG_LINE_" * 300,
        ("RCA_BODY_" * 60) + "GEMINI_RCA_TAIL_MARKER",
    )
    assert ok is True
    assert len(sent_payloads) == 1
    discord_content = sent_payloads[0][1]["content"]
    assert len(discord_content) <= 1900
    assert "🤖 [GEMINI RCA]" in discord_content
    assert "GEMINI_RCA_TAIL_MARKER" in discord_content

    fallback = notifier.format_message(
        AlertItem(status="firing", labels={"alertname": "PodOOMKilled"}),
        K8sPodContext(),
        "logs",
        "[Fallback RCA - Gemini API key not configured]\nlocal diagnosis",
        max_len=1900,
    )
    assert "🤖 [LOCAL FALLBACK RCA]" in fallback
    assert "GEMINI 2.5 FLASH RCA" not in fallback
