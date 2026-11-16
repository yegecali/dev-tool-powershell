# Pasos de una accion: ejecucion cronometrada, pasos omitidos y resumen final.

$script:Steps = New-Object System.Collections.Generic.List[object]

# Ejecuta un paso con nombre; registra su resultado para el resumen final y relanza el error.
function Invoke-Step {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Body, [object[]]$ArgumentList = @())
    $step = [pscustomobject]@{ Name = $Name; Status = 'Running'; Elapsed = [TimeSpan]::Zero }
    $script:Steps.Add($step)
    $script:LastFailure = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Lo que el paso emite al pipeline es su "data"
        , @(& $Body @ArgumentList)
        $step.Status = 'Ok'
    }
    catch {
        $step.Status = 'Error'
        throw
    }
    finally {
        $sw.Stop()
        $step.Elapsed = $sw.Elapsed
    }
}

# Marca como omitidos los pasos que no llegaron a correr porque uno anterior fallo.
function Add-SkippedSteps([string[]]$Names) {
    foreach ($n in $Names) {
        if (-not ($script:Steps | Where-Object Name -eq $n)) {
            $script:Steps.Add([pscustomobject]@{ Name = $n; Status = 'Skipped'; Elapsed = [TimeSpan]::Zero })
        }
    }
}

function Write-StepSummary {
    if ($script:Steps.Count -lt 2) { return }
    $line = '-' * 50
    Write-Host ''
    Write-Host "  $line" -ForegroundColor DarkGray
    Write-Host '  Resumen' -ForegroundColor Cyan
    foreach ($s in $script:Steps) {
        $icon, $color, $time = switch ($s.Status) {
            'Ok' { 'Ok', 'Green', (Format-Duration $s.Elapsed) }
            'Error' { 'Error', 'Red', (Format-Duration $s.Elapsed) }
            default { 'Skip', 'DarkGray', 'omitido' }
        }
        Write-Host ("  {0} {1,-36} {2}" -f (Get-Icon $icon), $s.Name, $time) -ForegroundColor $color
    }
    Write-Host "  $line" -ForegroundColor DarkGray
}
