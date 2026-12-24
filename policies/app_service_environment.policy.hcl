# The secure defaults of this module's App Service Environments. In an HCP Terraform or Terraform
# Enterprise policy set they check every azurerm_app_service_environment_v3 in a plan, whichever
# module or resource block it comes from.
policy {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}

resource_policy "azurerm_app_service_environment_v3" "internal_load_balancer" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.internal_load_balancing_mode == "Web, Publishing"
    error_message = "Set internal_load_balancing_mode to 'Web, Publishing', so that the apps answer on a private address and not on a public one. Changing it replaces the environment. Ignore this if the environment is public on purpose."
  }
}

resource_policy "azurerm_app_service_environment_v3" "internal_encryption_on" {
  enforcement_level = "advisory"

  # With no cluster_setting block, Terraform reads the list from Azure, so this is judged after the apply.
  enforce {
    condition     = core::anytrue([for setting in attrs.cluster_setting : setting.name == "InternalEncryption" && setting.value == "true"])
    error_message = "Add a cluster_setting with the name InternalEncryption and the value true (internal_encryption_enabled in the Libre DevOps module), so that traffic between front ends and workers, the pagefile and the worker disks are encrypted. Ignore this if throughput matters more. Divert the traffic of an environment in use first, because the change makes it unstable for some hours."
  }
}

resource_policy "azurerm_app_service_environment_v3" "remote_debugging_off" {
  enforcement_level = "advisory"

  enforce {
    condition     = attrs.remote_debugging_enabled == false
    error_message = "Set remote_debugging_enabled to false, so that no debugger can connect to the apps in the environment. Ignore this while somebody is debugging an app."
  }
}
