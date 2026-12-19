# App Service Environment v3 instances keyed by name. v3 is the ONLY supported generation: ASEv1/v2
# retired in August 2024 and azurerm 4.0 removed their resource. The ASE takes its region from
# the delegated subnet's virtual network, so there is no location argument. The resource group is
# passed by id and parsed. An ASEv3 is a large, slow, billable resource: creation takes hours and an
# empty environment still bills at roughly one Windows I1v2 instance, so treat every instance as a
# deliberate decision (the CI self-test gates the live apply behind an explicit input for the same
# reason).
locals {
  rg                  = provider::azurerm::parse_resource_id(var.resource_group_id)
  resource_group_name = local.rg.resource_group_name
}

resource "azurerm_app_service_environment_v3" "this" {
  for_each = var.app_service_environments

  resource_group_name = local.resource_group_name
  tags                = var.tags

  name      = each.key
  subnet_id = each.value.subnet_id

  internal_load_balancing_mode           = each.value.internal_load_balancing_mode
  allow_new_private_endpoint_connections = each.value.allow_new_private_endpoint_connections
  dedicated_host_count                   = each.value.dedicated_host_count
  remote_debugging_enabled               = each.value.remote_debugging_enabled

  # The provider marks zone_redundant as conflicting with dedicated_host_count on PRESENCE, not
  # value: even an explicit false trips it. Omit it entirely whenever dedicated hosts are used
  # (the variable validation already blocks the truly contradictory combination).
  zone_redundant = each.value.dedicated_host_count == null ? each.value.zone_redundant : null

  # Bound a stalled delete poll without changing the other provider timeouts.
  dynamic "timeouts" {
    for_each = each.value.limit_delete_timeout ? [true] : []
    content {
      delete = "90m"
    }
  }

  # Internal encryption on by default (Learn: it "encrypts internal network traffic in your App
  # Service Environment between the front ends and workers, encrypts the pagefile and also encrypts
  # the worker disks"). internal_encryption_enabled = false leaves it out, and the caller's own
  # cluster_settings win over the default.
  dynamic "cluster_setting" {
    for_each = merge(
      each.value.internal_encryption_enabled ? { InternalEncryption = "true" } : {},
      each.value.cluster_settings,
    )
    content {
      name  = cluster_setting.key
      value = cluster_setting.value
    }
  }
}
