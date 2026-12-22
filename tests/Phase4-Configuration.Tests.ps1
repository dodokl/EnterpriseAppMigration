BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.Import.psm1") -Force
}

Describe "Phase 4 application configuration" {
    BeforeEach {
        $script:export = [pscustomobject]@{
            SourceTenantId = "11111111-1111-1111-1111-111111111111"
            Application = [pscustomobject]@{
                id = "22222222-2222-2222-2222-222222222222"
                appId = "33333333-3333-3333-3333-333333333333"
                displayName = "Finance Portal"
                appRoles = @([pscustomobject]@{
                    allowedMemberTypes = @("User")
                    description = "Finance user"
                    displayName = "Finance User"
                    id = "44444444-4444-4444-4444-444444444444"
                    isEnabled = $true
                    origin = "Application"
                    value = "Finance.User"
                })
                api = [pscustomobject]@{
                    requestedAccessTokenVersion = 2
                    oauth2PermissionScopes = @([pscustomobject]@{
                        adminConsentDescription = "Access Finance Portal"
                        adminConsentDisplayName = "Access Finance Portal"
                        id = "55555555-5555-5555-5555-555555555555"
                        isEnabled = $true
                        type = "User"
                        userConsentDescription = "Access Finance Portal"
                        userConsentDisplayName = "Access Finance Portal"
                        value = "access_as_user"
                    })
                }
                requiredResourceAccess = @([pscustomobject]@{
                    resourceAppId = "00000003-0000-0000-c000-000000000000"
                    resourceAccess = @([pscustomobject]@{
                        id = "66666666-6666-6666-6666-666666666666"
                        type = "Scope"
                    })
                })
            }
        }
        $script:plan = New-ImportPlan -Export $script:export `
            -DestinationTenantId "11111111-1111-1111-1111-111111111111"
    }

    It "normalizes application roles without copying read-only origin" {
        $result = ConvertTo-ApplicationUpdateBody -Export $script:export -Plan $script:plan

        $result.Application.appRoles.Count | Should -Be 1
        $result.Application.appRoles[0].value | Should -Be "Finance.User"
        $result.Application.appRoles[0].PSObject.Properties.Name | Should -Not -Contain "origin"
    }

    It "configures requested API permissions without granting consent" {
        $result = ConvertTo-ApplicationUpdateBody -Export $script:export -Plan $script:plan

        $result.Application.requiredResourceAccess.Count | Should -Be 1
        $result.ApprovalRequiredOperations | Should -Contain "Administrator consent is not granted by this operation."
    }

    It "preserves exposed OAuth scope identifiers and access token version" {
        $result = ConvertTo-ApplicationUpdateBody -Export $script:export -Plan $script:plan

        $result.Application.api.requestedAccessTokenVersion | Should -Be 2
        $result.Application.api.oauth2PermissionScopes[0].value | Should -Be "access_as_user"
    }

    It "supports strict-mode property collection counting" {
        $result = ConvertTo-ApplicationUpdateBody -Export $script:export -Plan $script:plan
        @($result.Application.PSObject.Properties).Count | Should -BeGreaterThan 0
    }
}
