#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $script:RepositoryRoot = (Resolve-Path -Path (Join-Path -Path $PSScriptRoot -ChildPath '../../..')).Path
    $script:DestinationName = 'ReverseProxy__Clusters__clipboard-cluster__Destinations__destination1__Address'

    function Get-RenderedManifest {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string] $Overlay
        )

        $Path = Join-Path -Path $script:RepositoryRoot -ChildPath "deploy/k8s/overlays/$Overlay"
        $Manifest = (kubectl kustomize $Path) -join "`n"
        if ($LASTEXITCODE -ne 0) {
            throw "$Overlay overlay 렌더링에 실패했다: $LASTEXITCODE"
        }

        return $Manifest
    }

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

Describe 'Orchid 클립보드 목적지' {
    It 'staging gateway has the clipboard destination' {
        # Given
        $Manifest = Get-RenderedManifest -Overlay 'staging'
        $Deployment = Get-RenderedDocument -Manifest $Manifest -Kind 'Deployment' -Name 'orchid-api-gateway'

        # When
        $Destinations = @([regex]::Matches(
                $Deployment,
                "(?m)^        - name: $([regex]::Escape($script:DestinationName))\n          value: (?<Value>\S+)$") |
                ForEach-Object { $_.Groups['Value'].Value })

        # Then
        $Destinations | Should -Be @('http://orchid-clipboard-service:8080')
        $Service = Get-RenderedDocument -Manifest $Manifest -Kind 'Service' -Name 'orchid-clipboard-service'
        $Service | Should -Match '(?m)^    port: 8080$'
    }

    It 'staging gateway keeps every clipboard route on the clipboard cluster' {
        # Given
        $ExpectedPaths = @{
            'clipboard-subpath-route'    = '/orchid/api/clipboard/{**catch-all}'
            'realtime-hub-subpath-route' = '/orchid/hubs/clipboard/{**catch-all}'
            'clipboard-route'            = '/api/clipboard/{**catch-all}'
            'realtime-hub-route'         = '/hubs/clipboard/{**catch-all}'
        }

        # When
        $Proxy = Get-GatewayProxySetting -Manifest (Get-RenderedManifest -Overlay 'staging')

        # Then
        $Proxy['Clusters'].Keys | Should -Contain 'clipboard-cluster'
        foreach ($RouteName in $ExpectedPaths.Keys) {
            $Proxy['Routes'][$RouteName]['ClusterId'] | Should -Be 'clipboard-cluster'
            $Proxy['Routes'][$RouteName]['Match']['Path'] | Should -Be $ExpectedPaths[$RouteName]
        }
    }

    It 'production gateway has no clipboard destination' {
        # Given
        $Manifest = Get-RenderedManifest -Overlay 'production'

        # When
        $Proxy = Get-GatewayProxySetting -Manifest $Manifest
        $Deployment = Get-RenderedDocument -Manifest $Manifest -Kind 'Deployment' -Name 'orchid-api-gateway'

        # Then
        $Proxy['Clusters']['clipboard-cluster']['Destinations'].Count | Should -Be 0
        $Deployment | Should -Not -Match 'ReverseProxy__'
        $Manifest | Should -Not -Match 'clipboard-cluster__Destinations'
    }
}
