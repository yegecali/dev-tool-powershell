# Pruebas de punta a punta: dev-tool.ps1 en un proceso aparte, con stdin redirigido (como un agente).
BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'dev-tool como lo usa un agente' {
    It 'Util Hash -Json: exit 0 y el resultado en data' {
        $r = Invoke-DevToolCli @('Util', 'Hash', '-Text', 'hola', '-Json')
        $r.ExitCode | Should -Be 0
        $r.Json.ok | Should -BeTrue
        $r.Json.data | Should -Be 'b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79'
        $r.Json.nonInteractive | Should -BeTrue
        $r.Json.steps[0].status | Should -Be 'ok'
    }

    It 'stdin redirigido activa el modo no interactivo aunque no se pida' {
        $r = Invoke-DevToolCli @('Util', 'B64Encode', '-Text', 'hola', '-ResultFile', (Join-Path $TestDrive 'r.json'))
        $r.ExitCode | Should -Be 0
        (Get-Content (Join-Path $TestDrive 'r.json') -Raw | ConvertFrom-Json).nonInteractive | Should -BeTrue
    }

    It 'error de parametro -> exit 2 con JSON (validado dentro del script)' {
        $r = Invoke-DevToolCli @('Util', 'Hash', '-Algorithm', 'Foo', '-Json')
        $r.ExitCode | Should -Be 2
        $r.Json.error.kind | Should -Be 'usage'
        $r.Json.error.message | Should -Match 'Permitidos'
    }

    It 'sin comando o sin accion -> exit 2 (no abre menus)' {
        (Invoke-DevToolCli @('-Json')).ExitCode | Should -Be 2
        $r = Invoke-DevToolCli @('Kafka', '-Json')
        $r.ExitCode | Should -Be 2
        $r.Json.error.message | Should -Match 'necesita una accion'
    }

    It 'acciones interactivas -> exit 2 con la alternativa' {
        # La validacion no debe depender del Java/Kafka instalado en la maquina.
        $kafkaConfig = Join-Path $TestDrive 'kafka-sin-java.json'
        '{"home":"C:\\kafka-inexistente","javaVersion":"jdk-inexistente"}' | Set-Content $kafkaConfig
        $r = Invoke-DevToolCli @('Kafka', 'Consume', '-Topic', 't', '-KafkaConfigPath', $kafkaConfig, '-Json')
        $r.ExitCode | Should -Be 2
        $r.Json.error.message | Should -Match 'MaxMessages'
    }

    It 'Help -Json devuelve el catalogo de comandos' {
        $r = Invoke-DevToolCli @('Help', '-Json')
        $r.ExitCode | Should -Be 0
        @($r.Json.data.commands | ForEach-Object name) | Should -Contain 'Kafka'
        ($r.Json.data.commands | Where-Object name -eq 'Util').actions.name | Should -Contain 'Jwt'
    }

    It 'las listas llegan bien por -File (8080,9092 no es un numero)' {
        $r = Invoke-DevToolCli @('Port', 'Who', '-Port', '18093,18094', '-Json')
        $r.ExitCode | Should -Be 0
        @($r.Json.data | ForEach-Object port) | Should -Be @(18093, 18094)
    }

    It 'oculta las claves en el comando registrado' {
        $r = Invoke-DevToolCli @('Util', 'Hash', '-Text', 'x', '-Key', 'supersecreto', '-Json')
        $r.Json.command | Should -Not -Match 'supersecreto'
        $r.Json.command | Should -Match '-Key \*\*\*\*'
    }

    It 'Env -DryRun con una config de prueba devuelve los datos sin tocar el registro' {
        $jdk = Join-Path $TestDrive 'jdk'; New-Item -ItemType Directory -Force "$jdk\bin" | Out-Null
        Set-Content "$jdk\bin\java.exe" ''; Set-Content "$jdk\release" 'JAVA_VERSION="21.0.1"'
        $settings = Join-Path $TestDrive 'settings.json'
        @{ scope = 'User'; java = @{ versions = @(@{ name = '21'; home = $jdk }) } } | ConvertTo-Json -Depth 5 | Set-Content $settings
        $r = Invoke-DevToolCli @('Env', '-ConfigPath', $settings, '-DryRun', '-Json')
        $r.ExitCode | Should -Be 0
        $r.Json.dryRun | Should -BeTrue
        $r.Json.data.java.home | Should -Be $jdk
    }
}
