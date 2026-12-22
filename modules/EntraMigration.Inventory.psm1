Set-StrictMode -Version Latest

function Get-InventoryColumnValue {
    param(
        [Parameter(Mandatory)]$Row,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $Row.PSObject.Properties | Where-Object { $_.Name -ieq $Name } | Select-Object -First 1
    if ($null -eq $property) {
        return ""
    }
    return [string]$property.Value
}

function Read-MigrationInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Inventory file not found: $Path"
    }

    $rows = @(Import-Csv -LiteralPath $Path)
    $seenAppIds = @{}
    $seenObjectIds = @{}
    $validated = [System.Collections.Generic.List[object]]::new()

    for ($index = 0; $index -lt $rows.Count; $index++) {
        $row = $rows[$index]
        $objectId = Get-InventoryColumnValue -Row $row -Name "SourceObjectId"
        $appId = Get-InventoryColumnValue -Row $row -Name "SourceAppId"
        $errors = [System.Collections.Generic.List[string]]::new()

        if ([string]::IsNullOrWhiteSpace($objectId) -and [string]::IsNullOrWhiteSpace($appId)) {
            $errors.Add("Both SourceObjectId and SourceAppId are empty.")
        }
        if (-not [string]::IsNullOrWhiteSpace($objectId) -and
            $objectId -notmatch '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') {
            $errors.Add("SourceObjectId is not a valid GUID.")
        }
        if (-not [string]::IsNullOrWhiteSpace($appId) -and
            $appId -notmatch '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') {
            $errors.Add("SourceAppId is not a valid GUID.")
        }

        if (-not [string]::IsNullOrWhiteSpace($objectId)) {
            $key = $objectId.ToLowerInvariant()
            if ($seenObjectIds.ContainsKey($key)) {
                $errors.Add("Duplicate SourceObjectId; first seen at CSV row $($seenObjectIds[$key]).")
            } else {
                $seenObjectIds[$key] = $index + 2
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($appId)) {
            $key = $appId.ToLowerInvariant()
            if ($seenAppIds.ContainsKey($key)) {
                $errors.Add("Duplicate SourceAppId; first seen at CSV row $($seenAppIds[$key]).")
            } else {
                $seenAppIds[$key] = $index + 2
            }
        }

        $validated.Add([pscustomobject]@{
            CsvRow = $index + 2
            SourceObjectId = $objectId.Trim()
            SourceAppId = $appId.Trim()
            DisplayName = Get-InventoryColumnValue -Row $row -Name "DisplayName"
            MigrationWave = Get-InventoryColumnValue -Row $row -Name "MigrationWave"
            MigrationPriority = Get-InventoryColumnValue -Row $row -Name "MigrationPriority"
            MigrationStatus = Get-InventoryColumnValue -Row $row -Name "MigrationStatus"
            Notes = Get-InventoryColumnValue -Row $row -Name "Notes"
            ValidationErrors = @($errors)
        })
    }

    [pscustomobject]@{
        Path = $Path
        Rows = @($validated)
        ErrorCount = @($validated | Where-Object { $_.ValidationErrors.Count -gt 0 }).Count
    }
}
