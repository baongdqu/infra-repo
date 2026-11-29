terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.116"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.16"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.33"
    }
  }

  # Partial remote backend config; initialized via scripts/backend-bootstrap and -backend-config=backend.hcl.
  # The state Resource Group & Storage Account live outside this Terraform root so `terraform destroy` never deletes state (ADR 0002).
  backend "azurerm" {}
}

provider "azurerm" {
  features {}
}

locals {
  aks_kube_config = {
    host                   = azurerm_kubernetes_cluster.main.kube_config[0].host
    client_certificate     = base64decode(azurerm_kubernetes_cluster.main.kube_config[0].client_certificate)
    client_key             = base64decode(azurerm_kubernetes_cluster.main.kube_config[0].client_key)
    cluster_ca_certificate = base64decode(azurerm_kubernetes_cluster.main.kube_config[0].cluster_ca_certificate)
  }
}

provider "helm" {
  kubernetes {
    host                   = local.aks_kube_config.host
    client_certificate     = local.aks_kube_config.client_certificate
    client_key             = local.aks_kube_config.client_key
    cluster_ca_certificate = local.aks_kube_config.cluster_ca_certificate
  }
}

provider "kubernetes" {
  host                   = local.aks_kube_config.host
  client_certificate     = local.aks_kube_config.client_certificate
  client_key             = local.aks_kube_config.client_key
  cluster_ca_certificate = local.aks_kube_config.cluster_ca_certificate
}
