# Phase 2 dependency analysis

Phase 2 is read-only. It consumes Phase 1 per-application JSON exports and does not
connect to the destination tenant.

## Generated reports

- `MigrationReadiness.csv`: application-level readiness
- `DependencyReport.csv`: owners, assignments, resource service principals, and mappings
- `PermissionReport.csv`: configured application permissions and grant-validation status
- `ManualActionRegister.json` and `.csv`: consolidated manual actions
- `<Application>-ManualActions.json` and `.csv`: persistent application registers

## Identity mapping rules

Mappings are resolved only by the exact `SourceType` and `SourceId` pair. A
mapping without a destination GUID remains unresolved. Display names and UPNs
are evidence for an administrator, but Phase 2 never uses them to infer a
destination object ID.

Completed and validated manual actions retain their status, owner, completion
date, and validation information when reports are regenerated.

## Current limitations

- User and group existence in the destination tenant is not checked yet.
- Application permission assignments are not yet compared to
  client-side `appRoleAssignments`; configured permissions are marked as
  requiring validation.
- Claims policies, SAML details, and SCIM provisioning are not analyzed.
- Permission consent remains a manual, security-sensitive action.
- No Graph write operation is performed.

## Permission display

Phase 1 export resolves permission GUIDs against each resource service principal's
`oauth2PermissionScopes` and `appRoles`. Reports contain:

- Resource display name and application ID
- Human-readable permission value such as `User.Read.All`
- Permission display name and description
- Original permission GUID and type (`Scope` or `Role`)

Unresolved permissions retain their GUID and are marked for manual review.
Re-run the Phase 1 export after upgrading so existing JSON files include the
permission catalog.

Resource service principal dependencies use the format
`Display Name [exact identifier]`. The display name is for administrator
recognition only; mapping and validation always use the exact identifier.
