[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ExportFolder,

    [Parameter(Mandatory)]
    [string]$DestinationTenantId,

    [Parameter(Mandatory)]
    [string]$SourceApplicationId,

    [switch]$UseDeviceCode
)

$ErrorActionPreference = "Stop"
$projectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Graph.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Import.psm1") -Force

$match = foreach ($file in @(Get-ChildItem -LiteralPath $ExportFolder -Filter "*.json" -File)) {
    $candidate = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
    $application = Get-ImportProperty -Object $candidate -Name "Application"
    if ([string](Get-ImportProperty -Object $application -Name "appId") -eq $SourceApplicationId) {
        $candidate
    }
}
if (@($match).Count -ne 1) {
    throw "Expected exactly one source export for $SourceApplicationId; found $(@($match).Count)."
}

Connect-DestinationTenant -TenantId $DestinationTenantId -UseDeviceCode:$UseDeviceCode
$plan = New-ImportPlan -Export @($match)[0] -DestinationTenantId $DestinationTenantId
$escapedName = $plan.DestinationDisplayName.Replace("'", "''")
$response = Invoke-MgGraphRequest -Method GET `
    -Uri "/v1.0/applications?`$filter=displayName eq '$escapedName'" `
    -OutputType PSObject
$applications = @(Get-ImportProperty -Object $response -Name "value") |
    Where-Object { @(Get-ImportProperty -Object $_ -Name "tags") -contains $plan.MigrationMarker }

if (@($applications).Count -ne 1) {
    [pscustomobject]@{
        DestinationTenantId = $DestinationTenantId
        DisplayName = $plan.DestinationDisplayName
        ApplicationExists = $false
        ApplicationId = ""
        ObjectId = ""
        ServicePrincipalExists = $false
        ServicePrincipalObjectId = ""
        Detail = "No unique migration-marked application was found."
    }
    return
}

$application = @($applications)[0]
$applicationId = [string](Get-ImportProperty -Object $application -Name "appId")
$spResponse = Invoke-MgGraphRequest -Method GET `
    -Uri "/v1.0/servicePrincipals?`$filter=appId eq '$applicationId'" `
    -OutputType PSObject
$servicePrincipal = @(Get-ImportProperty -Object $spResponse -Name "value") |
    Select-Object -First 1

[pscustomobject]@{
    DestinationTenantId = $DestinationTenantId
    DisplayName = $plan.DestinationDisplayName
    ApplicationExists = $true
    ApplicationId = $applicationId
    ObjectId = [string](Get-ImportProperty -Object $application -Name "id")
    ServicePrincipalExists = ($null -ne $servicePrincipal)
    ServicePrincipalObjectId = [string](Get-ImportProperty -Object $servicePrincipal -Name "id")
    Detail = "Verified through Microsoft Graph; no changes were made."
}
