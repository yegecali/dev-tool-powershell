BeforeAll {
    . "$PSScriptRoot\_Load.ps1"

    function New-JarsConfig([hashtable[]]$Apps) {
        $file = Join-Path $TestDrive "jars-$([Guid]::NewGuid()).json"
        (@{ apps = $Apps } | ConvertTo-Json -Depth 5) | Set-Content $file -Encoding UTF8
        $file
    }
}

Describe 'Jars: configuracion' {
    It 'resuelve jar, puerto y url por defecto' {
        $file = New-JarsConfig @(@{ name = 'akhq'; jar = 'C:\binarios\akhq.jar'; port = 8080 })
        $cfg = Get-JarsConfig -Path $file -FallbackJavaHome $null -JavaVersions @()
        $cfg.Apps.Count | Should -Be 1
        $cfg.Apps[0].Name | Should -Be 'akhq'
        $cfg.Apps[0].Jar | Should -Be 'C:\binarios\akhq.jar'
        $cfg.Apps[0].Url | Should -Be 'http://localhost:8080'
    }
    It 'respeta una url explicita en vez de la del puerto' {
        $file = New-JarsConfig @(@{ name = 'akhq'; jar = 'x.jar'; port = 8080; url = 'http://localhost:8080/ui' })
        $cfg = Get-JarsConfig -Path $file -FallbackJavaHome $null -JavaVersions @()
        $cfg.Apps[0].Url | Should -Be 'http://localhost:8080/ui'
    }
    It 'Get-JarApp sin -Name funciona si solo hay una app configurada' {
        $file = New-JarsConfig @(@{ name = 'akhq'; jar = 'x.jar' })
        $cfg = Get-JarsConfig -Path $file -FallbackJavaHome $null -JavaVersions @()
        (Get-JarApp $cfg '').Name | Should -Be 'akhq'
    }
    It 'Get-JarApp sin -Name falla si hay varias apps' {
        $file = New-JarsConfig @(@{ name = 'akhq'; jar = 'x.jar' }, @{ name = 'otra'; jar = 'y.jar' })
        $cfg = Get-JarsConfig -Path $file -FallbackJavaHome $null -JavaVersions @()
        { Get-JarApp $cfg '' } | Should -Throw '*Falta -Name*'
    }
    It 'Get-JarApp falla con un nombre que no existe' {
        $file = New-JarsConfig @(@{ name = 'akhq'; jar = 'x.jar' })
        $cfg = Get-JarsConfig -Path $file -FallbackJavaHome $null -JavaVersions @()
        { Get-JarApp $cfg 'no-existe' } | Should -Throw "*'no-existe'*"
    }
}

Describe 'Jars: arranque real (jar minimo con HttpServer)' {
    It 'levanta, responde en el puerto, loguea y se detiene' -Skip:(-not (Get-Command java -ErrorAction SilentlyContinue)) {
        $javaExe = (Get-Command java).Source
        $src = Join-Path $TestDrive 'Mini.java'
        $out = Join-Path $TestDrive 'out'
        New-Item -ItemType Directory -Force $out | Out-Null
        @'
import com.sun.net.httpserver.HttpServer;
import java.net.InetSocketAddress;
public class Mini {
    public static void main(String[] args) throws Exception {
        int port = Integer.parseInt(System.getenv().getOrDefault("MINI_PORT", "8099"));
        HttpServer server = HttpServer.create(new InetSocketAddress(port), 0);
        server.createContext("/", exchange -> {
            byte[] resp = "ok".getBytes();
            exchange.sendResponseHeaders(200, resp.length);
            exchange.getResponseBody().write(resp);
            exchange.getResponseBody().close();
        });
        server.start();
        Thread.sleep(600000);
    }
}
'@ | Set-Content $src
        $javac = Join-Path (Split-Path $javaExe) 'javac.exe'
        $jar = Join-Path (Split-Path $javaExe) 'jar.exe'
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & $javac $src -d $out 2>&1 | Out-Null
            $jarFile = Join-Path $TestDrive 'mini.jar'
            Push-Location $out
            try { & $jar cfe $jarFile Mini 'Mini.class' 2>&1 | Out-Null } finally { Pop-Location }
        }
        finally { $ErrorActionPreference = $prevEap }

        $port = Get-Random -Minimum 20000 -Maximum 40000
        $cfgFile = New-JarsConfig @(@{
                name = 'mini'; jar = $jarFile; env = @{ MINI_PORT = "$port" }; port = $port; window = 'hidden'; startupTimeoutSeconds = 15
            })
        $cfg = Get-JarsConfig -Path $cfgFile -FallbackJavaHome $null -JavaVersions @()
        $app = Get-JarApp $cfg 'mini'
        try {
            $r = Start-JarApp $app
            $r.running | Should -Be $true
            Test-TcpPort 'localhost' $port | Should -Be $true

            $status = Get-JarStatus $app
            $status.running | Should -Be $true
            $status.service.managed | Should -Be $true

            (Get-ServiceLogTail "jar-mini" 20) -join "`n" | Should -Match 'mini\.jar'
        }
        finally {
            Stop-JarApp $app
        }
        (Get-JarStatus $app).running | Should -Be $false
    }
}
