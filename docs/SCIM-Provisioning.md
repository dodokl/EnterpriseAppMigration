# SCIM provisioning discovery

SCIM/provisioning synchronization data is read from Microsoft Graph beta because
the synchronization job and schema APIs are beta endpoints.

Use:

```powershell
./scripts/Export-EnterpriseApplications.ps1 `
  -InputCsv ./inventory/ExampleInventory.csv `
  -OutputFolder ./exports `
  -UseDeviceCode `
  -IncludeProvisioning
```

The export records:

- Synchronization jobs and job state
- Available synchronization templates
- Job synchronization schemas
- Attribute/object mappings and synchronization rules when returned by Graph
- A status of `Configured`, `Not Detected`, `Permission Required`,
  `Not Supported`, or `Unverified`
- Raw endpoint errors separately from classification

The framework does not attempt to read or export SCIM credentials, bearer
tokens, passwords, or private keys.

When synchronization is configured, Phase 2 creates manual actions to configure
the SCIM endpoint and credential, apply supported mappings/scoping, test the
schema, and keep the destination provisioning job paused until approved.

Without `Synchronization.Read.All`, the status is `Permission Required`; this
must not be interpreted as "SCIM is not used." Beta endpoints and response
properties require revalidation when Microsoft changes the API.
