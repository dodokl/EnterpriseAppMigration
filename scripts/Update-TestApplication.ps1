[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ExportFolder,

    [Parameter(Mandatory)]
    [string]$DestinationTenantId,

    [Parameter(Mandatory)]
    [string]$SourceApplicationId,

    [string]$StateFolder = (Join-Path $PSScriptRoot "..\state"),

    [string]$ReportFolder = (Join-Path $PSScriptRoot "..\reports"),

    [switch]$UseDeviceCode,

    [switch]$Execute,

    [switch]$ConfirmConfigurationUpdate
)

$ErrorActionPreference = "Stop"
$projectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Graph.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Import.psm1") -Force

if ($Execute -and -not $ConfirmConfigurationUpdate) {
    throw "Executing Phase 4 updates requires both -Execute and -ConfirmConfigurationUpdate."
}

$exportFiles = @(Get-ChildItem -LiteralPath $ExportFolder -Filter "*.json" -File)
$match = foreach ($file in $exportFiles) {
    $candidate = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
    $sourceApplication = Get-ImportProperty -Object $candidate -Name "Application"
    if ([string](Get-ImportProperty -Object $sourceApplication -Name "appId") -eq $SourceApplicationId) {
        $candidate
    }
}
if (@($match).Count -ne 1) {
    throw "Expected exactly one export for source application $SourceApplicationId; found $(@($match).Count)."
}

$export = @($match)[0]
$plan = New-ImportPlan -Export $export -DestinationTenantId $DestinationTenantId
$update = ConvertTo-ApplicationUpdateBody -Export $export -Plan $plan

if ($Execute) {
    Connect-DestinationTenant -TenantId $DestinationTenantId -UseDeviceCode:$UseDeviceCode
    $result = Update-MigrationApplicationConfiguration -Export $export `
        -DestinationTenantId $DestinationTenantId `
        -StateFolder $StateFolder `
        -ConfirmConfigurationUpdate
    $operations = @($result.Operations)
    $status = "Applied"
    $destinationApplicationId = $result.DestinationApplicationId
    $destinationApplicationObjectId = $result.DestinationApplicationObjectId
    $destinationExists = $true
} else {
    $operations = @($update.PlannedOperations)
    $status = "DryRun"
    $destinationApplicationId = ""
    $destinationApplicationObjectId = ""
    $destinationExists = "Not checked (dry run)"
}

if (-not (Test-Path -LiteralPath $ReportFolder)) {
    New-Item -Path $ReportFolder -ItemType Directory -Force | Out-Null
}
$report = [pscustomobject]@{
    Mode = $status
    SourceApplicationId = $plan.SourceApplicationId
    SourceDisplayName = $plan.SourceDisplayName
    DestinationDisplayName = $plan.DestinationDisplayName
    DestinationTenantId = $DestinationTenantId
    DestinationExists = $destinationExists
    DestinationApplicationId = $destinationApplicationId
    DestinationApplicationObjectId = $destinationApplicationObjectId
    Operations = ($operations -join "; ")
    ManualApprovals = ($update.ApprovalRequiredOperations -join "; ")
}
$reportPath = Join-Path $ReportFolder "ConfigurationUpdateReport.csv"
@($report) | Export-Csv -LiteralPath $reportPath -Encoding UTF8

Write-Host "Phase 4 configuration plan completed. Report: $reportPath"
