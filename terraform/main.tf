resource "helm_release" "argocd" {
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  namespace        = var.argocd_namespace
  create_namespace = true
  wait             = true
  timeout          = 600

  values = [
    yamlencode({
      fullnameOverride = "argocd"
      configs = {
        params = {
          # Allow local port-forward or ingress TLS termination cleanly
          "server.insecure" = true
        }
      }
      controller = {
        resources = {
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { cpu = "500m", memory = "512Mi" }
        }
      }
      server = {
        service = { type = "ClusterIP" }
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { cpu = "250m", memory = "256Mi" }
        }
      }
      repoServer = {
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { cpu = "300m", memory = "384Mi" }
        }
      }
      applicationSet = {
        resources = {
          requests = { cpu = "25m", memory = "64Mi" }
          limits   = { cpu = "100m", memory = "128Mi" }
        }
      }
      redis = {
        resources = {
          requests = { cpu = "25m", memory = "64Mi" }
          limits   = { cpu = "100m", memory = "128Mi" }
        }
      }
      dex = {
        enabled = false
      }
      notifications = {
        enabled = false
      }
    })
  ]

  depends_on = [
    azurerm_kubernetes_cluster.main
  ]
}

# Optional fallback only when explicitly enabled; Bootstrap script runs
# `seal-secrets restore-key` BEFORE applying `argocd/root-app.yaml` (ADR 0003).
resource "terraform_data" "root_app" {
  count = var.apply_root_app ? 1 : 0

  triggers_replace = [
    azurerm_kubernetes_cluster.main.id,
    helm_release.argocd.id,
    filesha256("${path.module}/../argocd/root-app.yaml"),
  ]

  provisioner "local-exec" {
    command = "kubectl apply -f ${path.module}/../argocd/root-app.yaml"
  }

  depends_on = [
    helm_release.argocd
  ]
}
