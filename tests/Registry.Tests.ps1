BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Registro de comandos' {
    It 'tiene registrados los comandos principales' {
        foreach ($name in 'Env', 'Certs', 'All', 'Status', 'Versions', 'M2Settings', 'Profile', 'Redis', 'Kafka', 'H2',
            'Jira', 'Confluence', 'Util', 'Port', 'Config', 'Doctor', 'Dev', 'Install', 'Uninstall', 'Logs', 'Help') {
            Get-DevToolCommand $name | Should -Not -BeNullOrEmpty -Because "falta el comando $name"
        }
    }

    It 'cada accion tiene descripcion y parametros sin nombres repetidos' {
        foreach ($c in $script:DevToolCommands.Values) {
            foreach ($a in $c.Actions) {
                $a.Help | Should -Not -BeNullOrEmpty -Because "$($c.Name) $($a.Name) sin descripcion"
                $names = @($a.Params | ForEach-Object Name)
                ($names | Select-Object -Unique).Count | Should -Be $names.Count -Because "$($c.Name) $($a.Name) repite parametros"
            }
        }
    }

    It 'ningun parametro de accion choca con una opcion global' {
        $globals = @($script:DevToolGlobals | ForEach-Object Name)
        foreach ($c in $script:DevToolCommands.Values) {
            foreach ($a in $c.Actions) {
                foreach ($p in $a.Params) { $globals | Should -Not -Contain $p.Name -Because "$($c.Name) $($a.Name) -$($p.Name)" }
            }
        }
    }

    It 'el catalogo (Help -Json) se puede serializar' {
        { Get-DevToolCatalog | ConvertTo-Json -Depth 10 | ConvertFrom-Json } | Should -Not -Throw
    }
}

Describe 'Parser de argumentos' {
    It 'interpreta comando, accion y parametros con tipo' {
        $r = Resolve-DevToolInvocation @('Kafka', 'CreateTopic', '-Topic', 'pedidos', '-Partitions', '3', '-Json')
        $r.CommandName | Should -Be 'Kafka'
        $r.ActionName | Should -Be 'CreateTopic'
        $r.Params.Topic | Should -Be 'pedidos'
        $r.Params.Partitions | Should -Be 3
        $r.Params.Partitions | Should -BeOfType [int]
        $r.Globals.Json | Should -BeTrue
    }

    It 'acepta opciones globales antes del comando' {
        (Resolve-DevToolInvocation @('-Json', 'Util', 'Hash', '-Text', 'x')).Globals.Json | Should -BeTrue
    }

    It 'acepta la sintaxis -Nombre:valor y switches con valor' {
        $r = Resolve-DevToolInvocation @('Kafka', 'Produce', '-Topic:t', '-WithKey:false', '-Message', 'm')
        $r.Params.Topic | Should -Be 't'
        $r.Params.WithKey | Should -BeFalse
    }

    It 'separa listas por coma (texto, como llegan via -File)' {
        $r = Resolve-DevToolInvocation @('Port', 'Who', '-Port', '8080,9092')
        $r.Params.Port | Should -Be @('8080', '9092')
        ConvertTo-PortList $r.Params.Port | Should -Be @(8080, 9092)
    }

    It 'acepta arrays reales (invocacion desde PowerShell)' {
        $r = Resolve-DevToolInvocation @('Jira', 'Subtasks', '-Issue', @('PROJ-1', 'PROJ-2'))
        $r.Params.Issue | Should -Be @('PROJ-1', 'PROJ-2')
    }

    It 'no separa por comas los parametros de texto libre (-Message)' {
        (Resolve-DevToolInvocation @('Kafka', 'Produce', '-Topic', 't', '-Message', 'a, b')).Params.Message | Should -Be @('a, b')
    }

    It 'toma el texto por pipeline cuando el parametro lo permite' {
        (Resolve-DevToolInvocation @('Util', 'Hash') @('hola')).Params.Text | Should -Be 'hola'
    }

    It 'un valor que empieza con guion se toma como valor' {
        (Resolve-DevToolInvocation @('Util', 'Hash', '-Text', '-abc')).Params.Text | Should -Be '-abc'
    }

    It 'distingue mayusculas en valores CaseSensitive (Hex/HEX)' {
        (Resolve-DevToolInvocation @('Util', 'Hash', '-Text', 'x', '-Format', 'HEX')).Params.Format | Should -BeExactly 'HEX'
        (Resolve-DevToolInvocation @('Util', 'Hash', '-Text', 'x', '-Format', 'hex')).Params.Format | Should -BeExactly 'Hex'
    }

    It 'normaliza valores permitidos sin distinguir mayusculas' {
        (Resolve-DevToolInvocation @('Util', 'Hash', '-Text', 'x', '-Algorithm', 'sha512')).Params.Algorithm | Should -BeExactly 'SHA512'
    }

    It 'aplica defaults' {
        $r = Resolve-DevToolInvocation @('Util', 'Hash', '-Text', 'x')
        $r.Params.Algorithm | Should -Be 'SHA256'
        $r.Params.UrlSafe | Should -BeFalse
    }

    It 'comandos sin acciones reciben parametros directamente' {
        $r = Resolve-DevToolInvocation @('Env', '-JavaVersion', '17')
        $r.CommandName | Should -Be 'Env'
        $r.ActionName | Should -Be ''
        $r.Params.JavaVersion | Should -Be '17'
    }

    It 'acepta alias de parametros' {
        (Resolve-DevToolInvocation @('M2Settings', 'Use', '-Name', 'empresa-a')).Params.Profile | Should -Be 'empresa-a'
    }

    Context 'errores de uso (ArgumentException -> exit 2)' {
        It '<Case>' -ForEach @(
            @{ Case = 'comando desconocido'; Tokens = @('Kafkaa'); Message = '*Comando desconocido*' }
            @{ Case = 'accion desconocida'; Tokens = @('Kafka', 'Foo'); Message = '*Accion de Kafka no valida*' }
            @{ Case = 'parametro desconocido'; Tokens = @('Kafka', 'Produce', '-Topik', 't'); Message = '*Parametro desconocido*-Topik*' }
            @{ Case = 'falta requerido'; Tokens = @('Kafka', 'Produce'); Message = '*Falta -Topic*' }
            @{ Case = 'entero invalido'; Tokens = @('Kafka', 'CreateTopic', '-Topic', 't', '-Partitions', 'x'); Message = '*numero entero*' }
            @{ Case = 'valor no permitido'; Tokens = @('Util', 'Hash', '-Algorithm', 'Foo'); Message = '*Permitidos*' }
            @{ Case = 'falta valor'; Tokens = @('Util', 'Hash', '-Text'); Message = '*Falta el valor de -Text*' }
            @{ Case = 'argumento suelto'; Tokens = @('Util', 'Hash', '-Text', 'x', 'y'); Message = '*Argumento inesperado*' }
        ) {
            { Resolve-DevToolInvocation $Tokens } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage $Message
        }
    }
}
