# Menus de utilidades y puertos.

function Show-UtilMenu {
    while ($true) {
        $choice = Read-MenuChoice 'Utilidades (encode / decode / hash)' @(
            'URL encode', 'URL decode', 'Base64 encode', 'Base64 decode', 'Hash (MD5/SHA)', 'HMAC (hash con clave)', 'Hash de un archivo',
            'Decodificar JWT')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            $result = switch ($choice) {
                1 { Invoke-UrlEncode -Text (Read-MenuValue 'Texto') -Form:(Read-MenuYesNo 'Formato formulario (espacio = +)?') }
                2 { Invoke-UrlDecode -Text (Read-MenuValue 'Texto') }
                3 { Invoke-Base64Encode -Text (Read-MenuValue 'Texto') -UrlSafe:(Read-MenuYesNo 'Base64 URL-safe (JWT)?') }
                4 { Invoke-Base64Decode -Text (Read-MenuValue 'Base64') }
                5 {
                    $text = Read-MenuValue 'Texto'
                    Invoke-Hash -Text $text -Algorithm (Read-MenuValue 'Algoritmo (MD5/SHA1/SHA256/SHA384/SHA512/All)' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex')
                }
                6 {
                    $text = Read-MenuValue 'Texto'
                    $key = Read-MenuValue 'Clave'
                    Invoke-Hash -Text $text -Key $key -Algorithm (Read-MenuValue 'Algoritmo' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex')
                }
                7 { Invoke-Hash -InputFile (Read-MenuValue 'Archivo') -Algorithm (Read-MenuValue 'Algoritmo (o All)' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex') }
                8 { Invoke-JwtDecode -Text (Read-MenuValue 'Token (puede incluir "Bearer ")') -Key (Read-MenuValue 'Secreto HS256 para verificar la firma (opcional)') }
            }
            Write-Host ''
            @($result) | ForEach-Object { Write-Host "   $_" -ForegroundColor White }
            if (@($result).Count -eq 1 -and (Read-MenuYesNo 'Copiar al portapapeles?')) { Set-Clipboard -Value "$result" }
        }
    }
}

function Read-PortList([string]$Prompt = 'Puerto(s), separados por coma') {
    $ports = @((Read-MenuValue $Prompt) -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    if ($ports.Count -eq 0) { throw 'No se indico un puerto valido.' }
    $ports
}

function Show-PortMenu {
    while ($true) {
        $choice = Read-MenuChoice 'Puertos' @('Quien usa un puerto', 'Liberar un puerto (matar el proceso)', 'Listar puertos en escucha', 'Listar solo procesos java')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-PortOwner -Port (Read-PortList) }
                2 { Stop-PortOwner -Port (Read-PortList) }
                3 { Show-TcpListeners -Filter (Read-MenuValue 'Filtro (proceso, app o puerto; vacio = todos)') }
                4 { Show-TcpListeners -Filter 'java' }
            }
        }
    }
}
