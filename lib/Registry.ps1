# Registro de comandos de dev-tool y parser de argumentos.
#
# Cada modulo declara sus comandos al final de su archivo con Register-DevToolCommand:
#
#   Register-DevToolCommand 'Kafka' 'Kafka local' -Menu { Show-KafkaMenu $ctx } -Actions @(
#       New-DevToolAction 'CreateTopic' 'Crea un topico' -Effect write -Params @(
#           New-DevToolParam Topic -Required -Help 'Nombre del topico'
#           New-DevToolParam Partitions -Type int
#       ) -Run { param($p, $ctx) New-KafkaTopic (Get-KafkaCtxConfig $ctx) $p.Topic $p.Partitions 0 }
#   )
#
# dev-tool.ps1 no declara parametros: recibe todo en $args y este parser valida nombres, tipos y valores
# permitidos. Asi cualquier error de invocacion es un error de uso (exit 2) con el mismo formato JSON.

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

function Test-OptionToken($Token) {
    $Token -is [string] -and $Token -match '^-[A-Za-z][\w-]*:?'
}

function Find-ParamSpec([object[]]$Specs, [string]$Name) {
    @($Specs | Where-Object { $_.Name -eq $Name -or $_.Alias -contains $Name }) | Select-Object -First 1
}

function ConvertTo-SwitchValue($Raw, [string]$Name) {
    if ($Raw -is [bool]) { return $Raw }
    if ($Raw -is [System.Management.Automation.SwitchParameter]) { return $Raw.IsPresent }
    switch -Regex ("$Raw".Trim()) {
        '^(\$?true|1|yes|si)$' { return $true }
        '^(\$?false|0|no)$' { return $false }
    }
    throw (New-UsageError "Valor invalido para -${Name}: '$Raw' (usa true o false).")
}

# Convierte el valor crudo (texto via -File, o tipos reales desde PowerShell) al tipo declarado.
function ConvertTo-ParamValue($Spec, $Raw) {
    $items = if ($Spec.Type -like '*[[]]') {
        @(foreach ($r in @($Raw)) {
                if ($r -is [string] -and -not $Spec.NoSplit) { $r -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' } }
                else { $r }
            })
    }
    else {
        if (@($Raw).Count -gt 1) { throw (New-UsageError "-$($Spec.Name) admite un solo valor.") }
        @($Raw)
    }

    $converted = foreach ($item in $items) {
        if ($Spec.Type -like 'int*') {
            $n = 0
            if (-not [int]::TryParse("$item", [ref]$n)) { throw (New-UsageError "-$($Spec.Name) debe ser un numero entero (recibido: '$item').") }
            $n
        }
        else {
            $text = "$item"
            if ($Spec.Values) {
                # CaseSensitive: coincidencia exacta primero (HEX vs Hex); si no hay, la primera sin distinguir mayusculas
                $match = @($Spec.Values | Where-Object { $_ -ceq $text })
                if ($match.Count -eq 0) { $match = @($Spec.Values | Where-Object { $_ -eq $text }) }
                if ($match.Count -eq 0) { throw (New-UsageError "Valor invalido para -$($Spec.Name): '$text'. Permitidos: $($Spec.Values -join ', ').") }
                $text = $match[0]
            }
            $text
        }
    }
    if ($Spec.Type -like '*[[]]') { , @($converted) } else { @($converted)[0] }
}

<#
  Interpreta los argumentos crudos. Devuelve Command, Action, Params (de la accion), Globals y PositionalHelp.
  Errores de invocacion -> New-UsageError (exit 2).
#>
function Resolve-DevToolInvocation {
    param([object[]]$Tokens = @(), [object[]]$PipelineInput = @())
    $tokens = @($Tokens)
    $globals = @{}
    $i = 0

    # Opciones globales antes del comando/accion: Use-GlobalToken las consume y avanza $i

    $positional = New-Object System.Collections.Generic.List[string]
    while ($i -lt $tokens.Count -and $positional.Count -lt 2) {
        if (Test-OptionToken $tokens[$i]) {
            if (Use-GlobalToken $tokens ([ref]$i) $globals) { continue }
            break
        }
        $positional.Add([string]$tokens[$i]); $i++
        if ($positional.Count -eq 1) {
            $cmd = Get-DevToolCommand $positional[0]
            # Comandos sin acciones: no consumir un segundo posicional
            if ($cmd -and -not (@($cmd.Actions | Where-Object { $_.Name -ne '' }).Count)) { break }
        }
    }

    $result = [pscustomobject]@{ Command = $null; Action = $null; Params = @{}; Globals = $globals; CommandName = $null; ActionName = $null }
    if ($positional.Count -eq 0) {
        # Sin comando: solo opciones globales (p.ej. -Help)
        while ($i -lt $tokens.Count) {
            if ((Test-OptionToken $tokens[$i]) -and (Use-GlobalToken $tokens ([ref]$i) $globals)) { continue }
            throw (New-UsageError "Argumento inesperado: '$($tokens[$i])'. Indica un comando (dev-tool Help).")
        }
        return $result
    }

    $cmd = Get-DevToolCommand $positional[0]
    if (-not $cmd) {
        throw (New-UsageError "Comando desconocido: '$($positional[0])'. Comandos: $(($script:DevToolCommands.Keys) -join ', ').")
    }
    $result.Command = $cmd
    $result.CommandName = $cmd.Name

    $named = @($cmd.Actions | Where-Object { $_.Name -ne '' })
    if ($positional.Count -ge 2) {
        $act = Get-DevToolAction $cmd $positional[1]
        if (-not $act) {
            throw (New-UsageError "Accion de $($cmd.Name) no valida: '$($positional[1])'. Usa: $(($named | ForEach-Object Name) -join ', ').")
        }
        $result.Action = $act
    }
    elseif (-not $named.Count) {
        $result.Action = Get-DevToolAction $cmd ''
    }
    $result.ActionName = if ($result.Action) { $result.Action.Name } else { $null }

    # Parametros con nombre (de la accion + globales)
    $specs = @($script:DevToolGlobals) + $(if ($result.Action) { @($result.Action.Params) } else { @() })
    $actionParams = @{}
    while ($i -lt $tokens.Count) {
        $t = $tokens[$i]
        if (-not (Test-OptionToken $t)) {
            throw (New-UsageError "Argumento inesperado: '$t'. Los valores van despues de su parametro (-Nombre valor).")
        }
        $name = ([string]$t).TrimStart('-') -split ':', 2 | Select-Object -First 1
        $spec = Find-ParamSpec $specs $name
        if (-not $spec) {
            $where = if ($result.Action -and $result.Action.Name) { "$($cmd.Name) $($result.Action.Name)" } else { $cmd.Name }
            $valid = @(if ($result.Action) { $result.Action.Params | ForEach-Object { "-$($_.Name)" } })
            $list = if ($valid) { " Parametros validos: $($valid -join ', ')." } else { '' }
            throw (New-UsageError "Parametro desconocido para '$where': -$name.$list")
        }
        $target = if (Find-ParamSpec $script:DevToolGlobals $spec.Name) { $globals } else { $actionParams }
        Set-ParsedValue $spec $target ([ref]$i) $tokens
    }

    if ($result.Action) {
        foreach ($p in $result.Action.Params) {
            if (-not $actionParams.ContainsKey($p.Name)) {
                if ($p.Pipeline -and @($PipelineInput).Count -gt 0) { $actionParams[$p.Name] = ConvertTo-ParamValue $p (@($PipelineInput)[-1]) }
                elseif ($p.Type -eq 'switch') { $actionParams[$p.Name] = $false }
                else { $actionParams[$p.Name] = $p.Default }
            }
            if ($p.Required -and ($null -eq $actionParams[$p.Name] -or "$($actionParams[$p.Name])" -eq '')) {
                throw (New-UsageError "Falta -$($p.Name) para '$($cmd.Name)$(if ($result.Action.Name) { " $($result.Action.Name)" })'$(if ($p.Help) { ": $($p.Help)" }).")
            }
        }
    }
    foreach ($g in $script:DevToolGlobals) {
        if (-not $globals.ContainsKey($g.Name)) { $globals[$g.Name] = if ($g.Type -eq 'switch') { $false } else { $g.Default } }
    }
    $result.Params = $actionParams
    $result
}

# Lee el valor del parametro en la posicion $Index (y avanza). Soporta -Nombre valor, -Nombre:valor y switches.
function Set-ParsedValue($Spec, [hashtable]$Target, [ref]$Index, [object[]]$Tokens) {
    $t = [string]$Tokens[$Index.Value]
    $parts = $t.TrimStart('-') -split ':', 2
    $hasColon = $parts.Count -eq 2
    $Index.Value++
    if ($Spec.Type -eq 'switch') {
        if ($hasColon) {
            $raw = if ($parts[1] -ne '') { $parts[1] } elseif ($Index.Value -lt $Tokens.Count) { $Tokens[$Index.Value]; $Index.Value++ } else { $true }
            $Target[$Spec.Name] = ConvertTo-SwitchValue $raw $Spec.Name
        }
        else { $Target[$Spec.Name] = $true }
        return
    }
    if ($hasColon -and $parts[1] -ne '') { $raw = $parts[1] }
    else {
        if ($Index.Value -ge $Tokens.Count) { throw (New-UsageError "Falta el valor de -$($Spec.Name).") }
        $raw = $Tokens[$Index.Value]
        $Index.Value++
    }
    $Target[$Spec.Name] = ConvertTo-ParamValue $Spec $raw
}

# ---------- Ayuda generada desde el registro ----------

function Format-ParamUsage($p) {
    $value = switch ($p.Type) {
        'switch' { '' }
        'int' { ' <n>' }
        'int[]' { ' <n,n>' }
        'string[]' { if ($p.NoSplit) { ' <texto>' } else { ' <a,b>' } }
        default { if ($p.Values) { " $($p.Values -join '|')" } else { ' <texto>' } }
    }
    $u = "-$($p.Name)$value"
    if ($p.Required) { $u } else { "[$u]" }
}

function Show-DevToolHelp {
    param([string]$CommandName, [string]$ActionName)
    if (-not $CommandName) {
        Write-Host ''
        Write-Host "dev-tool $script:DevToolVersion" -ForegroundColor Cyan
        Write-Host 'Uso: dev-tool <Comando> [Accion] [-Parametro valor ...] [opciones globales]' -ForegroundColor Cyan
        $script:DevToolCommands.Values | Group-Object Group | ForEach-Object {
            Write-Host ''
            Write-Host "  $($_.Name)" -ForegroundColor Cyan
            foreach ($c in $_.Group) {
                $acts = @($c.Actions | Where-Object { $_.Name } | ForEach-Object Name)
                Write-Host ("    {0,-12} {1}" -f $c.Name, $c.Help)
                if ($acts) { Write-Host ("    {0,-12} {1}" -f '', ($acts -join ' | ')) -ForegroundColor DarkGray }
            }
        }
        Write-Host ''
        Write-Host '  Opciones globales' -ForegroundColor Cyan
        foreach ($g in $script:DevToolGlobals) { Write-Host ("    {0,-28} {1}" -f (Format-ParamUsage $g).Trim('[', ']'), $g.Help) }
        Write-Host ''
        Write-Host '  Detalle de un comando: dev-tool Help <Comando>   |   catalogo JSON: dev-tool Help -Json' -ForegroundColor DarkGray
        return
    }
    $cmd = Get-DevToolCommand $CommandName
    if (-not $cmd) { throw (New-UsageError "Comando desconocido: '$CommandName'.") }
    Write-Host ''
    Write-Host "$($cmd.Name): $($cmd.Help)" -ForegroundColor Cyan
    $actions = if ($ActionName) { @(Get-DevToolAction $cmd $ActionName) } else { @($cmd.Actions) }
    foreach ($a in $actions) {
        if (-not $a) { throw (New-UsageError "Accion desconocida: '$ActionName'.") }
        $usage = (@("dev-tool $($cmd.Name)$(if ($a.Name) { " $($a.Name)" })") + @($a.Params | ForEach-Object { Format-ParamUsage $_ })) -join ' '
        Write-Host ''
        Write-Host "  $usage" -ForegroundColor White
        Write-Host "    $($a.Help)  [$($a.Effect)]" -ForegroundColor Gray
        foreach ($p in $a.Params) {
            $extra = @()
            if ($null -ne $p.Default -and "$($p.Default)" -ne '') { $extra += "default: $($p.Default)" }
            if ($p.Alias) { $extra += "alias: -$($p.Alias -join ', -')" }
            $suffix = if ($extra) { " ($($extra -join '; '))" } else { '' }
            Write-Host ("      -{0,-18} {1}{2}" -f $p.Name, $p.Help, $suffix) -ForegroundColor DarkGray
        }
        foreach ($e in $a.Examples) { Write-Host "      > $e" -ForegroundColor DarkGray }
    }
}

# Catalogo en datos (dev-tool Help -Json): para que un agente descubra comandos y parametros.
function Get-DevToolCatalog {
    $toParam = {
        param($p)
        [ordered]@{
            name = $p.Name; type = $p.Type; required = $p.Required; values = $p.Values; default = $p.Default
            help = $p.Help; alias = $p.Alias; pipeline = $p.Pipeline
        }
    }
    [ordered]@{
        version  = $script:DevToolVersion
        usage    = 'dev-tool <Comando> [Accion] [-Parametro valor ...]'
        globals  = @($script:DevToolGlobals | ForEach-Object { & $toParam $_ })
        commands = @($script:DevToolCommands.Values | ForEach-Object {
                $c = $_
                [ordered]@{
                    name = $c.Name; help = $c.Help; group = $c.Group; hasMenu = [bool]$c.Menu
                    actions = @($c.Actions | ForEach-Object {
                            [ordered]@{
                                name = $_.Name; help = $_.Help; effect = $_.Effect; examples = $_.Examples
                                params = @($_.Params | ForEach-Object { & $toParam $_ })
                            }
                        })
                }
            })
    }
}

# Si el token en $Index es una opcion global, la consume (avanzando $Index) y devuelve $true.
function Use-GlobalToken([object[]]$Tokens, [ref]$Index, [hashtable]$Globals) {
    $name = ([string]$Tokens[$Index.Value]).TrimStart('-') -split ':', 2 | Select-Object -First 1
    $spec = Find-ParamSpec $script:DevToolGlobals $name
    if (-not $spec) { return $false }
    Set-ParsedValue $spec $Globals $Index $Tokens
    $true
}

# ---------- Opciones globales y comando Help ----------

Register-DevToolGlobalParams @(
    New-DevToolParam Json -Type switch -Help 'Resultado JSON como ultima linea (implica -NonInteractive)'
    New-DevToolParam ResultFile -Help 'Guardar el resultado JSON en un archivo'
    New-DevToolParam NonInteractive -Type switch -Help 'Nunca preguntar (automatico si la entrada esta redirigida)'
    New-DevToolParam DryRun -Type switch -Help 'Mostrar lo que haria sin modificar nada'
    New-DevToolParam Quiet -Type switch -Help 'No mostrar cada comando externo (igual van al log)'
    New-DevToolParam NoEmoji -Type switch -Help 'Salida en texto plano'
    New-DevToolParam Help -Type switch -Help 'Ayuda del comando o accion indicados'
    New-DevToolParam ConfigPath -Help 'settings.json alternativo'
    New-DevToolParam DomainsPath -Help 'domains.json alternativo'
    New-DevToolParam ProfilesConfigPath -Help 'profiles.json alternativo'
    New-DevToolParam RedisConfigPath -Help 'redis.json alternativo'
    New-DevToolParam KafkaConfigPath -Help 'kafka.json alternativo'
    New-DevToolParam H2ConfigPath -Help 'h2.json alternativo'
    New-DevToolParam JiraConfigPath -Help 'jira.json alternativo'
    New-DevToolParam ConfluenceConfigPath -Help 'confluence.json alternativo'
)
Register-DevToolCommand 'Help' 'Ayuda: dev-tool Help [Comando [Accion]] (con -Json devuelve el catalogo)' -Group 'dev-tool' -Actions @(
    New-DevToolAction '' 'Muestra la ayuda generada desde el registro de comandos' -Run { param($p, $ctx) Show-DevToolHelp }
)
