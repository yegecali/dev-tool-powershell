BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Format-CommandLine' {
    It 'oculta los valores secretos' {
        $text = Format-CommandLine 'C:\jdk\bin\keytool.exe' @('-list', '-storepass', 'changeit', '-keystore', 'C:\x y\cacerts')
        $text | Should -Not -Match 'changeit'
        $text | Should -Match '-storepass \*\*\*\*'
        $text | Should -Match '"C:\\x y\\cacerts"'
        $text | Should -BeLike 'keytool.exe *'
    }
}

Describe 'ConvertTo-PlainData' {
    It 'convierte las lineas de Get-Content a texto plano (sin PSPath)' {
        $file = Join-Path $TestDrive 'l.txt'
        Set-Content $file "a`nb"
        $json = ConvertTo-Json -InputObject (ConvertTo-PlainData @(Get-Content $file)) -Compress
        $json | Should -BeExactly '["a","b"]'
    }
    It 'convierte valores vacios de $(if) a null' {
        $d = [ordered]@{ x = $(if ($false) { 1 }) }
        (ConvertTo-PlainData $d | ConvertTo-Json -Compress) | Should -BeExactly '{"x":null}'
    }
    It 'convierte fechas a ISO 8601' {
        ConvertTo-PlainData ([datetime]'2026-01-02T03:04:05') | Should -Match '^2026-01-02T03:04:05'
    }
    It 'mantiene numeros y booleanos' {
        $r = ConvertTo-PlainData ([ordered]@{ n = 3; b = $true; l = [long]5 })
        $r.n | Should -Be 3
        $r.b | Should -BeTrue
    }
}

Describe 'Get-ErrorHint' {
    It 'sugiere renovar la cookie' { Get-ErrorHint 'Jira: la sesion redirige al login' | Should -Match 'cookie' }
    It 'sugiere revisar el puerto' { Get-ErrorHint 'java.net.BindException: Address already in use' | Should -Match 'puerto' }
    It 'sugiere dev-tool Versions para JDK' { Get-ErrorHint 'No se encontro keytool en C:\x' | Should -Match 'Versions' }
    It 'no inventa sugerencias' { Get-ErrorHint 'algo completamente distinto' | Should -BeNullOrEmpty }
}

Describe 'Read-ValueFile' {
    It 'devuelve una linea por valor, sin vacias' {
        $f = Join-Path $TestDrive 'm.txt'
        Set-Content $f "uno`n`ndos, con coma`n"
        $values = Read-ValueFile $f 'mensajes'
        $values | Should -Be @('uno', 'dos, con coma')
    }
    It 'falla con error de uso si no existe' {
        { Read-ValueFile (Join-Path $TestDrive 'no.txt') 'mensajes' } | Should -Throw -ExceptionType ([System.ArgumentException])
    }
}
