# Carga los modulos de dev-tool en orden. Se usa con dot-source (". lib\Loader.ps1") desde dev-tool.ps1 y
# desde tests\_Load.ps1, asi las funciones quedan en el alcance de quien lo carga.
#
# Orden por area:
#   core        base comun (salida, log, ejecucion de comandos, pasos, errores, configuracion)
#   registry    registro de comandos, parser de argumentos y ayuda (Help registra las opciones globales)
#   java        Java/Maven, certificados, settings.xml y perfiles por empresa
#   services    Redis, Kafka y H2 (servicios con ventana u ocultos)
#   atlassian   Jira y Confluence (Cookie y Http antes que los *Commands, que usan New-CookieActions)
#   utils       URL, Base64, hash, JWT y puertos
#   diagnostics esquemas de config, Doctor y tareas de desarrollo
#   menu        menus interactivos
#
# Dentro de cada area los archivos *Commands.ps1 (y los que terminan en Register-DevToolCommand) se cargan
# al final, cuando ya existen las funciones que usan sus acciones.

$devToolLibOrder = [ordered]@{
    core        = 'Config', 'Ui', 'Log', 'Interactive', 'Process', 'Steps', 'Errors', 'System'
    registry    = 'Registry', 'Parser', 'Help'
    java        = 'EnvVariables', 'EnvSetup', 'VersionCatalog', 'VersionSelect', 'TlsFetcher', 'Keystore', 'Truststore',
    'Certificates', 'MavenSettings', 'MavenSettingsActions', 'Profiles', 'ProfileUse', 'JavaCommands'
    services    = 'ServiceState', 'ServiceProcess', 'Redis', 'KafkaConfig', 'KafkaServer', 'KafkaTopics', 'KafkaMessages',
    'KafkaCommands', 'H2Config', 'H2Connection', 'H2Server', 'H2Data', 'H2Commands', 'JarsConfig', 'JarsServer', 'JarsCommands'
    atlassian   = 'Cookie', 'Http', 'CookieUpdate', 'JiraMarkdown', 'JiraIssues', 'JiraFields', 'JiraSearch', 'JiraCommands', 'ConfluenceRead',
    'ConfluenceMarkdown', 'ConfluenceWrite', 'ConfluenceCommands'
    utils       = 'Encoding', 'Hash', 'Jwt', 'UtilCommands', 'GitRepo', 'GitCommands', 'Ports', 'PortActions'
    diagnostics = 'ConfigSchema', 'ConfigValidate', 'DoctorEnvChecks', 'DoctorServiceChecks', 'Doctor', 'DevTasks', 'CopilotSetup'
    menu        = 'MenuCore', 'MainMenu', 'ServiceMenus', 'AtlassianMenus', 'UtilMenus'
}

$devToolLibDir = Join-Path $script:Root 'lib'
$devToolLoaded = @{}
foreach ($area in $devToolLibOrder.Keys) {
    foreach ($name in $devToolLibOrder[$area]) {
        $file = Join-Path $devToolLibDir "$area\$name.ps1"
        if (-not (Test-Path $file)) { throw "Falta el modulo lib\$area\$name.ps1" }
        . $file
        $devToolLoaded[$file.ToLowerInvariant()] = $true
    }
}

# Un .ps1 nuevo en lib\ que no este en la lista no se cargaria nunca: mejor avisar en el momento
$devToolOrphans = @(Get-ChildItem $devToolLibDir -Recurse -Filter *.ps1 |
    Where-Object { $_.Name -ne 'Loader.ps1' -and -not $devToolLoaded.ContainsKey($_.FullName.ToLowerInvariant()) })
if ($devToolOrphans) { throw "Modulos sin cargar (agregalos a lib\Loader.ps1): $(($devToolOrphans | ForEach-Object { $_.FullName.Substring($devToolLibDir.Length + 1) }) -join ', ')" }
Remove-Variable devToolLibOrder, devToolLibDir, devToolLoaded, devToolOrphans -ErrorAction SilentlyContinue
