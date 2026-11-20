# Validacion de config\*.json contra config\schemas\ y comando Config.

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
        jars       = @{ File = $Ctx.JarsConfigPath; Schema = Join-Path $dir 'jars.schema.json' }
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

Register-DevToolCommand 'Config' 'Archivos de configuracion: validacion contra los esquemas JSON' -Group 'Diagnostico' -Actions @(
    New-DevToolAction 'Validate' 'Valida config\*.json (sintaxis, tipos, claves obligatorias y desconocidas)' -Params @(
        New-DevToolParam Name -Values settings, domains, profiles, redis, kafka, h2, jars, jira, confluence -Help 'Validar solo un archivo'
    ) -Run { param($p, $ctx) Invoke-ConfigValidate $ctx $p.Name }
    New-DevToolAction 'Paths' 'Rutas de los archivos de configuracion en uso' -Run {
        param($p, $ctx)
        $map = Get-ConfigFileMap $ctx
        $rows = foreach ($k in $map.Keys) { [ordered]@{ name = $k; file = $map[$k].File; exists = [bool]($map[$k].File -and (Test-Path $map[$k].File)) } }
        $rows | ForEach-Object { Write-Log ("{0,-11} {1}{2}" -f $_.name, $_.file, $(if (-not $_.exists) { '  (no existe)' })) }
        , @($rows)
    }
)
