# Ejecucion de comandos externos: muestra el comando (sin secretos), su resultado y su duracion.

$script:Quiet = $false

# Argumentos cuyo valor siguiente es un secreto y no se muestra.
$script:SecretArgs = @('-storepass', '-keypass', '-password', '-tcpPassword', '-a', '--requirepass', '-webAdminPassword')

# Ultimo comando externo que fallo: el reporte de errores lo muestra con su salida.
$script:LastFailure = $null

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
