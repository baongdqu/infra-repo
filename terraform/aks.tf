resource "azurerm_kubernetes_cluster" "main" {
  name                              = var.aks_cluster_name
  location                          = azurerm_resource_group.main.location
  resource_group_name               = azurerm_resource_group.main.name
  dns_prefix                        = var.dns_prefix
  kubernetes_version                = var.kubernetes_version
  sku_tier                          = "Free"
  role_based_access_control_enabled = true
  local_account_disabled            = false
  oidc_issuer_enabled               = true
  tags                              = var.tags

  default_node_pool {
    name                        = "system"
    node_count                  = var.node_count
    vm_size                     = var.node_vm_size
    os_disk_size_gb             = var.os_disk_size_gb
    vnet_subnet_id              = azurerm_subnet.aks.id
    temporary_name_for_rotation = "systemrot"
    tags                        = var.tags
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin    = var.network_plugin
    network_policy    = var.network_policy
    service_cidr      = var.service_cidr
    dns_service_ip    = var.dns_service_ip
    load_balancer_sku = "standard"
  }

  dynamic "api_server_access_profile" {
    for_each = var.authorized_ip_ranges != null ? [1] : []
    content {
      authorized_ip_ranges = var.authorized_ip_ranges
    }
  }

  depends_on = [
    azurerm_subnet_network_security_group_association.aks
  ]
}
