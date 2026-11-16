# Comando Jira.

$jiraTarget = { New-DevToolParam Target -Values Issue, Subtasks, All -Default 'Issue' -Help 'Issue = los tickets indicados, Subtasks = sus subtareas, All = ambos' }

Register-DevToolCommand 'Jira' 'Jira Cloud: subtareas, campos y comentarios (cookie de sesion)' -Group 'Atlassian' -Menu { Show-JiraMenu $ctx } -Actions @(
    New-DevToolAction 'Me' 'Verifica la sesion (cookie) y muestra cuando vence' `
        -Run { param($p, $ctx) Show-JiraMyself (Get-JiraConfig $ctx.JiraConfigPath) }
    (New-CookieActions 'Jira')
    New-DevToolAction 'Subtasks' 'Ticket y sus subtareas' -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s): PROJ-1,PROJ-2'
    ) -Run { param($p, $ctx) Show-JiraSubtasks (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue }
    New-DevToolAction 'Fields' 'Busca campos por id o nombre (para UpdateField)' -Params @(
        New-DevToolParam Filter -Help 'Texto a buscar en id o nombre'
    ) -Run { param($p, $ctx) Show-JiraFields (Get-JiraConfig $ctx.JiraConfigPath) $p.Filter }
    New-DevToolAction 'CreateSubtask' 'Crea una o varias subtareas' -Effect write -Params @(
        New-DevToolParam Issue -Required -Help 'Ticket padre'
        New-DevToolParam Summary -Type 'string[]' -NoSplit -Help 'Resumen (desde PowerShell admite varios)'
        New-DevToolParam SummaryFile -Help 'Archivo con un resumen por linea'
        New-DevToolParam Description -Help 'Descripcion (\n = salto de linea)'
        New-DevToolParam Assignee -Help 'me, email o accountId'
    ) -Run { param($p, $ctx) New-JiraSubtask (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Summary $p.Description $p.Assignee -SummaryFile $p.SummaryFile }
    New-DevToolAction 'UpdateField' 'Actualiza un campo' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Field -Required -Help 'Id o nombre del campo'
        New-DevToolParam Value -Help 'Valor (listas separadas por coma)'
        New-DevToolParam ValueJson -Help 'Valor JSON exacto ("null" vacia el campo)'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Set-JiraField (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Field $p.Value $p.ValueJson $p.Target }
    New-DevToolAction 'Comment' 'Agrega un comentario' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Comment -Required -Help 'Texto (\n = salto de linea)'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Add-JiraComment (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Comment $p.Target }
)
