Set-StrictMode -Version Latest

function Connect-SourceTenant {
    [CmdletBinding()]
    param(
        [switch]$Unattended,
        [switch]$UseDeviceCode,
        [string]$TenantId,
        [string]$ClientId,
        [string]$CertificateThumbprint,
        [string]$Audience = "organizations",
        [switch]$IncludeProvisioning
    )

    if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) {
        throw "Microsoft.Graph.Authentication is not installed."
    }
    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop

    $scopes = @(
        "Application.Read.All",
        "Directory.Read.All"
    )
    if ($IncludeProvisioning) {
        $scopes += "Synchronization.Read.All"
    }

    if ($Unattended) {
        if ([string]::IsNullOrWhiteSpace($TenantId) -or
            [string]::IsNullOrWhiteSpace($ClientId) -or
            [string]::IsNullOrWhiteSpace($CertificateThumbprint)) {
            throw "Unattended authentication requires TenantId, ClientId, and CertificateThumbprint."
        }

        $certificate = Get-Item "Cert:\CurrentUser\My\$CertificateThumbprint" -ErrorAction Stop
        Connect-MgGraph -TenantId $TenantId -ClientId $ClientId -Certificate $certificate -NoWelcome
    } elseif ($UseDeviceCode) {
        if ([string]::IsNullOrWhiteSpace($TenantId)) {
            Connect-MgGraph -Audience $Audience -Scopes $scopes -UseDeviceCode -NoWelcome
        } else {
            Connect-MgGraph -TenantId $TenantId -Scopes $scopes -UseDeviceCode -NoWelcome
        }
    } else {
        Connect-MgGraph -Scopes $scopes -NoWelcome
    }

    $context = Get-MgContext
    if ($null -eq $context -or [string]::IsNullOrWhiteSpace($context.TenantId)) {
        throw "Microsoft Graph authentication did not produce an active session."
    }

    Write-Host "Connected to Microsoft Graph tenant: $($context.TenantId)"
    Write-Host "Authenticated account: $($context.Account)"
}

function Invoke-MgGraphReadAll {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Uri
    )

    $result = [System.Collections.Generic.List[object]]::new()
    $nextUri = $Uri
    while ($nextUri) {
        $response = Invoke-MgGraphRequest -Method GET -Uri $nextUri -OutputType PSObject
        $values = $response.PSObject.Properties['value']
        if ($null -ne $values) {
            foreach ($item in @($values.Value)) {
                $result.Add($item)
            }
        }
        $nextLinkProperty = $response.PSObject.Properties['@odata.nextLink']
        if ($null -ne $nextLinkProperty) {
            $nextUri = $nextLinkProperty.Value
        } else {
            $nextUri = $null
        }
    }
    return @($result)
}

function Invoke-MgGraphReadOptional {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$Feature
    )

    try {
        [pscustomobject]@{
            Status = "Available"
            Data = @(Invoke-MgGraphReadAll -Uri $Uri)
            Error = $null
        }
    } catch {
        $statusCode = $null
        $statusProperty = $_.Exception.PSObject.Properties["StatusCode"]
        if ($null -ne $statusProperty) {
            $statusCode = [int]$statusProperty.Value
        }
        [pscustomobject]@{
            Status = if ($statusCode -in @(401, 403)) { "Permission Required" }
                elseif ($statusCode -eq 404) { "Not Supported" }
                else { "Unverified" }
            Data = @()
            Error = $_.Exception.Message
        }
    }
}

function Invoke-MgGraphObjectOptional {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Uri)

    try {
        [pscustomobject]@{
            Status = "Available"
            Data = Invoke-MgGraphRequest -Method GET -Uri $Uri -OutputType PSObject
            Error = $null
        }
    } catch {
        $statusCode = $null
        $statusProperty = $_.Exception.PSObject.Properties["StatusCode"]
        if ($null -ne $statusProperty) {
            $statusCode = [int]$statusProperty.Value
        }
        [pscustomobject]@{
            Status = if ($statusCode -in @(401, 403)) { "Permission Required" }
                elseif ($statusCode -eq 404) { "Not Supported" }
                else { "Unverified" }
            Data = $null
            Error = $_.Exception.Message
        }
    }
}

function Connect-DestinationTenant {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TenantId,
        [switch]$UseDeviceCode
    )

    if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) {
        throw "Microsoft.Graph.Authentication is not installed."
    }
    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop

    $scopes = @(
        "Application.ReadWrite.All",
        "Directory.Read.All"
    )
    if ($UseDeviceCode) {
        Connect-MgGraph -TenantId $TenantId -Scopes $scopes -UseDeviceCode -NoWelcome
    } else {
        Connect-MgGraph -TenantId $TenantId -Scopes $scopes -NoWelcome
    }

    $context = Get-MgContext
    if ($null -eq $context -or [string]::IsNullOrWhiteSpace($context.TenantId)) {
        throw "Destination Graph authentication did not produce an active session."
    }
    if ($context.TenantId -ne $TenantId) {
        throw "Authenticated destination tenant '$($context.TenantId)' does not match requested tenant '$TenantId'."
    }

    Write-Host "Connected to destination tenant: $($context.TenantId)"
    Write-Host "Authenticated account: $($context.Account)"
}
