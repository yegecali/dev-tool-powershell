# Menu principal, perfiles por empresa y settings.xml.

function Show-MainMenu {
    param($Ctx)
    while ($true) {
        $choice = Read-MenuChoice 'dev-tool' @(
            'Doctor: revisar el entorno', 'Perfiles por empresa (aplicar uno)',
            'Configurar JAVA_HOME / M2_HOME (elegir version)', 'Instalar certificados (cacerts)', 'Estado Java/Maven/certificados',
            'Ver versiones de Java/Maven (configuradas e instaladas)', 'Maven settings.xml (perfiles por empresa)',
            'Redis', 'Kafka', 'H2', 'Jira', 'Confluence', 'Utilidades (URL, Base64, hash, JWT)', 'Puertos (quien usa / liberar)',
            'Validar archivos de configuracion') 'Salir'
        switch ($choice) {
            0 { return }
            1 { Invoke-MenuAction { Invoke-Doctor $Ctx -Online:(Read-MenuYesNo 'Incluir chequeos con red (certificados, Jira/Confluence)?') } }
            2 { try { Show-ProfileMenu $Ctx } catch { Write-ErrorReport $_ } }
            3 { Invoke-MenuAction { Invoke-EnvCommand $Ctx } }
            4 { Invoke-MenuAction { Invoke-CertsCommand $Ctx } }
            5 { Invoke-MenuAction { Invoke-StatusCommand $Ctx } }
            6 { Invoke-MenuAction { Show-ToolVersions -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir } }
            7 { try { Show-M2SettingsMenu $Ctx } catch { Write-ErrorReport $_ } }
            8 { try { Show-RedisMenu $Ctx } catch { Write-ErrorReport $_ } }
            9 { try { Show-KafkaMenu $Ctx } catch { Write-ErrorReport $_ } }
            10 { try { Show-H2Menu $Ctx } catch { Write-ErrorReport $_ } }
            11 { try { Show-JiraMenu $Ctx } catch { Write-ErrorReport $_ } }
            12 { try { Show-ConfluenceMenu $Ctx } catch { Write-ErrorReport $_ } }
            13 { try { Show-UtilMenu } catch { Write-ErrorReport $_ } }
            14 { try { Show-PortMenu } catch { Write-ErrorReport $_ } }
            15 { Invoke-MenuAction { Invoke-ConfigValidate $Ctx } }
        }
    }
}

# Aplica un perfil con los mismos pasos que "dev-tool Profile Use" (resumen incluido).
function Show-ProfileMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-ProfilesConfig $Ctx.ProfilesConfigPath
        $active = (Get-DevToolState).activeProfile
        $names = @($cfg.Profiles | ForEach-Object { if ($_.Name -eq $active) { "$($_.Name)  (ACTIVO)" } else { "$($_.Name)$(if ($_.Description) { " - $($_.Description)" })" } })
        $choice = Read-MenuChoice "Perfiles  (activo: $(if ($active) { $active } else { 'ninguno' }))" (@('Ver detalle de los perfiles') + $names)
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            if ($choice -eq 1) { Show-DevToolProfiles $cfg; return }
            $profileName = $cfg.Profiles[$choice - 2].Name
            $params = @{ Name = $profileName; InstallCerts = $false }
            $state = @{}
            $script:Steps.Clear()
            foreach ($s in Get-ProfileUseSteps) {
                Write-Log $s.Name -Level Step
                try { [void](Invoke-Step $s.Name $s.Run -ArgumentList @($params, $Ctx, $state)) }
                catch { Add-SkippedSteps @(Get-ProfileUseSteps | ForEach-Object Name); Write-StepSummary; throw }
            }
            Write-StepSummary
        }
    }
}

function Show-M2SettingsMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-M2SettingsConfig $Ctx.Config $Ctx.ConfigDir
        $active = Get-M2ActiveProfile $cfg
        $choice = Read-MenuChoice "Maven settings.xml  (activo: $(if ($active) { $active.Name } else { 'sin perfil' }))" @(
            'Ver settings.xml actual y perfiles', 'Cambiar de perfil (empresa)', 'Hacer backup del actual',
            'Ver backups', 'Restaurar un backup', 'Guardar el actual como perfil nuevo')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-M2Settings $cfg }
                2 {
                    if ($cfg.Profiles.Count -eq 0) { throw "No hay perfiles en $($cfg.ProfilesDir)." }
                    $n = Read-MenuChoice 'Perfil a activar' @($cfg.Profiles | ForEach-Object {
                            $d = if ($_.Description) { " - $($_.Description)" } else { '' }
                            $m = if ($active -and $active.File -eq $_.File) { '  (ACTIVO)' } else { '' }
                            "$($_.Name)$d$m"
                        }) 'Cancelar'
                    if ($n -gt 0) { Use-M2SettingsProfile $cfg $cfg.Profiles[$n - 1].Name }
                }
                3 { [void](Backup-M2Settings $cfg) }
                4 { Show-M2Backups $cfg }
                5 {
                    $backups = @(Get-M2Backups $Cfg)
                    if ($backups.Count -eq 0) { throw 'No hay backups.' }
                    $n = Read-MenuChoice 'Backup a restaurar' @($backups | Select-Object -First 15 | ForEach-Object Name) 'Cancelar'
                    if ($n -gt 0) { Restore-M2Settings $cfg ([string]$n) }
                }
                6 {
                    $name = Read-MenuValue 'Nombre del perfil (ej. empresa-a)'
                    $exists = Test-Path (Join-Path $cfg.ProfilesDir "$name.xml")
                    if ($exists -and -not (Read-MenuYesNo "El perfil '$name' ya existe. Sobrescribir?")) { Write-Log 'Cancelado.' -Level Warn }
                    else { Save-M2SettingsProfile $cfg $name -Force:$exists }
                }
            }
        }
    }
}
