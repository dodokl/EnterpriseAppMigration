# Phase 4 advanced application configuration

Run a dry-run plan first:

```powershell
./scripts/Update-TestApplication.ps1 `
  -ExportFolder ./exports `
  -DestinationTenantId "<tenant-guid>" `
  -SourceApplicationId "<source-app-id>"
```

Apply after review:

```powershell
./scripts/Update-TestApplication.ps1 `
  -ExportFolder ./exports `
  -DestinationTenantId "<tenant-guid>" `
  -SourceApplicationId "<source-app-id>" `
  -Execute -ConfirmConfigurationUpdate -UseDeviceCode
```

## Applied

- Application role definitions
- Exposed OAuth2 permission scopes
- Requested access token version
- Required resource access (configured API permissions)

## Explicitly not applied

- Delegated or application admin consent
- Secrets or certificates
- Owners and assignments
- Claims Mapping Policy relationships
- SAML signing certificates
- SCIM credentials, schema upload, or job activation

These security-sensitive and tenant-specific operations remain represented as
manual actions. The update is idempotent and targets only an application carrying
the migration marker.
