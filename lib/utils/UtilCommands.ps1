# Comando Util.

$utilInput = {
    New-DevToolParam Text -Pipeline -Help 'Texto de entrada (tambien por pipeline)'
    New-DevToolParam InputFile -Help 'Archivo de entrada (bytes)'
}

$utilOutput = {
    New-DevToolParam OutFile -Help 'Guardar el resultado en un archivo'
    New-DevToolParam Copy -Type switch -Help 'Copiar el resultado al portapapeles'
}

$utilEncoding = { New-DevToolParam Encoding -Default 'UTF8' -Help 'Codificacion del texto: UTF8, ASCII, Unicode, Latin1 u otra de .NET' }

Register-DevToolCommand 'Util' 'Utilidades: URL, Base64, hash/HMAC y JWT (data = resultado)' -Group 'Utilidades' -Menu { Show-UtilMenu } -Actions @(
    New-DevToolAction 'UrlEncode' 'URL encode (RFC 3986; -Form = formulario, espacio = +)' -Display raw -Params @(
        (& $utilInput); New-DevToolParam Form -Type switch -Help 'application/x-www-form-urlencoded'; (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-UrlEncode -Text $p.Text -InputFile $p.InputFile -Form:$p.Form -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'UrlDecode' 'URL decode' -Display raw -Params @((& $utilInput); (& $utilOutput)) `
        -Run { param($p, $ctx) Invoke-UrlDecode -Text $p.Text -InputFile $p.InputFile -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'B64Encode' 'Base64 encode de texto o archivo' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding); New-DevToolParam UrlSafe -Type switch -Help 'Base64 URL-safe (JWT), sin "="'; (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-Base64Encode -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -UrlSafe:$p.UrlSafe -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'B64Decode' 'Base64 decode (normal o URL-safe); -OutFile guarda bytes' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding); (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-Base64Decode -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'Hash' 'Hash MD5/SHA (o HMAC con -Key)' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding)
        New-DevToolParam Algorithm -Values MD5, SHA1, SHA256, SHA384, SHA512, All -Default 'SHA256' -Help 'Algoritmo'
        New-DevToolParam Format -Values Hex, HEX, Base64 -CaseSensitive -Default 'Hex' -Help 'Hex (minusculas), HEX (mayusculas) o Base64'
        New-DevToolParam Key -Secret -Help 'Clave para HMAC'
        New-DevToolParam UrlSafe -Type switch -Help 'Base64 URL-safe'
        (& $utilOutput)
    ) -Run {
        param($p, $ctx)
        Invoke-Hash -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -Algorithm $p.Algorithm -Format $p.Format -Key $p.Key `
            -UrlSafe:$p.UrlSafe -Copy:$p.Copy -OutFile $p.OutFile
    }
    New-DevToolAction 'Jwt' 'Decodifica un JWT: header, payload, fechas, estado; con -Key verifica HS256/384/512' -Params @(
        (& $utilInput)
        New-DevToolParam Key -Secret -Help 'Secreto para verificar la firma'
        New-DevToolParam OutFile -Help 'Guardar el payload (JSON) en un archivo'
        New-DevToolParam Copy -Type switch -Help 'Copiar el payload al portapapeles'
    ) -Run { param($p, $ctx) Invoke-JwtDecode -Text $p.Text -InputFile $p.InputFile -Key $p.Key -Copy:$p.Copy -OutFile $p.OutFile }
)
