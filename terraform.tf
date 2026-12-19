terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # Only for the ASE identity PATCH: azurerm has no identity block for App Service Environments
    # (see main.tf).
    azapi = {
      source  = "azure/azapi"
      version = ">= 2.0.0, < 3.0.0"
    }
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}
