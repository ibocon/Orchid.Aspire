#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $script:RepositoryRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../..')).Path

    function Get-DeploymentEnvironmentValue {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string] $Manifest,

            [Parameter(Mandatory)]
            [string] $Deployment,

            [Parameter(Mandatory)]
            [string] $Name
        )

        $Document = @($Manifest -split '(?m)^---$' | Where-Object {
                $_ -match '(?m)^kind: Deployment$' -and $_ -match "(?m)^  name: $Deployment$"
            })
        if ($Document.Count -ne 1) {
            throw "렌더링 결과에서 Deployment/$Deployment 문서를 하나로 특정하지 못했다: $($Document.Count)개"
        }

        $Pattern = '(?m)^ +- name: {0}\n +value: (?<Value>\S+)$' -f [regex]::Escape($Name)
        return @([regex]::Matches($Document[0], $Pattern) | ForEach-Object { $_.Groups['Value'].Value })
    }
}

Describe 'Orchid 토큰 검증 설정' {
    BeforeAll {
        $Path = Join-Path -Path $script:RepositoryRoot -ChildPath 'deploy/k8s/overlays/staging'
        $script:Manifest = (kubectl kustomize $Path) -join "`n"
        $script:Deployments = @('orchid-api-gateway', 'orchid-clipboard')
    }

    It 'staging deployments receive the clipboard audience' {
        foreach ($Deployment in $script:Deployments) {
            # When
            $Values = @(Get-DeploymentEnvironmentValue -Manifest $script:Manifest -Deployment $Deployment -Name 'Authentication__Audience')

            # Then
            $Values | Should -HaveCount 1 -Because "$Deployment 는 audience를 하나만 받아야 한다"
            $Values[0] | Should -BeExactly 'orchid-clipboard'
        }
    }

    It 'staging deployments receive the garden-staging issuer' {
        foreach ($Deployment in $script:Deployments) {
            # When
            $Values = @(Get-DeploymentEnvironmentValue -Manifest $script:Manifest -Deployment $Deployment -Name 'Authentication__Authority')

            # Then
            $Values | Should -HaveCount 1 -Because "$Deployment 는 issuer를 하나만 받아야 한다"
            $Values[0] | Should -BeExactly 'https://stag.botanicsoft.com/keycloak/realms/garden-staging'
        }
    }
}
