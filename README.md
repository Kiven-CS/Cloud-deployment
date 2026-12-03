# DevSecOps Pipeline: Python App on Azure Container Apps

[![Deploy with azd](https://github.com/Kiven-CS/Cloud-deployment/actions/workflows/azure-dev.yml/badge.svg)](https://github.com/Kiven-CS/Cloud-deployment/actions/workflows/azure-dev.yml)

A GitHub Actions pipeline that validates, scans, approves, deploys and verifies a containerised Python web app on **Azure Container Apps**, with automatic rollback, a nightly vulnerability scan of the running image, and infrastructure defined as code with Bicep.

## What is mine and what is from the template

This project starts from Microsoft's Azure Developer CLI template **`hello-azd-python`** (MIT licensed, see `LICENSE.md`). The pipeline work is what I added on top.

| From the template | Added by me |
|---|---|
| FastAPI support-ticket app and UI (ticket form, file attachments, ticket table) | Unit and API tests (`pytest`, 5 tests) |
| Base Bicep: Container App, Container Apps environment, Container Registry, Storage account, managed identity, role assignments | Image build tagged with the commit SHA, plus capture of the previous image |
| Starter workflow: ruff lint and format check, `pip-audit`, passwordless OIDC login to Azure | **Trivy** scan that blocks fixable CRITICAL vulnerabilities before the image is pushed |
| Non-root container, identity-based Blob and Table Storage access (no storage keys) | Push to Azure Container Registry, first-run infrastructure bootstrap |
| | Post-deploy **smoke test** and **automatic rollback** |
| | **Manual approval gate** on the `production` environment |
| | A deeper `/healthz` that checks Blob and Table Storage connectivity (returns 503 when storage is unreachable) |
| | **Nightly runtime scan** of the live image that opens a GitHub issue on CRITICAL findings |
| | **Restore drill** workflow for blob soft delete |
| | Bicep modules for **Key Vault** and **Azure Monitor alerts** |
| | Trivy and Azure login actions pinned to commit SHAs (the template already pinned the others); OS packages upgraded during image build |

## How the pipeline works

```mermaid
flowchart TD
    A["Push to main or pull request"] --> V["validate<br/>ruff lint + format, pip-audit, pytest (5 tests)"]
    V -->|"pull request"| X["Stop: nothing deploys from a PR"]
    V -->|"push to main"| G["Manual approval<br/>production environment"]
    G --> L["Log in to Azure<br/>OIDC, no stored password"]
    L --> B["Build image tagged with commit SHA<br/>remember the previous image"]
    B --> T["Trivy scan<br/>fail on fixable CRITICAL"]
    T --> P["Push to Azure Container Registry"]
    P --> D["azd provision<br/>deploy the new revision (Bicep)"]
    D --> S["Smoke test<br/>GET /healthz, up to 24 tries"]
    S -->|"pass"| OK["Live"]
    S -->|"fail"| R["Roll back to the previous image"]
```

### Workflows

| Workflow | Trigger | Purpose |
|---|---|---|
| `azure-dev.yml` | Push to `main`, pull request to `main`, manual | `validate` runs on every trigger. `deploy` runs only on pushes and manual runs, after approval. |
| `security-scan.yml` | Daily at 02:00 UTC, manual | Scans the image currently running in production with Trivy and opens a GitHub issue if CRITICAL vulnerabilities with fixes exist. Skips cleanly if the resource group has been torn down. |
| `backup-restore-drill.yml` | Manual | Enables 7-day blob soft delete, uploads a test blob, deletes it, restores it and checks the content matches. |

## Security controls

- **Passwordless Azure login (OIDC).** GitHub issues a short-lived token per run, so no cloud credential is stored in the repository.
- **Shift-left checks.** `pip-audit` checks the pinned dependencies and `ruff` lints the code before anything is built.
- **Scan before push.** Trivy runs on the built image and fails the run on fixable CRITICAL vulnerabilities, so a vulnerable image never reaches the registry.
- **Scan after deploy.** The nightly job catches vulnerabilities disclosed after a release has shipped.
- **Manual approval.** Production deployments wait for a reviewer on the `production` environment.
- **Verify and recover.** The smoke test checks the live endpoint, and a failed deployment is rolled back to the previous image.
- **Least-privilege storage access.** The app uses a managed identity, and shared-key access on the storage account is disabled.
- **Supply-chain hygiene.** Third-party actions are pinned to commit SHAs. This matters for the Trivy action in particular: in March 2026 attackers force-pushed most of its version tags to malicious commits, which pinning protects against.

## Problems hit along the way

1. **An approval gate that was not actually enforced.** The `production` environment and its required reviewer existed in the repository settings, but the workflow never referenced it, so deployments ran without pausing. Adding `environment: production` to the `deploy` job fixed it.
2. **`AADSTS700213: No matching federated identity record`.** Using an environment changes the OIDC subject that GitHub presents to Azure. On newer repositories GitHub's subject also embeds the immutable owner and repository IDs, so the Azure portal's standard GitHub credential did not match. I read the exact subject from the error message and registered a matching federated credential for the `production` environment.
3. **A nightly-scan step that could never have worked.** A review found a broken `jq` expression and no repository context for the `gh` CLI. I rewrote the step to read Trivy's JSON output, de-duplicate against open issues, and post a table of CVEs, and tested the logic against clean, vulnerable and already-reported cases.
4. **Tests only ran after merge.** The workflow now also runs `validate` on pull requests, while `deploy` stays skipped for them.

## Run it yourself

Run the tests locally (Python 3.12 or newer):

```bash
cd src
python -m venv .venv
source .venv/bin/activate        # Windows PowerShell: .venv\Scripts\Activate.ps1
pip install -r requirements.lock
pip install -e ".[dev]"
```

The unit tests use a fake store, but the app reads two storage URLs at startup, so set them to any `https` value first, then run the tests:

```bash
export STORAGE_URL=https://example.invalid TABLES_URL=https://example.invalid
pytest tests
```

On Windows PowerShell, use `$env:STORAGE_URL="https://example.invalid"` and `$env:TABLES_URL="https://example.invalid"` instead of `export`.

Deploy your own copy with the Azure Developer CLI:

```bash
azd auth login
azd up
```

To use the GitHub Actions pipeline you also need:

- **Repository variables:** `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_ENV_NAME`, `AZURE_LOCATION`, and optionally `ALERT_EMAIL` for the alert recipient.
- **An Azure app registration with federated credentials** for the `main` branch and for the `production` environment.
- **A GitHub environment named `production`** with a required reviewer.

> The deployed demo is public and has no sign-in. Do not submit real data, and run `azd down` when finished.

## Known limitations and next steps

- **One environment.** There is no staging, and production is protected by the approval gate, smoke test and rollback.
- **Registry pulls use admin credentials.** The template pulled images with the managed identity. The `AcrPull` role is still assigned, and switching the app back to identity-based pulls is the planned fix.
- **Key Vault holds a copy of the registry secret that the app does not read yet.**
- **The restore drill is not a full backup.** It proves blob soft-delete recovery within 7 days. It does not protect against deleting the storage account or a regional outage, and the soft-delete setting is applied by the drill rather than defined in Bicep.
- **Alert delivery is unverified.** The restart alert and email action group are deployed, but the action group's built-in test notification returned a generic Azure error when tried, so end-to-end delivery has not been confirmed.
- **Branch protection on `main` is not enabled yet.**

## Repository layout

```
.github/workflows/
  azure-dev.yml                validate, scan, approve, deploy, smoke test, rollback
  security-scan.yml            nightly scan of the running image
  backup-restore-drill.yml     manual soft-delete restore drill
infra/
  main.bicep                   composes the Azure resources
  main.parameters.json
  core/                        one Bicep module per resource (host, security, storage, monitor)
src/
  app/                         FastAPI application
  tests/                       pytest suite
  Dockerfile
  requirements.lock            pinned runtime dependencies
scripts/backup-restore-test.ps1
azure.yaml                     Azure Developer CLI service definition
```

## Credits

Application and base infrastructure: Microsoft Azure Developer CLI template `hello-azd-python` (`azd init -t hello-azd-python`), MIT licensed. The license and copyright notice in `LICENSE.md` apply to the template and are kept intentionally.
