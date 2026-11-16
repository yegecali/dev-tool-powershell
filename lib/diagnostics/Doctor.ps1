# dev-tool Doctor: chequeo general del entorno con sugerencias; comando Doctor.

function New-DoctorCheck([string]$Area, [string]$Name, [string]$Status, [string]$Detail, [string]$Fix = '') {
    [ordered]@{ area = $Area; name = $Name; status = $Status; detail = $Detail; fix = $Fix }
}

# PATH que tendra una terminal nueva: el de maquina y luego el del usuario, expandidos con el registro.
function Get-FuturePathEntries {
    $vars = @{}
    foreach ($scope in 'Machine', 'User') {
        $key = Open-EnvRegistryKey -Scope $scope
        try { foreach ($n in $key.GetValueNames()) { $vars[$n] = [string]$key.GetValue($n, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } }
        finally { $key.Close() }
    }
    # %VAR% se resuelve con el valor del registro (el que vera una terminal nueva) o, si no esta, el del proceso
    $expand = {
        param([string]$v)
        [regex]::Replace($v, '%([^%]+)%', {
                param($m)
                $n = $m.Groups[1].Value
                if ($vars.ContainsKey($n) -and $n -ne 'Path') { return $vars[$n] }
                $e = [Environment]::GetEnvironmentVariable($n)
                if ($e) { $e } else { $m.Value }
            })
    }
    $machine = [string](Get-EnvRegistryValue -Name 'Path' -Scope Machine)
    $user = [string](Get-EnvRegistryValue -Name 'Path' -Scope User)
    @("$machine;$user".Split(';') | Where-Object { $_.Trim() } | ForEach-Object { (& $expand $_).Trim().TrimEnd('\') })
}

function Find-InFuturePath([string[]]$Entries, [string]$Exe) {
    foreach ($e in $Entries) { $f = Join-Path $e $Exe; if (Test-Path $f) { return $f } }
    $null
}

# Junta los chequeos de cada area, los muestra agrupados y resume. Falla (exit 1) solo si hay errores;
# el detalle queda en data igual (ResultData).
function Invoke-Doctor {
    param($Ctx, [switch]$Online)
    $scope = Get-ConfigValue $Ctx.Config 'scope' 'User'
    $future = Get-FuturePathEntries
    $all = @(
        Get-DoctorShellChecks $future
        Get-DoctorConfigChecks $Ctx
        Get-DoctorJavaChecks $Ctx $future $scope
        Get-DoctorTruststoreChecks $Ctx $scope
        Get-DoctorMavenChecks $Ctx $future $scope
        Get-DoctorProfileChecks
        Get-DoctorServiceChecks $Ctx
        Get-DoctorAtlassianChecks $Ctx -Online:$Online
        if ($Online) { Get-DoctorCertificateChecks $Ctx }
        Get-DoctorDevChecks
    )
    Show-DoctorChecks $all
    $count = { param($s) @($all | Where-Object { $_.status -eq $s }).Count }
    $summary = [ordered]@{ ok = (& $count 'ok'); warn = (& $count 'warn'); error = (& $count 'error'); info = (& $count 'info') }
    Write-Host ''
    Write-Log ("Resultado: {0} ok, {1} avisos, {2} errores" -f $summary.ok, $summary.warn, $summary.error) -Level $(if ($summary.error) { 'Error' } elseif ($summary.warn) { 'Warn' } else { 'Ok' })
    $result = [ordered]@{ summary = $summary; checks = $all }
    if ($summary.error) {
        $script:ResultData = $result
        throw "Doctor encontro $($summary.error) error(es)."
    }
    $result
}

function Show-DoctorChecks([object[]]$Checks) {
    $icons = @{ ok = 'Ok'; warn = 'Warn'; error = 'Error'; info = 'Info' }
    foreach ($group in ($Checks | Group-Object { $_.area })) {
        Write-Log $group.Name -Level Step
        foreach ($c in $group.Group) {
            Write-Log ("{0,-26} {1}" -f $c.name, $c.detail) -Level $icons[$c.status]
            if ($c.fix -and $c.status -ne 'ok') { Write-Host "      $(Get-Icon 'Hint') $($c.fix)" -ForegroundColor DarkCyan }
        }
    }
}

Register-DevToolCommand 'Doctor' 'Chequeo general del entorno (Java, Maven, config, servicios, Atlassian)' -Group 'Diagnostico' -Actions @(
    New-DevToolAction '' 'Revisa el entorno y sugiere como corregir cada problema' -Params @(
        New-DevToolParam Online -Type switch -Help 'Incluir chequeos con red: certificados y sesion de Jira/Confluence'
    ) -Run { param($p, $ctx) Invoke-Doctor $ctx -Online:$p.Online }
)
