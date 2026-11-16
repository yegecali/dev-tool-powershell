# Ayuda generada desde el registro (Help, -Help, Help -Json), opciones globales y comando Help.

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

Register-DevToolGlobalParams @(
    New-DevToolParam Json -Type switch -Help 'Resultado JSON como ultima linea (implica -NonInteractive)'
    New-DevToolParam ResultFile -Help 'Guardar el resultado JSON en un archivo'
    New-DevToolParam NonInteractive -Type switch -Help 'Nunca preguntar (automatico si la entrada esta redirigida)'
    New-DevToolParam DryRun -Type switch -Help 'Mostrar lo que haria sin modificar nada'
    New-DevToolParam Quiet -Type switch -Help 'No mostrar cada comando externo (igual van al log)'
    New-DevToolParam NoEmoji -Type switch -Help 'Salida en texto plano'
    New-DevToolParam NoNotify -Type switch -Help 'No mostrar la notificacion de escritorio al terminar'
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
