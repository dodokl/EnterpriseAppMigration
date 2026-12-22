# Phase 3 test import

Phase 3 can create only an Application Object and associated Service Principal
using `Start-TestImport.ps1` test authorization switches. Owners,
assignments, policies, consent, and SCIM activation are not changed.

## Safety behavior

- No destination tenant is contacted without `-Execute`.
- `-Execute` also requires `-ConfirmTestImport`.
- The authenticated tenant must equal `-DestinationTenantId`.
- External/multitenant exports are rejected.
- A migration tag prevents duplicate creation on retries.
- An unrelated application with the same destination name blocks import.
- Same-tenant tests prefix the display name with `TEST-`.
- Different-tenant imports preserve the original name.
- Same-tenant test imports omit source identifier URIs because they are
  tenant-unique and would conflict with the source application.
- State records are written under `state/`.

## Current writable properties

The core application creation request includes the display name, sign-in
audience, redirect configuration, group membership claims, public-client flag,
identifier URIs where safe, migration marker, and source note. API scopes,
custom app roles, required resource permissions, and optional claims are deferred
to explicit, separately validated operations because directly replaying their
raw export can contain source-specific or read-only properties.

Secrets, certificates, consent, owners, assignments, SSO, claims policy
relationships, and provisioning remain manual or unsupported in this phase.
