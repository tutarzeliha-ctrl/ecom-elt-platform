# infra/azure (v0.8): the same least-privilege pattern on Azure

Storage (ADLS Gen2), a user-assigned managed identity and Key Vault, all in Terraform.
The application's identity gets one data role per service, each on the narrowest scope:

| Service | Allowed | Refused |
|---|---|---|
| Storage | write to the `raw` container | the `restricted` container |
| Key Vault | read the `app-db-password` secret | the `admin-api-key` secret |

`verify_access.ps1` checks this with the identity itself, from a short-lived container.
Since v0.8.1, GitHub Actions checks it too, on every change to `main`, signed in as the same identity with no stored secret (see Keyless CI below).

## Results (27–28 Dec 2026)

| Step | Result | Time |
|---|---|---|
| `terraform plan` | 12 to add, 0 to change, 0 to destroy | |
| `terraform apply tfplan` | 12 added | 06:01 (includes a 90 s wait for a role to propagate) |
| `verify_access.ps1` | 4 of 4 as expected | |
| `terraform destroy` | 12 destroyed, no errors | 04:36 (includes reading the plan and typing `yes`) |
| rebuild: `plan`, then `apply tfplan` with `key_vault_name = kv-ecomelt-az02` | 12 to add; 12 added | 06:11 |
| `verify_access.ps1` on the rebuilt platform | 4 of 4 as expected | |

`verify_access.ps1` output, same on both runs:

| Test | Expected | Output |
|---|---|---|
| T1 write to `raw` | allowed | `Finished 100%`, `EXIT=0` |
| T2 list `restricted` | refused | "You do not have the required permissions needed to perform this operation.", `EXIT=1` |
| T3 read `app-db-password` | allowed | `app-db-password`, `EXIT=0` |
| T4 read `admin-api-key` | refused | `(Forbidden)`, inner code `ForbiddenByRbac`, `Assignment: (not found)`, `EXIT=1` |

The caller in T4's error is the identity Terraform created: `oid=00d55848-…` on the first build and `oid=2873d246-…` after the rebuild, each equal to that run's `identity_principal_id` output.

After `destroy`, the vault was in soft delete, not gone: `az keyvault list-deleted` listed `kv-ecomelt-az01` with a scheduled purge date 7 days later. That is why the rebuild used a new name.

Not checked: T2 reports the CLI's permission message; the HTTP status line itself was not captured in these runs. On the hand-built version of this setup, the same refusal returned `AuthorizationPermissionMismatch`, which Azure Storage sends as HTTP 403.

## Keyless CI (v0.8.1)

`.github/workflows/azure-access-check.yml` signs in as the application's managed identity with GitHub's short-lived OIDC token. A federated credential on the identity trusts one subject only: `repo:tutarzeliha-ctrl@233605818/ecom-elt-platform@1485171913:ref:refs/heads/main`. GitHub puts the owner's and repository's immutable IDs into this repository's subject, so the plain `owner/name` form was refused on the first run (AADSTS700213) and the credential now uses the form the token presents. No client secret or key is stored in GitHub; the four repository variables it reads (client ID, tenant ID, storage account, vault name) are identifiers, not secrets.

The job runs the same four checks as `verify_access.ps1`, directly on the GitHub runner, and fails the build if any result changes. A refusal passes only with the expected reason (`required permissions` for storage, `ForbiddenByRbac` for Key Vault), so a typo in a name, which also fails but with "not found", does not count as a pass.

Why the application identity and not a separate deploy identity: this job does not deploy, it checks access. Running it as the application means CI has exactly the application's two roles and proves them on every run.

Results, first three runs on `main` (Dec 29, 2026):

| Run | Stopped at | Cause | Fix |
|---|---|---|---|
| #1 | Sign-in | AADSTS700213: the token's subject carries owner and repository IDs, the credential did not | Subject changed to the form the token presents (PR #15) |
| #2 | T2, unreported | GitHub runs `shell: bash` as `bash -e -o pipefail`, so the expected refusal ended the step | `set +e`; the result comes from `exit $fail` (PR #16) |
| #3 | – | Signed in with OIDC; T1–T4 PASS (exit 0, 1, 0, 1) | – |

The offline test of the check script had run without `-e`, which is why #2 was not caught before merge. It is now tested under `bash -eo pipefail`.

## Decisions

- **Terraform, like `infra/` for GCP.** One tool across both clouds; the rebuild is a plan, not a list of commands.
- **Local state, Terraform runs on my machine.** Cloud Shell sessions here are ephemeral, so a state file kept there would be lost and `destroy` would not know what it built.
- **The vault name is a variable.** A deleted vault stays in soft-delete for 7 days and keeps its name reserved. Purging it on destroy would free the name but remove the safety net soft-delete is for, so the rebuild uses a new name instead (same as `wif_pool_id` in `infra/`).
- **The two secrets are fake and set by Terraform.** Terraform stores secret values in plain text in its state, so a real secret is never set here. With fake values the whole platform rebuilds from code, with no manual step.
- **Kept outside Terraform on purpose:** the subscription, its 5 USD monthly budget (created by hand on day 1) and the resource provider registrations.

## Limits

- Personal project on a free subscription: one region, no private networking (storage and vault are reachable over the public internet, access is controlled only by Entra ID roles), no monitoring or alerts beyond the budget.
- Local state: one person, one machine. A team would need a remote backend with locking. It is also why CI checks access but does not run `terraform plan`: without the state, a plan in CI would propose to create everything again. Next step: state in an Azure storage backend, then `plan` on pull requests.
- The federated credential trusts `main` only, so the access check runs after a merge, not on the pull request itself.
- The test container uses the public `azure-cli` image and a free-text command line; it checks access, it is not how an application would run.
- On my home network, Terraform's registry and the first `az login` failed over IPv6 (connection reset); everything above ran over a phone hotspot.

## Run (Windows PowerShell)

```powershell
az login --tenant <tenant>.onmicrosoft.com
cd infra/azure
copy terraform.tfvars.example terraform.tfvars   # fill in; never commit
terraform init
terraform plan -out tfplan
terraform apply tfplan
.\verify_access.ps1
terraform destroy
```
