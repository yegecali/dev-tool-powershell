BeforeAll {
    . "$PSScriptRoot\_Load.ps1"
    # JWT de prueba con "exp" (la cookie tenant.session.token de Atlassian es un JWT)
    function New-CookieJwt([long]$ExpOffsetSeconds) {
        $b64u = { param([string]$s) [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
        $exp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() + $ExpOffsetSeconds
        $header = & $b64u '{"alg":"HS256"}'
        $payload = & $b64u ('{"sub":"x","exp":' + $exp + '}')
        "$header.$payload.firma"
    }
    function New-AtlassianConfig([string]$Name, [string]$Cookie) {
        $f = Join-Path $TestDrive $Name
        "{`n  `"baseUrl`": `"https://x.atlassian.net`",`n  `"cookie`": `"$Cookie`",`n  `"timeoutSeconds`": 5`n}" | Set-Content $f -Encoding utf8
        $f
    }
}

Describe 'Lectura de la cookie' {
    It 'extrae el valor de <Case>' -ForEach @(
        @{ Case = 'el valor solo'; In = 'abc.def.ghi'; Out = 'abc.def.ghi' }
        @{ Case = 'nombre=valor'; In = 'tenant.session.token=abc.def'; Out = 'abc.def' }
        @{ Case = 'el header Cookie completo'; In = 'Cookie: ajs=1; tenant.session.token=tok123; other=2'; Out = 'tok123' }
        @{ Case = 'una linea de curl'; In = "curl 'https://x' -H 'cookie: a=1; tenant.session.token=eyJx.y.z'"; Out = 'eyJx.y.z' }
        @{ Case = 'texto con comillas y espacios'; In = '  "tok"  '; Out = 'tok' }
    ) { ConvertTo-AtlassianToken $In | Should -BeExactly $Out }

    It 'devuelve null si el header no trae la cookie' { ConvertTo-AtlassianToken 'a=1; b=2' | Should -BeNullOrEmpty }

    It 'lee el vencimiento de un JWT' {
        $i = Get-AtlassianCookieInfo (New-CookieJwt 3600)
        $i.IsJwt | Should -BeTrue
        $i.Expired | Should -BeFalse
        ($i.ExpiresAt - [DateTimeOffset]::UtcNow).TotalMinutes | Should -BeGreaterThan 55
    }
    It 'detecta una cookie vencida' { (Get-AtlassianCookieInfo (New-CookieJwt -60)).Expired | Should -BeTrue }
    It 'una cookie que no es JWT no tiene vencimiento conocido' { (Get-AtlassianCookieInfo 'opaca').ExpiresAt | Should -BeNullOrEmpty }
}

Describe 'Deteccion de cookie desactualizada' {
    It 'avisa sin llamar a Atlassian si el JWT ya vencio (COOKIE_EXPIRED)' {
        Mock Invoke-RestMethod { throw 'no deberia llamar a la red' }
        $cfg = Get-JiraConfig (New-AtlassianConfig 'j1.json' (New-CookieJwt -120))
        $err = { Invoke-JiraApi $cfg -Path '/rest/api/3/myself' } | Should -Throw -PassThru
        $err.Exception.Data['DevToolCode'] | Should -Be 'COOKIE_EXPIRED'
        $err.Exception.Message | Should -Match 'vencida'
        $err.Exception.Message | Should -Match 'SetCookie'
        Should -Invoke Invoke-RestMethod -Times 0
    }
    It 'la pagina de login en vez de JSON es cookie vencida' {
        Mock Invoke-RestMethod { '<html>login</html>' }
        $cfg = Get-JiraConfig (New-AtlassianConfig 'j2.json' 'opaca')
        $err = { Invoke-JiraApi $cfg -Path '/rest/api/3/myself' } | Should -Throw -PassThru
        $err.Exception.Data['DevToolCode'] | Should -Be 'COOKIE_EXPIRED'
    }
    It 'envia la cookie en una WebSession (PowerShell 5.1 descarta el header Cookie de -Headers)' {
        Mock Invoke-RestMethod { [pscustomobject]@{ displayName = 'ok' } }
        $cfg = Get-JiraConfig (New-AtlassianConfig 'j5.json' 'opaca')
        [void](Invoke-JiraApi $cfg -Path '/rest/api/3/myself')
        Should -Invoke Invoke-RestMethod -Times 1 -ParameterFilter {
            -not $Headers.ContainsKey('Cookie') -and
            $WebSession.Cookies.GetCookies([uri]'https://x.atlassian.net/')['tenant.session.token'].Value -eq 'opaca'
        }
    }
    It 'arma una cookie por cada par del header Cookie completo' {
        $s = New-AtlassianWebSession ([pscustomobject]@{ BaseUrl = 'https://x.atlassian.net'; Headers = @{ Cookie = 'tenant.session.token=a.b; atlassian.xsrf.token=c' } })
        $c = $s.Cookies.GetCookies([uri]'https://x.atlassian.net/')
        $c['tenant.session.token'].Value | Should -Be 'a.b'
        $c['atlassian.xsrf.token'].Value | Should -Be 'c'
    }
    It 'sin cookie configurada -> COOKIE_MISSING' {
        $err = { Get-JiraConfig (New-AtlassianConfig 'j3.json' '%DEVTOOL_NO_EXISTE_XYZ%') } | Should -Throw -PassThru
        $err.Exception.Data['DevToolCode'] | Should -Be 'COOKIE_MISSING'
    }
    It 'Get-AtlassianCookieStatus informa vigencia' {
        (Get-AtlassianCookieStatus (New-AtlassianConfig 'j4.json' (New-CookieJwt 172800))).status | Should -Be 'ok'
        (Get-AtlassianCookieStatus (New-AtlassianConfig 'j5.json' (New-CookieJwt 600))).status | Should -Be 'expiring'
        (Get-AtlassianCookieStatus (New-AtlassianConfig 'j6.json' (New-CookieJwt -10))).status | Should -Be 'expired'
    }
}

Describe 'Actualizar la cookie (SetCookie)' {
    BeforeAll {
        # Registro simulado: no se toca HKCU
        $script:FakeEnv = @{}
        $fakeKey = New-Object psobject
        $fakeKey | Add-Member ScriptMethod SetValue { param($n, $v, $k) $script:FakeEnv[$n] = $v }
        $fakeKey | Add-Member ScriptMethod Close { }
        Mock Open-EnvRegistryKey { $fakeKey }
        Mock Send-EnvironmentChange { }
        Mock Invoke-JiraApi { [pscustomobject]@{ displayName = 'Yemi Test' } }
    }
    AfterEach { Remove-Item Env:DEVTOOL_TEST_COOKIE_VAR -ErrorAction SilentlyContinue }

    It 'valida y guarda en la variable de usuario que usa la config' {
        $f = New-AtlassianConfig 'v1.json' '%DEVTOOL_TEST_COOKIE_VAR%'
        $new = New-CookieJwt 3600
        $r = Update-AtlassianCookie -ConfigPath $f -Cookie "tenant.session.token=$new"
        $script:FakeEnv['DEVTOOL_TEST_COOKIE_VAR'] | Should -BeExactly $new
        $env:DEVTOOL_TEST_COOKIE_VAR | Should -BeExactly $new
        $r.user | Should -Be 'Yemi Test'
        $r.verified | Should -BeTrue
        $r.storedIn | Should -Match 'DEVTOOL_TEST_COOKIE_VAR'
        Should -Invoke Invoke-JiraApi -Times 1
    }
    It 'con valor literal actualiza jira.json y confluence.json si compartian la cookie' {
        $old = New-CookieJwt -100
        $jira = New-AtlassianConfig 'lit-jira.json' $old
        $conf = New-AtlassianConfig 'lit-conf.json' $old
        $other = New-AtlassianConfig 'lit-otro.json' 'distinta'
        $new = New-CookieJwt 3600
        [void](Update-AtlassianCookie -ConfigPath $jira -Cookie $new -RelatedConfigPaths @($conf, $other))
        (Get-Content $jira -Raw | ConvertFrom-Json).cookie | Should -BeExactly $new
        (Get-Content $conf -Raw | ConvertFrom-Json).cookie | Should -BeExactly $new
        (Get-Content $other -Raw | ConvertFrom-Json).cookie | Should -BeExactly 'distinta'
        (Get-Content $jira -Raw | ConvertFrom-Json).timeoutSeconds | Should -Be 5
    }
    It 'rechaza una cookie que ya vencio (error de uso)' {
        $f = New-AtlassianConfig 'v2.json' '%DEVTOOL_TEST_COOKIE_VAR%'
        { Update-AtlassianCookie -ConfigPath $f -Cookie (New-CookieJwt -60) } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*ya esta vencida*'
    }
    It 'no guarda nada si Atlassian la rechaza (COOKIE_INVALID)' {
        Mock Invoke-JiraApi { throw (New-CookieError 'Jira' 'la cookie de sesion esta vencida o es invalida (HTTP 401).') }
        $f = New-AtlassianConfig 'v3.json' '%DEVTOOL_TEST_COOKIE_VAR%'
        $script:FakeEnv.Clear()
        $err = { Update-AtlassianCookie -ConfigPath $f -Cookie (New-CookieJwt 3600) } | Should -Throw -PassThru
        $err.Exception.Data['DevToolCode'] | Should -Be 'COOKIE_INVALID'
        $script:FakeEnv.Count | Should -Be 0
    }
    It 'en modo no interactivo sin -Cookie ni -FromClipboard es error de uso' {
        $f = New-AtlassianConfig 'v4.json' '%DEVTOOL_TEST_COOKIE_VAR%'
        { Update-AtlassianCookie -ConfigPath $f } | Should -Throw -ExceptionType ([System.ArgumentException])
    }
    It 'nunca muestra la cookie en pantalla ni en el log' {
        $script:Logged = New-Object System.Collections.Generic.List[string]
        Mock Write-Log { $script:Logged.Add($Message) }
        Mock Add-LogLine { $script:Logged.Add($Text) }
        $f = New-AtlassianConfig 'v5.json' '%DEVTOOL_TEST_COOKIE_VAR%'
        $new = New-CookieJwt 3600
        [void](Update-AtlassianCookie -ConfigPath $f -Cookie $new)
        ($script:Logged -join "`n") | Should -Not -Match ([regex]::Escape($new))
    }
}

Describe 'dev-tool con cookie desactualizada (como agente)' {
    It 'Jira Me -> exit 1, error.code COOKIE_EXPIRED y sugerencia SetCookie, sin red' {
        $f = New-AtlassianConfig 'cli.json' (New-CookieJwt -300)
        $r = Invoke-DevToolCli @('Jira', 'Me', '-JiraConfigPath', $f, '-Json')
        $r.ExitCode | Should -Be 1
        $r.Json.error.code | Should -Be 'COOKIE_EXPIRED'
        $r.Json.error.hint | Should -Match 'SetCookie'
    }
    It 'Jira Cookie informa el estado sin red' {
        $f = New-AtlassianConfig 'cli2.json' (New-CookieJwt -300)
        $r = Invoke-DevToolCli @('Jira', 'Cookie', '-JiraConfigPath', $f, '-Json')
        $r.ExitCode | Should -Be 0
        $r.Json.data.status | Should -Be 'expired'
    }
    It 'SetCookie oculta el valor en el comando registrado' {
        $f = New-AtlassianConfig 'cli3.json' '%DEVTOOL_NO_EXISTE_XYZ%'
        $r = Invoke-DevToolCli @('Jira', 'SetCookie', '-Cookie', 'secreto123', '-JiraConfigPath', $f, '-NoVerify', '-DryRun', '-Json')
        $r.Json.command | Should -Not -Match 'secreto123'
        $r.Json.command | Should -Match '-Cookie \*\*\*\*'
    }
}
