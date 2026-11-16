# Comando H2.

$h2Db = { New-DevToolParam Database -Help 'Base de h2.json (default: "default")' }

Register-DevToolCommand 'H2' 'Base de datos H2: servidor, consola web, consultas, scripts y exportacion' -Group 'Servicios' -Menu { Show-H2Menu $ctx } -Actions @(
    New-DevToolAction 'Download' 'Descarga el jar de H2 (version de h2.json) a ~\.m2' -Effect write `
        -Run { param($p, $ctx) Install-H2Jar (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Start' 'Levanta el servidor TCP + consola web y espera a que responda' -Effect window `
        -Run { param($p, $ctx) Start-H2Server (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Stop' 'Detiene el servidor' -Effect write `
        -Run { param($p, $ctx) Stop-H2Server (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Status' 'Jar, Java, puertos y bases (tamano, URL JDBC)' `
        -Run { param($p, $ctx) Show-H2Status (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Logs' 'Ultimas lineas del log del servidor (modo oculto)' -Params @(
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) Show-ManagedServiceLog 'h2' $p.Lines }
    New-DevToolAction 'Console' 'Abre la consola web en el navegador' -Effect window `
        -Run { param($p, $ctx) Open-H2Console (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Tables' 'Lista las tablas' -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Show-H2Tables (Get-H2CtxConfig $ctx) $p.Database }
    New-DevToolAction 'Describe' 'Columnas de una tabla' -Params @(
        (& $h2Db); New-DevToolParam Table -Required -Help 'TABLA o ESQUEMA.TABLA'
    ) -Run { param($p, $ctx) Show-H2Table (Get-H2CtxConfig $ctx) $p.Database $p.Table }
    New-DevToolAction 'Select' 'Primeras filas de una tabla' -Params @(
        (& $h2Db); New-DevToolParam Table -Required -Help 'TABLA o ESQUEMA.TABLA'; New-DevToolParam Limit -Type int -Default 20 -Help 'Cantidad de filas'
    ) -Run { param($p, $ctx) Show-H2Rows (Get-H2CtxConfig $ctx) $p.Database $p.Table $p.Limit }
    New-DevToolAction 'Query' 'Ejecuta una sentencia SQL (data = filas o updateCount)' -Effect write -Params @(
        (& $h2Db); New-DevToolParam Sql -Required -Help 'Una sentencia SQL'
    ) -Run { param($p, $ctx) Invoke-H2Sql (Get-H2CtxConfig $ctx) $p.Database $p.Sql }
    New-DevToolAction 'RunScript' 'Ejecuta un archivo .sql' -Effect write -Params @(
        (& $h2Db); New-DevToolParam ScriptFile -Required -Help 'Ruta del .sql'
    ) -Run { param($p, $ctx) Invoke-H2Script (Get-H2CtxConfig $ctx) $p.Database $p.ScriptFile }
    New-DevToolAction 'Init' 'Ejecuta los initScripts de la base' -Effect write -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Initialize-H2Database (Get-H2CtxConfig $ctx) $p.Database }
    New-DevToolAction 'Export' 'Dump SQL de la base (default en <baseDir>\backups)' -Params @(
        (& $h2Db); New-DevToolParam ScriptFile -Help 'Archivo de salida'
    ) -Run { param($p, $ctx) Export-H2Database (Get-H2CtxConfig $ctx) $p.Database $p.ScriptFile }
    New-DevToolAction 'Shell' 'Shell SQL interactivo' -Effect interactive -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Open-H2Shell (Get-H2CtxConfig $ctx) $p.Database }
)
