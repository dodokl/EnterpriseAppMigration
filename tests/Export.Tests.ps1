BeforeAll {
    $inventoryModule = Join-Path $PSScriptRoot "..\modules\EntraMigration.Inventory.psm1"
    Import-Module $inventoryModule -Force
}

Describe "Phase 1 export contract" {
    It "inventory rows expose all migration fields" {
        $temp = Join-Path ([System.IO.Path]::GetTempPath()) "inventory-contract-$([guid]::NewGuid()).csv"
        "SourceObjectId,SourceAppId,DisplayName,MigrationWave,MigrationPriority,MigrationStatus,Notes`n11111111-1111-1111-1111-111111111111,22222222-2222-2222-2222-222222222222,Test,1,High,Discovered,note" |
            Set-Content -LiteralPath $temp -Encoding UTF8

        $result = Read-MigrationInventory -Path $temp
        $row = $result.Rows[0]

        $row.PSObject.Properties.Name | Should -Contain "SourceObjectId"
        $row.PSObject.Properties.Name | Should -Contain "SourceAppId"
        $row.PSObject.Properties.Name | Should -Contain "MigrationStatus"
        $row.PSObject.Properties.Name | Should -Contain "ValidationErrors"
        Remove-Item -LiteralPath $temp -Force
    }
}
