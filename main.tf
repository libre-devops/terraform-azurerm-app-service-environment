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

  # The identity each ASE gets from the azapi PATCH below. Unset means SystemAssigned; type "None"
  # means no PATCH, so the ASE's identity is left as it is.
  ase_identities = {
    for k, v in var.app_service_environments : k => {
      type         = v.identity == null ? "SystemAssigned" : v.identity.type
      identity_ids = v.identity == null ? [] : coalesce(v.identity.identity_ids, [])
    } if try(v.identity.type, "SystemAssigned") != "None"
  }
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

# The ASE's managed identity. The REST spec declares no identity on Microsoft.Web/hostingEnvironments
# and azurerm 5.16.0 has no identity block, but ARM accepts one (Learn's custom domain suffix ARM
# template sets it at 2022-03-01). So each ASE gets it from this azapi call. Why this resource
# (azapi 2.14.0 source):
#   - azapi_update_resource would lose it. It reads the ASE, merges the body, then keeps only the
#     properties its embedded schema knows before the PUT. That schema has no identity for
#     hostingEnvironments at any version, so identity is dropped without an error. No argument or
#     provider feature turns the filter off. It also always PUTs the whole ASE, a long-running
#     operation in the spec.
#   - azapi_resource_action sends the body as written, with the method given. A PATCH carrying only
#     identity is the lightest call. The spec lists PATCH (AppServiceEnvironments_Update) and does
#     not mark it long-running.
#   - What it loses: drift detection. The action never reads the ASE back, so an identity removed
#     outside Terraform does not show in a plan.
# azurerm updates an ASE by reading it into a model with no identity field and PUTting that model
# back, so any azurerm update may remove the identity. replace_triggered_by on the whole ASE instance
# runs the PATCH again after every ASE update or replacement, in the same apply.
# A full azapi module with the same interface is being built:
# libre-devops/terraform-azapi-app-service-environment.
resource "azapi_resource_action" "app_service_environment_identity" {
  for_each = local.ase_identities

  type        = "Microsoft.Web/hostingEnvironments@${var.app_service_environment_api_version}"
  resource_id = azurerm_app_service_environment_v3.this[each.key].id
  method      = "PATCH"

  # ARM spells the combined type without the space azurerm uses.
  body = {
    identity = merge(
      { type = replace(each.value.type, " ", "") },
      length(each.value.identity_ids) > 0 ? { userAssignedIdentities = { for id in each.value.identity_ids : id => {} } } : {},
    )
  }

  response_export_values = {
    principal_id = "identity.principalId"
  }

  lifecycle {
    replace_triggered_by = [azurerm_app_service_environment_v3.this[each.key]]
  }
}
