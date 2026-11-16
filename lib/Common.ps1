# Utilidades compartidas por los modulos de dev-tool: salida con iconos, log, ejecucion de
# comandos externos (mostrando el comando y su resultado), pasos con resumen y reporte de errores.

# ---------- Iconos ----------
# Se generan desde codepoints para que los .ps1 sigan siendo ASCII (Windows PowerShell 5.1 lee los
# scripts sin BOM como ANSI). Se activan en Windows Terminal / VS Code; DEVTOOL_EMOJI=0|1 lo fuerza.

function Initialize-DevToolUi {
    param([switch]$NoEmoji)
    $forced = $env:DEVTOOL_EMOJI
    $capable = [bool]($env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode' -or $env:ConEmuANSI -eq 'ON')
    $script:UseEmoji = if ($NoEmoji -or $forced -eq '0') { $false } elseif ($forced -eq '1') { $true } else { $capable }
    $script:PrevOutputEncoding = [Console]::OutputEncoding
    if ($script:UseEmoji) { try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { $script:UseEmoji = $false } }

    $e = { param([int[]]$cp) -join ($cp | ForEach-Object { [char]::ConvertFromUtf32($_) }) }
    $script:Icons = if ($script:UseEmoji) {
        @{
            Ok = (& $e 0x2705); Error = (& $e 0x274C); Warn = (& $e 0x26A0, 0xFE0F); Step = (& $e 0x1F539); Info = ' '
            Run = (& $e 0x25B6, 0xFE0F); Http = (& $e 0x1F310); Launch = (& $e 0x1F680); Tool = (& $e 0x1F6E0, 0xFE0F)
            Hint = (& $e 0x1F4A1); Time = (& $e 0x23F1, 0xFE0F); Skip = (& $e 0x23ED, 0xFE0F); Neutral = (& $e 0x26AA)
            Log = (& $e 0x1F4C4); Party = (& $e 0x1F389)
        }
    }
    else {
        @{
            Ok = '[OK]'; Error = '[ERROR]'; Warn = '[!]'; Step = '==>'; Info = '  '
            Run = '>'; Http = '>'; Launch = '>'; Tool = '#'; Hint = '->'; Time = ''; Skip = '[--]'; Neutral = '[ ]'
            Log = ''; Party = '[OK]'
        }
    }
}

function Restore-DevToolUi {
    if ($script:PrevOutputEncoding) { try { [Console]::OutputEncoding = $script:PrevOutputEncoding } catch { } }
}

function Get-Icon([string]$Name) {
    if (-not (Get-Variable -Name Icons -Scope Script -ErrorAction SilentlyContinue)) { Initialize-DevToolUi }
    $script:Icons[$Name]
}

# ---------- Log (un archivo por dia en %LOCALAPPDATA%\dev-tool\logs, se conservan 14 dias) ----------

$script:LogFile = $null
$script:Quiet = $false
$script:NonInteractive = $false

# ---------- Modo no interactivo (agentes / CI) ----------
# Se activa con -NonInteractive, -Json, DEVTOOL_NONINTERACTIVE=1 o cuando la entrada esta redirigida.
# En ese modo nada pregunta: se usan los defaults o se falla con un error de uso (exit code 2).

function Test-NonInteractiveSession {
    param([switch]$Requested)
    if ($Requested -or $env:DEVTOOL_NONINTERACTIVE -eq '1') { return $true }
    if ($env:DEVTOOL_NONINTERACTIVE -eq '0') { return $false }
    if (-not [Environment]::UserInteractive) { return $true }
    try { return [Console]::IsInputRedirected } catch { return $false }
}

# Listas que llegan como "a,b,c": con "powershell -File" (dev-tool.cmd) PowerShell no arma arrays,
# y un [int[]] recibiria "8080,9092" como 80809092. Por eso estos parametros son texto y se separan aca.
function Split-ListArgument([string[]]$Values) {
    @($Values | ForEach-Object { "$_" -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function ConvertTo-PortList([string[]]$Values) {
    @(Split-ListArgument $Values | ForEach-Object { $_ -split '\s+' } | Where-Object { $_ } | ForEach-Object {
            if ($_ -notmatch '^\d{1,5}$' -or [int]$_ -lt 1 -or [int]$_ -gt 65535) { throw (New-UsageError "Puerto invalido: '$_' (1-65535).") }
            [int]$_
        })
}

# Error de ejecucion con un codigo estable (p.ej. COOKIE_EXPIRED) que llega al JSON como error.code,
# para que un agente reaccione sin depender del texto del mensaje.
function New-DevToolError([string]$Message, [string]$Code) {
    $e = New-Object System.Exception $Message
    $e.Data['DevToolCode'] = $Code
    $e
}

# Error de uso: falta un parametro o la accion necesita a una persona. Se reporta con exit code 2.
function New-UsageError([string]$Message) {
    New-Object System.ArgumentException $Message
}

function Assert-Interactive {
    param([string]$What, [string]$Alternative)
    if ($script:NonInteractive) {
        $alt = if ($Alternative) { " $Alternative" } else { '' }
        throw (New-UsageError "$What necesita a una persona y se esta ejecutando en modo no interactivo.$alt")
    }
}

function Initialize-DevToolLog {
    param([string]$CommandLine)
    $dir = Join-Path $env:LOCALAPPDATA 'dev-tool\logs'
    try {
        New-Item -ItemType Directory -Force $dir | Out-Null
        $script:LogFile = Join-Path $dir ("{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
        Get-ChildItem $dir -Filter '*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -ErrorAction SilentlyContinue
        Add-LogLine ''
        Add-LogLine ("===== {0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $CommandLine)
    }
    catch { $script:LogFile = $null }
}

function Add-LogLine([string]$Text) {
    if (-not $script:LogFile) { return }
    try { [IO.File]::AppendAllText($script:LogFile, $Text + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch { }
}

function Write-Log {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('Info', 'Step', 'Ok', 'Warn', 'Error')][string]$Level = 'Info'
    )
    $colors = @{ Info = 'Gray'; Step = 'Cyan'; Ok = 'Green'; Warn = 'Yellow'; Error = 'Red' }
    Write-Host "$(Get-Icon $Level) $Message" -ForegroundColor $colors[$Level]
    Add-LogLine ("{0} {1,-5} {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level.ToUpper(), $Message)
}

# ---------- Ejecucion de comandos externos ----------

# Argumentos cuyo valor siguiente es un secreto y no se muestra.
$script:SecretArgs = @('-storepass', '-keypass', '-password', '-tcpPassword', '-a', '--requirepass', '-webAdminPassword')

function Format-CommandLine {
    param([string]$FilePath, [string[]]$ArgumentList = @())
    $parts = @([IO.Path]::GetFileName($FilePath))
    $hide = $false
    foreach ($a in $ArgumentList) {
        $parts += if ($hide) { '****' } elseif ("$a" -match '\s' -or "$a" -eq '') { "`"$a`"" } else { "$a" }
        $hide = $script:SecretArgs -contains "$a"
    }
    $parts -join ' '
}

function Format-Duration([TimeSpan]$Elapsed) {
    if ($Elapsed.TotalSeconds -lt 1) { '{0}ms' -f [int]$Elapsed.TotalMilliseconds }
    elseif ($Elapsed.TotalMinutes -lt 1) { '{0:N1}s' -f $Elapsed.TotalSeconds }
    else { '{0}m {1}s' -f [int][math]::Floor($Elapsed.TotalMinutes), $Elapsed.Seconds }
}

# Muestra el comando que se va a ejecutar (con -Quiet solo queda en el log).
function Write-CommandStart([string]$Icon, [string]$Text) {
    Add-LogLine "      $Text"
    if (-not $script:Quiet) { Write-Host "   $(Get-Icon $Icon) $Text" -ForegroundColor DarkGray }
}

# Muestra el resultado: OK, FALLO o "sin resultado" cuando un exit code distinto de 0 es esperado.
function Write-CommandEnd {
    param([bool]$Success, [TimeSpan]$Elapsed, [string]$Detail = '', [switch]$Expected)
    $suffix = if ($Detail) { "$Detail, $(Format-Duration $Elapsed)" } else { Format-Duration $Elapsed }
    $icon, $color, $word = if ($Success) { 'Ok', 'DarkGreen', 'OK' } elseif ($Expected) { 'Neutral', 'DarkGray', 'sin resultado' } else { 'Error', 'Red', 'FALLO' }
    Add-LogLine "        -> $word ($suffix)"
    if (-not $script:Quiet -or (-not $Success -and -not $Expected)) {
        Write-Host "      $(Get-Icon $icon) $word ($suffix)" -ForegroundColor $color
    }
}

# Ultimo comando externo que fallo: el reporte de errores lo muestra con su salida.
$script:LastFailure = $null

# Ejecuta un exe nativo capturando stdout+stderr sin que stderr dispare errores de PowerShell.
# -AllowFailure: un exit code distinto de 0 es un resultado esperado (p.ej. "no existe"), no un error.
function Invoke-Native {
    param([Parameter(Mandatory)][string]$FilePath, [string[]]$ArgumentList = @(), [switch]$AllowFailure, [switch]$Silent)
    $display = Format-CommandLine $FilePath $ArgumentList
    if (-not $Silent) { Write-CommandStart 'Run' $display }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $FilePath @ArgumentList 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prev
    }
    $sw.Stop()
    # Java avisa en stderr cuando JAVA_TOOL_OPTIONS esta definida (truststore de usuario): no es parte de la salida
    $output = @($output | Where-Object { $_ -notmatch '^Picked up (JAVA_TOOL_OPTIONS|_JAVA_OPTIONS):' })
    if ($code -ne 0) {
        $output | Select-Object -Last 40 | ForEach-Object { Add-LogLine "        | $_" }
        if (-not $AllowFailure) { $script:LastFailure = [pscustomobject]@{ Command = $display; ExitCode = $code; Output = $output } }
    }
    if (-not $Silent) { Write-CommandEnd ($code -eq 0) $sw.Elapsed "exit $code" -Expected:$AllowFailure }
    [pscustomobject]@{ ExitCode = $code; Output = $output }
}

# Lanza un proceso en una ventana propia (servidores, consolas interactivas) y lo muestra.
function Start-Detached {
    param([string]$FilePath, [string[]]$ArgumentList = @(), [string]$WorkingDirectory, [string]$Title)
    $quoted = @($ArgumentList | ForEach-Object { if ("$_" -match '[\s&|<>^]' -and "$_" -notmatch '^".*"$') { "`"$_`"" } else { "$_" } })
    $label = if ($Title) { "[$Title] " } else { '' }
    Write-CommandStart 'Launch' "$label$(Format-CommandLine $FilePath $ArgumentList)"
    $params = @{ FilePath = $FilePath; PassThru = $true }
    if ($quoted.Count -gt 0) { $params.ArgumentList = $quoted }
    if ($WorkingDirectory) { $params.WorkingDirectory = $WorkingDirectory }
    $proc = Start-Process @params
    Add-LogLine "        -> PID $($proc.Id)"
    if (-not $script:Quiet) { Write-Host "      $(Get-Icon 'Ok') ventana nueva (PID $($proc.Id))" -ForegroundColor DarkGreen }
    $proc
}

# Abre un .bat/.cmd en una ventana de consola nueva que queda abierta (cmd /k).
function Start-ConsoleWindow {
    param([string]$Title, [string]$FilePath, [string[]]$ArgumentList = @(), [string]$WorkingDirectory)
    $quoted = @($FilePath) + $ArgumentList | ForEach-Object { if ($_ -match '[\s&|<>^]') { "`"$_`"" } else { $_ } }
    Write-CommandStart 'Launch' "[$Title] $(Format-CommandLine $FilePath $ArgumentList)"
    $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList ("/k title $Title && " + ($quoted -join ' ')) -WorkingDirectory $WorkingDirectory -PassThru
    Add-LogLine "        -> PID $($proc.Id)"
    if (-not $script:Quiet) { Write-Host "      $(Get-Icon 'Ok') ventana nueva (PID $($proc.Id))" -ForegroundColor DarkGreen }
}

# ---------- Pasos, resumen y errores ----------

$script:Steps = New-Object System.Collections.Generic.List[object]

# Ejecuta un paso con nombre; registra su resultado para el resumen final y relanza el error.
function Invoke-Step {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Body, [object[]]$ArgumentList = @())
    $step = [pscustomobject]@{ Name = $Name; Status = 'Running'; Elapsed = [TimeSpan]::Zero }
    $script:Steps.Add($step)
    $script:LastFailure = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Lo que el paso emite al pipeline es su "data"
        , @(& $Body @ArgumentList)
        $step.Status = 'Ok'
    }
    catch {
        $step.Status = 'Error'
        throw
    }
    finally {
        $sw.Stop()
        $step.Elapsed = $sw.Elapsed
    }
}

# Marca como omitidos los pasos que no llegaron a correr porque uno anterior fallo.
function Add-SkippedSteps([string[]]$Names) {
    foreach ($n in $Names) {
        if (-not ($script:Steps | Where-Object Name -eq $n)) {
            $script:Steps.Add([pscustomobject]@{ Name = $n; Status = 'Skipped'; Elapsed = [TimeSpan]::Zero })
        }
    }
}

function Write-StepSummary {
    if ($script:Steps.Count -lt 2) { return }
    $line = '-' * 50
    Write-Host ''
    Write-Host "  $line" -ForegroundColor DarkGray
    Write-Host '  Resumen' -ForegroundColor Cyan
    foreach ($s in $script:Steps) {
        $icon, $color, $time = switch ($s.Status) {
            'Ok' { 'Ok', 'Green', (Format-Duration $s.Elapsed) }
            'Error' { 'Error', 'Red', (Format-Duration $s.Elapsed) }
            default { 'Skip', 'DarkGray', 'omitido' }
        }
        Write-Host ("  {0} {1,-36} {2}" -f (Get-Icon $icon), $s.Name, $time) -ForegroundColor $color
    }
    Write-Host "  $line" -ForegroundColor DarkGray
}

# Sugerencias para errores conocidos (se busca en el mensaje y en la salida del comando que fallo).
$script:ErrorHints = @(
    @{ Pattern = 'cookie|redirige al login|pagina de login|No autenticado'; Hint = 'La cookie de Atlassian vencio: copia tenant.session.token del navegador (F12 > Application > Cookies) y ejecuta: dev-tool Jira SetCookie -FromClipboard' }
    @{ Pattern = 'administrador|Access.*denied|Acceso denegado|permiso de escritura|UnauthorizedAccess'; Hint = 'Evita el administrador: deja "scope": "User" y "certificates.userTruststore": "auto" en settings.json. Si de verdad hace falta, abre la terminal como administrador.' }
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
    Write-Host "  $line" -ForegroundColor Red

    Add-LogLine "ERROR: $msg"
    if ($ErrorRecord.ScriptStackTrace) {
        $ErrorRecord.ScriptStackTrace -split '\r?\n' | Where-Object { $_.Trim() } | ForEach-Object { Add-LogLine "        $_" }
    }
}

# ---------- Utilidades ----------

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { throw "No existe el archivo: $Path" }
    try {
        Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        throw "JSON invalido en '$Path': $($_.Exception.Message)"
    }
}

# Lee una propiedad anidada ('a.b.c') sin romper con StrictMode si no existe.
function Get-ConfigValue {
    param($Object, [Parameter(Mandatory)][string]$Path, $Default = $null)
    $current = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $Default }
        $prop = $current.PSObject.Properties[$part]
        if ($null -eq $prop) { return $Default }
        $current = $prop.Value
    }
    if ($null -eq $current -or ($current -is [string] -and $current.Trim() -eq '')) { return $Default }
    return $current
}

# Expande variables de entorno (%VAR%) y resuelve rutas relativas contra $BaseDir.
function Resolve-ConfigPath {
    param([string]$Path, [string]$BaseDir)
    if (-not $Path) { return $null }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) { $expanded = Join-Path $BaseDir $expanded }
    [IO.Path]::GetFullPath($expanded).TrimEnd('\')
}

# Notifica a Windows (Explorer, terminales nuevas) que cambiaron las variables de entorno.
function Send-EnvironmentChange {
    if (-not ('Win32.EnvBroadcast' -as [type])) {
        Add-Type -Namespace Win32 -Name EnvBroadcast -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
    uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@
    }
    $result = [UIntPtr]::Zero
    [void][Win32.EnvBroadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
}

function Test-TcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 1000)
    $client = New-Object Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect($HostName, $Port, $null, $null)
        $ar.AsyncWaitHandle.WaitOne($TimeoutMs) -and $client.Connected
    }
    catch { $false }
    finally { $client.Close() }
}

function Wait-TcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutSeconds)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-TcpPort $HostName $Port) { return $true }
        Start-Sleep -Milliseconds 500
    }
    $false
}

# Convierte el "data" a tipos simples antes de ConvertTo-Json:
# - los textos de Get-Content traen propiedades ocultas (PSPath, PSProvider...) que en PS 5.1 se serializan
#   y pueden colgar ConvertTo-Json; aqui quedan como texto plano
# - objetos/diccionarios -> diccionario ordenado; fechas -> ISO 8601; valores vacios ($(if) sin else) -> $null
function ConvertTo-PlainData($Value, [int]$Depth = 0) {
    if ($Depth -gt 15) { return "$Value" }
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) { return [string]$Value.ToString() }
    if ($Value -is [char] -or $Value -is [guid] -or $Value -is [enum]) { return "$Value" }
    if ($Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single] -or $Value -is [int16] -or $Value -is [byte]) { return $Value }
    if ($Value -is [datetime]) { return $Value.ToString('o') }
    if ($Value -is [DateTimeOffset]) { return $Value.ToString('o') }
    if ($Value -is [TimeSpan]) { return [math]::Round($Value.TotalSeconds, 3) }
    if ($Value -is [System.IO.FileSystemInfo]) { return $Value.FullName }
    if ($Value -is [System.Collections.IDictionary]) {
        $d = [ordered]@{}
        foreach ($k in $Value.Keys) { $d["$k"] = ConvertTo-PlainData $Value[$k] ($Depth + 1) }
        return $d
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return , @(foreach ($item in $Value) { ConvertTo-PlainData $item ($Depth + 1) })
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $d = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) { $d[$p.Name] = ConvertTo-PlainData $p.Value ($Depth + 1) }
        return $d
    }
    "$Value"
}

# Lineas de un archivo (una por valor, sin vacias): para -MessageFile / -SummaryFile.
function Read-ValueFile([string]$Path, [string]$What) {
    if (-not (Test-Path $Path -PathType Leaf)) { throw (New-UsageError "No existe el archivo de $What : $Path") }
    $values = @(Get-Content $Path -Encoding UTF8 | Where-Object { $_.Trim() -ne '' })
    if ($values.Count -eq 0) { throw (New-UsageError "El archivo de $What esta vacio: $Path") }
    , $values
}
