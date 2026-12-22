Set-StrictMode -Version Latest

function ConvertTo-SafeFileName {
    param([Parameter(Mandatory)][string]$Value)
    $safe = $Value -replace '[\\/:*?"<>|]', '_'
    if ([string]::IsNullOrWhiteSpace($safe)) { return "unknown" }
    return $safe
}

function Get-GraphPropertyValue {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Object) {
        return $null
    }

    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Get-ScimProvisioningConfiguration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ServicePrincipalId
    )

    $jobsResult = Invoke-MgGraphReadOptional `
        -Uri "/beta/servicePrincipals/$ServicePrincipalId/synchronization/jobs" `
        -Feature "SCIM synchronization jobs"
    $templatesResult = Invoke-MgGraphReadOptional `
        -Uri "/beta/servicePrincipals/$ServicePrincipalId/synchronization/templates" `
        -Feature "SCIM synchronization templates"
    $schemas = [System.Collections.Generic.List[object]]::new()

    foreach ($job in @($jobsResult.Data)) {
        $jobId = [string](Get-GraphPropertyValue -Object $job -Name "id")
        if ([string]::IsNullOrWhiteSpace($jobId)) {
            continue
        }
        $schemaResult = Invoke-MgGraphObjectOptional `
            -Uri "/beta/servicePrincipals/$ServicePrincipalId/synchronization/jobs/$jobId/schema"
        $schemas.Add([pscustomobject]@{
            JobId = $jobId
            Status = $schemaResult.Status
            Schema = $schemaResult.Data
            Error = $schemaResult.Error
        })
    }

    $status = if ($jobsResult.Status -eq "Available" -and @($jobsResult.Data).Count -gt 0) {
        "Configured"
    } elseif ($jobsResult.Status -eq "Available") {
        "Not Detected"
    } else {
        $jobsResult.Status
    }

    [pscustomobject]@{
        ApiVersion = "beta"
        Status = $status
        IsConfigured = ($status -eq "Configured")
        Jobs = @($jobsResult.Data)
        Templates = @($templatesResult.Data)
        Schemas = @($schemas)
        JobsReadStatus = $jobsResult.Status
        TemplatesReadStatus = $templatesResult.Status
        JobsReadError = $jobsResult.Error
        TemplatesReadError = $templatesResult.Error
        CredentialValuesExported = $false
    }
}

function Get-MigrationApplication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SourceObjectId,
        [Parameter()][string]$SourceAppId
    )

    $application = $null
    $servicePrincipal = $null
    $errors = [System.Collections.Generic.List[string]]::new()

    if ($SourceObjectId) {
        try {
            $application = Invoke-MgGraphRequest -Method GET -Uri "/v1.0/applications/$SourceObjectId" -OutputType PSObject -ErrorAction Stop
        } catch {
            $application = $null
        }
        try {
            $servicePrincipal = Invoke-MgGraphRequest -Method GET -Uri "/v1.0/servicePrincipals/$SourceObjectId" -OutputType PSObject -ErrorAction Stop
        } catch {
            $servicePrincipal = $null
        }
    }

    if (-not $application -and $SourceAppId) {
        $escapedAppId = $SourceAppId.Replace("'", "''")
        $matches = Invoke-MgGraphReadAll -Uri "/v1.0/applications?`$filter=appId eq '$escapedAppId'"
        $application = $matches | Select-Object -First 1
    }
    if (-not $servicePrincipal -and $SourceAppId) {
        $escapedAppId = $SourceAppId.Replace("'", "''")
        $matches = Invoke-MgGraphReadAll -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$escapedAppId'"
        $servicePrincipal = $matches | Select-Object -First 1
    }

    $effectiveAppId = if ($application) { $application.appId } elseif ($servicePrincipal) { $servicePrincipal.appId } else { $SourceAppId }
    $effectiveObjectId = if ($application) { $application.id } elseif ($servicePrincipal) { $servicePrincipal.id } else { $SourceObjectId }

    $classification = "Not Found"
    $workflow = "Unsupported"
    if ($servicePrincipal -and $application) {
        if ($servicePrincipal.signInAudience -in @("AzureADMultipleOrgs", "AzureADandPersonalMicrosoftAccount")) {
            $classification = "External/Multitenant"
            $workflow = "Excluded"
        } elseif ($servicePrincipal.appOwnerOrganizationId -and $servicePrincipal.appOwnerOrganizationId -ne (Get-MgContext).TenantId) {
            $classification = "External"
            $workflow = "Excluded"
        } else {
            $classification = "App Registration / Service Principal"
            $workflow = "Workflow A"
        }
    } elseif ($servicePrincipal) {
        $classification = "Enterprise Application (standalone)"
        $workflow = "Workflow C"
    } elseif ($application) {
        $classification = "Application Object (no linked local Service Principal)"
        $workflow = "Workflow A"
    }

    [pscustomobject]@{
        Application = $application
        ServicePrincipal = $servicePrincipal
        EffectiveAppId = $effectiveAppId
        EffectiveObjectId = $effectiveObjectId
        Classification = $classification
        Workflow = $workflow
        Errors = @($errors)
    }
}

function Export-MigrationApplication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$InventoryRow,
        [Parameter(Mandatory)][string]$OutputFolder,
        [switch]$DiscoveryOnly
    )

    $discovery = Get-MigrationApplication -SourceObjectId $InventoryRow.SourceObjectId -SourceAppId $InventoryRow.SourceAppId
    $application = $discovery.Application
    $servicePrincipal = $discovery.ServicePrincipal

    $applicationOwners = @()
    $servicePrincipalOwners = @()
    $appRoleAssignments = @()
    $oauth2Grants = @()
    $permissionCatalog = @()
    $provisioning = $null
    $manualActions = [System.Collections.Generic.List[object]]::new()

    if ($application) {
        $applicationOwners = @(Invoke-MgGraphReadAll -Uri "/v1.0/applications/$($application.id)/owners")
        foreach ($requiredResource in @($application.requiredResourceAccess)) {
            $resourceAppId = [string]$requiredResource.resourceAppId
            if ([string]::IsNullOrWhiteSpace($resourceAppId)) {
                continue
            }

            $escapedResourceAppId = $resourceAppId.Replace("'", "''")
            $resourceServicePrincipal = @(Invoke-MgGraphReadAll `
                -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$escapedResourceAppId'") |
                Select-Object -First 1

            foreach ($access in @($requiredResource.resourceAccess)) {
                $permissionId = [string]$access.id
                $permissionType = [string]$access.type
                $permission = $null
                if ($resourceServicePrincipal) {
                    if ($permissionType -eq "Role") {
                        $permission = @($resourceServicePrincipal.appRoles) |
                            Where-Object { [string]$_.id -eq $permissionId } |
                            Select-Object -First 1
                    } elseif ($permissionType -eq "Scope") {
                        $permission = @($resourceServicePrincipal.oauth2PermissionScopes) |
                            Where-Object { [string]$_.id -eq $permissionId } |
                            Select-Object -First 1
                    }
                }

                $permissionCatalog += [pscustomobject]@{
                    ResourceAppId = $resourceAppId
                    ResourceDisplayName = if ($resourceServicePrincipal) { [string]$resourceServicePrincipal.displayName } else { $null }
                    ResourceServicePrincipalId = if ($resourceServicePrincipal) { [string]$resourceServicePrincipal.id } else { $null }
                    PermissionType = $permissionType
                    PermissionId = $permissionId
                    PermissionValue = [string](Get-GraphPropertyValue -Object $permission -Name "value")
                    PermissionDisplayName = if ($permissionType -eq "Scope") {
                        [string](Get-GraphPropertyValue -Object $permission -Name "adminConsentDisplayName")
                    } else {
                        [string](Get-GraphPropertyValue -Object $permission -Name "displayName")
                    }
                    PermissionDescription = if ($permissionType -eq "Scope") {
                        [string](Get-GraphPropertyValue -Object $permission -Name "adminConsentDescription")
                    } else {
                        [string](Get-GraphPropertyValue -Object $permission -Name "description")
                    }
                    ResolutionStatus = if ($permission) { "Resolved" } else { "Unresolved" }
                }
            }
        }

        if (@($application.passwordCredentials).Count -gt 0) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "Credentials"; Status = "Pending";
                ActionDescription = "Generate a replacement application client secret and update the consuming application."
                Reason = "Existing secret values are not exportable."
            })
        }
        if (@($application.keyCredentials).Count -gt 0) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "Credentials"; Status = "Pending";
                ActionDescription = "Upload or configure the application certificate/private key."
                Reason = "Private keys and certificate private-key material are not exportable."
            })
        }
    }
    if ($servicePrincipal) {
        $servicePrincipalOwners = @(Invoke-MgGraphReadAll -Uri "/v1.0/servicePrincipals/$($servicePrincipal.id)/owners")
        $appRoleAssignments = @(Invoke-MgGraphReadAll -Uri "/v1.0/servicePrincipals/$($servicePrincipal.id)/appRoleAssignedTo")
        $oauth2Grants = @(Invoke-MgGraphReadAll -Uri "/v1.0/oauth2PermissionGrants?`$filter=clientId eq '$($servicePrincipal.id)'")
        $provisioning = Get-ScimProvisioningConfiguration -ServicePrincipalId $servicePrincipal.id
        if ($provisioning.IsConfigured) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "SCIM Provisioning"
                Status = "Pending"
                ActionDescription = "Configure the SCIM endpoint and authentication credential, apply supported mappings/scoping, and validate provisioning in the destination."
                Reason = "SCIM synchronization is configured in the source. Endpoint and secret values cannot be safely reconstructed from the read-only export."
            })
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "SCIM Activation"
                Status = "Pending"
                ActionDescription = "Keep destination SCIM provisioning paused until mappings, scope, credentials, and a test synchronization have been approved."
                Reason = "Automatic activation could create, update, or disable identities in the target application."
            })
        } elseif ($provisioning.Status -in @("Permission Required", "Unverified")) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "SCIM Validation"
                Status = "Pending"
                ActionDescription = "Re-run export with -IncludeProvisioning and verify SCIM jobs and synchronization schema in the source portal."
                Reason = "SCIM status could not be verified with the currently consented Graph permissions."
            })
        }
        if (@($servicePrincipal.passwordCredentials).Count -gt 0) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "Credentials"; Status = "Pending";
                ActionDescription = "Generate and configure a replacement service principal credential."
                Reason = "Credential secret values are not exportable."
            })
        }
        if (@($servicePrincipal.keyCredentials).Count -gt 0) {
            $manualActions.Add([pscustomobject]@{
                ActionCategory = "Credentials"; Status = "Pending";
                ActionDescription = "Configure the destination certificate credential."
                Reason = "Private key material is not exportable."
            })
        }
    }

    $record = [pscustomobject]@{
        SchemaVersion = "1.0"
        ExportedAtUtc = (Get-Date).ToUniversalTime().ToString("o")
        SourceTenantId = (Get-MgContext).TenantId
        Input = $InventoryRow
        Classification = $discovery.Classification
        Workflow = $discovery.Workflow
        Application = $application
        ServicePrincipal = $servicePrincipal
        ApplicationOwners = $applicationOwners
        ServicePrincipalOwners = $servicePrincipalOwners
        AppRoleAssignments = $appRoleAssignments
        OAuth2PermissionGrants = $oauth2Grants
        PermissionCatalog = $permissionCatalog
        Provisioning = $provisioning
        ManualActions = @($manualActions)
        Errors = @($discovery.Errors)
    }

    if (-not (Test-Path -LiteralPath $OutputFolder)) {
        New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    }

    $name = if ($application) { $application.displayName } elseif ($servicePrincipal) { $servicePrincipal.displayName } else { $InventoryRow.DisplayName }
    $stem = ConvertTo-SafeFileName -Value "$name-$($discovery.EffectiveAppId)"
    $jsonPath = Join-Path $OutputFolder "$stem.json"
    $record | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $jsonPath -Encoding UTF8

    [pscustomobject]@{
        CsvRow = $InventoryRow.CsvRow
        DisplayName = $name
        SourceAppId = $discovery.EffectiveAppId
        SourceObjectId = $discovery.EffectiveObjectId
        Classification = $discovery.Classification
        Workflow = $discovery.Workflow
        ExportStatus = if ($discovery.Classification -eq "Not Found") { "Failed" } else { "Exported" }
        OutputJsonPath = $jsonPath
        ErrorCount = $record.Errors.Count
        ManualActionCount = $record.ManualActions.Count
        ScimProvisioningStatus = if ($provisioning) { $provisioning.Status } else { "Not Applicable" }
    }
}

Export-ModuleMember -Function Get-ScimProvisioningConfiguration, Export-MigrationApplication
