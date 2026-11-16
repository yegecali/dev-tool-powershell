# Parser de argumentos: dev-tool.ps1 recibe todo en $args y aqui se valida contra el registro
# (nombres, tipos, valores permitidos, requeridos). Un error de invocacion es un error de uso (exit 2).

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

# Si el token en $Index es una opcion global, la consume (avanzando $Index) y devuelve $true.
function Use-GlobalToken([object[]]$Tokens, [ref]$Index, [hashtable]$Globals) {
    $name = ([string]$Tokens[$Index.Value]).TrimStart('-') -split ':', 2 | Select-Object -First 1
    $spec = Find-ParamSpec $script:DevToolGlobals $name
    if (-not $spec) { return $false }
    Set-ParsedValue $spec $Globals $Index $Tokens
    $true
}
