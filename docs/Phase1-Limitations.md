# Phase 1 limitations

Phase 1 provides read-only inventory validation, tenant discovery, and export.

## Implemented

- Source tenant delegated or certificate-based Graph authentication
- Inventory validation and duplicate detection
- Application/Object ID resolution
- Read-only application and service principal discovery
- Application and service principal owner export
- App role assignment export
- OAuth 2.0 permission grant export
- Basic external/multitenant classification
- Credential metadata detection with secret values omitted
- Machine-readable JSON export and CSV summaries

## Not implemented in Phase 1

- Destination tenant changes
- Gallery or non-gallery application creation
- Application property writes
- Identity mapping
- Permission consent writes
- User and group assignment writes
- Claims Mapping Policies
- SCIM provisioning schemas
- Persistent migration state
- Production/dry-run import modes
- Configuration comparison and cutover validation

## Graph API limitations

The export stores Graph responses as received and does not attempt to reconstruct private key material or secret values. Password and key credential exports contain metadata only.

Some configuration may require beta APIs or portal-only configuration and is not represented by a successful Phase 1 export.
