# Chequeos del Doctor sobre perfiles, servicios, Atlassian, certificados y herramientas de desarrollo.

function Get-DoctorProfileChecks {
    $state = Get-DevToolState
    New-DoctorCheck 'Perfiles' 'Perfil activo' 'info' $(if ($state.activeProfile) { "$($state.activeProfile) (desde $($state.appliedAt))" } else { 'Ninguno' })
}

# Puertos repetidos entre Kafka, H2 y Redis, y procesos registrados por dev-tool.
function Get-DoctorServiceChecks($Ctx) {
    $ports = @{}
    try { $k = Get-KafkaCtxConfig $Ctx; $ports["Kafka $($k.BrokerPort)"] = $k.BrokerPort } catch { }
    try { $h = Get-H2CtxConfig $Ctx; $ports["H2 tcp $($h.TcpPort)"] = $h.TcpPort; $ports["H2 web $($h.WebPort)"] = $h.WebPort } catch { }
    try { $r = Get-RedisConfig $Ctx.RedisConfigPath; $ports["Redis $($r.Port)"] = $r.Port } catch { }
    foreach ($d in @($ports.GetEnumerator() | Group-Object Value | Where-Object Count -gt 1)) {
        New-DoctorCheck 'Servicios' "Puerto $($d.Name)" 'error' "Configurado para: $(($d.Group | ForEach-Object Key) -join ', ')" 'Cambiar uno de los puertos en kafka.json / h2.json / redis.json'
    }
    $commands = @{ 'kafka' = 'Kafka'; 'kafka-zookeeper' = 'Kafka'; 'h2' = 'H2'; 'redis' = 'Redis' }
    foreach ($svc in $commands.Keys) {
        $s = Get-ManagedServiceState $svc
        if (-not $s) { continue }
        if ($s.Alive) { New-DoctorCheck 'Servicios' $svc 'info' "Corriendo (PID $($s.Pid), $($s.Mode))" }
        else { New-DoctorCheck 'Servicios' $svc 'info' "Registro de un proceso que ya no corre (PID $($s.Pid))" "dev-tool $($commands[$svc]) Stop (limpia el registro)" }
    }
}

# Vigencia de la cookie sin red (es un JWT) y, con -Online, la sesion real.
function Get-DoctorAtlassianChecks($Ctx, [switch]$Online) {
    foreach ($product in @(@{ Name = 'Jira'; Path = $Ctx.JiraConfigPath }, @{ Name = 'Confluence'; Path = $Ctx.ConfluenceConfigPath })) {
        if (-not (Test-Path $product.Path)) { continue }
        $name = "$($product.Name) cookie"
        $fix = "dev-tool $($product.Name) SetCookie -FromClipboard"
        $cs = Get-AtlassianCookieStatus $product.Path $product.Name
        switch ($cs.status) {
            'ok' { New-DoctorCheck 'Atlassian' $name 'ok' $cs.detail }
            'unknown' { New-DoctorCheck 'Atlassian' $name 'ok' "$($cs.detail) (usa -Online para verificar la sesion)" }
            'expiring' { New-DoctorCheck 'Atlassian' $name 'warn' $cs.detail $fix }
            'expired' { New-DoctorCheck 'Atlassian' $name 'error' "Desactualizada: $($cs.detail)" $fix }
            'missing' { New-DoctorCheck 'Atlassian' $name 'warn' $cs.detail $fix }
            default { New-DoctorCheck 'Atlassian' $name 'warn' $cs.detail }
        }
        if (-not $Online -or $cs.status -notin 'ok', 'unknown', 'expiring') { continue }
        try {
            $cfg = Get-JiraConfig $product.Path $product.Name
            $path = if ($product.Name -eq 'Jira') { '/rest/api/3/myself' } else { '/wiki/rest/api/user/current' }
            New-DoctorCheck 'Atlassian' "$($product.Name) sesion" 'ok' "Conectado como $((Invoke-JiraApi $cfg -Path $path).displayName)"
        }
        catch { New-DoctorCheck 'Atlassian' "$($product.Name) sesion" 'error' $_.Exception.Message $fix }
    }
}

# Solo con -Online: los dominios de domains.json estan instalados en el JDK activo.
function Get-DoctorCertificateChecks($Ctx) {
    try {
        $res = @(Invoke-CertsCommand -Ctx $Ctx -CheckOnly)
        $missing = @($res | ForEach-Object { $_.certificates } | Where-Object { $_.status -ne 'Ya existe' })
        if ($missing.Count) { New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'warn' "$($missing.Count) certificado(s) sin instalar o sin conexion" 'dev-tool Certs' }
        else { New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'ok' 'Todos instalados en el JDK activo' }
    }
    catch { New-DoctorCheck 'Certificados' 'Dominios de domains.json' 'warn' $_.Exception.Message 'dev-tool Certs' }
}

function Get-DoctorDevChecks {
    $pester = Get-Module -ListAvailable Pester | Sort-Object Version -Descending | Select-Object -First 1
    if ($pester -and $pester.Version.Major -ge 5) { New-DoctorCheck 'Desarrollo' 'Pester' 'ok' "$($pester.Version)" }
    else { New-DoctorCheck 'Desarrollo' 'Pester' 'info' $(if ($pester) { "$($pester.Version)" } else { 'No instalado' }) 'Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck' }
    $psa = Get-Module -ListAvailable PSScriptAnalyzer | Select-Object -First 1
    if ($psa) { New-DoctorCheck 'Desarrollo' 'PSScriptAnalyzer' 'ok' "$($psa.Version)" }
    else { New-DoctorCheck 'Desarrollo' 'PSScriptAnalyzer' 'info' 'No instalado' 'Install-Module PSScriptAnalyzer -Scope CurrentUser' }
}
