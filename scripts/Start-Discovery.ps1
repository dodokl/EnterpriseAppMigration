[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$InputCsv,

    [string]$OutputFolder = (Join-Path $PSScriptRoot "..\exports\discovery"),

    [bool]$UseDeviceCode = $true,

    [string]$TenantId,

    [string]$Audience = "organizations",

    [switch]$IncludeProvisioning
)

$ErrorActionPreference = "Stop"
$projectRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Inventory.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Graph.psm1") -Force
Import-Module (Join-Path $projectRoot "modules\EntraMigration.Discovery.psm1") -Force

$inventory = Read-MigrationInventory -Path $InputCsv
if ($inventory.ErrorCount -gt 0) {
    throw "Inventory validation failed. $($inventory.ErrorCount) row(s) contain errors."
}

Connect-SourceTenant -UseDeviceCode:$UseDeviceCode -TenantId $TenantId -Audience $Audience `
    -IncludeProvisioning:$IncludeProvisioning
$results = foreach ($row in $inventory.Rows) {
    Export-MigrationApplication -InventoryRow $row -OutputFolder $OutputFolder -DiscoveryOnly
}

$summaryPath = Join-Path $OutputFolder "DiscoverySummary.csv"
@($results) | Export-Csv -LiteralPath $summaryPath -Encoding UTF8
Write-Host "Discovery completed. Summary: $summaryPath"
