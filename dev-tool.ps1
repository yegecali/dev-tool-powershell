<#
.SYNOPSIS
    dev-tool: entorno de desarrollo Java/Maven en Windows (versiones, settings.xml, certificados, perfiles por
    empresa), servicios locales (Redis, Kafka, H2), Jira/Confluence y utilidades.

.DESCRIPTION
    Uso: dev-tool <Comando> [Accion] [-Parametro valor ...] [opciones globales]

    Los comandos y sus parametros se declaran en lib\<area>\*Commands.ps1 (Register-DevToolCommand) y se validan aqui.
    Ayuda generada desde ese registro:
        dev-tool Help                    lista de comandos
        dev-tool Help Kafka              acciones y parametros de un comando
        dev-tool Kafka Produce -Help     una accion
        dev-tool Help -Json              catalogo completo en JSON (para agentes)

    Exit codes: 0 = OK, 1 = fallo al ejecutar, 2 = error de uso.
    Guia para personas: README.md. Guia para agentes: AGENTS.md.

.EXAMPLE
    dev-tool
    dev-tool Doctor
    dev-tool Profile Use -Name empresa-a
    dev-tool Kafka Start -Json
#>

# Sin bloque param(): todos los argumentos llegan en $args y los valida lib\registry\Parser.ps1. Asi un
# parametro o valor invalido es un error de uso (exit 2) con el mismo formato que cualquier otro error.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:RawArgs = @($args)
$script:PipelineInput = @($input)
$script:Root = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:DryRun = $false
$script:ResultData = $null

# Modulos de lib\<area>\ en orden (ver lib\Loader.ps1); cada area registra sus comandos al cargarse
. (Join-Path $script:Root 'lib\Loader.ps1')


# ---------- Utilidades del punto de entrada ----------

function Test-RawSwitch([string]$Name) {
    @($script:RawArgs | Where-Object { $_ -is [string] -and $_ -match "^-$Name(:(true|\`$true|1))?$" }).Count -gt 0
}

function Get-RawValue([string]$Name) {
    for ($i = 0; $i -lt $script:RawArgs.Count - 1; $i++) {
        if ($script:RawArgs[$i] -is [string] -and $script:RawArgs[$i] -eq "-$Name") { return [string]$script:RawArgs[$i + 1] }
    }
    $null
}

# Comando tal como se invoco, con secretos ocultos (para el encabezado y el log).
function Get-InvocationText($Invocation) {
    $secret = @()
    if ($Invocation -and $Invocation.Action) { $secret = @($Invocation.Action.Params | Where-Object Secret | ForEach-Object Name) }
    $isJwt = $Invocation -and $Invocation.CommandName -eq 'Util' -and $Invocation.ActionName -eq 'Jwt'
    $parts = @('dev-tool')
    $hideNext = $false; $shortNext = $false
    foreach ($t in $script:RawArgs) {
        if ($hideNext) { $parts += '****'; $hideNext = $false; continue }
        $text = @($t | ForEach-Object { if ("$_" -match '\s|^$') { "'$_'" } else { "$_" } }) -join ','
        if ($shortNext) {
            $raw = $text.Trim("'")
            $parts += "'$($raw.Substring(0, [math]::Min(12, $raw.Length)))...($($raw.Length) chars)'"
            $shortNext = $false; continue
        }
        $parts += $text
        if ($t -is [string] -and $t -match '^-([A-Za-z]\w*)$') {
            $hideNext = $secret -contains $Matches[1]
            $shortNext = $isJwt -and $Matches[1] -eq 'Text'
        }
    }
    if ($isJwt -and @($script:PipelineInput).Count) { $parts += '(token por pipeline)' }
    $parts -join ' '
}

# Normaliza el data de los pasos: un paso -> su data; varios -> { paso: data }.
function Merge-StepData([object[]]$Results) {
    $withData = @($Results | Where-Object { $null -ne $_.Data -and @($_.Data).Count -gt 0 })
    if ($withData.Count -eq 0) { return $null }
    $unwrap = { param($d) if (@($d).Count -eq 1) { @($d)[0] } else { , @($d) } }
    if ($withData.Count -eq 1) { return (& $unwrap $withData[0].Data) }
    $merged = [ordered]@{}
    foreach ($r in $withData) { $merged[$r.Name] = & $unwrap $r.Data }
    $merged
}

# ---------- Inicio ----------

$jsonMode = Test-RawSwitch 'Json'
Initialize-DevToolUi -NoEmoji:($jsonMode -or (Test-RawSwitch 'NoEmoji'))
$script:Quiet = Test-RawSwitch 'Quiet'
$script:NonInteractive = Test-NonInteractiveSession -Requested:($jsonMode -or (Test-RawSwitch 'NonInteractive'))
$resultFile = Get-RawValue 'ResultFile'

$clock = [Diagnostics.Stopwatch]::StartNew()
$exitCode = 0
$currentStep = $null
$errorInfo = $null
$data = $null
$invocation = $null
$stepResults = New-Object System.Collections.Generic.List[object]
$showFrame = $true
$helpOnly = $false

try {
    # Ayuda: "dev-tool Help [Cmd [Accion]]" o "-Help" en cualquier lugar (sin validar requeridos)
    $positional = @($script:RawArgs | Where-Object { -not (Test-OptionToken $_) } | ForEach-Object { "$_" })
    if (($positional.Count -and $positional[0] -eq 'Help') -or (Test-RawSwitch 'Help')) {
        $helpOnly = $true
        $showFrame = $false
        $names = @(if ($positional.Count -and $positional[0] -eq 'Help') { $positional | Select-Object -Skip 1 } else { $positional })
        Initialize-DevToolLog "dev-tool $($script:RawArgs -join ' ')"
        if ($jsonMode -or $resultFile) {
            $data = Get-DevToolCatalog
            if ($names.Count) { $data.commands = @($data.commands | Where-Object { $_.name -eq $names[0] }) }
        }
        else { Show-DevToolHelp ($names | Select-Object -First 1) ($names | Select-Object -Skip 1 -First 1) }
    }
    else {
        $invocation = Resolve-DevToolInvocation $script:RawArgs $script:PipelineInput
        $g = $invocation.Globals
        $script:DryRun = [bool]$g.DryRun

        # Rutas de configuracion (por defecto config\*.json junto a dev-tool.ps1)
        $configDefaults = [ordered]@{
            ConfigPath = 'settings.json'; ProfilesConfigPath = 'profiles.json'; RedisConfigPath = 'redis.json'; KafkaConfigPath = 'kafka.json'
            JiraConfigPath = 'jira.json'; H2ConfigPath = 'h2.json'; ConfluenceConfigPath = 'confluence.json'
        }
        $paths = @{}
        foreach ($k in $configDefaults.Keys) {
            $paths[$k] = if ($g[$k]) { [IO.Path]::GetFullPath($g[$k]) } else { Join-Path $script:Root "config\$($configDefaults[$k])" }
        }
    }
}
catch {
    # Error de uso antes de poder interpretar el comando: se reporta con el mismo formato
    Initialize-DevToolLog "dev-tool $($script:RawArgs -join ' ')"
    $exitCode = 2
    Write-Host ''
    Write-Host "$(Get-Icon 'Tool') dev-tool $($script:RawArgs -join ' ')" -ForegroundColor Cyan
    Write-ErrorReport $_
    $errorInfo = [ordered]@{ kind = 'usage'; message = $_.Exception.Message; step = $null; hint = 'dev-tool Help'; failedCommand = $null; failedExit = $null; failedOutput = $null }
    $invocation = $null
}

if ($exitCode -eq 0 -and $invocation) {
    $invocationText = Get-InvocationText $invocation
    Initialize-DevToolLog $invocationText
    if ($script:NonInteractive) { Add-LogLine '      (modo no interactivo)' }
    $isMenu = -not $invocation.Command -or (-not $invocation.Action)
    if (-not $isMenu -or $script:NonInteractive) {
        Write-Host ''
        Write-Host "$(Get-Icon 'Tool') $invocationText" -ForegroundColor Cyan
        if ($script:DryRun) { Write-Log 'Modo DRY-RUN: no se modificara nada.' -Level Warn }
    }
    else { $showFrame = $false }

    try {
        # ---------- Contexto compartido ----------
        $config = [pscustomobject]@{}
        $configDir = Split-Path $paths.ConfigPath -Parent
        try { $config = Read-JsonFile $paths.ConfigPath }
        catch {
            if ($invocation.Command -and $invocation.Command.NeedsSettings) { throw }
            Add-LogLine "settings.json no disponible: $($_.Exception.Message)"
        }
        $domainsPath = if ($g.DomainsPath) { [IO.Path]::GetFullPath($g.DomainsPath) } else { Resolve-ConfigPath (Get-ConfigValue $config 'certificates.domainsFile' 'domains.json') $configDir }
        # JDK por defecto para Kafka/H2: la version activa de settings.json, la default o JAVA_HOME
        $javaVersions = @(Get-ToolVersions -Config $config -ConfigDir $configDir -Tool java)
        $javaHome = $env:JAVA_HOME
        try {
            $defaultJava = Select-ToolVersion -Config $config -ConfigDir $configDir -Tool java -NoPrompt -PreferActive
            if ($defaultJava) { $javaHome = $defaultJava.Home }
        }
        catch { }

        $ctx = [pscustomobject]@{
            Config = $config; ConfigDir = $configDir; ConfigPath = $paths.ConfigPath; DomainsPath = $domainsPath
            ProfilesConfigPath = $paths.ProfilesConfigPath; RedisConfigPath = $paths.RedisConfigPath; KafkaConfigPath = $paths.KafkaConfigPath
            JiraConfigPath = $paths.JiraConfigPath; H2ConfigPath = $paths.H2ConfigPath; ConfluenceConfigPath = $paths.ConfluenceConfigPath
            JavaHome = $javaHome; JavaVersions = $javaVersions
        }

        # ---------- Menus (solo con una persona del otro lado) ----------
        if (-not $invocation.Command) {
            if ($script:NonInteractive) { throw (New-UsageError 'Modo no interactivo: indica un comando (dev-tool Help los lista).') }
            Show-MainMenu $ctx
        }
        elseif (-not $invocation.Action) {
            $acts = (@($invocation.Command.Actions | Where-Object Name | ForEach-Object Name)) -join ', '
            if ($script:NonInteractive -or -not $invocation.Command.Menu) {
                throw (New-UsageError "'$($invocation.CommandName)' necesita una accion: $acts.")
            }
            & $invocation.Command.Menu
        }
        else {
            # ---------- Plan de pasos ----------
            $action = $invocation.Action
            $label = if ($action.Name) { "$($invocation.CommandName) $($action.Name)" } else { $invocation.CommandName }
            $plan = @(if ($action.Steps) { $action.Steps | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Run = $_.Run } } }
                else { [pscustomobject]@{ Name = $label; Run = $action.Run } })
            $state = @{}

            for ($i = 0; $i -lt $plan.Count; $i++) {
                $currentStep = $plan[$i].Name
                if ($plan.Count -gt 1) { Write-Host ''; Write-Log ("[{0}/{1}] {2}" -f ($i + 1), $plan.Count, $currentStep) -Level Step }
                try {
                    $out = Invoke-Step $currentStep $plan[$i].Run -ArgumentList @($invocation.Params, $ctx, $state)
                    $stepResults.Add([pscustomobject]@{ Name = $currentStep; Data = $out })
                }
                catch {
                    Add-SkippedSteps @($plan | Select-Object -Skip ($i + 1) | ForEach-Object Name)
                    throw
                }
            }
            $currentStep = $null
            $data = Merge-StepData $stepResults.ToArray()

            # Resultado de texto (Util): se emite tal cual fuera de -Json (se puede capturar desde PowerShell)
            if ($action.Display -eq 'raw' -and $null -ne $data -and -not $jsonMode) {
                foreach ($item in @($data)) {
                    if ($item -is [string]) { Write-Output $item } else { [pscustomobject]$item | Format-List | Out-Host }
                }
            }
        }
    }
    catch {
        # 2 = error de uso (falta un parametro, accion invalida o algo que necesita a una persona); 1 = fallo al ejecutar
        $msg = $_.Exception.Message
        $isUsage = $_.Exception -is [System.ArgumentException] -or $msg -match '^Falta |no valida: '
        $exitCode = if ($isUsage) { 2 } else { 1 }
        $errorCode = [string]$_.Exception.Data['DevToolCode']
        Write-ErrorReport $_ $currentStep
        $failure = $script:LastFailure

        # Cookie de Atlassian vencida o faltante: con una persona del otro lado se ofrece actualizarla ahora
        if ($errorCode -in 'COOKIE_EXPIRED', 'COOKIE_MISSING' -and -not $script:NonInteractive -and $invocation.CommandName -ne 'Help') {
            Invoke-CookieRecovery $ctx $(if ($invocation.CommandName -eq 'Confluence') { 'Confluence' } else { 'Jira' })
        }

        $errorInfo = [ordered]@{
            kind          = $(if ($isUsage) { 'usage' } else { 'error' })
            code          = $(if ($errorCode) { $errorCode } else { $null })
            message       = $msg
            step          = $currentStep
            hint          = Get-ErrorHint ("$msg " + $(if ($failure) { $failure.Output -join ' ' } else { '' }))
            failedCommand = $(if ($failure) { $failure.Command } else { $null })
            failedExit    = $(if ($failure) { $failure.ExitCode } else { $null })
            # [string]: las lineas de Get-Content (final del log del servicio) cuelgan ConvertTo-Json
            failedOutput  = $(if ($failure) { @($failure.Output | Where-Object { "$_".Trim() } | Select-Object -Last 15 | ForEach-Object { [string]$_ }) } else { $null })
        }
        # Comandos de diagnostico (Doctor, Config Validate, Dev Test/Lint) dejan su detalle aunque fallen
        if ($null -ne $script:ResultData) { $data = $script:ResultData }
    }
}

# ---------- Cierre: resumen, JSON y exit code ----------
$clock.Stop()
if ($showFrame) {
    Write-StepSummary
    Write-Host ''
    if ($exitCode -eq 0) { Write-Host "$(Get-Icon 'Party') Terminado OK en $(Format-Duration $clock.Elapsed)" -ForegroundColor Green }
    else { Write-Host "$(Get-Icon 'Error') Terminado con errores (exit $exitCode) en $(Format-Duration $clock.Elapsed)" -ForegroundColor Red }
}
Add-LogLine ("===== fin: {0} exit {1} ({2})" -f $(if ($exitCode -eq 0) { 'OK' } else { 'ERROR' }), $exitCode, (Format-Duration $clock.Elapsed))

if ($jsonMode -or $resultFile) {
    $result = [ordered]@{
        ok             = ($exitCode -eq 0)
        version        = $script:DevToolVersion
        exitCode       = $exitCode
        command        = $(if ($invocation) { Get-InvocationText $invocation } elseif ($helpOnly) { "dev-tool $($script:RawArgs -join ' ')" } else { "dev-tool $($script:RawArgs -join ' ')" })
        nonInteractive = [bool]$script:NonInteractive
        dryRun         = [bool]$script:DryRun
        durationMs     = [int]$clock.Elapsed.TotalMilliseconds
        steps          = @($script:Steps | ForEach-Object {
                [ordered]@{ name = $_.Name; status = $_.Status.ToLowerInvariant(); durationMs = [int]$_.Elapsed.TotalMilliseconds }
            })
        data           = (ConvertTo-PlainData $data)
        error          = $errorInfo
        log            = $script:LogFile
    }
    $resultJson = ConvertTo-Json -InputObject $result -Depth 12 -Compress
    if ($resultFile) {
        try { [IO.File]::WriteAllText([IO.Path]::GetFullPath($resultFile), $resultJson, (New-Object Text.UTF8Encoding $false)) }
        catch { Write-Log "No se pudo escribir -ResultFile ${resultFile}: $($_.Exception.Message)" -Level Warn }
    }
    if ($jsonMode) { Write-Output $resultJson }
}
# Mismo criterio que el resumen; solo acciones resueltas, sin menus ni ayuda.
if ($showFrame -and $invocation -and $invocation.Action -and -not (Test-RawSwitch 'NoNotify')) {
    $notificationLabel = (@($invocation.CommandName, $invocation.ActionName) | Where-Object { $_ }) -join ' '
    $notificationMessage = if ($exitCode -eq 0) {
        "$notificationLabel termino OK en $(Format-Duration $clock.Elapsed)"
    }
    else {
        $detail = [string]$errorInfo.message
        if ($detail.Length -gt 120) { $detail = $detail.Substring(0, 117) + '...' }
        "${notificationLabel} fallo: $detail"
    }
    Show-DevToolNotification -Title 'dev-tool' -Message $notificationMessage -Success:($exitCode -eq 0)
}
Restore-DevToolUi
exit $exitCode
