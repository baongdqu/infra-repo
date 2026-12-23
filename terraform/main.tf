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
          requests = { cpu = "250m", memory = "512Mi" }
          limits   = { cpu = "1000m", memory = "1Gi" }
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
          # Rendering kube-prometheus-stack with Helm briefly exceeded 384Mi
          # and the container was OOMKilled on a two-node cluster.
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { cpu = "800m", memory = "1Gi" }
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
