output "resource_group_name" {
  description = "Azure Resource Group containing the AKS cluster."
  value       = azurerm_resource_group.main.name
}

output "aks_cluster_name" {
  description = "Name of the provisioned AKS cluster."
  value       = azurerm_kubernetes_cluster.main.name
}

output "aks_location" {
  description = "Azure region where the AKS cluster is deployed."
  value       = azurerm_resource_group.main.location
}

output "argocd_namespace" {
  description = "Kubernetes namespace running ArgoCD."
  value       = helm_release.argocd.namespace
}

output "kubeconfig_command" {
  description = "Azure CLI command to configure local kubectl access."
  value       = "az aks get-credentials --resource-group ${azurerm_resource_group.main.name} --name ${azurerm_kubernetes_cluster.main.name} --overwrite-existing"
}

output "argocd_admin_password_command" {
  description = "Command to retrieve the initial ArgoCD admin password."
  value       = "kubectl -n ${helm_release.argocd.namespace} get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}

output "argocd_port_forward_command" {
  description = "Command to expose the ArgoCD UI locally on http://localhost:8080."
  value       = "kubectl -n ${helm_release.argocd.namespace} port-forward svc/argocd-server 8080:80"
}

output "cluster_host" {
  description = "AKS Kubernetes API server endpoint."
  value       = azurerm_kubernetes_cluster.main.kube_config[0].host
  sensitive   = true
}
