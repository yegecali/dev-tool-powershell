# Perfiles de Maven settings.xml (uno por empresa): configuracion, resumen y perfil activo.

function Get-M2SettingsConfig {
    param($Config, [string]$ConfigDir)
    $s = Get-ConfigValue $Config 'mavenSettings'
    $profilesDir = Resolve-ConfigPath (Get-ConfigValue $s 'profilesDir' 'maven-settings') $ConfigDir

    $profiles = New-Object System.Collections.Generic.List[object]
    foreach ($p in @(Get-ConfigValue $s 'profiles' @())) {
        $file = Resolve-ConfigPath (Get-ConfigValue $p 'file') $profilesDir
        if (-not $file) { continue }
        $profiles.Add([pscustomobject]@{
                Name        = Get-ConfigValue $p 'name' ([IO.Path]::GetFileNameWithoutExtension($file))
                File        = $file
                Description = Get-ConfigValue $p 'description' ''
            })
    }
    # Cualquier .xml en profilesDir que no este listado tambien es un perfil
    if (Test-Path $profilesDir) {
        $known = @($profiles | ForEach-Object { $_.File.ToLowerInvariant() })
        Get-ChildItem $profilesDir -Filter '*.xml' | Where-Object { $known -notcontains $_.FullName.ToLowerInvariant() } | ForEach-Object {
            $profiles.Add([pscustomobject]@{ Name = $_.BaseName; File = $_.FullName; Description = '' })
        }
    }

    [pscustomobject]@{
        Target      = Resolve-ConfigPath (Get-ConfigValue $s 'target' '%USERPROFILE%\.m2\settings.xml') $ConfigDir
        BackupDir   = Resolve-ConfigPath (Get-ConfigValue $s 'backupDir' '%USERPROFILE%\.m2\settings-backups') $ConfigDir
        ProfilesDir = $profilesDir
        MaxBackups  = [int](Get-ConfigValue $s 'maxBackups' 20)
        Profiles    = $profiles.ToArray()
    }
}

function Get-FileSha256([string]$Path) {
    if (Test-Path $Path) { (Get-FileHash $Path -Algorithm SHA256).Hash }
}

function Assert-M2SettingsXml([string]$Path) {
    try { [void]([xml](Get-Content $Path -Raw -Encoding UTF8)) }
    catch { throw "El archivo no es un XML valido ($Path): $($_.Exception.Message)" }
}

# Resumen legible: localRepository, mirrors, servers (solo ids), perfiles activos y proxies.
function Get-M2SettingsSummary([string]$Path) {
    if (-not (Test-Path $Path)) { return '(no existe)' }
    try { $xml = [xml](Get-Content $Path -Raw -Encoding UTF8) } catch { return '(XML invalido)' }
    $text = {
        param($node, [string]$child)
        $n = $node.SelectSingleNode("*[local-name()='$child']")
        if ($n) { $n.InnerText.Trim() }
    }
    $parts = @()
    $repo = $xml.SelectSingleNode("/*[local-name()='settings']/*[local-name()='localRepository']")
    if ($repo) { $parts += "localRepository: $($repo.InnerText.Trim())" }
    $mirrors = @($xml.SelectNodes("//*[local-name()='mirror']") | ForEach-Object { "$(& $text $_ 'id') -> $(& $text $_ 'url')" })
    if ($mirrors) { $parts += "mirrors: $($mirrors -join '; ')" }
    $servers = @($xml.SelectNodes("//*[local-name()='server']") | ForEach-Object { & $text $_ 'id' })
    if ($servers) { $parts += "servers: $($servers -join ', ')" }
    $active = @($xml.SelectNodes("//*[local-name()='activeProfile']") | ForEach-Object { $_.InnerText.Trim() })
    if ($active) { $parts += "activeProfiles: $($active -join ', ')" }
    $proxies = @($xml.SelectNodes("//*[local-name()='proxy']") | ForEach-Object { "$(& $text $_ 'host'):$(& $text $_ 'port')" })
    if ($proxies) { $parts += "proxies: $($proxies -join ', ')" }
    if ($parts) { $parts -join ' | ' } else { '(sin mirrors/servers/proxies)' }
}

# Perfil cuyo contenido es identico al settings.xml actual (si hay).
function Get-M2ActiveProfile($Cfg) {
    $hash = Get-FileSha256 $Cfg.Target
    if (-not $hash) { return $null }
    $Cfg.Profiles | Where-Object { (Test-Path $_.File) -and (Get-FileSha256 $_.File) -eq $hash } | Select-Object -First 1
}

function Find-M2Profile {
    param($Cfg, [string]$Name)
    if (-not $Name) { throw 'Falta el perfil (-Profile).' }
    $p = $Cfg.Profiles | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $p) { throw "No existe el perfil '$Name'. Disponibles: $(($Cfg.Profiles | ForEach-Object Name) -join ', ')" }
    if (-not (Test-Path $p.File)) { throw "El archivo del perfil '$Name' no existe: $($p.File)" }
    $p
}

function Show-M2Settings {
    param($Cfg)
    $active = Get-M2ActiveProfile $Cfg
    Write-Log "settings.xml actual: $($Cfg.Target)" -Level Step
    if (Test-Path $Cfg.Target) {
        $label = if ($active) { "perfil '$($active.Name)'" } else { 'no coincide con ningun perfil (haz Backup o Save antes de cambiar)' }
        Write-Log "Modificado: $((Get-Item $Cfg.Target).LastWriteTime.ToString('yyyy-MM-dd HH:mm'))  ->  $label" -Level $(if ($active) { 'Ok' } else { 'Warn' })
        Write-Log (Get-M2SettingsSummary $Cfg.Target)
    }
    else { Write-Log 'No existe (Maven usa la configuracion por defecto).' -Level Warn }

    Write-Log "Perfiles en $($Cfg.ProfilesDir)" -Level Step
    if ($Cfg.Profiles.Count -eq 0) { Write-Log 'No hay perfiles. Usa Save -Profile <nombre> para guardar el settings.xml actual.' -Level Warn }
    $i = 1
    foreach ($p in $Cfg.Profiles) {
        $mark = if ($active -and $active.File -eq $p.File) { '  (ACTIVO)' } elseif (-not (Test-Path $p.File)) { '  (NO EXISTE)' } else { '' }
        $desc = if ($p.Description) { " - $($p.Description)" } else { '' }
        Write-Log ("[{0}] {1}{2}{3}" -f $i, $p.Name, $desc, $mark) -Level $(if ($mark -eq '  (ACTIVO)') { 'Ok' } else { 'Info' })
        if (Test-Path $p.File) { Write-Host "       $(Get-M2SettingsSummary $p.File)" -ForegroundColor DarkGray }
        $i++
    }
    [ordered]@{
        target = $Cfg.Target; exists = (Test-Path $Cfg.Target); activeProfile = $(if ($active) { $active.Name })
        summary = $(if (Test-Path $Cfg.Target) { Get-M2SettingsSummary $Cfg.Target })
        profiles = @($Cfg.Profiles | ForEach-Object {
                [ordered]@{
                    name = $_.Name; description = $_.Description; file = $_.File; exists = (Test-Path $_.File)
                    active = [bool]($active -and $active.File -eq $_.File)
                }
            })
    }
}

function Get-M2Backups($Cfg) {
    if (-not (Test-Path $Cfg.BackupDir)) { return @() }
    # El nombre empieza con la fecha (yyyyMMdd-HHmmss); LastWriteTime no sirve porque Copy-Item conserva la del original
    @(Get-ChildItem $Cfg.BackupDir -Filter 'settings-*.xml' | Sort-Object Name -Descending)
}
