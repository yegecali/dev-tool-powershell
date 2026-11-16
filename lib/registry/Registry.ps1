# Registro de comandos: cada modulo declara sus comandos, acciones y parametros con
# Register-DevToolCommand / New-DevToolAction / New-DevToolParam (ver *Commands.ps1).

# Version de dev-tool (semver). El workflow de release verifica que coincida con el tag vX.Y.Z y con CHANGELOG.md.
$script:DevToolVersion = '1.0.0'

$script:DevToolCommands = [ordered]@{}

$script:DevToolGlobals = @()

function New-DevToolParam {
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [ValidateSet('string', 'int', 'switch', 'string[]', 'int[]')][string]$Type = 'string',
        [switch]$Required,
        [string[]]$Values,
        [switch]$CaseSensitive,
        $Default = $null,
        [string]$Help = '',
        [string[]]$Alias = @(),
        [switch]$Secret,
        [switch]$Pipeline,
        # string[]: no separar por comas (texto libre)
        [switch]$NoSplit
    )
    [pscustomobject]@{
        Name = $Name; Type = $Type; Required = [bool]$Required; Values = $Values; CaseSensitive = [bool]$CaseSensitive
        Default = $Default; Help = $Help; Alias = $Alias; Secret = [bool]$Secret; Pipeline = [bool]$Pipeline; NoSplit = [bool]$NoSplit
    }
}

<#
  -Effect: read (no cambia nada), write (cambia estado), window (abre un proceso aparte), interactive (requiere persona)
  -Run: scriptblock param($p, $ctx); lo que emite al pipeline es el "data" del resultado.
  -Steps: alternativa a -Run para acciones de varios pasos: @( @{ Name = '...'; Run = { param($p, $ctx, $state) ... } } )
  -Display: raw = el data (texto) se imprime tal cual en modo normal; none = la accion ya muestra su salida.
#>
function New-DevToolAction {
    param(
        [Parameter(Mandatory, Position = 0)][AllowEmptyString()][string]$Name,
        [Parameter(Position = 1)][string]$Help = '',
        [object[]]$Params = @(),
        [scriptblock]$Run,
        [object[]]$Steps,
        [ValidateSet('read', 'write', 'window', 'interactive')][string]$Effect = 'read',
        [ValidateSet('raw', 'none')][string]$Display = 'none',
        [string[]]$Examples = @()
    )
    if (-not $Run -and -not $Steps) { throw "Accion '$Name' sin -Run ni -Steps." }
    [pscustomobject]@{
        Name = $Name; Help = $Help; Params = @($Params); Run = $Run; Steps = $Steps
        Effect = $Effect; Display = $Display; Examples = $Examples
    }
}

<#
  Un comando sin acciones se registra con una sola accion de nombre '' (dev-tool Env -JavaVersion 17).
  -NeedsSettings: necesita settings.json (si no, se continua aunque falle su lectura).
  -Menu: submenu interactivo cuando no se indica accion.
#>
function Register-DevToolCommand {
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [Parameter(Position = 1)][string]$Help = '',
        [object[]]$Actions = @(),
        [scriptblock]$Menu,
        [switch]$NeedsSettings,
        [string]$Group = 'General'
    )
    $script:DevToolCommands[$Name] = [pscustomobject]@{
        Name = $Name; Help = $Help; Actions = @($Actions); Menu = $Menu; NeedsSettings = [bool]$NeedsSettings; Group = $Group
    }
}

function Register-DevToolGlobalParams([object[]]$Params) { $script:DevToolGlobals = @($Params) }

function Get-DevToolCommand([string]$Name) {
    foreach ($k in $script:DevToolCommands.Keys) { if ($k -eq $Name) { return $script:DevToolCommands[$k] } }
    $null
}

function Get-DevToolAction($Command, [string]$Name) {
    @($Command.Actions | Where-Object { $_.Name -eq $Name }) | Select-Object -First 1
}
