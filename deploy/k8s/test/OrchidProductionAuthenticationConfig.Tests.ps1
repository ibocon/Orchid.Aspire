#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $script:RepositoryRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../..')).Path

    function Get-DeploymentDocument {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string] $Manifest,

            [Parameter(Mandatory)]
            [string] $Deployment
        )

        $Document = @($Manifest -split '(?m)^---$' | Where-Object {
                $_ -match '(?m)^kind: Deployment$' -and $_ -match "(?m)^  name: $Deployment$"
            })
        if ($Document.Count -ne 1) {
            throw "렌더링 결과에서 Deployment/$Deployment 문서를 하나로 특정하지 못했다: $($Document.Count)개"
        }

        return $Document[0]
    }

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

        $Document = Get-DeploymentDocument -Manifest $Manifest -Deployment $Deployment
        $Pattern = '(?m)^ +- name: {0}\n +value: (?<Value>\S+)$' -f [regex]::Escape($Name)
        return @([regex]::Matches($Document, $Pattern) | ForEach-Object { $_.Groups['Value'].Value })
    }
}

Describe 'Orchid production 토큰 검증 설정' {
    BeforeAll {
        $Path = Join-Path -Path $script:RepositoryRoot -ChildPath 'deploy/k8s/overlays/production'
        $script:Manifest = (kubectl kustomize $Path) -join "`n"
        if ($LASTEXITCODE -ne 0) {
            throw "production overlay 렌더링에 실패했다: $LASTEXITCODE"
        }

        $script:Deployments = @('orchid-api-gateway', 'orchid-clipboard')
    }

    It 'production deployments receive the clipboard audience' {
        foreach ($Deployment in $script:Deployments) {
            # When
            $Values = @(Get-DeploymentEnvironmentValue -Manifest $script:Manifest -Deployment $Deployment -Name 'Authentication__Audience')

            # Then
            $Values | Should -HaveCount 1 -Because "$Deployment 는 audience를 하나만 받아야 한다"
            $Values[0] | Should -BeExactly 'orchid-clipboard'
        }
    }

    It 'production deployments receive the garden-production issuer' {
        foreach ($Deployment in $script:Deployments) {
            # When
            $Values = @(Get-DeploymentEnvironmentValue -Manifest $script:Manifest -Deployment $Deployment -Name 'Authentication__Authority')

            # Then
            $Values | Should -HaveCount 1 -Because "$Deployment 는 issuer를 하나만 받아야 한다"
            $Values[0] | Should -BeExactly 'https://prod.botanicsoft.com/keycloak/realms/garden-production'
        }
    }

    It 'production gateway receives no clipboard destination variable' {
        # When
        $Document = Get-DeploymentDocument -Manifest $script:Manifest -Deployment 'orchid-api-gateway'

        # Then
        $Document | Should -Not -Match 'ReverseProxy__Clusters__clipboard-cluster__Destinations'
    }
}
