[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$InputCsv,

    [string]$ExportFolder = (Join-Path $PSScriptRoot "..\exports"),

    [string]$IdentityMappingCsv = (Join-Path $PSScriptRoot "..\mappings\IdentityMappings.csv"),

    [string]$OutputFolder = (Join-Path $PSScriptRoot "..\reports")
)

$ErrorActionPreference = "Stop"
$projectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Inventory.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Analysis.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.ManualActions.psm1") -Force

$inventory = Read-MigrationInventory -Path $InputCsv
if ($inventory.ErrorCount -gt 0) {
    throw "Inventory validation failed. $($inventory.ErrorCount) row(s) contain errors."
}
if (-not (Test-Path -LiteralPath $ExportFolder)) {
    throw "Export folder not found: $ExportFolder"
}
if (-not (Test-Path -LiteralPath $OutputFolder)) {
    New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
}

$mappings = @()
if (Test-Path -LiteralPath $IdentityMappingCsv) {
    $mappingSet = Read-IdentityMappings -Path $IdentityMappingCsv
    if ($mappingSet.ErrorCount -gt 0) {
        throw "Identity mapping validation failed. $($mappingSet.ErrorCount) row(s) contain errors."
    }
    $mappings = @($mappingSet.Rows)
}

$applicationReports = [System.Collections.Generic.List[object]]::new()
$allDependencies = [System.Collections.Generic.List[object]]::new()
$allPermissions = [System.Collections.Generic.List[object]]::new()
$allActions = [System.Collections.Generic.List[object]]::new()

$exportFiles = @(Get-ChildItem -LiteralPath $ExportFolder -Filter "*.json" -File |
    Where-Object { $_.Name -ne "AllAppsExport.json" })
if ($exportFiles.Count -eq 0) {
    throw "No per-application JSON exports were found in: $ExportFolder"
}

foreach ($exportFile in $exportFiles) {
    $export = Get-Content -LiteralPath $exportFile.FullName -Raw | ConvertFrom-Json
    $analysis = Get-MigrationAnalysis -Export $export -Mappings $mappings
    $newActions = @(Build-ManualActions -Export $export -Analysis $analysis)

    $safeName = $analysis.ApplicationName -replace '[\\/:*?"<>|]', '_'
    $registerPath = Join-Path $OutputFolder "$safeName-ManualActions.json"
    $existingActions = @()
    if (Test-Path -LiteralPath $registerPath) {
        $existingActions = @(Get-Content -LiteralPath $registerPath -Raw | ConvertFrom-Json)
    }
    $actions = @(Merge-ManualActionStatus -NewActions $newActions -ExistingActions $existingActions)
    Export-ManualActionRegister -Actions $actions -OutputFolder $OutputFolder -ApplicationName $analysis.ApplicationName | Out-Null

    foreach ($item in $analysis.Dependencies) { $allDependencies.Add($item) }
    foreach ($item in $analysis.PermissionAnalysis) { $allPermissions.Add($item) }
    foreach ($item in $actions) { $allActions.Add($item) }

    $outstandingActions = @($actions | Where-Object { $_.Status -notin @("Completed", "Validated", "Not Required") }).Count
    $applicationReports.Add([pscustomobject]@{
        ApplicationName = $analysis.ApplicationName
        SourceApplicationId = $analysis.SourceApplicationId
        Classification = $analysis.Classification
        Workflow = $analysis.Workflow
        ScimProvisioningStatus = $analysis.ScimProvisioningStatus
        DependencyCount = $analysis.Dependencies.Count
        UnresolvedDependencyCount = $analysis.UnresolvedDependencyCount
        PermissionCount = $analysis.PermissionAnalysis.Count
        OutstandingManualActionCount = $outstandingActions
        Status = if ($analysis.Workflow -eq "Excluded") {
            "Excluded"
        } elseif ($analysis.BlockerCount -gt 0 -or $outstandingActions -gt 0) {
            "Requires Attention"
        } else {
            "Ready for Import"
        }
    })
}

@($applicationReports) | Export-Csv -LiteralPath (Join-Path $OutputFolder "MigrationReadiness.csv") -Encoding UTF8
@($allDependencies) | Export-Csv -LiteralPath (Join-Path $OutputFolder "DependencyReport.csv") -Encoding UTF8
@($allPermissions) | Export-Csv -LiteralPath (Join-Path $OutputFolder "PermissionReport.csv") -Encoding UTF8
@($allActions) | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $OutputFolder "ManualActionRegister.json") -Encoding UTF8
@($allActions) | Export-Csv -LiteralPath (Join-Path $OutputFolder "ManualActionRegister.csv") -Encoding UTF8

Write-Host "Phase 2 readiness analysis completed. Reports: $OutputFolder"
