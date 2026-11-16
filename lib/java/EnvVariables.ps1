# Variables de entorno en el registro (User/Machine) y PATH. El PATH se guarda como REG_EXPAND_SZ
# para que %JAVA_HOME%\bin se expanda y cambiar de JDK solo cambie JAVA_HOME.

function Open-EnvRegistryKey {
    param([ValidateSet('User', 'Machine')][string]$Scope, [bool]$Writable = $false)
    if ($Scope -eq 'Machine') {
        [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $Writable)
    }
    else {
        [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $Writable)
    }
}

function Get-EnvRegistryValue {
    param([string]$Name, [string]$Scope)
    $key = Open-EnvRegistryKey -Scope $Scope
    try { $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
    finally { $key.Close() }
}

function Set-EnvRegistryValue {
    param([string]$Name, [string]$Value, [string]$Scope, [Microsoft.Win32.RegistryValueKind]$Kind = 'String')
    if ($script:DryRun) { Write-Log "[DRY-RUN] $Scope $Name = $Value"; return }
    $key = Open-EnvRegistryKey -Scope $Scope -Writable $true
    try { $key.SetValue($Name, $Value, $Kind) }
    finally { $key.Close() }
}

function Remove-EnvRegistryValue {
    param([string]$Name, [string]$Scope)
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se eliminaria $Scope $Name"; return }
    $key = Open-EnvRegistryKey -Scope $Scope -Writable $true
    try { $key.DeleteValue($Name, $false) }
    finally { $key.Close() }
}

function Set-EnvVariable {
    param([string]$Name, [string]$Value, [string]$Scope)
    $current = Get-EnvRegistryValue -Name $Name -Scope $Scope
    if ($current -eq $Value) {
        Write-Log "$Name ya apunta a $Value" -Level Ok
    }
    else {
        Set-EnvRegistryValue -Name $Name -Value $Value -Scope $Scope
        $from = if ($current) { " (antes: $current)" } else { '' }
        if (-not $script:DryRun) { Write-Log "$Name = $Value$from" -Level Ok }
    }
    if (-not $script:DryRun) { Set-Item -Path "Env:$Name" -Value $Value }
}

function Format-PathEntry([string]$Entry) {
    [Environment]::ExpandEnvironmentVariables($Entry).Trim().TrimEnd('\').ToLowerInvariant()
}

# Antepone entradas al PATH del scope indicado, sin duplicar.
function Add-PathEntries {
    param([string[]]$Entries, [string]$Scope)
    $raw = Get-EnvRegistryValue -Name 'Path' -Scope $Scope
    $current = @(if ($raw) { $raw.Split(';') | Where-Object { $_.Trim() } })
    $currentNorm = @($current | ForEach-Object { Format-PathEntry $_ })

    $toAdd = @($Entries | Where-Object { $currentNorm -notcontains (Format-PathEntry $_) })
    foreach ($entry in $Entries) {
        if ($toAdd -notcontains $entry) { Write-Log "PATH ya contiene $entry" -Level Ok }
    }
    if ($toAdd.Count -gt 0) {
        Set-EnvRegistryValue -Name 'Path' -Value (($toAdd + $current) -join ';') -Scope $Scope -Kind ExpandString
        foreach ($entry in $toAdd) { Write-Log "PATH += $entry" -Level Ok }
    }

    # Refresca la sesion actual para poder usar java/mvn sin abrir otra terminal
    $sessionNorm = @($env:Path.Split(';') | ForEach-Object { Format-PathEntry $_ })
    $resolved = @($Entries | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } |
        Where-Object { $sessionNorm -notcontains (Format-PathEntry $_) })
    if ($resolved.Count -gt 0 -and -not $script:DryRun) { $env:Path = (($resolved + $env:Path) -join ';') }
}
