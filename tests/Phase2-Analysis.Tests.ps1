BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.Analysis.psm1") -Force
}

Describe "Phase 2 identity and dependency analysis" {
    It "does not resolve an identity without an explicit destination ID" {
        $mapping = [pscustomobject]@{
            SourceType = "User"
            SourceId = "11111111-1111-1111-1111-111111111111"
            DestinationId = ""
            MappingStatus = "Pending"
            ValidationErrors = @()
        }

        $result = Resolve-IdentityMapping -Mappings @($mapping) `
            -SourceType "User" -SourceId "11111111-1111-1111-1111-111111111111"

        $result.ResolutionStatus | Should -Be "Manual"
        $result.DestinationId | Should -BeNullOrEmpty
    }

    It "resolves only a matching source type and ID" {
        $mapping = [pscustomobject]@{
            SourceType = "Group"
            SourceId = "22222222-2222-2222-2222-222222222222"
            DestinationId = "33333333-3333-3333-3333-333333333333"
            MappingStatus = "Resolved"
            ValidationErrors = @()
        }

        $wrongType = Resolve-IdentityMapping -Mappings @($mapping) `
            -SourceType "User" -SourceId "22222222-2222-2222-2222-222222222222"
        $correct = Resolve-IdentityMapping -Mappings @($mapping) `
            -SourceType "Group" -SourceId "22222222-2222-2222-2222-222222222222"

        $wrongType.ResolutionStatus | Should -Be "Unmapped"
        $correct.ResolutionStatus | Should -Be "Resolved"
        $correct.DestinationId | Should -Be "33333333-3333-3333-3333-333333333333"
    }

    It "separates configured permissions from validated grants" {
        $export = [pscustomobject]@{
            Classification = "App Registration / Service Principal"
            Workflow = "Workflow A"
            Input = [pscustomobject]@{ DisplayName = "Test App" }
            Application = [pscustomobject]@{
                appId = "44444444-4444-4444-4444-444444444444"
                displayName = "Test App"
                requiredResourceAccess = @(
                    [pscustomobject]@{
                        resourceAppId = "00000003-0000-0000-c000-000000000000"
                        resourceAccess = @(
                            [pscustomobject]@{
                                id = "55555555-5555-5555-5555-555555555555"
                                type = "Role"
                            }
                        )
                    }
                )
            }
            ServicePrincipal = $null
            PermissionCatalog = @(
                [pscustomobject]@{
                    ResourceAppId = "00000003-0000-0000-c000-000000000000"
                    ResourceDisplayName = "Microsoft Graph"
                    PermissionId = "55555555-5555-5555-5555-555555555555"
                    PermissionType = "Role"
                    PermissionValue = "User.Read.All"
                    PermissionDisplayName = "Read all users' full profiles"
                    PermissionDescription = "Allows reading users."
                }
            )
            ApplicationOwners = @()
            ServicePrincipalOwners = @()
            AppRoleAssignments = @()
            OAuth2PermissionGrants = @()
        }

        $analysis = Get-MigrationAnalysis -Export $export

        $analysis.PermissionAnalysis.Count | Should -Be 1
        $analysis.PermissionAnalysis[0].Status | Should -Be "Configured"
        $analysis.PermissionAnalysis[0].GrantStatus | Should -Be "Requires validation"
        $analysis.PermissionAnalysis[0].ResourceDisplayName | Should -Be "Microsoft Graph"
        $analysis.PermissionAnalysis[0].PermissionName | Should -Be "User.Read.All"
        $analysis.Dependencies | Where-Object { $_.Usage -eq "RequiredResourceAccess" } |
            Should -Not -BeNullOrEmpty
        $resourceDependency = $analysis.Dependencies |
            Where-Object { $_.Usage -eq "RequiredResourceAccess" } |
            Select-Object -First 1
        $resourceDependency.StableName | Should -Be "Microsoft Graph [00000003-0000-0000-c000-000000000000]"
    }
}
