# dev-tool Doctor: chequeo general del entorno. Cada punto devuelve ok / warn / error / info con el
# detalle y como corregirlo. Termina con error (exit 1) solo si hay puntos en "error".
# Sin -Online no usa la red; con -Online verifica certificados y la sesion de Jira/Confluence.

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

function Invoke-Doctor {
    param($Ctx, [switch]$Online)
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param($c) $checks.Add($c) }
    $scope = Get-ConfigValue $Ctx.Config 'scope' 'User'

    # --- PowerShell y dev-tool ---
    & $add (New-DoctorCheck 'dev-tool' 'PowerShell' 'info' "$($PSVersionTable.PSEdition) $($PSVersionTable.PSVersion)")
    $policy = Get-ExecutionPolicy
    & $add $(if ($policy -in @('Restricted', 'AllSigned')) {
            New-DoctorCheck 'dev-tool' 'Politica de ejecucion' 'warn' "$policy (dev-tool.ps1 no corre directo)" 'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned, o usar dev-tool.cmd'
        }
        else { New-DoctorCheck 'dev-tool' 'Politica de ejecucion' 'ok' "$policy" })
    $future = Get-FuturePathEntries
    $inPath = @($future | Where-Object { $_ -eq $script:Root.TrimEnd('\') }).Count -gt 0
    & $add $(if ($inPath) { New-DoctorCheck 'dev-tool' 'dev-tool en el PATH' 'ok' $script:Root }
        else { New-DoctorCheck 'dev-tool' 'dev-tool en el PATH' 'warn' 'No esta en el PATH: hay que invocarlo con la ruta completa' 'dev-tool Install' })

    # --- Configuracion ---
    $map = Get-ConfigFileMap $Ctx
    foreach ($n in $map.Keys) {
        $r = Test-ConfigFile $n $map[$n].File $map[$n].Schema
        $first = @($r.issues | Select-Object -First 2 | ForEach-Object { "$($_.path): $($_.message)" }) -join ' | '
        & $add $(switch ($r.status) {
                'ok' { New-DoctorCheck 'Configuracion' "$n.json" 'ok' $r.file }
                'missing' { New-DoctorCheck 'Configuracion' "$n.json" $(if ($n -eq 'settings') { 'error' } else { 'info' }) "No existe ($($r.file))" $(if ($n -eq 'settings') { 'Crear config\settings.json (ver README)' }) }
                'warning' { New-DoctorCheck 'Configuracion' "$n.json" 'warn' $first 'dev-tool Config Validate' }
                default { New-DoctorCheck 'Configuracion' "$n.json" 'error' $first 'dev-tool Config Validate' }
            })
    }

    # --- Java ---
    $javaHome = [string](Get-EnvRegistryValue -Name 'JAVA_HOME' -Scope $scope)
    if (-not $javaHome) { & $add (New-DoctorCheck 'Java' 'JAVA_HOME' 'warn' 'No definida' 'dev-tool Env -JavaVersion <v>') }
    elseif (-not (Test-Path (Join-Path $javaHome 'bin\java.exe'))) { & $add (New-DoctorCheck 'Java' 'JAVA_HOME' 'error' "$javaHome no tiene bin\java.exe" 'dev-tool Env -JavaVersion <v>') }
    else {
        $known = @(Get-ToolVersions -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -Tool java | Where-Object { $_.Home -eq $javaHome.TrimEnd('\') })
        $label = if ($known) { "$javaHome (version '$($known[0].Name)')" } else { "$javaHome (no esta en settings.json)" }
        & $add (New-DoctorCheck 'Java' 'JAVA_HOME' $(if ($known) { 'ok' } else { 'warn' }) $label $(if (-not $known) { 'Agregarlo a java.versions (dev-tool Versions)' }))
        $javaExe = Find-InFuturePath $future 'java.exe'
        $expected = Join-Path $javaHome 'bin\java.exe'
        & $add $(if (-not $javaExe) { New-DoctorCheck 'Java' 'java en el PATH' 'warn' 'java.exe no aparece en el PATH' 'dev-tool Env (agrega %JAVA_HOME%\bin)' }
            elseif ($javaExe -ieq $expected) { New-DoctorCheck 'Java' 'java en el PATH' 'ok' $javaExe }
            else { New-DoctorCheck 'Java' 'java en el PATH' 'warn' "Una terminal nueva usara $javaExe (va antes en el PATH de maquina)" 'Quitar esa entrada del PATH de sistema (requiere admin) o anteponer %JAVA_HOME%\bin' })
    }

    # Truststore de usuario consistente con el JDK activo
    $tool = [string](Get-EnvRegistryValue -Name (Get-ConfigValue $Ctx.Config 'certificates.truststoreEnvVar' 'JAVA_TOOL_OPTIONS') -Scope $scope)
    if ($tool -match 'javax\.net\.ssl\.trustStore=("?)([^"\s]+)\1') {
        $store = $Matches[2]
        $expectedStore = if ($javaHome) { Get-UserTruststorePath $javaHome } else { $null }
        & $add $(if (-not (Test-Path $store)) { New-DoctorCheck 'Java' 'Truststore de usuario' 'error' "No existe $store" 'dev-tool Certs -JavaVersion <v>' }
            elseif ($expectedStore -and $store -ne $expectedStore) { New-DoctorCheck 'Java' 'Truststore de usuario' 'warn' "Apunta a $store, que no es el del JDK activo" 'dev-tool Env -JavaVersion <v> (lo reajusta)' }
            else { New-DoctorCheck 'Java' 'Truststore de usuario' 'ok' $store })
    }

    # --- Maven ---
    $m2 = [string](Get-EnvRegistryValue -Name 'M2_HOME' -Scope $scope)
    if (-not $m2) { & $add (New-DoctorCheck 'Maven' 'M2_HOME' 'warn' 'No definida' 'dev-tool Env -MavenVersion <v>') }
    elseif (-not (Test-Path (Join-Path $m2 'bin\mvn.cmd'))) { & $add (New-DoctorCheck 'Maven' 'M2_HOME' 'error' "$m2 no tiene bin\mvn.cmd" 'dev-tool Env -MavenVersion <v>') }
    else {
        & $add (New-DoctorCheck 'Maven' 'M2_HOME' 'ok' $m2)
        $mvn = Find-InFuturePath $future 'mvn.cmd'
        & $add $(if ($mvn -and $mvn -ine (Join-Path $m2 'bin\mvn.cmd')) { New-DoctorCheck 'Maven' 'mvn en el PATH' 'warn' "Una terminal nueva usara $mvn" 'Revisar el PATH' }
            elseif ($mvn) { New-DoctorCheck 'Maven' 'mvn en el PATH' 'ok' $mvn }
            else { New-DoctorCheck 'Maven' 'mvn en el PATH' 'warn' 'mvn.cmd no aparece en el PATH' 'dev-tool Env' })
    }
    try {
        $m2cfg = Get-M2SettingsConfig $Ctx.Config $Ctx.ConfigDir
        if (-not (Test-Path $m2cfg.Target)) { & $add (New-DoctorCheck 'Maven' 'settings.xml' 'info' "No existe $($m2cfg.Target) (Maven usa valores por defecto)") }
        else {
            try {
                Assert-M2SettingsXml $m2cfg.Target
                $active = Get-M2ActiveProfile $m2cfg
                & $add (New-DoctorCheck 'Maven' 'settings.xml' 'ok' "$($m2cfg.Target)$(if ($active) { " (perfil '$($active.Name)')" } else { ' (sin perfil)' })" $(if (-not $active) { 'dev-tool M2Settings Save -Profile <empresa>' }))
            }
            catch { & $add (New-DoctorCheck 'Maven' 'settings.xml' 'error' $_.Exception.Message 'dev-tool M2Settings Restore -Backup last') }
        }
    }
    catch { & $add (New-DoctorCheck 'Maven' 'settings.xml' 'warn' $_.Exception.Message) }

    # --- Perfil activo ---
    $state = Get-DevToolState
    & $add (New-DoctorCheck 'Perfiles' 'Perfil activo' 'info' $(if ($state.activeProfile) { "$($state.activeProfile) (desde $($state.appliedAt))" } else { 'Ninguno' }))

    # --- Servicios ---
    $ports = @{}
    try { $k = Get-KafkaCtxConfig $Ctx; $ports["Kafka $($k.BrokerPort)"] = $k.BrokerPort } catch { }
    try { $h = Get-H2CtxConfig $Ctx; $ports["H2 tcp $($h.TcpPort)"] = $h.TcpPort; $ports["H2 web $($h.WebPort)"] = $h.WebPort } catch { }
    try { $r = Get-RedisConfig $Ctx.RedisConfigPath; $ports["Redis $($r.Port)"] = $r.Port } catch { }
    $dups = @($ports.GetEnumerator() | Group-Object Value | Where-Object Count -gt 1)
    foreach ($d in $dups) { & $add (New-DoctorCheck 'Servicios' "Puerto $($d.Name)" 'error' "Configurado para: $(($d.Group | ForEach-Object Key) -join ', ')" 'Cambiar uno de los puertos en kafka.json / h2.json / redis.json') }
    foreach ($svc in 'kafka', 'kafka-zookeeper', 'h2', 'redis') {
        $s = Get-ManagedServiceState $svc
        if (-not $s) { continue }
        & $add $(if ($s.Alive) { New-DoctorCheck 'Servicios' $svc 'info' "Corriendo (PID $($s.Pid), $($s.Mode))" }
            else { New-DoctorCheck 'Servicios' $svc 'info' "Registro de un proceso que ya no corre (PID $($s.Pid))" "dev-tool $(if ($svc -like 'kafka*') { 'Kafka' } elseif ($svc -eq 'h2') { 'H2' } else { 'Redis' }) Stop (limpia el registro)" })
    }

    # --- Atlassian ---
    foreach ($product in @(@{ Name = 'Jira'; Path = $Ctx.JiraConfigPath }, @{ Name = 'Confluence'; Path = $Ctx.ConfluenceConfigPath })) {
        if (-not (Test-Path $product.Path)) { continue }
        $fix = "dev-tool $($product.Name) SetCookie -FromClipboard"
        # Vigencia sin red: la cookie es un JWT con fecha de vencimiento
        $cs = Get-AtlassianCookieStatus $product.Path $product.Name
        & $add $(switch ($cs.status) {
                'ok' { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'ok' $cs.detail }
                'unknown' { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'ok' "$($cs.detail) (usa -Online para verificar la sesion)" }
                'expiring' { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'warn' $cs.detail $fix }
                'expired' { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'error' "Desactualizada: $($cs.detail)" $fix }
                'missing' { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'warn' $cs.detail $fix }
                default { New-DoctorCheck 'Atlassian' "$($product.Name) cookie" 'warn' $cs.detail }
            })
        if ($Online -and $cs.status -in 'ok', 'unknown', 'expiring') {
            try {
                $cfg = Get-JiraConfig $product.Path $product.Name
                $me = if ($product.Name -eq 'Jira') { Invoke-JiraApi $cfg -Path '/rest/api/3/myself' } else { Invoke-JiraApi $cfg -Path '/wiki/rest/api/user/current' }
                & $add (New-DoctorCheck 'Atlassian' "$($product.Name) sesion" 'ok' "Conectado como $($me.displayName)")
            }
            catch { & $add (New-DoctorCheck 'Atlassian' "$($product.Name) sesion" 'error' $_.Exception.Message $fix) }
        }
    }

    # --- Certificados (red) ---
    if ($Online) {
        try {
            $res = @(Invoke-CertsCommand -Ctx $Ctx -CheckOnly)
            $missing = @($res | ForEach-Object { $_.certificates } | Where-Object { $_.status -ne 'Ya existe' })
            & $add $(if ($missing.Count) { New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'warn' "$($missing.Count) certificado(s) sin instalar o sin conexion" 'dev-tool Certs' }
                else { New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'ok' 'Todos instalados en el JDK activo' })
        }
        catch { & $add (New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'warn' $_.Exception.Message 'dev-tool Certs') }
    }

    # --- Herramientas de desarrollo de dev-tool ---
    $pester = Get-Module -ListAvailable Pester | Sort-Object Version -Descending | Select-Object -First 1
    & $add (New-DoctorCheck 'Desarrollo' 'Pester' $(if ($pester -and $pester.Version.Major -ge 5) { 'ok' } else { 'info' }) $(if ($pester) { "$($pester.Version)" } else { 'No instalado' }) $(if (-not $pester -or $pester.Version.Major -lt 5) { 'Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck' }))
    $psa = Get-Module -ListAvailable PSScriptAnalyzer | Select-Object -First 1
    & $add (New-DoctorCheck 'Desarrollo' 'PSScriptAnalyzer' $(if ($psa) { 'ok' } else { 'info' }) $(if ($psa) { "$($psa.Version)" } else { 'No instalado' }) $(if (-not $psa) { 'Install-Module PSScriptAnalyzer -Scope CurrentUser' }))

    # --- Salida ---
    $icons = @{ ok = 'Ok'; warn = 'Warn'; error = 'Error'; info = 'Info' }
    $all = $checks.ToArray()
    foreach ($group in ($all | Group-Object { $_.area })) {
        Write-Log $group.Name -Level Step
        foreach ($c in $group.Group) {
            Write-Log ("{0,-26} {1}" -f $c.name, $c.detail) -Level $icons[$c.status]
            if ($c.fix -and $c.status -ne 'ok') { Write-Host "      $(Get-Icon 'Hint') $($c.fix)" -ForegroundColor DarkCyan }
        }
    }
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

Register-DevToolCommand 'Doctor' 'Chequeo general del entorno (Java, Maven, config, servicios, Atlassian)' -Group 'Diagnostico' -Actions @(
    New-DevToolAction '' 'Revisa el entorno y sugiere como corregir cada problema' -Params @(
        New-DevToolParam Online -Type switch -Help 'Incluir chequeos con red: certificados y sesion de Jira/Confluence'
    ) -Run { param($p, $ctx) Invoke-Doctor $ctx -Online:$p.Online }
)
