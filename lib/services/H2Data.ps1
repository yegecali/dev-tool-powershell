# H2: consultas (filas como datos), tablas, scripts, inicializacion y exportacion.

<#
  Salida del Shell de H2 -> objetos:
     ID | NOMBRE     | EMAIL
     1  | Ana Torres | ana@example.com
     (2 rows, 3 ms)
  Para INSERT/UPDATE/DDL devuelve @{ updateCount = n }.
#>
function ConvertFrom-H2ShellOutput([string[]]$Lines) {
    $lines = @($Lines | Where-Object { $_ -ne $null })
    $update = $lines | Where-Object { $_ -match '^\(Update count: (\d+)' } | Select-Object -First 1
    if ($update) { return [ordered]@{ updateCount = [int]($update -replace '^\(Update count: (\d+).*$', '$1') } }
    $end = [Array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^\(\d+ rows?, ' })
    if ($end -lt 1) { return , @() }
    $split = { param($l) @($l -split ' \| ' | ForEach-Object { $_.Trim() }) }
    $header = @(& $split $lines[0])
    $rows = for ($i = 1; $i -lt $end; $i++) {
        $cells = @(& $split $lines[$i])
        $row = [ordered]@{}
        for ($c = 0; $c -lt $header.Count; $c++) {
            $v = if ($c -lt $cells.Count) { $cells[$c] } else { $null }
            $row[$header[$c]] = if ($v -eq 'null') { $null } else { $v }
        }
        $row
    }
    , @($rows | Where-Object { $null -ne $_ })
}

function Invoke-H2Sql {
    param($Cfg, [string]$Database, [string]$Sql)
    if (-not $Sql) { throw 'Falta la consulta (-Sql).' }
    $db = Get-H2Database $Cfg $Database
    Write-Log "[$($db.Name)] $Sql" -Level Step
    if ($script:DryRun -and $Sql -notmatch '^\s*(SELECT|SHOW|EXPLAIN|WITH)\b') { Write-Log '[DRY-RUN] La sentencia modifica datos: no se ejecuta.'; return }
    $out = @(Invoke-H2Tool $Cfg 'org.h2.tools.Shell' ((Get-H2ConnectionArgs $Cfg $db) + @('-sql', (ConvertTo-NativeArgument $Sql))))
    $out | Out-Host
    ConvertFrom-H2ShellOutput $out
}

function Assert-SqlIdentifier([string]$Name) {
    if ($Name -notmatch '^[A-Za-z_][\w$]*(\.[A-Za-z_][\w$]*)?$') { throw (New-UsageError "Nombre de tabla invalido: '$Name' (usa TABLA o ESQUEMA.TABLA).") }
}

function Show-H2Tables {
    param($Cfg, [string]$Database)
    Invoke-H2Sql $Cfg $Database ("SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE FROM INFORMATION_SCHEMA.TABLES " +
        "WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA' ORDER BY TABLE_SCHEMA, TABLE_NAME")
}

function Show-H2Table {
    param($Cfg, [string]$Database, [string]$Table)
    if (-not $Table) { throw 'Falta la tabla (-Table).' }
    Assert-SqlIdentifier $Table
    $parts = $Table.Split('.')
    $where = "UPPER(TABLE_NAME) = UPPER('$($parts[-1])')"
    if ($parts.Count -eq 2) { $where += " AND UPPER(TABLE_SCHEMA) = UPPER('$($parts[0])')" }
    Invoke-H2Sql $Cfg $Database ("SELECT COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH AS LONGITUD, IS_NULLABLE, COLUMN_DEFAULT " +
        "FROM INFORMATION_SCHEMA.COLUMNS WHERE $where ORDER BY ORDINAL_POSITION")
}

function Show-H2Rows {
    param($Cfg, [string]$Database, [string]$Table, [int]$Limit = 20)
    if (-not $Table) { throw 'Falta la tabla (-Table).' }
    Assert-SqlIdentifier $Table
    if ($Limit -le 0) { $Limit = 20 }
    Invoke-H2Sql $Cfg $Database "SELECT * FROM $Table LIMIT $Limit"
}

function Invoke-H2Script {
    param($Cfg, [string]$Database, [string]$ScriptFile)
    if (-not $ScriptFile -or -not (Test-Path $ScriptFile)) { throw "No existe el script SQL: $ScriptFile" }
    $db = Get-H2Database $Cfg $Database
    $file = (Resolve-Path $ScriptFile).Path
    Write-Log "[$($db.Name)] Ejecutando $file" -Level Step
    if ($script:DryRun) { Write-Log '[DRY-RUN] no se ejecuta'; return }
    $out = Invoke-H2Tool $Cfg 'org.h2.tools.RunScript' ((Get-H2ConnectionArgs $Cfg $db) + @('-script', $file, '-showResults'))
    $out | Select-Object -Last 30 | Out-Host
    Write-Log 'Script ejecutado.' -Level Ok
    [ordered]@{ database = $db.Name; script = $file }
}

function Initialize-H2Database {
    param($Cfg, [string]$Database)
    $db = Get-H2Database $Cfg $Database
    if ($db.InitScripts.Count -eq 0) { Write-Log "La base '$($db.Name)' no tiene initScripts en h2.json." -Level Warn; return }
    , @(foreach ($s in $db.InitScripts) { Invoke-H2Script $Cfg $db.Name $s })
}

function Export-H2Database {
    param($Cfg, [string]$Database, [string]$ScriptFile)
    $db = Get-H2Database $Cfg $Database
    if (-not $ScriptFile) {
        $dir = Join-Path $Cfg.BaseDir 'backups'
        New-Item -ItemType Directory -Force $dir | Out-Null
        $ScriptFile = Join-Path $dir ("{0}-{1}.sql" -f $db.Name, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    Write-Log "[$($db.Name)] Exportando a $ScriptFile" -Level Step
    [void](Invoke-H2Tool $Cfg 'org.h2.tools.Script' ((Get-H2ConnectionArgs $Cfg $db) + @('-script', $ScriptFile)))
    Write-Log "Exportado (se restaura con: H2 RunScript -Database $($db.Name) -ScriptFile <archivo>)." -Level Ok
    [ordered]@{ database = $db.Name; file = $ScriptFile }
}
