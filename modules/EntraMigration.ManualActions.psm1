Set-StrictMode -Version Latest

function Get-ManualActionProperty {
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

function Get-ActionId {
    param(
        [Parameter(Mandatory)][string]$ApplicationId,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Description
    )

    $input = "$ApplicationId|$Category|$Description".ToLowerInvariant()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($input)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    $suffix = ([System.BitConverter]::ToString($hash)).Replace("-", "").Substring(0, 12).ToLowerInvariant()
    return "MA-$suffix"
}

function New-ManualAction {
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][object]$Analysis,
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$Reason,
        [string]$Prerequisites = "",
        [int]$Order = 50,
        [bool]$RequiredBeforeCutover = $true,
        [string]$ValidationMethod = "Administrator verification in destination tenant"
    )

    $appId = [string]$Analysis.SourceApplicationId
    [pscustomobject]@{
        ActionId = Get-ActionId -ApplicationId $appId -Category $Category -Description $Description
        ApplicationName = [string]$Analysis.ApplicationName
        SourceApplicationId = $appId
        SourceObjectId = [string](Get-ManualActionProperty -Object $Export.Input -Name "SourceObjectId")
        DestinationApplicationId = ""
        DestinationObjectId = ""
        ActionCategory = $Category
        ActionDescription = $Description
        RequiredConfiguration = $Description
        ReasonForManualIntervention = $Reason
        Prerequisites = $Prerequisites
        RecommendedExecutionOrder = $Order
        RequiredBeforeCutover = $RequiredBeforeCutover
        Status = "Pending"
        AssignedOwner = ""
        CompletionDate = ""
        ValidationMethod = $ValidationMethod
        ValidationResult = ""
        Notes = ""
    }
}

function Build-ManualActions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Export,
        [Parameter(Mandatory)][object]$Analysis
    )

    $actions = [System.Collections.Generic.List[object]]::new()
    if ($Export.Workflow -eq "Excluded") {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Excluded Application" `
            -Description "Handle this external or multitenant application through the approved separate migration process." `
            -Reason "External and multitenant applications are excluded from this framework." -Order 1 -RequiredBeforeCutover $true))
    }

    foreach ($existing in @(Get-ManualActionProperty -Object $Export -Name "ManualActions")) {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis `
            -Category ([string](Get-ManualActionProperty -Object $existing -Name "ActionCategory")) `
            -Description ([string](Get-ManualActionProperty -Object $existing -Name "ActionDescription")) `
            -Reason ([string](Get-ManualActionProperty -Object $existing -Name "Reason")) -Order 10))
    }

    $application = Get-ManualActionProperty -Object $Export -Name "Application"
    $passwordCredentials = @(Get-ManualActionProperty -Object $application -Name "passwordCredentials")
    $keyCredentials = @(Get-ManualActionProperty -Object $application -Name "keyCredentials")
    $web = Get-ManualActionProperty -Object $application -Name "web"
    $spa = Get-ManualActionProperty -Object $application -Name "spa"
    $publicClient = Get-ManualActionProperty -Object $application -Name "publicClient"
    $webRedirectUris = @(Get-ManualActionProperty -Object $web -Name "redirectUris")
    $spaRedirectUris = @(Get-ManualActionProperty -Object $spa -Name "redirectUris")
    $publicRedirectUris = @(Get-ManualActionProperty -Object $publicClient -Name "redirectUris")

    if ($passwordCredentials.Count -gt 0) {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Client Secret" `
            -Description "Generate $($passwordCredentials.Count) replacement client secret(s) in the destination and securely update the consuming application." `
            -Reason "Source client secret values cannot be exported or recovered." `
            -Prerequisites "Confirm the destination application exists and that the external application supports secret rotation." -Order 10 `
            -ValidationMethod "Authenticate the consuming application using the newly configured destination secret."))
    }
    if ($keyCredentials.Count -gt 0) {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Certificate" `
            -Description "Upload or configure $($keyCredentials.Count) replacement authentication certificate(s) in the destination and update the consuming application." `
            -Reason "Certificate public metadata is exportable, but private key material must not be exported." `
            -Prerequisites "Approved destination certificate and private key must be available through the secure certificate process." -Order 10 `
            -ValidationMethod "Authenticate with the destination certificate and verify its thumbprint and expiry date."))
    }
    if ($null -ne $application -and
        $passwordCredentials.Count -eq 0 -and
        $keyCredentials.Count -eq 0 -and
        ($webRedirectUris.Count -gt 0 -or $spaRedirectUris.Count -gt 0 -or $publicRedirectUris.Count -gt 0)) {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Authentication Method" `
            -Description "Validate the destination authentication method; create a client secret or upload a certificate only if the application is a confidential client." `
            -Reason "No source client secret or certificate exists. The destination app may use PKCE, browser delegation, SAML, or another public-client flow and must not receive an unnecessary credential." `
            -Prerequisites "Confirm the consuming application's OAuth flow and ownership of its credential store." -Order 10 `
            -ValidationMethod "Test end-to-end destination authentication without relying on a source credential."))
    }

    foreach ($dependency in $Analysis.Dependencies | Where-Object { $_.ResolutionStatus -ne "Resolved" }) {
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Identity Mapping" `
            -Description "Map source $($dependency.DependencyType) '$($dependency.StableName)' to a destination object." `
            -Reason "Destination object IDs are tenant-specific and may not be inferred from display name." `
            -Prerequisites "The destination identity must already exist." -Order 20))
    }

    foreach ($permission in $Analysis.PermissionAnalysis) {
        $permissionLabel = if ($permission.PermissionName) {
            "$($permission.ResourceDisplayName) / $($permission.PermissionName)"
        } elseif ($permission.ResourceDisplayName) {
            "$($permission.ResourceDisplayName) / permission $($permission.PermissionId)"
        } else {
            "$($permission.ResourceAppId) / permission $($permission.PermissionId)"
        }
        $actions.Add((New-ManualAction -Export $Export -Analysis $Analysis -Category "Permission Consent" `
            -Description "Validate and explicitly approve $($permission.PermissionType) permission $permissionLabel (ID: $($permission.PermissionId); resource: $($permission.ResourceAppId))." `
            -Reason "Configured permissions and granted consent are security-sensitive and must be validated independently." `
            -Prerequisites "Destination resource service principal and permission mapping must be resolved." -Order 30))
    }

    return @($actions | Sort-Object ActionId -Unique)
}

function Merge-ManualActionStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$NewActions,
        [object[]]$ExistingActions = @()
    )

    $byId = @{}
    foreach ($existing in $ExistingActions) {
        $byId[[string]$existing.ActionId] = $existing
    }

    foreach ($newAction in $NewActions) {
        $existing = $byId[[string]$newAction.ActionId]
        if ($null -ne $existing -and $existing.Status -in @("Completed", "Validated")) {
            $properties = [ordered]@{}
            foreach ($property in $existing.PSObject.Properties) {
                $properties[$property.Name] = $property.Value
            }
            foreach ($property in $newAction.PSObject.Properties) {
                if (-not $properties.Contains($property.Name) -or [string]::IsNullOrWhiteSpace([string]$properties[$property.Name])) {
                    $properties[$property.Name] = $property.Value
                }
            }
            [pscustomobject]$properties
        } else {
            $newAction
        }
    }
}

function Export-ManualActionRegister {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Actions,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter(Mandatory)][string]$ApplicationName
    )

    if (-not (Test-Path -LiteralPath $OutputFolder)) {
        New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    }
    $safeName = $ApplicationName -replace '[\\/:*?"<>|]', '_'
    $jsonPath = Join-Path $OutputFolder "$safeName-ManualActions.json"
    $csvPath = Join-Path $OutputFolder "$safeName-ManualActions.csv"
    @($Actions) | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $jsonPath -Encoding UTF8
    @($Actions) | Export-Csv -LiteralPath $csvPath -Encoding UTF8

    [pscustomobject]@{
        JsonPath = $jsonPath
        CsvPath = $csvPath
    }
}

Export-ModuleMember -Function New-ManualAction, Build-ManualActions, Merge-ManualActionStatus, Export-ManualActionRegister
