BeforeAll {
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.Graph.psm1") -Force
    Import-Module (Join-Path $PSScriptRoot "..\modules\EntraMigration.Discovery.psm1") -Force
}

Describe "SCIM provisioning discovery" {
    It "classifies a service principal with a synchronization job as configured" {
        Mock -ModuleName EntraMigration.Discovery Invoke-MgGraphReadOptional {
            if ($Uri -like "*/jobs") {
                [pscustomobject]@{
                    Status = "Available"
                    Data = @([pscustomobject]@{ id = "job-1"; schedule = [pscustomobject]@{ state = "Active" } })
                    Error = $null
                }
            } else {
                [pscustomobject]@{
                    Status = "Available"
                    Data = @([pscustomobject]@{ id = "template-1" })
                    Error = $null
                }
            }
        }
        Mock -ModuleName EntraMigration.Discovery Invoke-MgGraphObjectOptional {
            [pscustomobject]@{
                Status = "Available"
                Data = [pscustomobject]@{ synchronizationRules = @() }
                Error = $null
            }
        }

        $result = Get-ScimProvisioningConfiguration -ServicePrincipalId "sp-1"

        $result.Status | Should -Be "Configured"
        $result.IsConfigured | Should -BeTrue
        $result.Jobs.Count | Should -Be 1
        $result.Schemas.Count | Should -Be 1
        $result.CredentialValuesExported | Should -BeFalse
    }

    It "does not claim SCIM is absent when permission is missing" {
        Mock -ModuleName EntraMigration.Discovery Invoke-MgGraphReadOptional {
            [pscustomobject]@{
                Status = "Permission Required"
                Data = @()
                Error = "Forbidden"
            }
        }

        $result = Get-ScimProvisioningConfiguration -ServicePrincipalId "sp-1"

        $result.Status | Should -Be "Permission Required"
        $result.IsConfigured | Should -BeFalse
    }
}
