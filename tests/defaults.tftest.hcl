# Plan-time tests for the module. The azurerm and azapi providers are mocked, so no credentials,
# no features block, and no cloud calls are needed:
#   terraform init -backend=false && terraform test

mock_provider "azurerm" {}

mock_provider "azapi" {}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001"

  app_service_environments = {
    "ase-ldo-uks-tst-001" = {
      subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
    }
  }
}

run "creates_internal_ase_by_default" {
  command = plan

  assert {
    condition     = azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].internal_load_balancing_mode == "Web, Publishing"
    error_message = "The ASE should default to the internal (ILB) load balancing mode."
  }

  assert {
    condition     = azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].zone_redundant == false
    error_message = "zone_redundant should default to false."
  }

  assert {
    condition     = azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].resource_group_name == "rg-ldo-uks-tst-001"
    error_message = "The resource group name should be parsed from resource_group_id."
  }

  assert {
    condition     = output.resource_group_name == "rg-ldo-uks-tst-001"
    error_message = "resource_group_name should be parsed from resource_group_id."
  }

  assert {
    condition = (
      length(azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].cluster_setting) == 1 &&
      anytrue([for s in azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].cluster_setting : s.name == "InternalEncryption" && s.value == "true"])
    )
    error_message = "Internal encryption should be on by default, and be the only cluster setting."
  }

  assert {
    condition     = keys(azapi_resource_action.app_service_environment_identity) == ["ase-ldo-uks-tst-001"]
    error_message = "The ASE should get the identity PATCH by default."
  }
}

run "internal_encryption_can_be_left_off" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id                   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        internal_encryption_enabled = false
      }
    }
  }

  assert {
    condition     = length(azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].cluster_setting) == 0
    error_message = "internal_encryption_enabled = false should leave the InternalEncryption setting out."
  }
}

run "caller_internal_encryption_setting_wins" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        cluster_settings = {
          "DisableTls1.0"      = "1"
          "InternalEncryption" = "false"
        }
      }
    }
  }

  assert {
    condition = (
      length(azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].cluster_setting) == 2 &&
      anytrue([for s in azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].cluster_setting : s.name == "InternalEncryption" && s.value == "false"])
    )
    error_message = "A caller's InternalEncryption cluster setting should win over the default."
  }
}

run "limits_only_the_delete_timeout" {
  command = plan

  assert {
    condition = alltrue([
      for ase in values(azurerm_app_service_environment_v3.this) :
      ase.timeouts.delete == "90m" &&
      ase.timeouts.create == null &&
      ase.timeouts.read == null &&
      ase.timeouts.update == null
    ])
    error_message = "Only the delete timeout should be set by default."
  }
}

run "can_use_provider_timeout_per_ase" {
  command = plan

  variables {
    app_service_environments = merge(var.app_service_environments, {
      "ase-ldo-uks-tst-002" = {
        subnet_id            = "${var.app_service_environments["ase-ldo-uks-tst-001"].subnet_id}-second"
        limit_delete_timeout = false
      }
    })
  }

  assert {
    condition = (
      azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-001"].timeouts.delete == "90m" &&
      azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-002"].timeouts == null
    )
    error_message = "Only the environment that opted out should omit the timeouts block."
  }
}

run "renders_cluster_settings_and_options" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-002" = {
        subnet_id                              = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        allow_new_private_endpoint_connections = true
        zone_redundant                         = true
        cluster_settings = {
          "DisableTls1.0"      = "1"
          "InternalEncryption" = "true"
        }
      }
    }
  }

  assert {
    condition     = length(azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-002"].cluster_setting) == 2
    error_message = "Cluster settings should be rendered from the map."
  }

  assert {
    condition     = azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-002"].zone_redundant == true
    error_message = "zone_redundant should pass through."
  }
}

run "renders_dedicated_hosts" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-003" = {
        subnet_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        dedicated_host_count = 2
      }
    }
  }

  assert {
    condition     = azurerm_app_service_environment_v3.this["ase-ldo-uks-tst-003"].dedicated_host_count == 2
    error_message = "dedicated_host_count should pass through."
  }
}

run "rejects_non_subnet_id" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001"
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_duplicate_subnets" {
  command = plan

  variables {
    app_service_environments = {
      "ase-one" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
      }
      "ase-two" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/SNET-ASE-VNET-LDO-UKS-TST-001"
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_invalid_load_balancing_mode" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        internal_load_balancing_mode = "Publishing"
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_invalid_dedicated_host_count" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        dedicated_host_count = 5
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_zone_redundant_dedicated_hosts" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        zone_redundant       = true
        dedicated_host_count = 2
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "warns_on_external_ase" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-004" = {
        subnet_id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase-vnet-ldo-uks-tst-001"
        internal_load_balancing_mode = "None"
      }
    }
  }

  expect_failures = [check.prefer_internal_load_balancing]
}
