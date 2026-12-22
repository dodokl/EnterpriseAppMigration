[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ExportFolder,

    [Parameter(Mandatory)]
    [string]$DestinationTenantId,

    [string]$SourceApplicationId,

    [string]$StateFolder = (Join-Path $PSScriptRoot "..\state"),

    [string]$ReportFolder = (Join-Path $PSScriptRoot "..\reports"),

    [switch]$UseDeviceCode,

    [switch]$Execute,

    [switch]$ConfirmTestImport
)

$ErrorActionPreference = "Stop"
$projectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Graph.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Import.psm1") -Force

if ($Execute -and -not $ConfirmTestImport) {
    throw "Executing a test import requires both -Execute and -ConfirmTestImport."
}
if (-not (Test-Path -LiteralPath $ExportFolder)) {
    throw "Export folder not found: $ExportFolder"
}

$exports = @(Get-ChildItem -LiteralPath $ExportFolder -Filter "*.json" -File |
    Where-Object { $_.Name -ne "AllAppsExport.json" } |
    ForEach-Object {
        [pscustomobject]@{
            File = $_
            Data = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        }
    })

if ($SourceApplicationId) {
    $exports = @($exports | Where-Object {
        $application = Get-ImportProperty -Object $_.Data -Name "Application"
        [string](Get-ImportProperty -Object $application -Name "appId") -eq $SourceApplicationId
    })
}
if ($exports.Count -eq 0) {
    throw "No matching application exports were found."
}

if ($Execute) {
    Connect-DestinationTenant -TenantId $DestinationTenantId -UseDeviceCode:$UseDeviceCode
}

$results = foreach ($item in $exports) {
    $plan = New-ImportPlan -Export $item.Data -DestinationTenantId $DestinationTenantId
    if ($Execute) {
        $result = Import-MigrationApplication -Export $item.Data `
            -DestinationTenantId $DestinationTenantId `
            -StateFolder $StateFolder `
            -ConfirmTestImport
        [pscustomobject]@{
            Mode = "TestImport"
            SourceApplicationId = $plan.SourceApplicationId
            SourceDisplayName = $plan.SourceDisplayName
            DestinationDisplayName = $plan.DestinationDisplayName
            SourceTenantId = $plan.SourceTenantId
            DestinationTenantId = $plan.DestinationTenantId
            SameTenant = $plan.IsSameTenant
            CreatedApplication = $result.CreatedApplication
            CreatedServicePrincipal = $result.CreatedServicePrincipal
            DestinationApplicationId = [string](Get-ImportProperty -Object $result.Application -Name "appId")
            DestinationObjectId = [string](Get-ImportProperty -Object $result.Application -Name "id")
            DestinationServicePrincipalId = [string](Get-ImportProperty -Object $result.ServicePrincipal -Name "id")
            StatePath = $result.StatePath
            Notes = ($plan.ManualActions -join "; ")
        }
    } else {
        [pscustomobject]@{
            Mode = "DryRun"
            SourceApplicationId = $plan.SourceApplicationId
            SourceDisplayName = $plan.SourceDisplayName
            DestinationDisplayName = $plan.DestinationDisplayName
            SourceTenantId = $plan.SourceTenantId
            DestinationTenantId = $plan.DestinationTenantId
            SameTenant = $plan.IsSameTenant
            Operations = ($plan.Operations -join "; ")
            Omissions = ($plan.Omissions -join "; ")
            ManualActions = ($plan.ManualActions -join "; ")
        }
    }
}

if (-not (Test-Path -LiteralPath $ReportFolder)) {
    New-Item -Path $ReportFolder -ItemType Directory -Force | Out-Null
}
$reportPath = Join-Path $ReportFolder "TestImportReport.csv"
@($results) | Export-Csv -LiteralPath $reportPath -Encoding UTF8

Write-Host "Test import planning completed. Report: $reportPath"
if ($Execute) {
    Write-Host "Approved destination writes completed."
}
