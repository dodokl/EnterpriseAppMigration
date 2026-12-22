BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.ManualActions.psm1") -Force
}

Describe "Phase 2 manual action persistence" {
    BeforeEach {
        $script:export = [pscustomobject]@{
            Workflow = "Workflow A"
            Input = [pscustomobject]@{
                SourceObjectId = "11111111-1111-1111-1111-111111111111"
            }
            Application = $null
            ManualActions = @()
        }
        $script:analysis = [pscustomobject]@{
            ApplicationName = "Test App"
            SourceApplicationId = "22222222-2222-2222-2222-222222222222"
            Dependencies = @()
            PermissionAnalysis = @()
        }
    }

    It "creates stable action IDs" {
        $first = New-ManualAction -Export $script:export -Analysis $script:analysis `
            -Category "Credentials" -Description "Replace client secret" -Reason "Secret unavailable"
        $second = New-ManualAction -Export $script:export -Analysis $script:analysis `
            -Category "Credentials" -Description "Replace client secret" -Reason "Secret unavailable"

        $first.ActionId | Should -Be $second.ActionId
        $first.ActionId | Should -Match '^MA-[0-9a-f]{12}$'
    }

    It "preserves completed status during regeneration" {
        $action = New-ManualAction -Export $script:export -Analysis $script:analysis `
            -Category "Credentials" -Description "Replace client secret" -Reason "Secret unavailable"
        $completed = $action | Select-Object *
        $completed.Status = "Completed"
        $completed.CompletionDate = "2026-12-22"
        $completed.AssignedOwner = "Administrator"

        $merged = @(Merge-ManualActionStatus -NewActions @($action) -ExistingActions @($completed))[0]

        $merged.Status | Should -Be "Completed"
        $merged.CompletionDate | Should -Be "2026-12-22"
        $merged.AssignedOwner | Should -Be "Administrator"
    }

    It "does not turn an unresolved user dependency into an automatic mapping" {
        $script:analysis.Dependencies = @(
            [pscustomobject]@{
                DependencyType = "User"
                StableName = "user@example.com"
                ResolutionStatus = "Unmapped"
            }
        )

        $actions = @(Build-ManualActions -Export $script:export -Analysis $script:analysis)

        $mappingAction = @($actions | Where-Object ActionCategory -eq "Identity Mapping")
        $mappingAction.Count | Should -Be 1
        $mappingAction[0].Status | Should -Be "Pending"
    }

    It "creates a credential decision task when a web app has no source credential" {
        $script:export.Application = [pscustomobject]@{
            passwordCredentials = @()
            keyCredentials = @()
            web = [pscustomobject]@{ redirectUris = @("https://app.example.test/") }
            spa = [pscustomobject]@{ redirectUris = @() }
            publicClient = [pscustomobject]@{ redirectUris = @() }
        }

        $actions = @(Build-ManualActions -Export $script:export -Analysis $script:analysis)

        $actions.Count | Should -Be 1
        $actions[0].ActionCategory | Should -Be "Authentication Method"
        $actions[0].ActionDescription | Should -Match "client secret or upload a certificate only if"
    }

    It "creates a client secret task when source credential metadata exists" {
        $script:export.Application = [pscustomobject]@{
            passwordCredentials = @([pscustomobject]@{ keyId = "credential-1" })
            keyCredentials = @()
            web = [pscustomobject]@{ redirectUris = @("https://app.example.test/") }
            spa = [pscustomobject]@{ redirectUris = @() }
            publicClient = [pscustomobject]@{ redirectUris = @() }
        }

        $actions = @(Build-ManualActions -Export $script:export -Analysis $script:analysis)

        $actions.ActionCategory | Should -Contain "Client Secret"
        $actions | Where-Object ActionCategory -eq "Client Secret" |
            Select-Object -ExpandProperty ActionDescription |
            Should -Match "1 replacement client secret"
    }
}
