BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.Import.psm1") -Force
}

Describe "Phase 3 import naming and transformation" {
    BeforeEach {
        $script:export = [pscustomobject]@{
            SourceTenantId = "11111111-1111-1111-1111-111111111111"
            Application = [pscustomobject]@{
                id = "22222222-2222-2222-2222-222222222222"
                appId = "33333333-3333-3333-3333-333333333333"
                displayName = "Finance Portal"
                signInAudience = "AzureADMyOrg"
                identifierUris = @("https://finance.example.test")
                tags = @()
                requiredResourceAccess = @()
                appRoles = @()
                api = [pscustomobject]@{}
                web = [pscustomobject]@{}
                spa = [pscustomobject]@{}
                publicClient = [pscustomobject]@{}
            }
        }
    }

    It "prefixes the destination name for a same-tenant test" {
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "11111111-1111-1111-1111-111111111111"

        $plan.IsSameTenant | Should -BeTrue
        $plan.DestinationDisplayName | Should -Be "TEST-Finance Portal"
        $plan.ManualActions.Count | Should -Be 1
    }

    It "preserves the source name in another tenant" {
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "99999999-9999-9999-9999-999999999999"

        $plan.IsSameTenant | Should -BeFalse
        $plan.DestinationDisplayName | Should -Be "Finance Portal"
        $plan.Omissions.Count | Should -Be 0
    }

    It "omits source identifier URIs during a same-tenant test" {
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "11111111-1111-1111-1111-111111111111"
        $body = ConvertTo-ApplicationCreateBody -Export $script:export -Plan $plan

        $body.displayName | Should -Be "TEST-Finance Portal"
        $body.PSObject.Properties.Name | Should -Not -Contain "identifierUris"
        $body.tags | Should -Contain "EntraMigration:11111111-1111-1111-1111-111111111111:33333333-3333-3333-3333-333333333333"
    }

    It "keeps identifier URIs in a different destination tenant" {
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "99999999-9999-9999-9999-999999999999"
        $body = ConvertTo-ApplicationCreateBody -Export $script:export -Plan $plan

        $body.identifierUris | Should -Contain "https://finance.example.test"
        $body.displayName | Should -Be "Finance Portal"
    }

    It "does not send unsupported permission or role definitions during core creation" {
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "99999999-9999-9999-9999-999999999999"
        $body = ConvertTo-ApplicationCreateBody -Export $script:export -Plan $plan

        $body.PSObject.Properties.Name | Should -Not -Contain "requiredResourceAccess"
        $body.PSObject.Properties.Name | Should -Not -Contain "appRoles"
        $body.PSObject.Properties.Name | Should -Not -Contain "api"
    }

    It "reads Graph values returned as dictionaries" {
        $response = @{
            id = "44444444-4444-4444-4444-444444444444"
            appId = "55555555-5555-5555-5555-555555555555"
            tags = @("migration")
        }

        Get-ImportProperty -Object $response -Name "id" |
            Should -Be "44444444-4444-4444-4444-444444444444"
        Get-ImportProperty -Object $response -Name "appId" |
            Should -Be "55555555-5555-5555-5555-555555555555"
        @(Get-ImportProperty -Object $response -Name "tags") |
            Should -Contain "migration"
    }

    It "serializes a single redirect URI as an array" {
        $script:export.Application.web = [pscustomobject]@{
            redirectUris = "https://finance.example.test/callback"
        }
        $plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "99999999-9999-9999-9999-999999999999"
        $body = ConvertTo-ApplicationCreateBody -Export $script:export -Plan $plan
        $json = $body | ConvertTo-Json -Depth 20
        $roundTrip = $json | ConvertFrom-Json

        $json | Should -Match '"redirectUris":\s*\['
    }
}
