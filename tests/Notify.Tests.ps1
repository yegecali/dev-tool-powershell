BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Notificaciones de escritorio' {
    BeforeEach { $script:savedNotify = $env:DEVTOOL_NOTIFY }
    AfterEach { $env:DEVTOOL_NOTIFY = $script:savedNotify }

    It 'Existe y no lanza errores ni emite salida aunque WinRT no este disponible' {
        Get-Command Show-DevToolNotification | Should -Not -BeNullOrEmpty
        $env:DEVTOOL_NOTIFY = '1'
        { Show-DevToolNotification -Title 'dev-tool' -Message 'Prueba <OK> & WinRT' -Success } | Should -Not -Throw
        @(Show-DevToolNotification -Title 'dev-tool' -Message 'Prueba de fallo').Count | Should -Be 0
    }

    It 'Retorna sin errores ni salida con DEVTOOL_NOTIFY=0' {
        $env:DEVTOOL_NOTIFY = '0'
        { Show-DevToolNotification -Title 'dev-tool' -Message 'Desactivada' } | Should -Not -Throw
        @(Show-DevToolNotification -Title 'dev-tool' -Message 'Desactivada').Count | Should -Be 0
    }

    It 'Reconoce NoNotify como opcion global' {
        $invocation = Resolve-DevToolInvocation @('Util', 'Hash', '-Text', 'hola', '-NoNotify')
        $invocation.Globals.NoNotify | Should -BeTrue
    }
}
