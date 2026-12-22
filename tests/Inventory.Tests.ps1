BeforeAll {
    $modulePath = Join-Path $PSScriptRoot "..\modules\EntraMigration.Inventory.psm1"
    Import-Module $modulePath -Force
}

Describe "Read-MigrationInventory" {
    It "accepts a valid GUID inventory" {
        $temp = Join-Path ([System.IO.Path]::GetTempPath()) "inventory-valid-$([guid]::NewGuid()).csv"
        @"
SourceObjectId,SourceAppId,DisplayName
11111111-1111-1111-1111-111111111111,22222222-2222-2222-2222-222222222222,Test App
"@ | Set-Content -LiteralPath $temp -Encoding UTF8

        $result = Read-MigrationInventory -Path $temp

        $result.ErrorCount | Should -Be 0
        $result.Rows.Count | Should -Be 1
        Remove-Item -LiteralPath $temp -Force
    }

    It "rejects missing identifiers" {
        $temp = Join-Path ([System.IO.Path]::GetTempPath()) "inventory-empty-$([guid]::NewGuid()).csv"
        "SourceObjectId,SourceAppId,DisplayName`n,,Test App" | Set-Content -LiteralPath $temp -Encoding UTF8

        $result = Read-MigrationInventory -Path $temp

        $result.ErrorCount | Should -Be 1
        $result.Rows[0].ValidationErrors.Count | Should -BeGreaterThan 0
        Remove-Item -LiteralPath $temp -Force
    }

    It "detects duplicate object and app identifiers" {
        $temp = Join-Path ([System.IO.Path]::GetTempPath()) "inventory-dupe-$([guid]::NewGuid()).csv"
        @"
SourceObjectId,SourceAppId,DisplayName
11111111-1111-1111-1111-111111111111,22222222-2222-2222-2222-222222222222,Test One
11111111-1111-1111-1111-111111111111,22222222-2222-2222-2222-222222222222,Test Two
"@ | Set-Content -LiteralPath $temp -Encoding UTF8

        $result = Read-MigrationInventory -Path $temp

        $result.ErrorCount | Should -Be 1
        $result.Rows[1].ValidationErrors.Count | Should -Be 2
        Remove-Item -LiteralPath $temp -Force
    }
}
