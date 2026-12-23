from pathlib import Path
import json
import yaml

MONITORING_DIR = Path(__file__).resolve().parent.parent


def load_yaml(rel_path: str) -> dict:
    path = MONITORING_DIR / rel_path
    with path.open("r", encoding="utf-8") as f:
        return yaml.safe_load(f)


def load_all_yaml(rel_path: str) -> list[dict]:
    path = MONITORING_DIR / rel_path
    with path.open("r", encoding="utf-8") as f:
        return [doc for doc in yaml.safe_load_all(f) if doc is not None]


def load_json(rel_path: str) -> dict:
    path = MONITORING_DIR / rel_path
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def test_kube_prometheus_stack_values_constraints():
    data = load_yaml("kube-prometheus-stack-values.yaml")
    prom_spec = data["prometheus"]["prometheusSpec"]
    assert prom_spec["retention"] == "2d"
    assert prom_spec["resources"]["limits"]["memory"] == "1Gi"
    assert prom_spec["serviceMonitorSelectorNilUsesHelmValues"] is False
    assert prom_spec["ruleSelectorNilUsesHelmValues"] is False

    am_cfg = data["alertmanager"]["config"]
    assert am_cfg["route"]["group_wait"] == "30s"
    assert am_cfg["route"]["repeat_interval"] == "15m"
    # Cluster-wide alerts stay on the null receiver; only the five actionable
    # application alerts are routed to the AIOps webhook.
    assert am_cfg["route"]["receiver"] == "null"
    routes = am_cfg["route"]["routes"]
    assert len(routes) == 1
    assert routes[0]["receiver"] == "aiops-bot-webhook"
    assert routes[0]["matchers"] == [
        'alertname=~"PodCrashLoopBackOff|PodOOMKilled|PodImagePullBackOff|HighCpuUsage|HighMemoryUsage"'
    ]
    receivers = {r["name"]: r for r in am_cfg["receivers"]}
    assert set(receivers) == {"null", "aiops-bot-webhook"}
    webhook = receivers["aiops-bot-webhook"]["webhook_configs"]
    assert len(webhook) == 1
    assert webhook[0]["url"] == "http://aiops-bot.aiops.svc.cluster.local:8000/webhook"
    assert webhook[0]["send_resolved"] is False

    rule_names = {
        rule["alert"]
        for group in load_yaml("alert-rules.yaml")["spec"]["groups"]
        for rule in group["rules"]
    }
    routed_names = set(routes[0]["matchers"][0].split("=", 1)[1].strip('~"').split("|"))
    assert routed_names == rule_names


def test_loki_singlebinary_values_constraints():
    data = load_yaml("loki-singlebinary-values.yaml")
    assert data["deploymentMode"] == "SingleBinary"
    assert data["singleBinary"]["replicas"] == 1
    assert data["loki"]["limits_config"]["retention_period"] == "72h"
    assert data["backend"]["replicas"] == 0
    assert data["read"]["replicas"] == 0
    assert data["write"]["replicas"] == 0
    assert data["chunksCache"]["enabled"] is False
    assert data["resultsCache"]["enabled"] is False


def test_promtail_values_constraints():
    data = load_yaml("promtail-values.yaml")
    clients = data["config"]["clients"]
    assert (
        clients[0]["url"]
        == "http://loki.monitoring.svc.cluster.local:3100/loki/api/v1/push"
    )
    assert "limits" in data["resources"]
    assert "requests" in data["resources"]


def test_servicemonitor_matches_backend_contract():
    sm = load_yaml("servicemonitor-be.yaml")
    assert sm["kind"] == "ServiceMonitor"
    assert sm["metadata"]["name"] == "be-servicemonitor"
    assert sm["metadata"]["labels"]["release"] == "kube-prometheus-stack"
    assert sm["metadata"]["labels"]["app"] == "be"
    assert sm["spec"]["selector"]["matchLabels"]["app"] == "be"
    assert set(sm["spec"]["namespaceSelector"]["matchNames"]) == {"dev", "production"}
    endpoint = sm["spec"]["endpoints"][0]
    assert endpoint["port"] == "http"
    assert endpoint["path"] == "/metrics"
    assert endpoint["interval"] == "15s"
    assert endpoint["scrapeTimeout"] == "10s"


def test_prometheus_alert_rules_cover_required_incidents():
    rules_doc = load_yaml("alert-rules.yaml")
    assert rules_doc["kind"] == "PrometheusRule"
    assert rules_doc["metadata"]["labels"]["release"] == "kube-prometheus-stack"
    rules = [r["alert"] for g in rules_doc["spec"]["groups"] for r in g["rules"]]
    required = {
        "PodCrashLoopBackOff",
        "PodOOMKilled",
        "PodImagePullBackOff",
        "HighCpuUsage",
        "HighMemoryUsage",
    }
    assert required.issubset(set(rules))


def test_grafana_dashboards_are_valid_json():
    for name in ("app-metrics-dashboard.json", "loki-logs-dashboard.json"):
        dashboard = load_json(f"grafana-dashboards/{name}")
        assert "panels" in dashboard and len(dashboard["panels"]) >= 4
        assert "title" in dashboard and dashboard["title"]


def test_argocd_reference_apps_are_valid():
    mon_apps = load_all_yaml("argocd-apps/07-monitoring.yaml")
    assert len(mon_apps) >= 1
    assert all(app["kind"] == "Application" for app in mon_apps)

    aiops_app = load_yaml("argocd-apps/08-aiops-bot.yaml")
    assert aiops_app["kind"] == "Application"
    assert aiops_app["spec"]["destination"]["namespace"] == "aiops"
    assert aiops_app["spec"]["source"]["path"] == "aiops-bot/k8s"


def test_live_app_of_apps_matches_reference_and_targets_supported_charts():
    infra_root = MONITORING_DIR.parent
    reference = load_all_yaml("argocd-apps/07-monitoring.yaml")
    live = [doc for doc in yaml.safe_load_all(
        (infra_root / "argocd/apps/07-monitoring.yaml").read_text(encoding="utf-8")
    ) if doc]
    assert live == reference
    prom_app = next(app for app in live if app["metadata"]["name"] == "kube-prometheus-stack")
    assert prom_app["spec"]["sources"][0]["targetRevision"] == "96.9.4"

    reference_bot = load_yaml("argocd-apps/08-aiops-bot.yaml")
    live_bot = load_yaml("../argocd/apps/08-aiops-bot.yaml")
    assert live_bot == reference_bot
    assert live_bot["spec"]["syncPolicy"]["automated"] == {"prune": True, "selfHeal": True}
    assert live_bot["metadata"]["annotations"]["argocd.argoproj.io/sync-wave"] == "1"


def test_argocd_and_cert_manager_versions_and_ca_bundle_drift_handling():
    terraform_vars = (MONITORING_DIR.parent / "terraform/variables.tf").read_text(encoding="utf-8")
    assert 'default     = "10.20.13"' in terraform_vars

    cert_manager = load_yaml("../argocd/apps/02-cert-manager.yaml")
    # This Application CRD rejects respectIgnoreDifferences on syncPolicy; the
    # API server prunes it and app-of-apps would stay OutOfSync forever.
    assert "respectIgnoreDifferences" not in cert_manager["spec"]["syncPolicy"]
    ignored = cert_manager["spec"]["ignoreDifferences"]
    assert {item["kind"] for item in ignored} == {
        "ValidatingWebhookConfiguration",
        "MutatingWebhookConfiguration",
    }
    for item in ignored:
        assert item["jqPathExpressions"] == [".webhooks[].clientConfig.caBundle"]
    pointers = {
        (item["kind"], pointer)
        for item in ignored
        for pointer in item["jsonPointers"]
    }
    server_defaults = {
        "/webhooks/0/clientConfig/service/port",
        "/webhooks/0/namespaceSelector",
        "/webhooks/0/objectSelector",
        "/webhooks/0/rules/0/scope",
    }
    assert pointers == {
        *{
            ("ValidatingWebhookConfiguration", pointer)
            for pointer in server_defaults
        },
        *{
            ("MutatingWebhookConfiguration", pointer)
            for pointer in server_defaults | {"/webhooks/0/reinvocationPolicy"}
        },
    }


AIOPS_DIR = MONITORING_DIR.parent / "aiops-bot"


def load_aiops_yaml(rel_path: str) -> dict:
    path = AIOPS_DIR / rel_path
    with path.open("r", encoding="utf-8") as f:
        return yaml.safe_load(f)


def load_all_aiops_yaml(rel_path: str) -> list[dict]:
    path = AIOPS_DIR / rel_path
    with path.open("r", encoding="utf-8") as f:
        return [doc for doc in yaml.safe_load_all(f) if doc is not None]


def test_aiops_bot_k8s_service_and_deployment_contracts():
    svc = load_aiops_yaml("k8s/service.yaml")
    assert svc["kind"] == "Service"
    assert svc["metadata"]["name"] == "aiops-bot"
    assert svc["metadata"]["namespace"] == "aiops"
    assert svc["spec"]["ports"][0]["port"] == 8000

    deploy = load_aiops_yaml("k8s/deployment.yaml")
    assert deploy["kind"] == "Deployment"
    assert deploy["metadata"]["namespace"] == "aiops"
    pod_spec = deploy["spec"]["template"]["spec"]
    assert pod_spec["serviceAccountName"] == "aiops-bot"
    assert pod_spec["securityContext"]["runAsNonRoot"] is True
    assert pod_spec["securityContext"]["runAsUser"] == 1000
    assert pod_spec["securityContext"]["seccompProfile"]["type"] == "RuntimeDefault"
    container = pod_spec["containers"][0]
    assert container["image"].startswith("ghcr.io/baongdqu/infra-repo/aiops-bot:sha-")
    assert not container["image"].endswith(":latest")
    assert not container["image"].endswith(":sha-0000000")
    assert container["securityContext"]["readOnlyRootFilesystem"] is True
    assert container["securityContext"]["allowPrivilegeEscalation"] is False
    assert container["securityContext"]["capabilities"]["drop"] == ["ALL"]
    assert container["envFrom"][0]["secretRef"] == {"name": "aiops-bot-secrets"}
    assert container["envFrom"][1]["secretRef"] == {
        "name": "aiops-runtime-overrides",
        "optional": True,
    }
    # Keep model selection in envFrom so a sealed runtime override can change
    # it; a hard-coded container env would silently win over the Secret.
    assert "GEMINI_MODEL" not in {item["name"] for item in container["env"]}
    assert any(m["mountPath"] == "/tmp" for m in container["volumeMounts"])


def test_aiops_bot_rbac_is_read_only():
    docs = load_all_aiops_yaml("k8s/rbac.yaml")
    cluster_role = next(d for d in docs if d["kind"] == "ClusterRole")
    for rule in cluster_role["rules"]:
        assert set(rule["verbs"]).issubset({"get", "list", "watch"})


def test_aiops_bot_dockerfile_is_non_root():
    dockerfile = (AIOPS_DIR / "Dockerfile").read_text(encoding="utf-8")
    assert "1000" in dockerfile
    assert "USER" in dockerfile
    assert "8000" in dockerfile


def test_monitoring_kustomization_and_argocd_resources_coverage():
    kust = load_yaml("kustomization.yaml")
    assert kust["kind"] == "Kustomization"
    assert "servicemonitor-be.yaml" in kust["resources"]
    assert "alert-rules.yaml" in kust["resources"]
    cm_names = [cm["name"] for cm in kust["configMapGenerator"]]
    assert "grafana-dashboard-app-metrics" in cm_names
    assert "grafana-dashboard-loki-logs" in cm_names

    sm = load_yaml("servicemonitor-be.yaml")
    assert "app" in sm["spec"].get("targetLabels", [])

    prom_values = load_yaml("kube-prometheus-stack-values.yaml")
    am_route = prom_values["alertmanager"]["config"]["route"]
    assert am_route["group_by"] == ["alertname", "namespace", "pod"]
    assert am_route["routes"][0]["receiver"] == "aiops-bot-webhook"

    mon_apps = load_all_yaml("argocd-apps/07-monitoring.yaml")
    assert any(
        app.get("spec", {}).get("source", {}).get("path") == "monitoring"
        for app in mon_apps
    )


def test_sealed_secrets_are_enabled_and_scripts_do_not_pass_values_via_argv():
    for rel in (
        "k8s/overlays/dev/kustomization.yaml",
        "k8s/overlays/production/kustomization.yaml",
        "aiops-bot/k8s/kustomization.yaml",
    ):
        text = (MONITORING_DIR.parent / rel).read_text(encoding="utf-8")
        assert "\n  - sealed-secret.yaml" in text

    ps = (MONITORING_DIR.parent / "k8s/scripts/seal-secrets.ps1").read_text(encoding="utf-8")
    assert "ConvertFrom-Json" not in ps
    assert "Get-RequiredValue" in ps
    assert "GEMINI_API_KEY" in ps
    assert "SetAccessRuleProtection($true, $false)" in ps
    assert "ValidateSet(\"backup-key\", \"restore-key\", \"seal\", \"seal-bot\")" in ps

    sh = (MONITORING_DIR.parent / "k8s/scripts/seal-secrets.sh").read_text(encoding="utf-8")
    assert "backup-key|restore-key|seal|seal-bot" in sh
    assert "chmod 600" in sh


def test_generated_sealed_secrets_are_encrypted_only_and_scoped():
    root = MONITORING_DIR.parent
    expected = {
        "k8s/overlays/dev/sealed-secret.yaml": ("dev", "app-secrets", 5),
        "k8s/overlays/production/sealed-secret.yaml": ("production", "app-secrets", 5),
        "aiops-bot/k8s/sealed-secret.yaml": ("aiops", "aiops-bot-secrets", 4),
    }
    for rel, (namespace, name, key_count) in expected.items():
        raw = (root / rel).read_bytes()
        assert raw and not raw.startswith(b"\xef\xbb\xbf")
        doc = yaml.safe_load(raw)
        assert doc["apiVersion"] == "bitnami.com/v1alpha1"
        assert doc["kind"] == "SealedSecret"
        assert doc["metadata"]["name"] == name
        assert doc["metadata"]["namespace"] == namespace
        assert doc["metadata"]["annotations"]["argocd.argoproj.io/sync-wave"] == "-2"
        assert doc["spec"]["template"]["metadata"]["name"] == name
        assert doc["spec"]["template"]["metadata"]["namespace"] == namespace
        assert len(doc["spec"]["encryptedData"]) == key_count
        assert "data" not in doc["spec"] and "stringData" not in doc["spec"]
        assert all("\n" not in value for value in doc["spec"]["encryptedData"].values())


def test_sealing_scripts_set_early_sync_wave_for_every_generated_secret():
    root = MONITORING_DIR.parent
    ps = (root / "k8s/scripts/seal-secrets.ps1").read_text(encoding="utf-8")
    sh = (root / "k8s/scripts/seal-secrets.sh").read_text(encoding="utf-8")
    assert ps.count('argocd.argoproj.io/sync-wave: `"-2`"') == 1
    assert sh.count('argocd.argoproj.io/sync-wave: \\"-2\\"') == 2
