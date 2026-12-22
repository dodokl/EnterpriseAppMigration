Set-StrictMode -Version Latest

function Get-ObjectProperty {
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

function Get-ObjectValues {
    param(
        [AllowNull()]$Object,
        [Parameter(Mandatory)][string]$Name
    )

    $value = Get-ObjectProperty -Object $Object -Name $Name
    if ($null -eq $value) {
        return @()
    }
    return @($value)
}

function Read-IdentityMappings {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Identity mapping file not found: $Path"
    }

    $rows = @(Import-Csv -LiteralPath $Path)
    $seen = @{}
    $validated = [System.Collections.Generic.List[object]]::new()

    foreach ($row in $rows) {
        $errors = [System.Collections.Generic.List[string]]::new()
        $sourceType = ([string](Get-ObjectProperty -Object $row -Name "SourceType")).Trim()
        $sourceId = ([string](Get-ObjectProperty -Object $row -Name "SourceId")).Trim()
        $destinationId = ([string](Get-ObjectProperty -Object $row -Name "DestinationId")).Trim()
        $key = "$sourceType|$sourceId".ToLowerInvariant()

        if ([string]::IsNullOrWhiteSpace($sourceType) -or [string]::IsNullOrWhiteSpace($sourceId)) {
            $errors.Add("SourceType and SourceId are required.")
        }
        if ($seen.ContainsKey($key)) {
            $errors.Add("Duplicate SourceType and SourceId mapping.")
        } elseif (-not [string]::IsNullOrWhiteSpace($key.Trim('|'))) {
            $seen[$key] = $true
        }
        if (-not [string]::IsNullOrWhiteSpace($destinationId) -and
            $destinationId -notmatch '^[0-9a-fA-F-]{36}$') {
            $errors.Add("DestinationId is not a valid GUID.")
        }

        $validated.Add([pscustomobject]@{
            SourceType = $sourceType
            SourceId = $sourceId
            SourceStableName = [string](Get-ObjectProperty -Object $row -Name "SourceStableName")
            DestinationId = $destinationId
            DestinationStableName = [string](Get-ObjectProperty -Object $row -Name "DestinationStableName")
            MappingStatus = [string](Get-ObjectProperty -Object $row -Name "MappingStatus")
            Notes = [string](Get-ObjectProperty -Object $row -Name "Notes")
            ValidationErrors = @($errors)
        })
    }

    [pscustomobject]@{
        Path = $Path
        Rows = @($validated)
        ErrorCount = @($validated | Where-Object { $_.ValidationErrors.Count -gt 0 }).Count
    }
}

function Resolve-IdentityMapping {
    param(
        [AllowEmptyCollection()][Parameter(Mandatory)][object[]]$Mappings,
        [Parameter(Mandatory)][string]$SourceType,
        [Parameter(Mandatory)][string]$SourceId
    )

    $mapping = $Mappings |
        Where-Object {
            $_.SourceType -ieq $SourceType -and
            $_.SourceId -ieq $SourceId -and
            $_.ValidationErrors.Count -eq 0
        } |
        Select-Object -First 1

    if ($null -eq $mapping) {
        return [pscustomobject]@{
            ResolutionStatus = "Unmapped"
            DestinationId = $null
            Mapping = $null
        }
    }
    if ([string]::IsNullOrWhiteSpace($mapping.DestinationId) -or
        $mapping.MappingStatus -in @("Blocked", "Failed")) {
        return [pscustomobject]@{
            ResolutionStatus = "Manual"
            DestinationId = $null
            Mapping = $mapping
        }
    }

    [pscustomobject]@{
        ResolutionStatus = "Resolved"
        DestinationId = $mapping.DestinationId
        Mapping = $mapping
    }
}

function New-DependencyRecord {
    param(
        [string]$ApplicationAppId,
        [string]$ApplicationName,
        [string]$DependencyType,
        [string]$SourceObjectId,
        [string]$StableName,
        [string]$Usage
    )

    [pscustomobject]@{
        ApplicationName = $ApplicationName
        SourceApplicationId = $ApplicationAppId
        DependencyType = $DependencyType
        SourceObjectId = $SourceObjectId
        StableName = $StableName
        Usage = $Usage
        ResolutionStatus = "Unmapped"
        DestinationObjectId = $null
    }
}

function Get-OwnerType {
    param($Owner)
    $odataType = [string](Get-ObjectProperty -Object $Owner -Name "@odata.type")
    if ($odataType -match "group$") { return "Group" }
    if ($odataType -match "servicePrincipal$") { return "ServicePrincipal" }
    return "User"
}

function Get-PrincipalStableName {
    param($Principal)
    foreach ($property in @("userPrincipalName", "mail", "appId", "displayName")) {
        $value = [string](Get-ObjectProperty -Object $Principal -Name $property)
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            return $value
        }
    }
    return $null
}

function Get-MigrationAnalysis {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [AllowEmptyCollection()][object[]]$Mappings = @()
    )

    $application = $Export.Application
    $servicePrincipal = $Export.ServicePrincipal
    $appName = if ($application) {
        Get-ObjectProperty -Object $application -Name "displayName"
    } elseif ($servicePrincipal) {
        Get-ObjectProperty -Object $servicePrincipal -Name "displayName"
    } else {
        Get-ObjectProperty -Object $Export.Input -Name "DisplayName"
    }
    $sourceAppId = if ($application) {
        Get-ObjectProperty -Object $application -Name "appId"
    } else {
        Get-ObjectProperty -Object $servicePrincipal -Name "appId"
    }
    $dependencies = [System.Collections.Generic.List[object]]::new()
    $permissionCatalog = @(Get-ObjectValues -Object $Export -Name "PermissionCatalog")

    foreach ($ownerSet in @(
        @{ Name = "ApplicationOwner"; Items = @(Get-ObjectValues -Object $Export -Name "ApplicationOwners") },
        @{ Name = "ServicePrincipalOwner"; Items = @(Get-ObjectValues -Object $Export -Name "ServicePrincipalOwners") }
    )) {
        foreach ($owner in $ownerSet.Items) {
            $type = Get-OwnerType -Owner $owner
            $id = [string](Get-ObjectProperty -Object $owner -Name "id")
            $dependencies.Add((New-DependencyRecord -ApplicationAppId $sourceAppId -ApplicationName $appName `
                -DependencyType $type -SourceObjectId $id -StableName (Get-PrincipalStableName -Principal $owner) -Usage $ownerSet.Name))
        }
    }

    foreach ($assignment in @(Get-ObjectValues -Object $Export -Name "AppRoleAssignments")) {
        $type = [string](Get-ObjectProperty -Object $assignment -Name "principalType")
        if ([string]::IsNullOrWhiteSpace($type)) { $type = "Principal" }
        $dependencies.Add((New-DependencyRecord -ApplicationAppId $sourceAppId -ApplicationName $appName `
            -DependencyType $type -SourceObjectId ([string](Get-ObjectProperty -Object $assignment -Name "principalId")) `
            -StableName ([string](Get-ObjectProperty -Object $assignment -Name "principalDisplayName")) -Usage "AppRoleAssignment"))
    }

    foreach ($requiredResource in @(Get-ObjectValues -Object $application -Name "requiredResourceAccess")) {
        $resourceAppId = [string](Get-ObjectProperty -Object $requiredResource -Name "resourceAppId")
        $resourceCatalog = $permissionCatalog |
            Where-Object { $_.ResourceAppId -eq $resourceAppId } |
            Select-Object -First 1
        $resourceName = if ($resourceCatalog -and $resourceCatalog.ResourceDisplayName) {
            "$($resourceCatalog.ResourceDisplayName) [$resourceAppId]"
        } else {
            $resourceAppId
        }
        $dependencies.Add((New-DependencyRecord -ApplicationAppId $sourceAppId -ApplicationName $appName `
            -DependencyType "ResourceServicePrincipal" -SourceObjectId $resourceAppId -StableName $resourceName -Usage "RequiredResourceAccess"))
    }

    foreach ($grant in @(Get-ObjectValues -Object $Export -Name "OAuth2PermissionGrants")) {
        $resourceId = [string](Get-ObjectProperty -Object $grant -Name "resourceId")
        $resourceCatalog = $permissionCatalog |
            Where-Object { $_.ResourceServicePrincipalId -eq $resourceId } |
            Select-Object -First 1
        $resourceName = if ($resourceCatalog -and $resourceCatalog.ResourceDisplayName) {
            "$($resourceCatalog.ResourceDisplayName) [$resourceId]"
        } else {
            $resourceId
        }
        $dependencies.Add((New-DependencyRecord -ApplicationAppId $sourceAppId -ApplicationName $appName `
            -DependencyType "ResourceServicePrincipal" -SourceObjectId $resourceId -StableName $resourceName -Usage "OAuth2PermissionGrant"))
    }

    foreach ($dependency in $dependencies) {
        $resolution = Resolve-IdentityMapping -Mappings $Mappings -SourceType $dependency.DependencyType `
            -SourceId $dependency.SourceObjectId
        $dependency.ResolutionStatus = $resolution.ResolutionStatus
        $dependency.DestinationObjectId = $resolution.DestinationId
    }

    $permissionAnalysis = [System.Collections.Generic.List[object]]::new()
    foreach ($requiredResource in @(Get-ObjectValues -Object $application -Name "requiredResourceAccess")) {
        $resourceAppId = [string](Get-ObjectProperty -Object $requiredResource -Name "resourceAppId")
        foreach ($access in @(Get-ObjectValues -Object $requiredResource -Name "resourceAccess")) {
            $permissionId = [string](Get-ObjectProperty -Object $access -Name "id")
            $permissionType = [string](Get-ObjectProperty -Object $access -Name "type")
            $catalogEntry = $permissionCatalog |
                Where-Object {
                    $_.ResourceAppId -eq $resourceAppId -and
                    $_.PermissionId -eq $permissionId -and
                    $_.PermissionType -eq $permissionType
                } |
                Select-Object -First 1
            $permissionAnalysis.Add([pscustomobject]@{
                ApplicationName = $appName
                SourceApplicationId = $sourceAppId
                ResourceAppId = $resourceAppId
                ResourceDisplayName = if ($catalogEntry) { $catalogEntry.ResourceDisplayName } else { $null }
                PermissionId = $permissionId
                PermissionName = if ($catalogEntry) { $catalogEntry.PermissionValue } else { $null }
                PermissionDisplayName = if ($catalogEntry) { $catalogEntry.PermissionDisplayName } else { $null }
                PermissionDescription = if ($catalogEntry) { $catalogEntry.PermissionDescription } else { $null }
                PermissionType = $permissionType
                Status = "Configured"
                GrantStatus = "Requires validation"
            })
        }
    }

    Export-ModuleMember -Function Read-IdentityMappings, Resolve-IdentityMapping, Get-MigrationAnalysis

    [pscustomobject]@{
        ApplicationName = $appName
        SourceApplicationId = $sourceAppId
        Classification = $Export.Classification
        Workflow = $Export.Workflow
        ScimProvisioningStatus = if (Get-ObjectProperty -Object $Export -Name "Provisioning") {
            [string](Get-ObjectProperty -Object (Get-ObjectProperty -Object $Export -Name "Provisioning") -Name "Status")
        } else {
            "Not Available"
        }
        Dependencies = @($dependencies)
        PermissionAnalysis = @($permissionAnalysis)
        UnresolvedDependencyCount = @($dependencies | Where-Object { $_.ResolutionStatus -ne "Resolved" }).Count
        BlockerCount = @($dependencies | Where-Object {
            $_.ResolutionStatus -ne "Resolved" -and $_.DependencyType -in @("User", "Group")
        }).Count
    }
}
