variable "app_service_environments" {
  description = <<-EOT
    App Service Environment v3 instances to create, keyed by ASE name. Each needs a subnet_id
    delegated to Microsoft.Web/hostingEnvironments (a /24 is recommended); one ASE per subnet, and
    the subnet cannot host anything else. The ASE's region comes from the subnet's virtual network.

    Secure defaults: internal_load_balancing_mode "Web, Publishing" (an internal ASE on an ILB;
    consumers wire the <ase>.appserviceenvironment.net private DNS zone to the internal inbound IP,
    as the complete example shows). Set it to "None" for an external, internet-facing ASE.
    cluster_settings is a map of setting name to value (for example DisableTls1.0 = "1").
    Internal encryption is on by default: the module adds InternalEncryption = "true", which
    encrypts traffic between the front ends and workers, the pagefile and the worker disks. Set
    internal_encryption_enabled = false to leave it out; an InternalEncryption entry in
    cluster_settings wins over both. Turning it on for an existing ASE leaves the ASE unstable for
    hours (see the README's upgrade notes). zone_redundant spreads the ASE across
    availability zones (create-time only); dedicated_host_count deploys onto dedicated hosts (2, and
    incompatible with zone redundancy). Changing subnet_id, zone_redundant, or dedicated_host_count
    forces a new ASE, which is hours of churn: get them right first.

    Terraform waits up to 90 minutes for each ASE deletion. Set limit_delete_timeout = false
    to use the provider default. A timeout does not cancel the Azure operation.
  EOT
  type = map(object({
    subnet_id                              = string
    internal_load_balancing_mode           = optional(string, "Web, Publishing")
    allow_new_private_endpoint_connections = optional(bool, false)
    dedicated_host_count                   = optional(number)
    zone_redundant                         = optional(bool, false)
    remote_debugging_enabled               = optional(bool, false)
    cluster_settings                       = optional(map(string), {})
    limit_delete_timeout                   = optional(bool, true)
    internal_encryption_enabled            = optional(bool, true)
  }))
  default = {}

  validation {
    condition     = alltrue([for v in values(var.app_service_environments) : try(provider::azurerm::parse_resource_id(v.subnet_id).resource_type, "") == "subnets"])
    error_message = "Each subnet_id must be a subnet id of the form /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>/subnets/<name>."
  }

  validation {
    condition     = length(values(var.app_service_environments)) == length(distinct([for v in values(var.app_service_environments) : lower(v.subnet_id)]))
    error_message = "Two or more environments target the same subnet. Azure allows one ASE per delegated subnet."
  }

  validation {
    condition     = alltrue([for v in values(var.app_service_environments) : contains(["None", "Web, Publishing"], v.internal_load_balancing_mode)])
    error_message = "internal_load_balancing_mode must be \"Web, Publishing\" (internal ASE) or \"None\" (external ASE)."
  }

  validation {
    condition     = alltrue([for v in values(var.app_service_environments) : v.dedicated_host_count == null ? true : v.dedicated_host_count == 2])
    error_message = "dedicated_host_count must be 2 when set (the only host count Azure supports)."
  }

  validation {
    condition     = alltrue([for v in values(var.app_service_environments) : !(v.zone_redundant && v.dedicated_host_count != null)])
    error_message = "zone_redundant and dedicated_host_count are mutually exclusive on an ASEv3."
  }
}

variable "resource_group_id" {
  description = "Resource id of the resource group to create the environments in. The name and subscription are parsed from it (pass the rg module's ids output)."
  type        = string

  validation {
    condition     = try(provider::azurerm::parse_resource_id(var.resource_group_id).resource_type, "") == "resourceGroups"
    error_message = "resource_group_id must be a resource group id of the form /subscriptions/<sub>/resourceGroups/<name>."
  }
}

variable "tags" {
  description = "Tags applied to the environments."
  type        = map(string)
  default     = {}
}
