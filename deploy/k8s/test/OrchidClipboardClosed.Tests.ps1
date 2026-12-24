#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $script:RepositoryRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../..')).Path

    function Get-RenderedDocument {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string] $Manifest,

            [Parameter(Mandatory)]
            [string] $Kind,

            [Parameter(Mandatory)]
            [string] $Name
        )

        $Document = @($Manifest -split '(?m)^---$' | Where-Object {
                $_ -match "(?m)^kind: $Kind$" -and $_ -match "(?m)^  name: $Name$"
            })
        if ($Document.Count -ne 1) {
            throw "렌더링 결과에서 $Kind/$Name 문서를 하나로 특정하지 못했다: $($Document.Count)개"
        }

        return $Document[0]
    }

    function Get-GatewayProxySetting {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string] $Manifest
        )

        $Document = Get-RenderedDocument -Manifest $Manifest -Kind 'ConfigMap' -Name 'orchid-api-gateway-config-map'
        $Json = [regex]::Match($Document, '(?m)^  appsettings\.json: \|\n(?<Json>(?:    .*\n|\n)+)').Groups['Json'].Value
        return ($Json | ConvertFrom-Json -AsHashtable)['ReverseProxy']
    }
}

Describe 'Orchid 클립보드 경로 닫힘' -ForEach @('production') {
    BeforeAll {
        $Path = Join-Path -Path $script:RepositoryRoot -ChildPath "deploy/k8s/overlays/$_"
        $script:Manifest = (kubectl kustomize $Path) -join "`n"
    }

    It 'Given <_> overlay, clipboard cluster has no destination' {
        # Given
        $ExpectedPaths = @{
            'clipboard-subpath-route'    = '/orchid/api/clipboard/{**catch-all}'
            'realtime-hub-subpath-route' = '/orchid/hubs/clipboard/{**catch-all}'
            'clipboard-route'            = '/api/clipboard/{**catch-all}'
            'realtime-hub-route'         = '/hubs/clipboard/{**catch-all}'
        }

        # When
        $Proxy = Get-GatewayProxySetting -Manifest $script:Manifest

        # Then
        $Proxy['Clusters'].Keys | Should -Contain 'clipboard-cluster'
        $Proxy['Clusters']['clipboard-cluster']['Destinations'].Count | Should -Be 0
        foreach ($RouteName in $ExpectedPaths.Keys) {
            $Proxy['Routes'][$RouteName]['ClusterId'] | Should -Be 'clipboard-cluster'
            $Proxy['Routes'][$RouteName]['Match']['Path'] | Should -Be $ExpectedPaths[$RouteName]
        }
    }
}

Describe 'Orchid 게이트웨이 설정 revision' -ForEach @('staging', 'production') {
    BeforeAll {
        $Path = Join-Path -Path $script:RepositoryRoot -ChildPath "deploy/k8s/overlays/$_"
        $script:Manifest = (kubectl kustomize $Path) -join "`n"
    }

    It 'Given <_> overlay, gateway pod template carries the config revision' {
        # Given
        $Deployment = Get-RenderedDocument -Manifest $script:Manifest -Kind 'Deployment' -Name 'orchid-api-gateway'

        # When
        $PodTemplate = [regex]::Match($Deployment, '(?ms)^  template:\n(?<Body>.*)').Groups['Body'].Value

        # Then
        $PodTemplate | Should -Match '(?m)^    metadata:\n      annotations:\n        orchid\.botanicsoft\.com/config-revision: clipboard-closed$'
    }
}
