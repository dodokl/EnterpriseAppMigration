# Entra Enterprise Application Migration Framework

PowerShell 7 framework for controlled discovery, export, dependency analysis,
testing, and configuration of Microsoft Entra ID applications.

The current project is a test-import implementation. It does not create users or
groups, grant permission consent, generate credentials, or activate SCIM
provisioning.

## Requirements

- PowerShell 7
- `Microsoft.Graph.Authentication`
- `Microsoft.Graph.Applications`
- `Pester` 5 or later for tests

```powershell
Install-Module Microsoft.Graph.Authentication, Microsoft.Graph.Applications `
  -Scope CurrentUser
Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser
```

## Inventory

The required inventory columns are:

```csv
SourceObjectId,SourceAppId,DisplayName,ApplicationType,MigrationWave,MigrationPriority,MigrationStatus,Notes
```

Only `SourceObjectId` or `SourceAppId` is technically required per row, but
including both enables stronger validation. Application IDs and object IDs must
not be duplicated.

Edit [inventory/ExampleInventory.csv](inventory/ExampleInventory.csv) before
running the framework.

### Inventory field reference

| Field | Required | Purpose and examples |
|---|---|---|
| `SourceObjectId` | At least one of this or `SourceAppId` | Source Application Object ID or Service Principal Object ID. |
| `SourceAppId` | At least one of this or `SourceObjectId` | Stable source application/client ID. |
| `DisplayName` | No | Human-readable label. Discovery verifies the object; classification is not inferred from this name. |
| `ApplicationType` | No | Operator expectation such as `Gallery`, `NonGallery`, `AppRegistration`, or `External`. |
| `MigrationWave` | No | Batch/cutover grouping such as `Pilot`, `Wave 1`, or `Finance`. It is retained for planning and currently does not control ordering. |
| `MigrationPriority` | No | Operational sequence such as `Critical`, `High`, `Medium`, or `Low`. It never bypasses dependencies or approvals. |
| `MigrationStatus` | No | Operator status such as `Selected`, `Blocked`, `Ready for Test`, `Imported to Test`, or `Cutover Approved`. Technical state is maintained under `state/`. |
| `Notes` | No | Owner, vendor context, outage plan, or manual requirement. Never place secrets, tokens, passwords, or keys here. |

Example:

```csv
SourceObjectId,SourceAppId,DisplayName,ApplicationType,MigrationWave,MigrationPriority,MigrationStatus,Notes
3784ab1b-e589-400b-91d8-74894efd22d6,3eb5ee60-f44e-4cdf-b245-fce17b57e635,OMADA Management,AppRegistration,Pilot,High,Ready for Test,Validate authentication with the application owner
```

## Safety model

- Discovery and export are read-only.
- Readiness analysis is read-only.
- Test import without `-Execute` is a dry run.
- Destination writes require both `-Execute` and the phase-specific
  confirmation switch.
- The authenticated destination tenant must match `-DestinationTenantId`.
- A migration marker prevents duplicate application creation.
- Same-tenant tests create `TEST-<Source Display Name>`.
- Cross-tenant imports retain the source display name.
- Same-tenant identifier URIs are omitted and require a test-specific value
  before authentication validation.
- Secrets, private keys, SCIM tokens, and authentication tokens are never
  exported.

## Run all applications in the example inventory

Run the following commands from the project folder:

```powershell
Set-Location "c:\Users\JozefKalivoda\OneDrive - Elyvyn\Powershell\O2SK\EnterpriseAppMigration"
```

Set your tenant IDs:

```powershell
$sourceTenantId = "<source-tenant-guid>"
$destinationTenantId = "<destination-tenant-guid>"
$inventory = ".\inventory\ExampleInventory.csv"
```

If the destination is only for same-tenant testing, set both variables to the
same tenant GUID. This causes every destination application to receive the
`TEST-` prefix.

### 1. Validate the inventory

```powershell
Import-Module ".\modules\EntraMigration.Inventory.psm1" -Force
$inventoryValidation = Read-MigrationInventory -Path $inventory
$inventoryValidation.Rows |
  Where-Object { $_.ValidationErrors.Count -gt 0 } |
  Select-Object CsvRow, SourceObjectId, SourceAppId, ValidationErrors
if ($inventoryValidation.ErrorCount -gt 0) {
  throw "Fix inventory validation errors before continuing."
}
```

This step is read-only and requires no Graph authentication.

### 2. Export all source applications and SCIM status

```powershell
& ".\scripts\Export-EnterpriseApplications.ps1" `
  -InputCsv $inventory `
  -OutputFolder ".\exports" `
  -TenantId $sourceTenantId `
  -UseDeviceCode `
  -IncludeProvisioning
```

`-IncludeProvisioning` requests `Synchronization.Read.All` and reads supported
Microsoft Graph beta synchronization APIs.

SCIM status is reported as:

- `Configured`
- `Not Detected`
- `Permission Required`
- `Not Supported`
- `Unverified`

`Permission Required` must not be interpreted as “SCIM is not used.”

### 3. Analyze dependencies and manual actions

```powershell
& ".\scripts\Test-MigrationReadiness.ps1" `
  -InputCsv $inventory `
  -ExportFolder ".\exports" `
  -IdentityMappingCsv ".\mappings\IdentityMappings.csv" `
  -OutputFolder ".\reports"
```

Review:

- `MigrationReadiness.csv`
- `DependencyReport.csv`
- `PermissionReport.csv`
- `ManualActionRegister.csv`
- Per-application `*-ManualActions.csv` files

Populate [mappings/IdentityMappings.csv](mappings/IdentityMappings.csv) only
with explicitly verified destination identifiers. The framework never maps
users, groups, or service principals by display name alone.

Permission reports show readable names such as `User.Read` together with the
exact permission GUID. Resource service principals show both display name and
stable identifier.

### 4. Plan Phase 3 for all applications

Omit `-SourceApplicationId` to process every JSON export:

```powershell
& ".\scripts\Start-TestImport.ps1" `
  -ExportFolder ".\exports" `
  -DestinationTenantId $destinationTenantId
```

Review `reports\TestImportReport.csv`. Verify especially:

- `DestinationDisplayName`
- `SameTenant`
- `Omissions`
- `ManualActions`

Applications marked as external or multitenant are excluded.

### 5. Create all destination applications

After reviewing the dry run:

```powershell
& ".\scripts\Start-TestImport.ps1" `
  -ExportFolder ".\exports" `
  -DestinationTenantId $destinationTenantId `
  -UseDeviceCode `
  -Execute `
  -ConfirmTestImport
```

Phase 3 creates:

- An Application Object
- Its associated Service Principal
- Persistent state under `state/`

Retries reuse objects carrying the migration marker.

### 6. Verify every created application

```powershell
$exports = Get-ChildItem ".\exports\*.json" -File |
  Where-Object Name -ne "AllAppsExport.json" |
  ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json }

$exports | ForEach-Object {
  & ".\scripts\Test-DestinationApplication.ps1" `
    -ExportFolder ".\exports" `
    -DestinationTenantId $destinationTenantId `
    -SourceApplicationId $_.Application.appId `
    -UseDeviceCode
}
```

This is read-only. Confirm that `ApplicationExists` and
`ServicePrincipalExists` are both `True` before Phase 4.

### 7. Plan Phase 4 configuration for every application

Phase 4 currently requires an explicit application selection. Run it over the
inventory exports:

```powershell
$exports | ForEach-Object {
  & ".\scripts\Update-TestApplication.ps1" `
    -ExportFolder ".\exports" `
    -DestinationTenantId $destinationTenantId `
    -SourceApplicationId $_.Application.appId `
    -ReportFolder (Join-Path ".\reports\phase4" $_.Application.appId)
}
```

Review `reports\ConfigurationUpdateReport.csv` after each application. The
current Phase 4 plan configures:

- Application role definitions
- Exposed OAuth2 scopes
- Requested access-token version
- Required resource access

It does not grant administrator/user consent.

### 8. Apply Phase 4 configuration to every application

```powershell
$exports | ForEach-Object {
  & ".\scripts\Update-TestApplication.ps1" `
    -ExportFolder ".\exports" `
    -DestinationTenantId $destinationTenantId `
    -SourceApplicationId $_.Application.appId `
    -ReportFolder (Join-Path ".\reports\phase4" $_.Application.appId) `
    -UseDeviceCode `
    -Execute `
    -ConfirmConfigurationUpdate
}
```

For a controlled pilot, process one `SourceApplicationId` first instead of
running this loop.

## Manual operations

Review and complete the manual action register before cutover. Current manual
categories include:

- Identity mapping
- Permission consent approval
- Authentication-method validation
- Client secret generation
- Certificate upload
- Test-specific identifier URI
- SCIM endpoint and token configuration
- SCIM schema/mapping validation
- Keeping SCIM paused until approval

Completed and validated actions retain their status during report regeneration.

## SCIM

SCIM data is read-only and uses beta Graph endpoints. See
[docs/SCIM-Provisioning.md](docs/SCIM-Provisioning.md).

The framework never writes SCIM credentials or automatically activates a
synchronization job.

## Permissions

Phase 1–2 interactive sign-in:

- `Application.Read.All`
- `Directory.Read.All`
- `Synchronization.Read.All` when `-IncludeProvisioning` is used

Phase 3–4 destination sign-in:

- `Application.ReadWrite.All`
- `Directory.Read.All`

Consent, credentials, SCIM activation, and any additional destination changes
must be separately approved.

## Testing

Run all unit tests:

```powershell
Invoke-Pester -Path ".\tests" -Output Detailed
```

Tests mock Graph behavior and do not require a production tenant.
