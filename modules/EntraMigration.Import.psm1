Set-StrictMode -Version Latest

function Get-ImportProperty {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) {
        return $property.Value
    }
    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ieq $Name) {
                return $Object[$key]
            }
        }
    }
    return $null
}

function New-ImportPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][string]$DestinationTenantId
    )

    $sourceTenantId = [string](Get-ImportProperty -Object $Export -Name "SourceTenantId")
    $sourceApplication = Get-ImportProperty -Object $Export -Name "Application"
    $sourceName = [string](Get-ImportProperty -Object $sourceApplication -Name "displayName")
    $isSameTenant = $sourceTenantId -ieq $DestinationTenantId
    $destinationName = if ($isSameTenant) { "TEST-$sourceName" } else { $sourceName }
    $sourceAppId = [string](Get-ImportProperty -Object $sourceApplication -Name "appId")
    $marker = "EntraMigration:$sourceTenantId`:$sourceAppId"

    [pscustomobject]@{
        SourceTenantId = $sourceTenantId
        DestinationTenantId = $DestinationTenantId
        IsSameTenant = $isSameTenant
        SourceApplicationId = $sourceAppId
        SourceApplicationObjectId = [string](Get-ImportProperty -Object $sourceApplication -Name "id")
        SourceDisplayName = $sourceName
        DestinationDisplayName = $destinationName
        MigrationMarker = $marker
        Operations = @(
            "Resolve or create application '$destinationName'",
            "Resolve or create associated service principal"
        )
        Omissions = if ($isSameTenant -and
            @(Get-ImportProperty -Object $sourceApplication -Name "identifierUris").Count -gt 0) {
            @("IdentifierUris omitted in same-tenant test to avoid source destination URI conflicts.")
        } else {
            @()
        }
        ManualActions = if ($isSameTenant -and
            @(Get-ImportProperty -Object $sourceApplication -Name "identifierUris").Count -gt 0) {
            @("Configure test-specific identifier URIs before validating application authentication.")
        } else {
            @()
        }
    }
}

function ConvertTo-RedirectConfiguration {
    param(
        [AllowNull()]$Source,
        [string[]]$Properties
    )

    if ($null -eq $Source) {
        return $null
    }
    $configuration = [ordered]@{}
    foreach ($property in $Properties) {
        $value = Get-ImportProperty -Object $Source -Name $property
        if ($property -eq "redirectUris") {
            if (@($value).Count -gt 0) {
                [string[]]$redirectUris = @($value)
                $configuration[$property] = $redirectUris
            }
        } elseif ($null -ne $value -and @($value).Count -gt 0) {
            $configuration[$property] = $value
        } elseif ($value -is [string] -and -not [string]::IsNullOrWhiteSpace($value)) {
            $configuration[$property] = $value
        }
    }
    if ($configuration.Count -eq 0) {
        return $null
    }
    return [pscustomobject]$configuration
}

function ConvertTo-ApplicationCreateBody {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][object]$Plan
    )

    $source = Get-ImportProperty -Object $Export -Name "Application"
    if ($null -eq $source) {
        throw "Phase 3 requires an Application Object export. Enterprise-only applications are not yet writable."
    }

    $sourceTags = @(Get-ImportProperty -Object $source -Name "tags")
    $identifierUris = if ($Plan.IsSameTenant) {
        @()
    } else {
        @(Get-ImportProperty -Object $source -Name "identifierUris")
    }

    $body = [ordered]@{
        displayName = $Plan.DestinationDisplayName
        signInAudience = [string](Get-ImportProperty -Object $source -Name "signInAudience")
        tags = @($sourceTags + $Plan.MigrationMarker | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | Sort-Object -Unique)
        web = ConvertTo-RedirectConfiguration -Source (Get-ImportProperty -Object $source -Name "web") `
            -Properties @("homePageUrl", "logoutUrl", "redirectUris")
        spa = ConvertTo-RedirectConfiguration -Source (Get-ImportProperty -Object $source -Name "spa") `
            -Properties @("redirectUris")
        publicClient = ConvertTo-RedirectConfiguration -Source (Get-ImportProperty -Object $source -Name "publicClient") `
            -Properties @("redirectUris")
        groupMembershipClaims = Get-ImportProperty -Object $source -Name "groupMembershipClaims"
        isFallbackPublicClient = Get-ImportProperty -Object $source -Name "isFallbackPublicClient"
        notes = "Migrated by Entra Application Migration Framework from $($Plan.SourceTenantId):$($Plan.SourceApplicationId)."
    }
    if (@($identifierUris).Count -gt 0) {
        $body.identifierUris = @($identifierUris)
    }
    foreach ($key in @($body.Keys)) {
        $value = $body[$key]
        if ($null -eq $value -or
            ($value -is [string] -and [string]::IsNullOrWhiteSpace($value))) {
            $body.Remove($key)
        }
    }
    return [pscustomobject]$body
}

function Get-MigrationDestinationApplication {
    param([Parameter(Mandatory)][object]$Plan)

    $escapedDisplayName = $Plan.DestinationDisplayName.Replace("'", "''")
    $response = Invoke-MgGraphRequest -Method GET `
        -Uri "/v1.0/applications?`$filter=displayName eq '$escapedDisplayName'" `
        -OutputType PSObject
    $applications = @(Get-ImportProperty -Object $response -Name "value")
    return $applications |
        Where-Object { @(Get-ImportProperty -Object $_ -Name "tags") -contains $Plan.MigrationMarker } |
        Select-Object -First 1
}

function Assert-DestinationApplicationResponse {
    param([AllowNull()]$Application)

    $id = [string](Get-ImportProperty -Object $Application -Name "id")
    $appId = [string](Get-ImportProperty -Object $Application -Name "appId")
    if ([string]::IsNullOrWhiteSpace($id) -or [string]::IsNullOrWhiteSpace($appId)) {
        throw "Microsoft Graph did not return destination application id and appId."
    }
}

function ConvertTo-ApplicationUpdateBody {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)][object]$Export,
            [Parameter(Mandatory)][object]$Plan
        )

        $source = Get-ImportProperty -Object $Export -Name "Application"
        $body = [ordered]@{}

        $appRoles = foreach ($role in @(Get-ImportProperty -Object $source -Name "appRoles")) {
            [pscustomobject]@{
                allowedMemberTypes = [string[]]@(Get-ImportProperty -Object $role -Name "allowedMemberTypes")
                description = [string](Get-ImportProperty -Object $role -Name "description")
                displayName = [string](Get-ImportProperty -Object $role -Name "displayName")
                id = [string](Get-ImportProperty -Object $role -Name "id")
                isEnabled = [bool](Get-ImportProperty -Object $role -Name "isEnabled")
                value = Get-ImportProperty -Object $role -Name "value"
            }
        }
        if (@($appRoles).Count -gt 0) {
            $body.appRoles = @($appRoles)
        }

        $sourceApi = Get-ImportProperty -Object $source -Name "api"
        $oauth2Scopes = foreach ($scope in @(Get-ImportProperty -Object $sourceApi -Name "oauth2PermissionScopes")) {
            [pscustomobject]@{
                adminConsentDescription = [string](Get-ImportProperty -Object $scope -Name "adminConsentDescription")
                adminConsentDisplayName = [string](Get-ImportProperty -Object $scope -Name "adminConsentDisplayName")
                id = [string](Get-ImportProperty -Object $scope -Name "id")
                isEnabled = [bool](Get-ImportProperty -Object $scope -Name "isEnabled")
                type = [string](Get-ImportProperty -Object $scope -Name "type")
                userConsentDescription = [string](Get-ImportProperty -Object $scope -Name "userConsentDescription")
                userConsentDisplayName = [string](Get-ImportProperty -Object $scope -Name "userConsentDisplayName")
                value = [string](Get-ImportProperty -Object $scope -Name "value")
            }
        }
        if (@($oauth2Scopes).Count -gt 0) {
            $api = [ordered]@{
                oauth2PermissionScopes = @($oauth2Scopes)
            }
            $requestedTokenVersion = Get-ImportProperty -Object $sourceApi -Name "requestedAccessTokenVersion"
            if ($null -ne $requestedTokenVersion) {
                $api.requestedAccessTokenVersion = [int]$requestedTokenVersion
            }
            $body.api = [pscustomobject]$api
        }

        $requiredResourceAccess = foreach ($resource in @(Get-ImportProperty -Object $source -Name "requiredResourceAccess")) {
            $accesses = foreach ($access in @(Get-ImportProperty -Object $resource -Name "resourceAccess")) {
                [pscustomobject]@{
                    id = [string](Get-ImportProperty -Object $access -Name "id")
                    type = [string](Get-ImportProperty -Object $access -Name "type")
                }
            }
            [pscustomobject]@{
                resourceAppId = [string](Get-ImportProperty -Object $resource -Name "resourceAppId")
                resourceAccess = @($accesses)
            }
        }
        if (@($requiredResourceAccess).Count -gt 0) {
            $body.requiredResourceAccess = @($requiredResourceAccess)
        }

        [pscustomobject]@{
            Application = [pscustomobject]$body
            PlannedOperations = @(
                if ($body.Contains("appRoles")) { "Apply $(@($appRoles).Count) application role definition(s)" }
                if ($body.Contains("api")) { "Apply $(@($oauth2Scopes).Count) exposed OAuth2 scope(s)" }
                if ($body.Contains("requiredResourceAccess")) { "Apply configured API permissions without granting consent" }
            ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            ApprovalRequiredOperations = @(
                if ($body.Contains("requiredResourceAccess")) { "Administrator consent is not granted by this operation." }
                "Credentials and SCIM activation are not changed."
            )
        }
}

function Import-MigrationApplication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][string]$DestinationTenantId,
        [Parameter(Mandatory)][string]$StateFolder,
        [switch]$ConfirmTestImport
    )

    if (-not $ConfirmTestImport) {
        throw "Destination writes require -ConfirmTestImport."
    }
    $context = Get-MgContext
    if ($null -eq $context -or
        [string](Get-ImportProperty -Object $context -Name "TenantId") -ne $DestinationTenantId) {
        throw "Connect to the requested destination tenant before import."
    }
    if ((Get-ImportProperty -Object $Export -Name "Workflow") -eq "Excluded") {
        $sourceApplication = Get-ImportProperty -Object $Export -Name "Application"
        throw "External and multitenant application '$(Get-ImportProperty -Object $sourceApplication -Name 'displayName')' is excluded."
    }

    $plan = New-ImportPlan -Export $Export -DestinationTenantId $DestinationTenantId
    $application = Get-MigrationDestinationApplication -Plan $plan
    $body = ConvertTo-ApplicationCreateBody -Export $Export -Plan $plan
    $createdApplication = $false

    if ($null -eq $application) {
        $escapedDisplayName = $plan.DestinationDisplayName.Replace("'", "''")
        $sameNameResponse = Invoke-MgGraphRequest -Method GET `
            -Uri "/v1.0/applications?`$filter=displayName eq '$escapedDisplayName'" `
            -OutputType PSObject
        $sameName = @(Get-ImportProperty -Object $sameNameResponse -Name "value")
        if (@($sameName).Count -gt 0) {
            throw "An application named '$($plan.DestinationDisplayName)' already exists without the migration marker. No duplicate was created."
        }
        $application = Invoke-MgGraphRequest -Method POST -Uri "/v1.0/applications" `
            -Body ($body | ConvertTo-Json -Depth 50) -ContentType "application/json" -OutputType PSObject
        $createdApplication = $true
    }
    Assert-DestinationApplicationResponse -Application $application

    $destinationAppId = [string](Get-ImportProperty -Object $application -Name "appId")
    $servicePrincipalResponse = Invoke-MgGraphRequest -Method GET `
        -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$destinationAppId'" `
        -OutputType PSObject
    $servicePrincipals = @(Get-ImportProperty -Object $servicePrincipalResponse -Name "value")
    $servicePrincipal = $servicePrincipals | Select-Object -First 1
    $createdServicePrincipal = $false
    if ($null -eq $servicePrincipal) {
        $servicePrincipal = Invoke-MgGraphRequest -Method POST -Uri "/v1.0/servicePrincipals" `
            -Body ([pscustomobject]@{
                appId = $destinationAppId
                accountEnabled = $true
                tags = @($plan.MigrationMarker)
            } | ConvertTo-Json -Depth 10) `
            -ContentType "application/json" -OutputType PSObject
        $createdServicePrincipal = $true
    }
    if ([string]::IsNullOrWhiteSpace([string](Get-ImportProperty -Object $servicePrincipal -Name "id"))) {
        throw "Microsoft Graph did not return the destination service principal object ID."
    }

    if (-not (Test-Path -LiteralPath $StateFolder)) {
        New-Item -Path $StateFolder -ItemType Directory -Force | Out-Null
    }
    $state = [pscustomobject]@{
        SourceTenantId = $plan.SourceTenantId
        SourceApplicationId = $plan.SourceApplicationId
        DestinationTenantId = $plan.DestinationTenantId
        DestinationApplicationId = [string](Get-ImportProperty -Object $application -Name "appId")
        DestinationApplicationObjectId = [string](Get-ImportProperty -Object $application -Name "id")
        DestinationServicePrincipalObjectId = [string](Get-ImportProperty -Object $servicePrincipal -Name "id")
        DestinationDisplayName = $plan.DestinationDisplayName
        SameTenantTest = $plan.IsSameTenant
        Status = "Application Created"
        UpdatedAtUtc = (Get-Date).ToUniversalTime().ToString("o")
        ManualActions = @($plan.ManualActions)
    }
    $stateName = "$($plan.SourceApplicationId).json"
    $state | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $StateFolder $stateName) -Encoding UTF8

    [pscustomobject]@{
        Plan = $plan
        Application = $application
        ServicePrincipal = $servicePrincipal
        CreatedApplication = $createdApplication
        CreatedServicePrincipal = $createdServicePrincipal
        StatePath = Join-Path $StateFolder $stateName
    }
}

function Update-MigrationApplicationConfiguration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][string]$DestinationTenantId,
        [Parameter(Mandatory)][string]$StateFolder,
        [switch]$ConfirmConfigurationUpdate
    )

    if (-not $ConfirmConfigurationUpdate) {
        throw "Application configuration updates require -ConfirmConfigurationUpdate."
    }
    $context = Get-MgContext
    if ($null -eq $context -or
        [string](Get-ImportProperty -Object $context -Name "TenantId") -ne $DestinationTenantId) {
        throw "Connect to the requested destination tenant before configuration update."
    }

    $plan = New-ImportPlan -Export $Export -DestinationTenantId $DestinationTenantId
    $destinationApplication = Get-MigrationDestinationApplication -Plan $plan
    if ($null -eq $destinationApplication) {
        throw "Destination application '$($plan.DestinationDisplayName)' was not found with the migration marker."
    }
    $destinationObjectId = [string](Get-ImportProperty -Object $destinationApplication -Name "id")
    $destinationApplicationId = [string](Get-ImportProperty -Object $destinationApplication -Name "appId")
    if ([string]::IsNullOrWhiteSpace($destinationObjectId) -or
        [string]::IsNullOrWhiteSpace($destinationApplicationId)) {
        throw "The destination application response is missing its Object ID or Application ID."
    }
    $update = ConvertTo-ApplicationUpdateBody -Export $Export -Plan $plan
    if (@($update.Application.PSObject.Properties).Count -gt 0) {
        Invoke-MgGraphRequest -Method PATCH -Uri "/v1.0/applications/$destinationObjectId" `
            -Body ($update.Application | ConvertTo-Json -Depth 50) `
            -ContentType "application/json" -OutputType PSObject | Out-Null
    }

    $statePath = Join-Path $StateFolder "$($plan.SourceApplicationId).json"
    if (-not (Test-Path -LiteralPath $statePath)) {
        throw "Migration state file not found: $statePath"
    }
    $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    $updatedProperties = [ordered]@{}
    foreach ($property in $state.PSObject.Properties) {
        $updatedProperties[$property.Name] = $property.Value
    }
    $updatedProperties.Status = "Configuration Imported"
    $updatedProperties.ConfigurationUpdatedAtUtc = (Get-Date).ToUniversalTime().ToString("o")
    $updatedProperties.AppliedConfiguration = @($update.PlannedOperations)
    $updatedProperties.ManualActions = @(
        @($updatedProperties.ManualActions) + @($update.ApprovalRequiredOperations) |
            Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } |
            Sort-Object -Unique
    )
    [pscustomobject]$updatedProperties | ConvertTo-Json -Depth 20 |
        Set-Content -LiteralPath $statePath -Encoding UTF8

    [pscustomobject]@{
        Plan = $plan
        DestinationApplication = $destinationApplication
        DestinationApplicationId = $destinationApplicationId
        DestinationApplicationObjectId = $destinationObjectId
        UpdatedProperties = @($update.Application.PSObject.Properties.Name)
        Operations = @($update.PlannedOperations)
        StatePath = $statePath
    }
}

Export-ModuleMember -Function Get-ImportProperty, New-ImportPlan, ConvertTo-ApplicationCreateBody, ConvertTo-ApplicationUpdateBody, Import-MigrationApplication, Update-MigrationApplicationConfiguration
