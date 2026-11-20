# Comando Jar: levantar/detener/revisar un .jar configurado en jars.json (p.ej. un cliente de Kafka como akhq).

Register-DevToolCommand 'Jar' 'Apps .jar configuradas (jars.json): levantar, detener, estado y logs' -Group 'Servicios' -Actions @(
    New-DevToolAction 'List' 'Apps configuradas en jars.json' -Run {
        param($p, $ctx)
        $cfg = Get-JarsCtxConfig $ctx
        foreach ($a in $cfg.Apps) { Write-Log ("{0,-16} {1}{2}" -f $a.Name, $a.Jar, $(if ($a.Port) { " (puerto $($a.Port))" })) }
        , @($cfg.Apps | ForEach-Object { [ordered]@{ name = $_.Name; jar = $_.Jar; port = $_.Port; url = $_.Url } })
    }
    New-DevToolAction 'Start' 'Levanta una app (ventana nueva, o sin ventana segun jars.json/modo no interactivo)' -Effect window -Params @(
        New-DevToolParam Name -Help 'Nombre configurado en jars.json (si solo hay una app, no hace falta)'
    ) -Run { param($p, $ctx) Start-JarApp (Get-JarApp (Get-JarsCtxConfig $ctx) $p.Name) }
    New-DevToolAction 'Stop' 'Detiene la app (el proceso que levanto dev-tool)' -Effect write -Params @(
        New-DevToolParam Name -Help 'Nombre configurado en jars.json (si solo hay una app, no hace falta)'
    ) -Run { param($p, $ctx) Stop-JarApp (Get-JarApp (Get-JarsCtxConfig $ctx) $p.Name) }
    New-DevToolAction 'Status' 'Estado de una app, o de todas si no se indica -Name' -Params @(
        New-DevToolParam Name -Help 'Nombre configurado en jars.json; sin indicarlo, muestra todas'
    ) -Run { param($p, $ctx) Show-JarStatus (Get-JarsCtxConfig $ctx) $p.Name }
    New-DevToolAction 'Logs' 'Ultimas lineas del log (solo si corrio sin ventana: window hidden o modo no interactivo)' -Params @(
        New-DevToolParam Name -Help 'Nombre configurado en jars.json (si solo hay una app, no hace falta)'
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) , @(Show-ManagedServiceLog -Name (Get-JarServiceName (Get-JarApp (Get-JarsCtxConfig $ctx) $p.Name).Name) -Lines $p.Lines) }
)
