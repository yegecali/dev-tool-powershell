# Reporte de errores: bloque con detalle, comando que fallo, salida y sugerencia para errores conocidos.

# Sugerencias para errores conocidos (se busca en el mensaje y en la salida del comando que fallo).
$script:ErrorHints = @(
    @{ Pattern = 'cookie|redirige al login|pagina de login|No autenticado'; Hint = 'La cookie de Atlassian vencio: copia tenant.session.token del navegador (F12 > Application > Cookies) y ejecuta: dev-tool Jira SetCookie -FromClipboard' }
    @{ Pattern = 'administrador|Access.*denied|Acceso denegado|permiso de escritura|UnauthorizedAccess'; Hint = 'Evita el administrador: deja "scope": "User" y "certificates.userTruststore": "auto" en settings.json. Si de verdad hace falta, abre la terminal como administrador. En una laptop corporativa, un "Acceso denegado" al lanzar dev-tool (antes de que haga nada) suele ser el antivirus/EDR (CrowdStrike, Defender, AppLocker) bloqueando el proceso o la escritura en %LOCALAPPDATA%\dev-tool; repórtalo a IT/seguridad con la hora exacta para que lo busquen en su consola (ahí, no en este log, queda el detalle de por qué bloqueó).' }
    @{ Pattern = 'puerto .* en uso|already in use|Address already|BindException'; Hint = 'Otro proceso usa el puerto. Revisa cual con: Get-NetTCPConnection -LocalPort <puerto> | Select OwningProcess' }
    @{ Pattern = 'jar de H2'; Hint = 'Descargalo con: dev-tool H2 Download' }
    @{ Pattern = 'keytool|JDK invalido|java\.exe|necesita Java|version de Java|javaVersion'; Hint = 'Revisa los JDK disponibles con: dev-tool Versions' }
    @{ Pattern = 'no responde en|no esta corriendo|Levantalo primero|no esta levantad'; Hint = 'Levanta el servicio primero (accion Start) y verifica con la accion Status.' }
    @{ Pattern = 'JSON invalido'; Hint = 'Hay un error de sintaxis en el archivo de configuracion (comas, llaves o comillas). VS Code lo marca en rojo.' }
    @{ Pattern = 'input line is too long|demasiado larga'; Hint = 'Mueve Kafka a una ruta corta sin espacios, por ejemplo C:\kafka.' }
    @{ Pattern = 'PKIX|SSLHandshake|unable to find valid certification'; Hint = 'Instala los certificados del dominio con: dev-tool Certs' }
    @{ Pattern = 'Sin permisos|HTTP 403'; Hint = 'Tu usuario no tiene permisos sobre ese recurso en Atlassian.' }
    @{ Pattern = 'No encontrado \(revisa|HTTP 404'; Hint = 'Revisa la clave del ticket, el id de la pagina o el espacio.' }
    @{ Pattern = 'No existe el archivo|No se encontro .* en|no existe en|NO EXISTE'; Hint = 'Revisa la ruta configurada en el archivo de config/ correspondiente.' }
)

function Get-ErrorHint([string]$Text) {
    foreach ($h in $script:ErrorHints) { if ($Text -match $h.Pattern) { return $h.Hint } }
    $null
}

# Bloque de error: que paso, donde, el comando externo que fallo (con su salida) y una sugerencia.
function Write-ErrorReport {
    param($ErrorRecord, [string]$Context)
    $msg = $ErrorRecord.Exception.Message
    $title = if ($Context) { "ERROR en '$Context'" } else { 'ERROR' }
    $line = '=' * 60
    Write-Host ''
    Write-Host "  $line" -ForegroundColor Red
    Write-Host "  $(Get-Icon 'Error') $title" -ForegroundColor Red
    Write-Host "  $line" -ForegroundColor Red
    Write-Host "  Detalle   : $msg" -ForegroundColor White

    $inv = $ErrorRecord.InvocationInfo
    if ($inv -and $inv.ScriptName) {
        Write-Host ("  Ubicacion : {0}:{1}" -f [IO.Path]::GetFileName($inv.ScriptName), $inv.ScriptLineNumber) -ForegroundColor DarkGray
    }
    $f = $script:LastFailure
    if ($f) {
        Write-Host "  Comando   : $($f.Command)  (exit $($f.ExitCode))" -ForegroundColor Yellow
        $tail = @($f.Output | Where-Object { "$_".Trim() } | Select-Object -Last 8)
        if ($tail) {
            Write-Host '  Salida    :' -ForegroundColor DarkGray
            $tail | ForEach-Object { Write-Host "     | $_" -ForegroundColor DarkGray }
        }
    }
    $hint = Get-ErrorHint ("$msg " + $(if ($f) { $f.Output -join ' ' }))
    if ($hint) { Write-Host "  $(Get-Icon 'Hint') Sugerencia: $hint" -ForegroundColor Cyan }
    if ($script:LogFile) { Write-Host "  $(Get-Icon 'Log') Log: $script:LogFile" -ForegroundColor DarkGray }
    elseif ($script:LogInitError) { Write-Host "  $(Get-Icon 'Log') Log: no se pudo crear - $script:LogInitError" -ForegroundColor DarkGray }
    Write-Host "  $line" -ForegroundColor Red

    Add-LogLine "ERROR: $msg"
    if ($ErrorRecord.ScriptStackTrace) {
        $ErrorRecord.ScriptStackTrace -split '\r?\n' | Where-Object { $_.Trim() } | ForEach-Object { Add-LogLine "        $_" }
    }
}
