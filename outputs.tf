output "app_service_environment_ids_zipmap" {
  description = "Map of ASE name to an object of its name and resource id, for easy composition."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => { name = v.name, id = v.id } }
}

output "app_service_environments" {
  description = "Map of ASE name to its useful attributes."
  value = {
    for k, v in azurerm_app_service_environment_v3.this : k => {
      id                           = v.id
      name                         = v.name
      location                     = v.location
      dns_suffix                   = v.dns_suffix
      pricing_tier                 = v.pricing_tier
      internal_load_balancing_mode = v.internal_load_balancing_mode
      zone_redundant               = v.zone_redundant
    }
  }
}

output "dns_suffixes" {
  description = "Map of ASE name to its DNS suffix (<name>.appserviceenvironment.net for an internal ASE)."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.dns_suffix }
}

output "external_inbound_ip_addresses" {
  description = "Map of ASE name to its external inbound IP addresses (external ASEs)."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.external_inbound_ip_addresses }
}

output "identity_principal_ids" {
  description = "Map of ASE name to the principal id of its system-assigned identity, as returned by the module's azapi identity PATCH (null where the ASE has no system-assigned identity, identity.type is None, or the response carried no identity)."
  value = { for k in keys(azurerm_app_service_environment_v3.this) : k => (
    strcontains(try(local.ase_identities[k].type, "None"), "SystemAssigned")
    ? try(azapi_resource_action.app_service_environment_identity[k].output.principal_id, null)
    : null
  ) }
}

output "ids" {
  description = "Map of ASE name to resource id."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.id }
}

output "inbound_network_dependencies" {
  description = "Map of ASE name to its inbound network dependencies (description, addresses, ports), for building NSG rules."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.inbound_network_dependencies }
}

output "internal_inbound_ip_addresses" {
  description = "Map of ASE name to its internal (ILB) inbound IP addresses; point the private DNS zone records here."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.internal_inbound_ip_addresses }
}

output "ip_ssl_address_counts" {
  description = "Map of ASE name to the number of IP SSL addresses reserved for it."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.ip_ssl_address_count }
}

output "linux_outbound_ip_addresses" {
  description = "Map of ASE name to the outbound IP addresses of its Linux workers."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.linux_outbound_ip_addresses }
}

output "locations" {
  description = "Map of ASE name to the region it landed in (derived from the subnet's virtual network)."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.location }
}

output "pricing_tiers" {
  description = "Map of ASE name to its pricing tier (Isolated v2)."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.pricing_tier }
}

output "resource_group_name" {
  description = "Resource group name parsed from resource_group_id."
  value       = local.resource_group_name
}

output "subscription_id" {
  description = "Subscription id parsed from resource_group_id."
  value       = local.rg.subscription_id
}

output "windows_outbound_ip_addresses" {
  description = "Map of ASE name to the outbound IP addresses of its Windows workers."
  value       = { for k, v in azurerm_app_service_environment_v3.this : k => v.windows_outbound_ip_addresses }
}
