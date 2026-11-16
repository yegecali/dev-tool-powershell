# Cambiar de settings.xml con backup, restaurar y guardar perfiles; comando M2Settings.

function Backup-M2Settings {
    param($Cfg, [string]$Reason = 'manual')
    if (-not (Test-Path $Cfg.Target)) { Write-Log "No hay settings.xml que respaldar en $($Cfg.Target)." -Level Warn; return $null }
    $active = Get-M2ActiveProfile $Cfg
    $tag = if ($active) { $active.Name } else { 'sin-perfil' }
    $dest = Join-Path $Cfg.BackupDir ("settings-{0}-{1}-{2}.xml" -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $tag, $Reason)
    if ($script:DryRun) { Write-Log "[DRY-RUN] Backup -> $dest"; return $dest }
    New-Item -ItemType Directory -Force $Cfg.BackupDir | Out-Null
    Copy-Item $Cfg.Target $dest
    Write-Log "Backup: $dest" -Level Ok

    # Conserva solo los ultimos MaxBackups
    if ($Cfg.MaxBackups -gt 0) {
        Get-M2Backups $Cfg | Select-Object -Skip $Cfg.MaxBackups | Remove-Item -ErrorAction SilentlyContinue
    }
    $dest
}

function Use-M2SettingsProfile {
    param($Cfg, [string]$Name)
    $p = Find-M2Profile $Cfg $Name
    Write-Log "Activando perfil '$($p.Name)' en $($Cfg.Target)" -Level Step
    Assert-M2SettingsXml $p.File
    if ((Get-FileSha256 $Cfg.Target) -eq (Get-FileSha256 $p.File)) {
        Write-Log "El perfil '$($p.Name)' ya esta activo." -Level Ok
        return [ordered]@{ profile = $p.Name; changed = $false; backup = $null }
    }
    $backup = Backup-M2Settings $Cfg 'antes-de-cambio'
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se copiaria $($p.File) -> $($Cfg.Target)"; return }
    New-Item -ItemType Directory -Force (Split-Path $Cfg.Target -Parent) | Out-Null
    Copy-Item $p.File $Cfg.Target -Force
    Write-Log "settings.xml reemplazado por '$($p.Name)'." -Level Ok
    Write-Log (Get-M2SettingsSummary $Cfg.Target)
    [ordered]@{ profile = $p.Name; changed = $true; backup = $backup }
}

function Show-M2Backups {
    param($Cfg)
    Write-Log "Backups en $($Cfg.BackupDir)" -Level Step
    $backups = @(Get-M2Backups $Cfg)
    if ($backups.Count -eq 0) { Write-Log 'No hay backups.' -Level Warn; return , @() }
    for ($i = 0; $i -lt $backups.Count; $i++) { Write-Log ("[{0}] {1}" -f ($i + 1), $backups[$i].Name) }
    , @(for ($i = 0; $i -lt $backups.Count; $i++) { [ordered]@{ index = $i + 1; name = $backups[$i].Name; path = $backups[$i].FullName } })
}

# -Backup: 'last', el numero de la lista de Backups, el nombre del archivo o una ruta.
function Restore-M2Settings {
    param($Cfg, [string]$Backup = 'last')
    $backups = @(Get-M2Backups $Cfg)
    $n = 0
    $file = if ($Backup -eq 'last' -or -not $Backup) { $backups | Select-Object -First 1 }
    elseif ([int]::TryParse($Backup, [ref]$n) -and $n -ge 1 -and $n -le $backups.Count) { $backups[$n - 1] }
    elseif (Test-Path $Backup) { Get-Item $Backup }
    else { $backups | Where-Object { $_.Name -eq $Backup -or $_.BaseName -eq $Backup } | Select-Object -First 1 }
    if (-not $file) { throw "No se encontro el backup '$Backup'. Usa la accion Backups para listarlos." }

    Write-Log "Restaurando $($file.Name)" -Level Step
    Assert-M2SettingsXml $file.FullName
    $safety = Backup-M2Settings $Cfg 'antes-de-restaurar'
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se copiaria $($file.FullName) -> $($Cfg.Target)"; return }
    Copy-Item $file.FullName $Cfg.Target -Force
    Write-Log 'settings.xml restaurado.' -Level Ok
    [ordered]@{ restored = $file.FullName; backupOfPrevious = $safety }
}

# Guarda el settings.xml actual como perfil (p.ej. el que te dio una empresa) para poder volver a el.
function Save-M2SettingsProfile {
    param($Cfg, [string]$Name, [switch]$Force)
    if (-not $Name) { throw (New-UsageError 'Falta el nombre del perfil (-Profile).') }
    if ($Name -notmatch '^[\w.-]+$') { throw (New-UsageError 'El nombre del perfil solo puede tener letras, numeros, punto, guion y guion bajo.') }
    if (-not (Test-Path $Cfg.Target)) { throw "No existe $($Cfg.Target)." }
    $dest = Join-Path $Cfg.ProfilesDir "$Name.xml"
    if ((Test-Path $dest) -and -not $Force) { throw (New-UsageError "El perfil '$Name' ya existe. Usa -Force para sobrescribirlo.") }
    if ($script:DryRun) { Write-Log "[DRY-RUN] $($Cfg.Target) -> $dest"; return }
    New-Item -ItemType Directory -Force $Cfg.ProfilesDir | Out-Null
    Copy-Item $Cfg.Target $dest -Force
    Write-Log "settings.xml actual guardado como perfil '$Name' ($dest)." -Level Ok
    [ordered]@{ profile = $Name; file = $dest }
}

function Get-M2CtxConfig($ctx) { Get-M2SettingsConfig $ctx.Config $ctx.ConfigDir }

Register-DevToolCommand 'M2Settings' 'Maven settings.xml por empresa: cambiar con backup, restaurar, guardar' -Group 'Java y Maven' -NeedsSettings -Menu { Show-M2SettingsMenu $ctx } -Actions @(
    New-DevToolAction 'List' 'settings.xml actual, perfil activo y perfiles disponibles' `
        -Run { param($p, $ctx) Show-M2Settings (Get-M2CtxConfig $ctx) }
    New-DevToolAction 'Use' 'Respalda el actual y lo reemplaza por el perfil' -Effect write -Params @(
        New-DevToolParam Profile -Required -Alias 'Name', 'SettingsProfile' -Help 'Nombre del perfil (archivo en maven-settings\)'
    ) -Run { param($p, $ctx) Use-M2SettingsProfile (Get-M2CtxConfig $ctx) $p.Profile }
    New-DevToolAction 'Backup' 'Backup manual del settings.xml actual' -Effect write `
        -Run { param($p, $ctx) [ordered]@{ backup = (Backup-M2Settings (Get-M2CtxConfig $ctx)) } }
    New-DevToolAction 'Backups' 'Lista los backups (1 = el mas reciente)' `
        -Run { param($p, $ctx) Show-M2Backups (Get-M2CtxConfig $ctx) }
    New-DevToolAction 'Restore' 'Restaura un backup (respalda el actual antes)' -Effect write -Params @(
        New-DevToolParam Backup -Default 'last' -Help 'last, numero de la lista, nombre o ruta'
    ) -Run { param($p, $ctx) Restore-M2Settings (Get-M2CtxConfig $ctx) $p.Backup }
    New-DevToolAction 'Save' 'Guarda el settings.xml actual como perfil' -Effect write -Params @(
        New-DevToolParam Profile -Required -Alias 'Name', 'SettingsProfile' -Help 'Nombre del perfil nuevo'
        New-DevToolParam Force -Type switch -Help 'Sobrescribir si existe'
    ) -Run { param($p, $ctx) Save-M2SettingsProfile (Get-M2CtxConfig $ctx) $p.Profile -Force:$p.Force }
)
