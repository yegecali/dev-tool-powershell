<#
.SYNOPSIS
    Valida que los scripts de dev-tool esten bien. Lo usa la action .github/actions/validate-scripts
    y se puede correr en local:  powershell -NoProfile -File tools\validate-scripts.ps1

.DESCRIPTION
    Chequeos (cada uno se puede saltar con -Skip):
      Syntax    Todos los .ps1/.psm1/.psd1 parsean sin errores
      Ascii     lib\, dev-tool.ps1 y tools\ son ASCII (Windows PowerShell 5.1 lee los .ps1 sin BOM como ANSI)
      Json      Los .json del repo parsean y config\*.json cumple su esquema (dev-tool Config Validate)
      Analyzer  PSScriptAnalyzer sin errores ni avisos (PSScriptAnalyzerSettings.psd1)
      Smoke     dev-tool responde: Help -Json, error de uso -> exit 2 con JSON, Util Hash

    En GitHub Actions emite anotaciones (::error file=...) y un resumen en $GITHUB_STEP_SUMMARY.
    Exit code 0 si todo esta bien, 1 si algun chequeo falla.
#>
param(
    [string]$Path = (Split-Path -Parent $PSScriptRoot),
    # Separados por coma (con -File PowerShell no arma arrays): -Skip Analyzer,Smoke
    [string[]]$Skip = @()
)
$ErrorActionPreference = 'Stop'
$Skip = @($Skip | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$invalid = @($Skip | Where-Object { $_ -notin 'Syntax', 'Ascii', 'Json', 'Analyzer', 'Smoke' })
if ($invalid) { Write-Host "Chequeo desconocido en -Skip: $($invalid -join ', '). Validos: Syntax, Ascii, Json, Analyzer, Smoke"; exit 2 }
$root = (Resolve-Path $Path).Path
$inActions = [bool]$env:GITHUB_ACTIONS
$results = New-Object System.Collections.Generic.List[object]

function Get-RelativePath([string]$Full) { $Full.Substring($root.Length).TrimStart('\', '/').Replace('\', '/') }

function Add-Finding([string]$Check, [string]$File, [int]$Line, [string]$Message, [string]$Level = 'error') {
    $script:findings.Add([pscustomobject]@{ Check = $Check; File = $File; Line = $Line; Message = $Message; Level = $Level })
    if ($inActions) {
        $msg = $Message -replace '%', '%25' -replace "`r", '' -replace "`n", '%0A'
        Write-Host "::$Level file=$File,line=$([math]::Max(1, $Line)),title=$Check::$msg"
    }
    else { Write-Host ("   [{0}] {1}:{2} {3}" -f $Level.ToUpper(), $File, $Line, $Message) -ForegroundColor $(if ($Level -eq 'error') { 'Red' } else { 'Yellow' }) }
}

function Invoke-Check([string]$Name, [string]$Description, [scriptblock]$Body) {
    if ($Skip -contains $Name) { $results.Add([pscustomobject]@{ Check = $Name; Status = 'skipped'; Detail = '' }); return }
    Write-Host "==> $Name - $Description" -ForegroundColor Cyan
    $script:findings = New-Object System.Collections.Generic.List[object]
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $detail = ''
    try { $detail = & $Body }
    catch { Add-Finding $Name '' 0 "El chequeo fallo: $($_.Exception.Message)" }
    $errors = @($script:findings | Where-Object Level -eq 'error').Count
    $status = if ($errors) { 'failed' } else { 'passed' }
    Write-Host ("    {0} ({1:N1}s) {2}" -f $status.ToUpper(), $sw.Elapsed.TotalSeconds, $detail) -ForegroundColor $(if ($errors) { 'Red' } else { 'Green' })
    $results.Add([pscustomobject]@{ Check = $Name; Status = $status; Detail = $(if ($errors) { "$errors problema(s)" } else { "$detail" }) })
}

$scripts = @(Get-ChildItem $root -Recurse -File -Include *.ps1, *.psm1, *.psd1 | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' })

Invoke-Check 'Syntax' 'los scripts parsean sin errores' {
    foreach ($f in $scripts) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        foreach ($e in @($errors)) { Add-Finding 'Syntax' (Get-RelativePath $f.FullName) $e.Extent.StartLineNumber $e.Message }
    }
    "$($scripts.Count) archivo(s)"
}

Invoke-Check 'Ascii' 'lib\, dev-tool.ps1 y tools\ son ASCII' {
    $files = @(Get-ChildItem (Join-Path $root 'lib'), (Join-Path $root 'tools') -Filter *.ps1 -File -Recurse -ErrorAction SilentlyContinue) +
    @(Get-Item (Join-Path $root 'dev-tool.ps1') -ErrorAction SilentlyContinue) | Where-Object { $_ }
    foreach ($f in $files) {
        $n = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $n++
            if ($line -match '[^\x00-\x7F]') { Add-Finding 'Ascii' (Get-RelativePath $f.FullName) $n 'Caracter no ASCII (usa [char]::ConvertFromUtf32 o pasalo al .md)' }
        }
    }
    "$($files.Count) archivo(s)"
}

Invoke-Check 'Json' 'los .json parsean y config\ cumple sus esquemas' {
    $jsonFiles = @(Get-ChildItem $root -Recurse -File -Filter *.json | Where-Object { $_.FullName -notmatch '[\\/](\.git|node_modules)[\\/]' })
    foreach ($f in $jsonFiles) {
        try { [void](Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json) }
        catch { Add-Finding 'Json' (Get-RelativePath $f.FullName) 1 "JSON invalido: $($_.Exception.Message)" }
    }
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'dev-tool.ps1') Config Validate -Json 2>&1
    $json = $out | Select-Object -Last 1 | ConvertFrom-Json
    foreach ($r in @($json.data)) {
        foreach ($i in @($r.issues)) {
            if ($null -eq $i) { continue }
            Add-Finding 'Json' (Get-RelativePath $r.file) 1 "$($i.path): $($i.message)" $(if ($i.level -eq 'error') { 'error' } else { 'warning' })
        }
    }
    "$($jsonFiles.Count) archivo(s); esquemas: $((@($json.data) | ForEach-Object { "$($_.name)=$($_.status)" }) -join ' ')"
}

Invoke-Check 'Analyzer' 'PSScriptAnalyzer sin hallazgos' {
    if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
        Write-Host '    Instalando PSScriptAnalyzer (CurrentUser)...'
        Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -ErrorAction Stop
    }
    Import-Module PSScriptAnalyzer
    $settings = Join-Path $root 'PSScriptAnalyzerSettings.psd1'
    $testSettings = Join-Path $root 'tests\PSScriptAnalyzerSettings.psd1'
    $count = 0
    foreach ($f in $scripts) {
        $s = if ($f.FullName -match '[\\/]tests[\\/]' -and (Test-Path $testSettings)) { $testSettings } else { $settings }
        foreach ($issue in @(Invoke-ScriptAnalyzer -Path $f.FullName -Settings $s)) {
            $count++
            Add-Finding 'Analyzer' (Get-RelativePath $f.FullName) $issue.Line "[$($issue.RuleName)] $($issue.Message)" $(if ("$($issue.Severity)" -in 'Error', 'Warning') { 'error' } else { 'warning' })
        }
    }
    "$($scripts.Count) archivo(s), $count hallazgo(s)"
}

Invoke-Check 'Smoke' 'dev-tool responde como espera un agente' {
    $devtool = Join-Path $root 'dev-tool.ps1'
    $run = {
        param([string[]]$a)
        $o = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $devtool @a 2>&1)
        [pscustomobject]@{ Exit = $LASTEXITCODE; Json = ($o | Select-Object -Last 1 | ConvertFrom-Json) }
    }
    $help = & $run @('Help', '-Json')
    if ($help.Exit -ne 0 -or -not $help.Json.data.commands) { Add-Finding 'Smoke' 'dev-tool.ps1' 1 "Help -Json fallo (exit $($help.Exit))" }
    $usage = & $run @('Util', 'Hash', '-Algorithm', 'Foo', '-Json')
    if ($usage.Exit -ne 2 -or $usage.Json.error.kind -ne 'usage') { Add-Finding 'Smoke' 'dev-tool.ps1' 1 "Un parametro invalido deberia dar exit 2 con JSON (dio $($usage.Exit))" }
    $hash = & $run @('Util', 'Hash', '-Text', 'hola', '-Json')
    if ($hash.Exit -ne 0 -or $hash.Json.data -ne 'b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79') { Add-Finding 'Smoke' 'dev-tool.ps1' 1 "Util Hash devolvio un resultado inesperado (exit $($hash.Exit))" }
    "version $($help.Json.version), $(@($help.Json.data.commands).Count) comandos"
}

# Resumen
Write-Host ''
$results | Format-Table Check, Status, Detail -AutoSize | Out-Host
if ($env:GITHUB_STEP_SUMMARY) {
    $md = @('### Validacion de scripts', '', '| Chequeo | Estado | Detalle |', '|---|---|---|')
    $md += $results | ForEach-Object { "| $($_.Check) | $(switch ($_.Status) { 'passed' { ':white_check_mark: ok' } 'failed' { ':x: fallo' } default { ':fast_forward: omitido' } }) | $($_.Detail) |" }
    Add-Content -Path $env:GITHUB_STEP_SUMMARY -Value ($md -join "`n") -Encoding UTF8
}
exit $(if (@($results | Where-Object Status -eq 'failed').Count) { 1 } else { 0 })
