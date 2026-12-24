<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure App Service Environment

Creates App Service Environment v3 instances on delegated subnets, internal (ILB) by default.

[![CI](https://github.com/libre-devops/terraform-azurerm-app-service-environment/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azurerm-app-service-environment/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azurerm-app-service-environment?sort=semver&label=release)](https://github.com/libre-devops/terraform-azurerm-app-service-environment/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azurerm-app-service-environment)](./LICENSE)

---

## Overview

App Service Environment **v3** instances keyed by name (v1/v2 retired in August 2024 and their
resource left azurerm in 4.0). Each ASE needs a dedicated subnet delegated to
`Microsoft.Web/hostingEnvironments` (a /24 is recommended, one ASE per subnet), and takes its region
from that subnet's virtual network, so there is no `location` input. Covers the full
`azurerm_app_service_environment_v3` surface: load balancing mode, cluster settings (as a map, for
example `DisableTls1.0 = "1"`), zone redundancy, dedicated hosts, private endpoint admission, and
remote debugging. The resource group is passed by id.

Secure by default: `internal_load_balancing_mode = "Web, Publishing"`, an **internal ASE on an ILB**
with no public inbound. An internal ASE is only reachable by name once
`<ase>.appserviceenvironment.net` resolves to its internal inbound IP inside the vnet; the complete
example wires that with the `private-dns-zone` and `private-dns-records` modules. A check block warns
when an environment is made external (`"None"`). Internal encryption is on by default, and every ASE
gets a system-assigned managed identity through an azapi `PATCH` (see below).

> **Cost and time.** Creation and deletion times vary. Allow several hours for a new ASE. An empty
> environment bills at roughly one Windows I1v2 instance until destroyed. `zone_redundant` and
> `dedicated_host_count` multiply cost and force replacement when changed, as does `subnet_id`: get
> them right before the first apply. The CI self-test therefore only **plans** on a plain dispatch;
> the live apply-and-destroy runs only when dispatched with `run-live-ase=true`, and the destroy is a
> separate job with its own time budget so a long apply can never squeeze the teardown out of the
> run.

## Usage

```hcl
module "app_service_environment" {
  source  = "libre-devops/app-service-environment/azurerm"
  version = "~> 5.0"

  resource_group_id = module.rg.ids["rg-ldo-uks-prd-001"]
  tags              = module.tags.tags

  app_service_environments = {
    "ase-ldo-uks-prd-001" = {
      subnet_id = module.network.subnet_ids["snet-ase-vnet-ldo-uks-prd-001"]
      cluster_settings = {
        "DisableTls1.0" = "1"
      }
    }
  }
}
```

## Internal encryption

Every ASE gets the `InternalEncryption = "true"` cluster setting by default. Microsoft Learn:
it "encrypts internal network traffic in your App Service Environment between the front ends and
workers, encrypts the pagefile and also encrypts the worker disks". Azure leaves it off by default
for throughput, and Learn notes "there can be an effect to your system performance".

Set `internal_encryption_enabled = false` on an environment to leave the setting out. An
`InternalEncryption` entry in `cluster_settings` wins over both, so
`cluster_settings = { InternalEncryption = "false" }` also works.

Turning it on for an ASE that already exists is not quick. Learn: the ASE "is in an unstable
state until the change is fully propagated", which "can take a few hours to complete", and it
recommends against enabling it on an ASE in use. Choose before the ASE is created where you can.

## Delete timeout

By default, Terraform waits up to 90 minutes for each ASE deletion. This limits the delay when
polling stalls. Create, read and update timeouts stay unchanged.

Why it stalls, from provider debug logs in UK South on 19 December 2026: azurerm 5.16.0 deletes
the ASE, gets HTTP 202 with a `Location` header pointing at
`.../hostingEnvironments/<ase>/operations/<id>`, and polls that URL every 20 seconds. The
operation URL is a child of the ASE. If Azure finishes the delete and removes the ASE before that
URL has answered HTTP 200, every later poll answers HTTP 404 `ResourceNotFound` for the ASE, and
the provider's poller treats a 404 as still in progress, so it keeps polling until the delete
timeout. It is a race:

| Run | Operation URL responses | Result |
|---|---|---|
| 18 December | Not logged | Azure reported the delete done after 8 minutes 36 seconds; the provider was still polling after 153 minutes. |
| 19 December, second run | HTTP 202 23 times, then HTTP 200 with an empty body | Finished in 8 minutes 21 seconds. |
| 19 December, third run | HTTP 202 for about 7 minutes, then HTTP 404 `ResourceNotFound` from then on | The ASE was gone (a GET on it answered 404); the provider kept polling. |

When it happens, interrupt Terraform once (Ctrl+C) and run `terraform destroy` again: the refresh
finds the ASE gone, drops it from state, and the rest of the destroy carries on. The 90 minute
limit makes the same thing happen on its own, sooner than the provider's six hours.
**To avoid it, use
[`terraform-azapi-app-service-environment`](https://github.com/libre-devops/terraform-azapi-app-service-environment).**
It has the same interface, and azapi's poller treats the 404 as the end of the delete, so the
destroy finishes about 20 seconds after the ASE goes. Moving to it is a source change; see its
README.

Set `limit_delete_timeout = false` on an environment to use the provider's delete timeout
(six hours in azurerm 5.16.0). Choose this before creating the ASE.

A timeout stops Terraform waiting. Azure may still be deleting the environment. Check the
Azure Activity Log for the delete result and confirm the ASE is gone before running
`terraform destroy` again to refresh state and finish removing dependent infrastructure.

## Identity

Every ASE gets a system-assigned managed identity by default. An ASE uses its identity to read the
certificate for a custom domain suffix from Key Vault, for example.

**Why a patch.** The Azure REST spec declares no `identity` on `Microsoft.Web/hostingEnvironments`
(2022-03-01, 2024-04-01 and 2026-09-01 checked), so azapi's embedded schema, built from the spec,
has none (azapi 2.14.0: every version from 2015-08-01 to 2025-03-01), and azurerm 5.16.0's
`azurerm_app_service_environment_v3` has no `identity` block. ARM accepts one all
the same: the ARM template in Learn's
[Custom domain suffix for App Service Environments](https://learn.microsoft.com/azure/app-service/environment/how-to-custom-domain-suffix)
sets `"identity": { "type": "SystemAssigned" }` (or `UserAssigned` with `userAssignedIdentities`) at
api-version 2022-03-01, and the portal has an Identity page for an ASE. So the module keeps the
azurerm ASE and adds the identity with one `azapi_resource_action` per ASE that sends a `PATCH`
whose body holds only `identity`.

**Why `azapi_resource_action` with `PATCH`.** From the azapi 2.14.0 source:

- `azapi_update_resource` would lose the identity. It reads the resource, merges the body into it,
  then keeps only the properties its embedded schema knows before sending it. That schema has no
  `identity` for hostingEnvironments at any version, so `identity` is dropped without an error. No
  argument or provider feature turns the filter off. Only an api-version missing from azapi's
  embedded index skips it, and a later azapi release that adds that version would bring the filter
  back without warning.
- `azapi_update_resource` always sends a `PUT` of the whole resource. The spec marks the ASE `PUT`
  as long-running; it does not mark the `PATCH` (`AppServiceEnvironments_Update`) so.
- `azapi_resource_action` sends the body as written, with the method given, so a `PATCH` of only
  `identity` is the lightest call that can work.
- What it loses is drift detection. The action never reads the ASE back, so a plan does not show an
  identity removed outside Terraform. To put it back, run `terraform apply` with
  `-replace='module.<name>.azapi_resource_action.app_service_environment_identity["<ase name>"]'`.

**azurerm updates.** azurerm 5.16.0 updates an ASE by reading it into its SDK model
(`web/2023-01-01`), which has no identity field, changing the arguments that changed, and `PUT`ting
that model back, so the identity is not in that `PUT`. Whether ARM then removes the identity is not
yet known. The module does not rely on either answer: `replace_triggered_by` on the whole ASE
instance replaces the `PATCH` whenever the ASE is updated or replaced, so it runs again in the same
apply, after the azurerm update. azurerm never reads the identity, so its plans never try to remove
it. If ARM does remove it on the azurerm `PUT`, a system-assigned identity comes back with a new
principal id after each ASE update, and role assignments to the old one stop working. A
user-assigned identity keeps its principal id, so prefer one for anything granted access (Key Vault
for a custom domain suffix, say) until a live run settles this.

**Inputs and outputs.**

- `identity` unset on an ASE means `SystemAssigned`. `{ type = "None" }` means no `PATCH` for that
  ASE. `UserAssigned` and `"SystemAssigned, UserAssigned"` take `identity_ids` and pass through as
  `identity.type` (ARM spells the combined type without the space) and
  `identity.userAssignedIdentities`.
- `identity_principal_ids` maps each ASE to its system-assigned principal id, read from the `PATCH`
  response (null where it has none).
- `app_service_environment_api_version` sets the `PATCH`'s api-version. The default, `2022-03-01`, is
  the version Learn's template uses with an identity, and the spec lists the `PATCH` for it.
  `azapi_resource_action` has no `schema_validation_enabled` attribute and does not check the body
  against azapi's schema, so there is no switch for it.
- The module now needs the `azure/azapi` provider (`>= 2.0.0, < 3.0.0`). Terraform installs it on
  `init`. It reads the same `ARM_*` environment variables and Azure CLI login as azurerm, so a
  `provider "azapi" {}` block is only needed to set options such as `use_oidc` explicitly.

**Ordering.** Every output that hands the ASE on (`ids`, `app_service_environments` and the rest)
waits for the identity `PATCH`. An App Service plan create that overlaps a write on its ASE can time
out at the gateway and leave a plan that stays in "Creating" with no worker, so a plan that takes
the ASE id from this module starts only after the `PATCH` has finished.

**Opting out later.** The action does nothing on destroy. Setting `{ type = "None" }` on an ASE that
already has the identity stops the module managing it but leaves the identity on the ASE; remove it
in Azure if it must go. ARM's identity contract lets a `PATCH` merge `userAssignedIdentities` rather
than replace them, so an id dropped from `identity_ids` may stay attached; detach it in Azure.

**Not yet proven live.** This has only been tested with mocked plans. A live run will confirm that
ARM accepts `identity` on the ASE `PATCH` (Learn's evidence is a template deployment, which sends a
`PUT`), that the response carries `identity.principalId` (otherwise `identity_principal_ids` is
null), how long the call takes (azapi's default action timeout is 30 minutes), and whether an
azurerm update removes the identity. If ARM refuses or ignores `identity` on a `PATCH`, the fallback
is a `PUT` of the whole ASE with the identity, as Learn's template does.

A full azapi version of this module, with the same interface, is being built as the sister module
`libre-devops/terraform-azapi-app-service-environment`.

## Upgrading from 5.0.1

**Internal encryption turns on for existing ASEs.** An ASE created with 5.0.1 that does not set
`InternalEncryption` in `cluster_settings` gets `InternalEncryption = "true"` on the next apply,
as an in-place update. Learn says the ASE is then unstable for a few hours while the change
propagates, and recommends diverting traffic to another environment first. For an ASE in use, set
`internal_encryption_enabled = false` before you upgrade, then turn it on in a maintenance window.

Existing ASEs keep the delete timeout saved in Terraform state. With azurerm 5.16.0, changing
only the timeout gives a plan with no changes. This applies both when adopting the new default
and when opting out. The next successful apply that creates or updates the ASE records the
configured timeout. A normal update, including a tag change, can resubmit both the ASE and its
networking configuration to Azure. There is no need to force an update or replace the ASE.

**Every ASE gets a system-assigned identity.**

- Run `terraform init -upgrade`. The module now requires the `azure/azapi` provider as well as
  azurerm, so the lock file gains it.
- The next plan shows one `azapi_resource_action.app_service_environment_identity` to create per
  ASE. The `PATCH` updates the ASE in place; it is not replaced. In the same apply the `PATCH` runs
  after any ASE update, including the internal encryption change above; if Azure refuses it while
  the ASE is still updating, run the apply again later.
- To keep an ASE without one, set `identity = { type = "None" }` on it before applying.

## Upgrading from 4.x

Version 5 of this module requires azurerm `>= 5.0.0, < 6.0.0`. azurerm 5 changed nothing in
`azurerm_app_service_environment_v3`, so the inputs are the same and a 4.x call works unchanged.
azurerm 5 can now check an ASE against Azure's preflight validation at plan time, but only when
the calling stack opts in with `features { enhanced_validation { preflight_enabled = true } }`.

azurerm 5 registers no resource providers by default. The module's resource needs `Microsoft.Web`,
and the delegated subnet's network `Microsoft.Network`; list them in the provider's
`resource_providers_to_register`, as the examples do.

## Examples

- [`examples/minimal`](./examples/minimal) - a delegated /24 subnet (subnet-calculator and network
  modules) and one internal ASE with the secure defaults.
- [`examples/complete`](./examples/complete) - an internal ASE with hardening cluster settings and
  private endpoint admission, plus the `<ase>.appserviceenvironment.net` private DNS zone, vnet link,
  and apex/wildcard/scm records that make an internal ASE resolvable. Zone redundancy and dedicated
  hosts are covered by the mocked tests rather than applied live (both multiply cost and force
  replacement).

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `internal_load_balancer` | `azurerm_app_service_environment_v3` | Set `internal_load_balancing_mode` to 'Web, Publishing', so that the apps answer on a private address and not on a public one. Changing it replaces the environment. Ignore this if the environment is public on purpose. |
| `internal_encryption_on` | `azurerm_app_service_environment_v3` | Add a `cluster_setting` with the name InternalEncryption and the value true (`internal_encryption_enabled` in the Libre DevOps module), so that traffic between front ends and workers, the pagefile and the worker disks are encrypted. Ignore this if throughput matters more. Divert the traffic of an environment in use first, because the change makes it unstable for some hours. |
| `remote_debugging_off` | `azurerm_app_service_environment_v3` | Set `remote_debugging_enabled` to false, so that no debugger can connect to the apps in the environment. Ignore this while somebody is debugging an app. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just plan`, `just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform
policies and their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy recipes mirror
the action, including the storage firewall dance; `just e2e` applies an example then always
destroys it, defaulting to `minimal`, so nothing is left running; remember an ASE apply is hours,
not minutes). Releasing is also `just`: `just increment-release [patch|minor|major]` bumps, tags,
and publishes a GitHub release, and the Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Where the finding is out of this module's
scope, point the justification at the Libre DevOps module that does address it (for example the
private-endpoint module). Both the file and this table are reviewed in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_azapi"></a> [azapi](#requirement\_azapi) | >= 2.0.0, < 3.0.0 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 5.0.0, < 6.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azapi"></a> [azapi](#provider\_azapi) | >= 2.0.0, < 3.0.0 |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | >= 5.0.0, < 6.0.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [azapi_resource_action.app_service_environment_identity](https://registry.terraform.io/providers/azure/azapi/latest/docs/resources/resource_action) | resource |
| [azurerm_app_service_environment_v3.this](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/app_service_environment_v3) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_app_service_environment_api_version"></a> [app\_service\_environment\_api\_version](#input\_app\_service\_environment\_api\_version) | API version of Microsoft.Web/hostingEnvironments for the azapi PATCH that sets each ASE's<br/>managed identity (azurerm has no identity block for an ASE, see the README). The default,<br/>2022-03-01, is the version Microsoft Learn's custom domain suffix ARM template uses with an<br/>identity, and the REST spec lists the PATCH operation for it. The PATCH is an<br/>azapi\_resource\_action, which sends the body without checking it against azapi's embedded<br/>schema, so there is no schema\_validation\_enabled switch; ARM checks the body. | `string` | `"2022-03-01"` | no |
| <a name="input_app_service_environments"></a> [app\_service\_environments](#input\_app\_service\_environments) | App Service Environment v3 instances to create, keyed by ASE name. Each needs a subnet\_id<br/>delegated to Microsoft.Web/hostingEnvironments (a /24 is recommended); one ASE per subnet, and<br/>the subnet cannot host anything else. The ASE's region comes from the subnet's virtual network.<br/><br/>Secure defaults: internal\_load\_balancing\_mode "Web, Publishing" (an internal ASE on an ILB;<br/>consumers wire the <ase>.appserviceenvironment.net private DNS zone to the internal inbound IP,<br/>as the complete example shows). Set it to "None" for an external, internet-facing ASE.<br/>cluster\_settings is a map of setting name to value (for example DisableTls1.0 = "1").<br/>Internal encryption is on by default: the module adds InternalEncryption = "true", which<br/>encrypts traffic between the front ends and workers, the pagefile and the worker disks. Set<br/>internal\_encryption\_enabled = false to leave it out; an InternalEncryption entry in<br/>cluster\_settings wins over both. Turning it on for an existing ASE leaves the ASE unstable for<br/>hours (see the README's upgrade notes). zone\_redundant spreads the ASE across<br/>availability zones (create-time only); dedicated\_host\_count deploys onto dedicated hosts (2, and<br/>incompatible with zone redundancy). Changing subnet\_id, zone\_redundant, or dedicated\_host\_count<br/>forces a new ASE, which is hours of churn: get them right first.<br/><br/>Terraform waits up to 90 minutes for each ASE deletion. Set limit\_delete\_timeout = false<br/>to use the provider default. A timeout does not cancel the Azure operation.<br/><br/>identity: unset means SystemAssigned; type "None" leaves the ASE's identity alone (no PATCH);<br/>UserAssigned and "SystemAssigned, UserAssigned" take identity\_ids. azurerm cannot set it, so<br/>the module adds it with an azapi PATCH after the ASE is created or updated (see the README). | <pre>map(object({<br/>    subnet_id                              = string<br/>    internal_load_balancing_mode           = optional(string, "Web, Publishing")<br/>    allow_new_private_endpoint_connections = optional(bool, false)<br/>    dedicated_host_count                   = optional(number)<br/>    zone_redundant                         = optional(bool, false)<br/>    remote_debugging_enabled               = optional(bool, false)<br/>    cluster_settings                       = optional(map(string), {})<br/>    limit_delete_timeout                   = optional(bool, true)<br/>    internal_encryption_enabled            = optional(bool, true)<br/><br/>    # Identity. Unset means SystemAssigned; type "None" means no PATCH.<br/>    identity = optional(object({<br/>      type         = string<br/>      identity_ids = optional(list(string))<br/>    }))<br/>  }))</pre> | `{}` | no |
| <a name="input_resource_group_id"></a> [resource\_group\_id](#input\_resource\_group\_id) | Resource id of the resource group to create the environments in. The name and subscription are parsed from it (pass the rg module's ids output). | `string` | n/a | yes |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags applied to the environments. | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_app_service_environment_ids_zipmap"></a> [app\_service\_environment\_ids\_zipmap](#output\_app\_service\_environment\_ids\_zipmap) | Map of ASE name to an object of its name and resource id, for easy composition. |
| <a name="output_app_service_environments"></a> [app\_service\_environments](#output\_app\_service\_environments) | Map of ASE name to its useful attributes. |
| <a name="output_dns_suffixes"></a> [dns\_suffixes](#output\_dns\_suffixes) | Map of ASE name to its DNS suffix (<name>.appserviceenvironment.net for an internal ASE). |
| <a name="output_external_inbound_ip_addresses"></a> [external\_inbound\_ip\_addresses](#output\_external\_inbound\_ip\_addresses) | Map of ASE name to its external inbound IP addresses (external ASEs). |
| <a name="output_identity_principal_ids"></a> [identity\_principal\_ids](#output\_identity\_principal\_ids) | Map of ASE name to the principal id of its system-assigned identity, as returned by the module's azapi identity PATCH (null where the ASE has no system-assigned identity, identity.type is None, or the response carried no identity). |
| <a name="output_ids"></a> [ids](#output\_ids) | Map of ASE name to resource id. |
| <a name="output_inbound_network_dependencies"></a> [inbound\_network\_dependencies](#output\_inbound\_network\_dependencies) | Map of ASE name to its inbound network dependencies (description, addresses, ports), for building NSG rules. |
| <a name="output_internal_inbound_ip_addresses"></a> [internal\_inbound\_ip\_addresses](#output\_internal\_inbound\_ip\_addresses) | Map of ASE name to its internal (ILB) inbound IP addresses; point the private DNS zone records here. |
| <a name="output_ip_ssl_address_counts"></a> [ip\_ssl\_address\_counts](#output\_ip\_ssl\_address\_counts) | Map of ASE name to the number of IP SSL addresses reserved for it. |
| <a name="output_linux_outbound_ip_addresses"></a> [linux\_outbound\_ip\_addresses](#output\_linux\_outbound\_ip\_addresses) | Map of ASE name to the outbound IP addresses of its Linux workers. |
| <a name="output_locations"></a> [locations](#output\_locations) | Map of ASE name to the region it landed in (derived from the subnet's virtual network). |
| <a name="output_pricing_tiers"></a> [pricing\_tiers](#output\_pricing\_tiers) | Map of ASE name to its pricing tier (Isolated v2). |
| <a name="output_resource_group_name"></a> [resource\_group\_name](#output\_resource\_group\_name) | Resource group name parsed from resource\_group\_id. |
| <a name="output_subscription_id"></a> [subscription\_id](#output\_subscription\_id) | Subscription id parsed from resource\_group\_id. |
| <a name="output_windows_outbound_ip_addresses"></a> [windows\_outbound\_ip\_addresses](#output\_windows\_outbound\_ip\_addresses) | Map of ASE name to the outbound IP addresses of its Windows workers. |
<!-- END_TF_DOCS -->
