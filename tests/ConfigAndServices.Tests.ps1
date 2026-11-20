BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Esquemas de configuracion' {
    It 'los archivos de config\ del repositorio son validos' {
        $ctx = [pscustomobject]@{
            ConfigPath = Join-Path $script:Root 'config\settings.json'; DomainsPath = Join-Path $script:Root 'config\domains.json'
            ProfilesConfigPath = Join-Path $script:Root 'config\profiles.json'; RedisConfigPath = Join-Path $script:Root 'config\redis.json'
            KafkaConfigPath = Join-Path $script:Root 'config\kafka.json'; H2ConfigPath = Join-Path $script:Root 'config\h2.json'
            JarsConfigPath = Join-Path $script:Root 'config\jars.json'
            JiraConfigPath = Join-Path $script:Root 'config\jira.json'; ConfluenceConfigPath = Join-Path $script:Root 'config\confluence.json'
        }
        $map = Get-ConfigFileMap $ctx
        foreach ($n in $map.Keys) {
            $r = Test-ConfigFile $n $map[$n].File $map[$n].Schema
            $r.status | Should -BeIn @('ok', 'missing') -Because "$n.json: $(($r.issues | ForEach-Object { "$($_.path) $($_.message)" }) -join '; ')"
        }
    }

    Context 'detecta problemas' {
        BeforeAll { $schema = Join-Path $script:Root 'config\schemas\kafka.schema.json' }
        It 'tipo incorrecto -> error' {
            $f = Join-Path $TestDrive 'k1.json'; '{"home":"C:\\kafka","zookeeperPort":"no"}' | Set-Content $f
            $r = Test-ConfigFile 'kafka' $f $schema
            $r.status | Should -Be 'error'
            $r.issues[0].path | Should -Be '$.zookeeperPort'
        }
        It 'valor fuera de enum -> error' {
            $f = Join-Path $TestDrive 'k2.json'; '{"home":"C:\\kafka","mode":"kraftt"}' | Set-Content $f
            (Test-ConfigFile 'kafka' $f $schema).issues[0].message | Should -Match 'no permitido'
        }
        It 'falta clave obligatoria -> error' {
            $f = Join-Path $TestDrive 'k3.json'; '{"mode":"kraft"}' | Set-Content $f
            (Test-ConfigFile 'kafka' $f $schema).issues[0].message | Should -Match "obligatoria 'home'"
        }
        It 'clave desconocida (typo) -> advertencia' {
            $f = Join-Path $TestDrive 'k4.json'; '{"home":"C:\\kafka","bootstrapServr":"x:1"}' | Set-Content $f
            $r = Test-ConfigFile 'kafka' $f $schema
            $r.status | Should -Be 'warning'
            $r.issues[0].message | Should -Match 'bootstrapServr'
        }
        It 'JSON invalido -> error' {
            $f = Join-Path $TestDrive 'k5.json'; '{"home": }' | Set-Content $f
            (Test-ConfigFile 'kafka' $f $schema).status | Should -Be 'error'
        }
    }
}

Describe 'Servicios en segundo plano' {
    BeforeAll {
        $savedLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive 'local'
        $script:NonInteractive = $true
        $port = Get-Random -Minimum 20000 -Maximum 40000
        $server = "`$l=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$port);`$l.Start();Write-Output 'servicio listo';Start-Sleep 60"
    }
    AfterAll {
        Stop-ManagedService 'test-svc' | Out-Null
        $env:LOCALAPPDATA = $savedLocal
    }

    It 'modo auto sin persona = oculto' { Resolve-ServiceWindowMode 'auto' | Should -Be 'hidden' }

    It 'levanta oculto, registra el PID y escribe el log' {
        $proc = Start-ManagedService -Name 'test-svc' -FilePath (Get-Command powershell).Source -ArgumentList @('-NoProfile', '-Command', $server) -WindowMode 'auto'
        # El listener usa IPv4; localhost puede resolver a ::1 en PowerShell 7.
        Wait-ManagedService -Name 'test-svc' -Process $proc -TimeoutSeconds 30 -Label 'test' -Ready { Test-TcpPort '127.0.0.1' $port }
        $state = Get-ManagedServiceState 'test-svc'
        $state.Alive | Should -BeTrue
        $state.Mode | Should -Be 'hidden'
        (Get-ServiceLogTail 'test-svc') -join "`n" | Should -Match 'servicio listo'
    }

    It 'Stop mata el arbol de procesos registrado y limpia el estado' {
        Stop-ManagedService 'test-svc' | Should -BeTrue
        Start-Sleep -Milliseconds 800
        Test-TcpPort '127.0.0.1' $port | Should -BeFalse
        Get-ManagedServiceState 'test-svc' | Should -BeNullOrEmpty
    }

    It 'si el proceso termina al arrancar, el error trae el log' {
        $proc = Start-ManagedService -Name 'test-fail' -FilePath (Get-Command powershell).Source -ArgumentList @('-NoProfile', '-Command', "Write-Output 'config invalida'; exit 3") -WindowMode 'hidden'
        { Wait-ManagedService -Name 'test-fail' -Process $proc -TimeoutSeconds 20 -Label 'test-fail' -Ready { $false } } | Should -Throw '*termino al arrancar*'
        $script:LastFailure.Output -join "`n" | Should -Match 'config invalida'
        Remove-ManagedServiceState 'test-fail'
    }
}

Describe 'settings.xml: backups' {
    It 'lista y restaura con un solo backup (sin desenrollar el array)' {
        $dir = Join-Path $TestDrive 'backups'; New-Item -ItemType Directory $dir | Out-Null
        Set-Content (Join-Path $dir 'settings-20260101-000000-a.xml') '<settings/>'
        $target = Join-Path $TestDrive 'settings.xml'
        $cfg = [pscustomobject]@{ BackupDir = $dir; Target = $target; MaxBackups = 20 }
        $list = Show-M2Backups $cfg
        @($list).Count | Should -Be 1
        $list[0].index | Should -Be 1
        Mock Assert-M2SettingsXml { }
        { Restore-M2Settings $cfg 1 } | Should -Not -Throw
        Test-Path $target | Should -BeTrue
    }
}
