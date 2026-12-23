import asyncio
import subprocess
import tempfile
from collections.abc import Callable
from pathlib import Path
from typing import Any


class KaggleModelProxyCredentials:
    """Mint short-lived Model Proxy credentials from a local Kaggle CLI login.

    The key is held only in memory and the CLI environment file is deleted
    immediately. Long-lived Kaggle access tokens are never read by this app.
    """

    def __init__(
        self,
        command: str = "kaggle",
        runner: Callable[..., Any] = subprocess.run,
        timeout: float = 45.0,
    ) -> None:
        self._command = command
        self._runner = runner
        self._timeout = timeout
        self._lock = asyncio.Lock()

    async def get_credentials(self) -> tuple[str, str]:
        """Return ``(api_key, base_url)`` for the native Gemini proxy API."""
        async with self._lock:
            return await asyncio.to_thread(self._fetch)

    def _fetch(self) -> tuple[str, str]:
        with tempfile.TemporaryDirectory(prefix="aiops-kaggle-") as tmp_dir:
            env_file = Path(tmp_dir) / "model-proxy.env"
            self._runner(
                [
                    self._command,
                    "-W",
                    "benchmarks",
                    "auth",
                    "--yes",
                    "--env-file",
                    str(env_file),
                ],
                check=True,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=self._timeout,
            )
            try:
                env_text = env_file.read_text(encoding="utf-8")
            except OSError as exc:
                raise RuntimeError(
                    "Kaggle CLI did not return Model Proxy credentials"
                ) from exc

        values: dict[str, str] = {}
        for raw_line in env_text.splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            name, value = line.split("=", 1)
            values[name.strip()] = value.strip().strip('"').strip("'")

        api_key = values.get("MODEL_PROXY_API_KEY", "")
        base_url = values.get("MODEL_PROXY_URL", "").rstrip("/")
        if base_url and not base_url.endswith("/genai"):
            base_url += "/genai"
        if not api_key or not base_url:
            raise RuntimeError("Incomplete Kaggle Model Proxy credentials")
        return api_key, base_url
