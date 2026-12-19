# Plan-time tests for the ASE identity PATCH (azapi_resource_action), with both providers mocked.
# azurerm has no identity block for an ASE, so the module adds the identity with an azapi PATCH:
# SystemAssigned unless identity says otherwise.

mock_provider "azurerm" {}

mock_provider "azapi" {}

variables {
  resource_group_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001"

  app_service_environments = {
    "ase-ldo-uks-tst-001" = {
      subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
    }
    "ase-ldo-uks-tst-002" = {
      subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase2-vnet-ldo-uks-tst-001"
    }
  }
}

run "identity_unset_patches_system_assigned_on_every_ase" {
  command = plan

  assert {
    condition     = length(azapi_resource_action.app_service_environment_identity) == 2
    error_message = "Every ASE should get the identity PATCH when identity is unset."
  }

  assert {
    condition = alltrue([
      for p in values(azapi_resource_action.app_service_environment_identity) :
      p.body == { identity = { type = "SystemAssigned" } }
    ])
    error_message = "The default body should be exactly identity.type = SystemAssigned, with no userAssignedIdentities."
  }

  assert {
    condition     = azapi_resource_action.app_service_environment_identity["ase-ldo-uks-tst-001"].type == "Microsoft.Web/hostingEnvironments@2022-03-01"
    error_message = "The PATCH should target Microsoft.Web/hostingEnvironments at the default api-version."
  }

  # The design depends on this: a PATCH sends only identity, where a PUT would resend the whole ASE.
  assert {
    condition     = alltrue([for p in values(azapi_resource_action.app_service_environment_identity) : p.method == "PATCH"])
    error_message = "The identity call should be a PATCH."
  }
}

run "identity_none_adds_no_patch" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity  = { type = "None" }
      }
      "ase-ldo-uks-tst-002" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase2-vnet-ldo-uks-tst-001"
      }
    }
  }

  assert {
    condition     = keys(azapi_resource_action.app_service_environment_identity) == ["ase-ldo-uks-tst-002"]
    error_message = "Only the ASE without identity.type = None should get the PATCH."
  }

  assert {
    condition     = output.identity_principal_ids["ase-ldo-uks-tst-001"] == null
    error_message = "An ASE with identity.type = None should have a null principal id."
  }

  assert {
    condition     = length(azurerm_app_service_environment_v3.this) == 2
    error_message = "Opting out of the identity must not change which ASEs are created."
  }
}

run "identity_none_on_every_ase_adds_no_patch" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity  = { type = "None" }
      }
    }
  }

  assert {
    condition     = length(azapi_resource_action.app_service_environment_identity) == 0
    error_message = "No PATCH should plan when every ASE opts out."
  }
}

run "user_assigned_passes_through" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity = {
          type         = "UserAssigned"
          identity_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-ldo-uks-tst-001"]
        }
      }
    }
  }

  assert {
    condition = azapi_resource_action.app_service_environment_identity["ase-ldo-uks-tst-001"].body == {
      identity = {
        type = "UserAssigned"
        userAssignedIdentities = {
          "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-ldo-uks-tst-001" = {}
        }
      }
    }
    error_message = "A UserAssigned identity should pass through as identity.type and identity.userAssignedIdentities."
  }

  assert {
    condition     = output.identity_principal_ids["ase-ldo-uks-tst-001"] == null
    error_message = "A user-assigned-only ASE has no system identity, so its principal id should be null."
  }
}

run "system_and_user_assigned_uses_the_arm_spelling" {
  command = plan

  variables {
    app_service_environments = {
      "ase-ldo-uks-tst-001" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity = {
          type         = "SystemAssigned, UserAssigned"
          identity_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-ldo-uks-tst-001"]
        }
      }
    }
  }

  assert {
    condition     = azapi_resource_action.app_service_environment_identity["ase-ldo-uks-tst-001"].body.identity.type == "SystemAssigned,UserAssigned"
    error_message = "ARM spells the combined identity type without a space."
  }

  assert {
    condition     = length(azapi_resource_action.app_service_environment_identity["ase-ldo-uks-tst-001"].body.identity.userAssignedIdentities) == 1
    error_message = "The user-assigned identity should pass through alongside the system one."
  }
}

run "api_version_is_a_variable" {
  command = plan

  variables {
    app_service_environment_api_version = "2024-04-01"
  }

  assert {
    condition     = azapi_resource_action.app_service_environment_identity["ase-ldo-uks-tst-001"].type == "Microsoft.Web/hostingEnvironments@2024-04-01"
    error_message = "app_service_environment_api_version should set the PATCH's api-version."
  }
}

run "rejects_a_malformed_api_version" {
  command = plan

  variables {
    app_service_environment_api_version = "latest"
  }

  expect_failures = [var.app_service_environment_api_version]
}

run "rejects_an_unknown_identity_type" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity  = { type = "Managed" }
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_user_assigned_without_identity_ids" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity  = { type = "UserAssigned" }
      }
    }
  }

  expect_failures = [var.app_service_environments]
}

run "rejects_identity_ids_on_system_assigned" {
  command = plan

  variables {
    app_service_environments = {
      "bad" = {
        subnet_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.Network/virtualNetworks/vnet-ldo-uks-tst-001/subnets/snet-ase1-vnet-ldo-uks-tst-001"
        identity = {
          type         = "SystemAssigned"
          identity_ids = ["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-ldo-uks-tst-001/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-ldo-uks-tst-001"]
        }
      }
    }
  }

  expect_failures = [var.app_service_environments]
}
