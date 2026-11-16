# Modo no interactivo (agentes/CI) y errores con codigo: de uso (exit 2) o de ejecucion (error.code).

$script:NonInteractive = $false

# Se activa con -NonInteractive, -Json, DEVTOOL_NONINTERACTIVE=1 o cuando la entrada esta redirigida.
# En ese modo nada pregunta: se usan los defaults o se falla con un error de uso (exit code 2).

function Test-NonInteractiveSession {
    param([switch]$Requested)
    if ($Requested -or $env:DEVTOOL_NONINTERACTIVE -eq '1') { return $true }
    if ($env:DEVTOOL_NONINTERACTIVE -eq '0') { return $false }
    if (-not [Environment]::UserInteractive) { return $true }
    try { return [Console]::IsInputRedirected } catch { return $false }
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
