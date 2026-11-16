# Comandos propios de dev-tool: instalacion en el PATH, log, tests (Pester) y analisis estatico (PSScriptAnalyzer).

function Install-DevTool {
    param([switch]$Remove)
    $dir = $script:Root
    $raw = Get-EnvRegistryValue -Name 'Path' -Scope User
    $entries = @(if ($raw) { $raw.Split(';') | Where-Object { $_.Trim() } })
    $present = @($entries | Where-Object { (Format-PathEntry $_) -eq (Format-PathEntry $dir) }).Count -gt 0

    if ($Remove) {
        if (-not $present) { Write-Log "$dir no esta en el PATH del usuario." -Level Warn; return [ordered]@{ path = $dir; inPath = $false } }
        Set-EnvRegistryValue -Name 'Path' -Value (($entries | Where-Object { (Format-PathEntry $_) -ne (Format-PathEntry $dir) }) -join ';') -Scope User -Kind ExpandString
        if (-not $script:DryRun) { Send-EnvironmentChange }
        Write-Log "$(if ($script:DryRun) { 'Se quitaria' } else { 'Quitado' }) del PATH: $dir" -Level Ok
        return [ordered]@{ path = $dir; inPath = [bool]$script:DryRun }
    }
    if ($present) { Write-Log "dev-tool ya esta en el PATH ($dir)." -Level Ok }
    else {
        Set-EnvRegistryValue -Name 'Path' -Value (($entries + $dir) -join ';') -Scope User -Kind ExpandString
        if (-not $script:DryRun) { Send-EnvironmentChange }
        Write-Log "$(if ($script:DryRun) { 'Se agregaria' } else { 'Agregado' }) al PATH del usuario: $dir" -Level Ok
    }
    if ((Get-ExecutionPolicy) -in @('Restricted', 'AllSigned')) {
        Write-Log "La politica de ejecucion ($(Get-ExecutionPolicy)) no deja correr dev-tool.ps1 directo desde PowerShell." -Level Warn
        Write-Log 'Ejecuta una vez:  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned   (o usa dev-tool.cmd)' -Level Warn
    }
    Write-Log 'Abre una terminal nueva y escribe: dev-tool' -Level Ok
    [ordered]@{ path = $dir; inPath = $true }
}

function Show-DevToolLog([int]$Lines = 60) {
    if (-not $script:LogFile -or -not (Test-Path $script:LogFile)) { Write-Log 'Todavia no hay log de hoy.' -Level Warn; return , @() }
    Write-Log "Log: $script:LogFile" -Level Step
    $tail = @(Get-Content $script:LogFile -Tail $Lines -Encoding UTF8)
    $tail | Out-Host
    , $tail
}

function Get-PowerShellExe {
    $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($pwsh) { return $pwsh.Source }
    (Get-Command powershell).Source
}

# Corre Pester en un proceso aparte (StrictMode/ErrorAction de dev-tool no deben afectar a Pester).
function Invoke-DevToolTests {
    param([string]$Filter, [string]$OutFile, [switch]$Detailed)
    $runner = Join-Path $script:Root 'tools\run-tests.ps1'
    if (-not (Test-Path $runner)) { throw "No existe $runner" }
    $resultFile = Join-Path ([IO.Path]::GetTempPath()) ("devtool-tests-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $runnerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner, '-ResultFile', $resultFile)
    if ($Filter) { $runnerArgs += @('-Filter', $Filter) }
    if ($OutFile) { $runnerArgs += @('-JUnitFile', $OutFile) }
    if ($Detailed) { $runnerArgs += '-Detailed' }
    Write-Log 'Ejecutando tests (Pester)' -Level Step
    $res = Invoke-Native (Get-PowerShellExe) $runnerArgs -AllowFailure
    $res.Output | Where-Object { $_ -notmatch '^\s*$' } | Out-Host
    if (-not (Test-Path $resultFile)) {
        $script:LastFailure = [pscustomobject]@{ Command = 'tools\run-tests.ps1'; ExitCode = $res.ExitCode; Output = $res.Output }
        throw 'Los tests no generaron resultado (revisa la salida; falta Pester 5+?).'
    }
    $summary = Get-Content $resultFile -Raw | ConvertFrom-Json
    Remove-Item $resultFile -ErrorAction SilentlyContinue
    if ($summary.failed -gt 0) {
        $script:ResultData = $summary
        throw "$($summary.failed) test(s) fallaron de $($summary.total)."
    }
    Write-Log "$($summary.passed) de $($summary.total) tests OK ($($summary.durationSeconds)s)." -Level Ok
    $summary
}

function Invoke-DevToolLint {
    param([string]$Path)
    if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
        throw 'PSScriptAnalyzer no esta instalado: Install-Module PSScriptAnalyzer -Scope CurrentUser'
    }
    Import-Module PSScriptAnalyzer -ErrorAction Stop
    $settings = Join-Path $script:Root 'PSScriptAnalyzerSettings.psd1'
    $target = if ($Path) { $Path } else { $script:Root }
    Write-Log "Analizando $target (reglas: PSScriptAnalyzerSettings.psd1)" -Level Step
    $files = @(Get-ChildItem $target -Recurse -Include *.ps1, *.psm1, *.psd1 -File | Where-Object { $_.FullName -notmatch '\\(\.git|node_modules)\\' })
    # tests\ tiene sus propias reglas (excepciones propias de Pester)
    $testSettings = Join-Path $script:Root 'tests\PSScriptAnalyzerSettings.psd1'
    $issues = @(foreach ($f in $files) {
            $s = if ($f.FullName -like '*\tests\*' -and (Test-Path $testSettings)) { $testSettings } else { $settings }
            Invoke-ScriptAnalyzer -Path $f.FullName -Settings $s
        })
    $rows = @($issues | ForEach-Object {
            [ordered]@{ file = (Resolve-Path $_.ScriptPath -Relative); line = $_.Line; severity = "$($_.Severity)"; rule = $_.RuleName; message = $_.Message }
        })
    if ($rows.Count) { $rows | ForEach-Object { [pscustomobject]$_ } | Format-Table file, line, severity, rule, message -AutoSize -Wrap | Out-Host }
    $errors = @($rows | Where-Object { $_.severity -eq 'Error' }).Count
    $warnings = @($rows | Where-Object { $_.severity -eq 'Warning' }).Count
    $result = [ordered]@{ files = $files.Count; errors = $errors; warnings = $warnings; issues = $rows }
    if ($errors -or $warnings) {
        $script:ResultData = $result
        throw "PSScriptAnalyzer: $errors error(es), $warnings aviso(s) en $($files.Count) archivo(s)."
    }
    Write-Log "Sin hallazgos en $($files.Count) archivo(s)." -Level Ok
    $result
}

# ---------- Registro de comandos ----------

Register-DevToolCommand 'Install' 'Agrega dev-tool al PATH del usuario' -Group 'dev-tool' -Actions @(
    New-DevToolAction '' 'Agrega la carpeta de dev-tool al PATH (sin administrador)' -Effect write -Run { param($p, $ctx) Install-DevTool }
)
Register-DevToolCommand 'Uninstall' 'Quita dev-tool del PATH del usuario' -Group 'dev-tool' -Actions @(
    New-DevToolAction '' 'Quita la carpeta de dev-tool del PATH' -Effect write -Run { param($p, $ctx) Install-DevTool -Remove }
)
Register-DevToolCommand 'Logs' 'Log de hoy (%LOCALAPPDATA%\dev-tool\logs)' -Group 'dev-tool' -Actions @(
    New-DevToolAction '' 'Ultimas lineas del log' -Params @(
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) Show-DevToolLog $p.Lines }
)
Register-DevToolCommand 'Dev' 'Desarrollo de dev-tool: tests (Pester) y analisis estatico (PSScriptAnalyzer)' -Group 'dev-tool' -Actions @(
    New-DevToolAction 'Test' 'Ejecuta los tests de tests\ con Pester 5+' -Params @(
        New-DevToolParam Filter -Help 'Solo los tests cuyo nombre contiene este texto'
        New-DevToolParam OutFile -Help 'Reporte JUnit XML (para CI)'
        New-DevToolParam Detailed -Type switch -Help 'Mostrar cada test'
    ) -Run { param($p, $ctx) Invoke-DevToolTests -Filter $p.Filter -OutFile $p.OutFile -Detailed:$p.Detailed }
    New-DevToolAction 'Lint' 'Analiza los .ps1 con PSScriptAnalyzer (PSScriptAnalyzerSettings.psd1)' -Params @(
        New-DevToolParam Path -Help 'Archivo o carpeta (default: todo el proyecto)'
    ) -Run { param($p, $ctx) Invoke-DevToolLint -Path $p.Path }
)
