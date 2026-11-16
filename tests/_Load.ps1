# Carga los modulos de dev-tool para los tests (mismo orden que dev-tool.ps1), sin ejecutar ningun comando.
# Uso en cada archivo de tests:  BeforeAll { . "$PSScriptRoot\_Load.ps1" }
$script:Root = Split-Path -Parent $PSScriptRoot
$script:DryRun = $false
$script:NonInteractive = $true
$script:Quiet = $true
$script:ResultData = $null
foreach ($module in 'Common', 'Registry', 'JavaEnv', 'Versions', 'Services', 'MavenSettings', 'Certificates', 'Profiles',
    'Redis', 'Kafka', 'H2', 'Jira', 'Confluence', 'Utils', 'Ports', 'ConfigSchema', 'Doctor', 'DevTasks', 'Menu') {
    . (Join-Path $script:Root "lib\$module.ps1")
}
Initialize-DevToolUi -NoEmoji
# Despues de cargar los modulos: Common.ps1 inicializa estas variables al cargarse
$script:DryRun = $false
$script:NonInteractive = $true
$script:Quiet = $true

# Ningun test debe esperar al teclado: si algo llama a Read-Host falla enseguida (evita colgar la CI)
function Read-Host { throw 'Read-Host llamado durante un test: el codigo deberia respetar el modo no interactivo.' }

# Sin ruido en el reporte de Pester (DEVTOOL_TEST_VERBOSE=1 muestra la salida de las funciones)
if ($env:DEVTOOL_TEST_VERBOSE -ne '1') {
    function Write-Host { }
    function Out-Host { process { } }
}

# Ejecuta dev-tool como lo haria un agente: proceso aparte, stdin redirigido. Devuelve exit code, salida y JSON.
function Invoke-DevToolCli {
    param([string[]]$Arguments, [hashtable]$Environment = @{})
    $empty = Join-Path ([IO.Path]::GetTempPath()) 'devtool-empty-stdin.txt'
    if (-not (Test-Path $empty)) { Set-Content $empty '' }
    $out = Join-Path ([IO.Path]::GetTempPath()) ("devtool-cli-{0}.out" -f [guid]::NewGuid().ToString('N'))
    $err = "$out.err"
    $saved = @{}
    foreach ($k in $Environment.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $Environment[$k]) }
    try {
        $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $script:Root 'dev-tool.ps1')) + $Arguments
        $quoted = $psArgs | ForEach-Object { if ($_ -match '\s|^$') { "`"$_`"" } else { $_ } }
        $p = Start-Process powershell -ArgumentList $quoted -RedirectStandardOutput $out -RedirectStandardError $err `
            -RedirectStandardInput $empty -PassThru -WindowStyle Hidden
        $null = $p.Handle   # PS 5.1: sin esto ExitCode queda vacio
        if (-not $p.WaitForExit(120000)) { $p.Kill(); throw "dev-tool no termino en 120 s: $($Arguments -join ' ')" }
        $lines = @(Get-Content $out -Encoding UTF8)
        $json = $null
        if ($lines.Count) { try { $json = $lines[-1] | ConvertFrom-Json } catch { } }
        [pscustomobject]@{ ExitCode = $p.ExitCode; Output = $lines; Json = $json; StdErr = (Get-Content $err -Raw) }
    }
    finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
        Remove-Item $out, $err -ErrorAction SilentlyContinue
    }
}
