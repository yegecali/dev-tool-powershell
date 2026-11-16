# Validacion de config\*.json contra config\schemas\*.schema.json (subconjunto de JSON Schema draft-07:
# type, properties, required, additionalProperties, enum, items, minimum, maximum, minLength, pattern,
# minItems). Windows PowerShell 5.1 no trae Test-Json, por eso el validador es propio.
# Las claves desconocidas (additionalProperties: false) se reportan como advertencia: suelen ser errores de tipeo.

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

function Get-SchemaDir { Join-Path $script:Root 'config\schemas' }

# Archivo de config -> esquema, a partir del contexto (permite rutas personalizadas con -ConfigPath, etc.)
function Get-ConfigFileMap($Ctx) {
    $dir = Get-SchemaDir
    [ordered]@{
        settings   = @{ File = $Ctx.ConfigPath; Schema = Join-Path $dir 'settings.schema.json' }
        domains    = @{ File = $Ctx.DomainsPath; Schema = Join-Path $dir 'domains.schema.json' }
        profiles   = @{ File = $Ctx.ProfilesConfigPath; Schema = Join-Path $dir 'profiles.schema.json' }
        redis      = @{ File = $Ctx.RedisConfigPath; Schema = Join-Path $dir 'redis.schema.json' }
        kafka      = @{ File = $Ctx.KafkaConfigPath; Schema = Join-Path $dir 'kafka.schema.json' }
        h2         = @{ File = $Ctx.H2ConfigPath; Schema = Join-Path $dir 'h2.schema.json' }
        jira       = @{ File = $Ctx.JiraConfigPath; Schema = Join-Path $dir 'atlassian.schema.json' }
        confluence = @{ File = $Ctx.ConfluenceConfigPath; Schema = Join-Path $dir 'atlassian.schema.json' }
    }
}

function Test-ConfigFile([string]$Name, [string]$File, [string]$Schema) {
    $issues = New-Object System.Collections.Generic.List[object]
    $status = 'ok'
    if (-not $File -or -not (Test-Path $File)) {
        return [ordered]@{ name = $Name; file = $File; status = 'missing'; issues = @() }
    }
    try { $json = Get-Content $File -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch {
        return [ordered]@{ name = $Name; file = $File; status = 'error'; issues = @([ordered]@{ path = '$'; level = 'error'; message = "JSON invalido: $($_.Exception.Message)" }) }
    }
    if (Test-Path $Schema) {
        $schemaObj = Get-Content $Schema -Raw -Encoding UTF8 | ConvertFrom-Json
        Test-JsonAgainstSchema $json $schemaObj '$' $issues
    }
    if (@($issues | Where-Object { $_.level -eq 'error' }).Count) { $status = 'error' }
    elseif ($issues.Count) { $status = 'warning' }
    [ordered]@{ name = $Name; file = $File; status = $status; issues = $issues.ToArray() }
}

function Invoke-ConfigValidate {
    param($Ctx, [string]$Name)
    $map = Get-ConfigFileMap $Ctx
    $names = if ($Name) {
        if (-not $map.Contains($Name)) { throw (New-UsageError "Archivo de config desconocido: '$Name'. Usa: $($map.Keys -join ', ').") }
        @($Name)
    }
    else { @($map.Keys) }
    Write-Log 'Validando archivos de configuracion' -Level Step
    $results = foreach ($n in $names) {
        $r = Test-ConfigFile $n $map[$n].File $map[$n].Schema
        switch ($r.status) {
            'ok' { Write-Log ("{0,-11} OK         {1}" -f $n, $r.file) -Level Ok }
            'missing' { Write-Log ("{0,-11} no existe  {1}" -f $n, $r.file) -Level Info }
            'warning' { Write-Log ("{0,-11} avisos     {1}" -f $n, $r.file) -Level Warn }
            default { Write-Log ("{0,-11} ERRORES    {1}" -f $n, $r.file) -Level Error }
        }
        foreach ($i in $r.issues) { Write-Host ("      {0} {1}: {2}" -f $(if ($i.level -eq 'error') { 'x' } else { '!' }), $i.path, $i.message) -ForegroundColor $(if ($i.level -eq 'error') { 'Red' } else { 'Yellow' }) }
        $r
    }
    $results = @($results)
    $errors = @($results | Where-Object { $_.status -eq 'error' })
    if ($errors.Count) {
        $script:ResultData = $results
        throw "Configuracion invalida en: $(($errors | ForEach-Object name) -join ', ')."
    }
    , $results
}

# ---------- Registro de comandos ----------

Register-DevToolCommand 'Config' 'Archivos de configuracion: validacion contra los esquemas JSON' -Group 'Diagnostico' -Actions @(
    New-DevToolAction 'Validate' 'Valida config\*.json (sintaxis, tipos, claves obligatorias y desconocidas)' -Params @(
        New-DevToolParam Name -Values settings, domains, profiles, redis, kafka, h2, jira, confluence -Help 'Validar solo un archivo'
    ) -Run { param($p, $ctx) Invoke-ConfigValidate $ctx $p.Name }
    New-DevToolAction 'Paths' 'Rutas de los archivos de configuracion en uso' -Run {
        param($p, $ctx)
        $map = Get-ConfigFileMap $ctx
        $rows = foreach ($k in $map.Keys) { [ordered]@{ name = $k; file = $map[$k].File; exists = [bool]($map[$k].File -and (Test-Path $map[$k].File)) } }
        $rows | ForEach-Object { Write-Log ("{0,-11} {1}{2}" -f $_.name, $_.file, $(if (-not $_.exists) { '  (no existe)' })) }
        , @($rows)
    }
)
