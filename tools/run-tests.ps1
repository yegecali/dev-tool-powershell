<#
.SYNOPSIS
    Ejecuta los tests de dev-tool con Pester 5+ y deja un resumen JSON (lo usa "dev-tool Dev Test").
.EXAMPLE
    powershell -NoProfile -File tools\run-tests.ps1
    powershell -NoProfile -File tools\run-tests.ps1 -Filter Registry -Detailed
#>
param(
    [string]$ResultFile,
    [string]$Filter,
    [string]$JUnitFile,
    [switch]$Detailed
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$pester = Get-Module -ListAvailable Pester | Where-Object { $_.Version.Major -ge 5 } | Sort-Object Version -Descending | Select-Object -First 1
if (-not $pester) {
    Write-Host 'Pester 5+ no esta instalado. Instalalo con: Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck'
    exit 2
}
Import-Module $pester -Force

$config = New-PesterConfiguration
$config.Run.Path = Join-Path $root 'tests'
$config.Run.PassThru = $true
$config.Output.Verbosity = if ($Detailed) { 'Detailed' } else { 'Normal' }
if ($Filter) { $config.Filter.FullName = "*$Filter*" }
if ($JUnitFile) {
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'JUnitXml'
    $config.TestResult.OutputPath = $JUnitFile
}

$result = Invoke-Pester -Configuration $config

if ($ResultFile) {
    $summary = [ordered]@{
        total           = $result.TotalCount
        passed          = $result.PassedCount
        failed          = $result.FailedCount
        skipped         = $result.SkippedCount
        durationSeconds = [math]::Round($result.Duration.TotalSeconds, 1)
        pester          = "$($pester.Version)"
        failures        = @($result.Failed | ForEach-Object {
                [ordered]@{ test = $_.ExpandedPath; message = "$($_.ErrorRecord.Exception.Message)" }
            })
    }
    [IO.File]::WriteAllText($ResultFile, (ConvertTo-Json $summary -Depth 5), (New-Object Text.UTF8Encoding $false))
}
exit $(if ($result.FailedCount -gt 0) { 1 } else { 0 })
