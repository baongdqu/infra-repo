variable "project_name" {
  description = "Project prefix used for Azure resource naming."
  type        = string
  default     = "devsecops"
}

variable "location" {
  description = "Azure region for the AKS cluster and network (override if student quota blocks a region)."
  type        = string
  default     = "southeastasia"
}

variable "resource_group_name" {
  description = "Resource group name for ephemeral AKS infrastructure (separate from permanent tfstate RG)."
  type        = string
  default     = "rg-devsecops-aks"
}

variable "aks_cluster_name" {
  description = "Name of the AKS cluster."
  type        = string
  default     = "aks-devsecops"
}

variable "dns_prefix" {
  description = "DNS prefix for the AKS API server."
  type        = string
  default     = "devsecops-aks"
}

variable "kubernetes_version" {
  description = "Optional AKS Kubernetes version (null lets Azure pick the region default LTS)."
  type        = string
  default     = null
}

variable "node_count" {
  description = "Number of worker nodes in the default AKS node pool."
  type        = number
  default     = 2

  validation {
    condition     = var.node_count >= 1 && var.node_count <= 5
    error_message = "node_count must be between 1 and 5 for student subscription budget safety."
  }
}

variable "node_vm_size" {
  description = "VM SKU for AKS nodes (2x Standard_D2s_v3 = 4 vCPU, 16 GiB RAM total)."
  type        = string
  default     = "Standard_D2s_v3"
}

variable "os_disk_size_gb" {
  description = "Managed OS disk size in GB per node."
  type        = number
  default     = 50
}

variable "network_plugin" {
  description = "AKS CNI plugin ('azure' or 'kubenet')."
  type        = string
  default     = "azure"
}

variable "network_policy" {
  description = "Kubernetes NetworkPolicy engine ('azure' or 'calico') so Part 3 NetworkPolicies are enforced."
  type        = string
  default     = "azure"

  validation {
    condition     = contains(["azure", "calico"], var.network_policy)
    error_message = "network_policy must be 'azure' or 'calico'."
  }
}

variable "vnet_address_space" {
  description = "CIDR block for the AKS Virtual Network."
  type        = list(string)
  default     = ["10.10.0.0/16"]
}

variable "aks_subnet_prefix" {
  description = "CIDR block for the AKS node subnet."
  type        = list(string)
  default     = ["10.10.1.0/24"]
}

variable "service_cidr" {
  description = "Kubernetes service CIDR (must not overlap vnet_address_space)."
  type        = string
  default     = "10.20.0.0/16"
}

variable "dns_service_ip" {
  description = "Cluster DNS IP inside service_cidr."
  type        = string
  default     = "10.20.0.10"
}

variable "authorized_ip_ranges" {
  description = "Optional list of CIDR ranges allowed to reach the AKS API server (null keeps public access for student team/CI)."
  type        = list(string)
  default     = null
}

variable "argocd_namespace" {
  description = "Namespace where ArgoCD is installed."
  type        = string
  default     = "argocd"
}

variable "argocd_chart_version" {
  description = "ArgoCD Helm chart version from https://argoproj.github.io/argo-helm."
  type        = string
  default     = "7.7.10"
}

variable "apply_root_app" {
  description = "Keep false so Bootstrap restores Sealed Secrets key BEFORE applying argocd/root-app.yaml (ADR 0003)."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Common tags applied to Azure resources."
  type        = map(string)
  default = {
    project    = "devsecops-platform"
    managed_by = "terraform"
    part       = "part2"
  }
}
