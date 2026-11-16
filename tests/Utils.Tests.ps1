BeforeAll {
    . "$PSScriptRoot\_Load.ps1"
    function New-TestJwt([hashtable]$Payload, [string]$Secret) {
        $b64u = { param([byte[]]$b) [Convert]::ToBase64String($b).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
        $h = & $b64u ([Text.Encoding]::UTF8.GetBytes('{"alg":"HS256","typ":"JWT"}'))
        $p = & $b64u ([Text.Encoding]::UTF8.GetBytes(($Payload | ConvertTo-Json -Compress)))
        $hmac = New-Object Security.Cryptography.HMACSHA256 (, [Text.Encoding]::UTF8.GetBytes($Secret))
        "$h.$p." + (& $b64u $hmac.ComputeHash([Text.Encoding]::ASCII.GetBytes("$h.$p")))
    }
}

Describe 'URL encode/decode' {
    It 'codifica segun RFC 3986 (incluye UTF-8)' { Invoke-UrlEncode -Text 'a b&c=1/ñ' | Should -BeExactly 'a%20b%26c%3D1%2F%C3%B1' }
    It 'codifica formulario con -Form' { Invoke-UrlEncode -Text 'a b&c=1' -Form | Should -BeExactly 'a+b%26c%3D1' }
    It 'decodifica %xx y +' { Invoke-UrlDecode -Text 'a%20b+c%C3%B1' | Should -BeExactly 'a b cñ' }
}

Describe 'Base64' {
    It 'codifica texto' { Invoke-Base64Encode -Text 'hola' | Should -BeExactly 'aG9sYQ==' }
    It 'codifica URL-safe sin relleno' { Invoke-Base64Encode -Text '>>>???' -UrlSafe | Should -BeExactly 'Pj4-Pz8_' }
    It 'decodifica sin relleno' { Invoke-Base64Decode -Text 'aG9sYQ' | Should -BeExactly 'hola' }
    It 'decodifica URL-safe' { Invoke-Base64Decode -Text 'Pj4-Pz8_' | Should -BeExactly '>>>???' }
    It 'ida y vuelta con acentos' { Invoke-Base64Decode -Text (Invoke-Base64Encode -Text 'año ñandú') | Should -BeExactly 'año ñandú' }
    It 'rechaza Base64 invalido' { { Invoke-Base64Decode -Text 'abc$%' } | Should -Throw '*Base64 invalido*' }
    It 'guarda binarios con -OutFile' {
        $file = Join-Path $TestDrive 'bin.dat'
        Invoke-Base64Decode -Text 'AAEC/w==' -OutFile $file
        [IO.File]::ReadAllBytes($file) | Should -Be @(0, 1, 2, 255)
    }
}

Describe 'Hash' {
    It 'SHA256 hex por defecto' { Invoke-Hash -Text 'hola' | Should -BeExactly 'b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79' }
    It 'SHA256 en Base64' { Invoke-Hash -Text 'hola' -Format Base64 | Should -BeExactly 'siHZ27CDp/M0KNfCo8MZiuklYU1wIQ4ocWzKp81N23k=' }
    It 'MD5 en HEX mayusculas' { Invoke-Hash -Text 'hola' -Algorithm MD5 -Format HEX | Should -BeExactly '4D186321C1A7F0F354B297E8914AB240' }
    It 'SHA1' { Invoke-Hash -Text 'hola' -Algorithm SHA1 | Should -BeExactly '99800b85d3383e3a2fb45eb7d0066a4879a9dad0' }
    It 'HMAC coincide con .NET' {
        $h = New-Object Security.Cryptography.HMACSHA256 (, [Text.Encoding]::UTF8.GetBytes('secreto'))
        $expected = -join ($h.ComputeHash([Text.Encoding]::UTF8.GetBytes('payload')) | ForEach-Object { $_.ToString('x2') })
        Invoke-Hash -Text 'payload' -Key 'secreto' | Should -BeExactly $expected
    }
    It 'hash de archivo igual a Get-FileHash' {
        $file = Join-Path $TestDrive 'f.txt'
        Set-Content $file 'contenido de prueba'
        Invoke-Hash -InputFile $file -Algorithm SHA512 | Should -BeExactly (Get-FileHash $file -Algorithm SHA512).Hash.ToLowerInvariant()
    }
    It 'All devuelve una linea por algoritmo' { @(Invoke-Hash -Text 'x' -Algorithm All).Count | Should -Be 5 }
}

Describe 'JWT' {
    BeforeAll { $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

    It 'decodifica un token vigente y verifica la firma con la clave' {
        $t = New-TestJwt @{ sub = 'yemi'; iat = $now - 60; exp = $now + 3600 } 'secreto'
        $r = Invoke-JwtDecode -Text "Bearer $t" -Key 'secreto'
        $r.status | Should -Be 'valid'
        $r.signature | Should -Be 'valid'
        $r.payload.sub | Should -Be 'yemi'
        $r.algorithm | Should -Be 'HS256'
    }
    It 'detecta un token vencido' {
        (Invoke-JwtDecode -Text (New-TestJwt @{ exp = $now - 10 } 's')).status | Should -Be 'expired'
    }
    It 'detecta un token aun no valido (nbf)' {
        (Invoke-JwtDecode -Text (New-TestJwt @{ nbf = $now + 600; exp = $now + 3600 } 's')).status | Should -Be 'not-yet-valid'
    }
    It 'falla si la firma no corresponde a la clave' {
        { Invoke-JwtDecode -Text (New-TestJwt @{ exp = $now + 60 } 'secreto') -Key 'otra' } | Should -Throw '*Firma invalida*'
    }
    It 'rechaza tokens mal formados y JWE' {
        { Invoke-JwtDecode -Text 'abc.def' } | Should -Throw '*se esperan 3*'
        { Invoke-JwtDecode -Text 'a.b.c.d.e' } | Should -Throw '*JWE*'
    }
}

Describe 'Listas de puertos' {
    It 'convierte texto con comas' { ConvertTo-PortList @('8080,9092') | Should -Be @(8080, 9092) }
    It 'rechaza puertos fuera de rango' { { ConvertTo-PortList @('99999') } | Should -Throw -ExceptionType ([System.ArgumentException]) }
    It 'no confunde 8080,9092 con un numero' { ConvertTo-PortList @('8080,9092') | Should -Not -Contain 80809092 }
}
