# Validador JSON Schema (subconjunto de draft-07). Windows PowerShell 5.1 no trae Test-Json.
# Las claves desconocidas se reportan como advertencia: suelen ser errores de tipeo.

function Get-JsonTypeName($Value) {
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { return 'boolean' }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [int16] -or $Value -is [byte]) { return 'integer' }
    if ($Value -is [double] -or $Value -is [decimal] -or $Value -is [single]) {
        if ([math]::Floor([double]$Value) -eq [double]$Value) { return 'integer' }
        return 'number'
    }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [array]) { return 'array' }
    if ($Value -is [System.Management.Automation.PSCustomObject]) { return 'object' }
    'unknown'
}

function Test-JsonAgainstSchema {
    param($Value, $Schema, [string]$Path = '$', [System.Collections.Generic.List[object]]$Issues)
    if ($null -eq $Schema) { return }
    $add = { param($level, $msg) $Issues.Add([ordered]@{ path = $Path; level = $level; message = $msg }) }

    $expected = Get-ConfigValue $Schema 'type'
    if ($expected) {
        $actual = Get-JsonTypeName $Value
        $types = @($expected)
        $ok = ($types -contains $actual) -or ($actual -eq 'integer' -and $types -contains 'number')
        if (-not $ok) { & $add 'error' "Se esperaba $($types -join ' o ') y hay $actual."; return }
    }
    $enum = Get-ConfigValue $Schema 'enum'
    if ($enum -and $null -ne $Value -and @($enum) -notcontains $Value) {
        & $add 'error' "Valor '$Value' no permitido. Opciones: $(@($enum) -join ', ')."
    }
    if ($Value -is [string]) {
        $minLength = Get-ConfigValue $Schema 'minLength'
        if ($null -ne $minLength -and $Value.Length -lt [int]$minLength) { & $add 'error' "Texto demasiado corto (minimo $minLength)." }
        $pattern = Get-ConfigValue $Schema 'pattern'
        if ($pattern -and $Value -notmatch $pattern) { & $add 'error' "'$Value' no cumple el formato esperado ($pattern)." }
    }
    if ((Get-JsonTypeName $Value) -in @('integer', 'number')) {
        $min = Get-ConfigValue $Schema 'minimum'; $max = Get-ConfigValue $Schema 'maximum'
        if ($null -ne $min -and $Value -lt $min) { & $add 'error' "Valor $Value menor que el minimo $min." }
        if ($null -ne $max -and $Value -gt $max) { & $add 'error' "Valor $Value mayor que el maximo $max." }
    }
    if ($Value -is [array]) {
        $minItems = Get-ConfigValue $Schema 'minItems'
        if ($null -ne $minItems -and $Value.Count -lt [int]$minItems) { & $add 'error' "Se esperaban al menos $minItems elemento(s)." }
        $items = Get-ConfigValue $Schema 'items'
        for ($i = 0; $i -lt $Value.Count; $i++) { Test-JsonAgainstSchema $Value[$i] $items "$Path[$i]" $Issues }
    }
    if ((Get-JsonTypeName $Value) -eq 'object') {
        $props = Get-ConfigValue $Schema 'properties'
        $names = @($Value.PSObject.Properties | ForEach-Object Name)
        foreach ($r in @(Get-ConfigValue $Schema 'required' @())) {
            if ($names -notcontains $r) { $Issues.Add([ordered]@{ path = "$Path.$r"; level = 'error'; message = "Falta la clave obligatoria '$r'." }) }
        }
        foreach ($prop in $Value.PSObject.Properties) {
            if ($prop.Name -eq '$schema') { continue }
            $sub = if ($props) { Get-ConfigValue $props $prop.Name } else { $null }
            if ($null -ne $sub) { Test-JsonAgainstSchema $prop.Value $sub "$Path.$($prop.Name)" $Issues; continue }
            $additional = Get-ConfigValue $Schema 'additionalProperties'
            if ((Get-JsonTypeName $additional) -eq 'object') { Test-JsonAgainstSchema $prop.Value $additional "$Path.$($prop.Name)" $Issues }
            elseif ($additional -eq $false) {
                $known = if ($props) { @($props.PSObject.Properties | ForEach-Object Name) } else { @() }
                $Issues.Add([ordered]@{ path = "$Path.$($prop.Name)"; level = 'warning'; message = "Clave desconocida '$($prop.Name)'. Validas: $($known -join ', ')." })
            }
        }
    }
}
