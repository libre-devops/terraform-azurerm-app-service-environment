policytest {
  targets = ["app_service_environment.policy.hcl"]
}

# What the module builds when only the required inputs are given.
resource "azurerm_app_service_environment_v3" "module_defaults" {
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = false
    cluster_setting              = [{ name = "InternalEncryption", value = "true" }]
  }
}

# Other settings may stand beside internal encryption.
resource "azurerm_app_service_environment_v3" "more_settings" {
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = false
    cluster_setting              = [{ name = "DisableTls1.0", value = "1" }, { name = "InternalEncryption", value = "true" }]
  }
}

# The provider's own default is an external environment.
resource "azurerm_app_service_environment_v3" "external" {
  expect_failure = true
  attrs = {
    internal_load_balancing_mode = "None"
    remote_debugging_enabled     = false
    cluster_setting              = [{ name = "InternalEncryption", value = "true" }]
  }
}

resource "azurerm_app_service_environment_v3" "no_cluster_settings" {
  expect_failure = true
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = false
    cluster_setting              = []
  }
}

resource "azurerm_app_service_environment_v3" "internal_encryption_left_out" {
  expect_failure = true
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = false
    cluster_setting              = [{ name = "LinuxFipsModeEnabled", value = "true" }]
  }
}

resource "azurerm_app_service_environment_v3" "internal_encryption_false" {
  expect_failure = true
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = false
    cluster_setting              = [{ name = "InternalEncryption", value = "false" }]
  }
}

resource "azurerm_app_service_environment_v3" "remote_debugging_on" {
  expect_failure = true
  attrs = {
    internal_load_balancing_mode = "Web, Publishing"
    remote_debugging_enabled     = true
    cluster_setting              = [{ name = "InternalEncryption", value = "true" }]
  }
}
