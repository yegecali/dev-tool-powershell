# Comando Jira.

# Texto de -X o de -XFile (UTF-8, Markdown con varias lineas).
function Get-JiraTextInput([string]$Text, [string]$File, [string]$What) {
    if (-not $File) { return $Text }
    if (-not (Test-Path $File -PathType Leaf)) { throw (New-UsageError "No existe el archivo de $What : $File") }
    [IO.File]::ReadAllText((Resolve-Path $File).Path, [Text.Encoding]::UTF8)
}

$jiraTarget = { New-DevToolParam Target -Values Issue, Subtasks, All -Default 'Issue' -Help 'Issue = los tickets indicados, Subtasks = sus subtareas, All = ambos' }

Register-DevToolCommand 'Jira' 'Jira Cloud: subtareas, campos y comentarios (cookie de sesion)' -Group 'Atlassian' -Menu { Show-JiraMenu $ctx } -Actions @(
    New-DevToolAction 'Me' 'Verifica la sesion (cookie) y muestra cuando vence' `
        -Run { param($p, $ctx) Show-JiraMyself (Get-JiraConfig $ctx.JiraConfigPath) }
    (New-CookieActions 'Jira')
    New-DevToolAction 'Subtasks' 'Ticket y sus subtareas' -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s): PROJ-1,PROJ-2'
    ) -Run { param($p, $ctx) Show-JiraSubtasks (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue }
    New-DevToolAction 'Search' 'Busca tickets por JQL o por tipo, proyecto y estado' -Params @(
        New-DevToolParam Jql -Help 'Consulta JQL completa (ej. "project = KAN AND issuetype = Task")'
        New-DevToolParam Type -Help 'Tipo de ticket: Task, Bug, Story, Subtask...'
        New-DevToolParam Project -Help 'Clave del proyecto (KAN)'
        New-DevToolParam Status -Help 'Estado (nombre exacto)'
        New-DevToolParam Max -Type int -Default 50 -Help 'Maximo de tickets'
    ) -Examples @('dev-tool Jira Search -Type Task', 'dev-tool Jira Search -Project KAN -Status "En curso"', 'dev-tool Jira Search -Jql "assignee = currentUser() ORDER BY updated DESC"') `
        -Run { param($p, $ctx) Show-JiraSearch (Get-JiraConfig $ctx.JiraConfigPath) $p.Jql $p.Type $p.Project $p.Status $p.Max }
    New-DevToolAction 'Fields' 'Busca campos por id o nombre (para UpdateField)' -Params @(
        New-DevToolParam Filter -Help 'Texto a buscar en id o nombre'
    ) -Run { param($p, $ctx) Show-JiraFields (Get-JiraConfig $ctx.JiraConfigPath) $p.Filter }
    New-DevToolAction 'CreateSubtask' 'Crea una o varias subtareas' -Effect write -Params @(
        New-DevToolParam Issue -Required -Help 'Ticket padre'
        New-DevToolParam Summary -Type 'string[]' -NoSplit -Help 'Resumen (desde PowerShell admite varios)'
        New-DevToolParam SummaryFile -Help 'Archivo con un resumen por linea'
        New-DevToolParam Description -Help 'Descripcion en Markdown (\n = salto de linea)'
        New-DevToolParam DescriptionFile -Help 'Archivo Markdown con la descripcion (titulos, tablas, codigo, :::info, {status:X})'
        New-DevToolParam Assignee -Help 'me, email o accountId'
    ) -Run { param($p, $ctx) New-JiraSubtask (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Summary (Get-JiraTextInput $p.Description $p.DescriptionFile 'descripcion') $p.Assignee -SummaryFile $p.SummaryFile }
    New-DevToolAction 'UpdateField' 'Actualiza un campo' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Field -Required -Help 'Id o nombre del campo'
        New-DevToolParam Value -Help 'Valor (listas separadas por coma; description admite Markdown)'
        New-DevToolParam ValueFile -Help 'Archivo con el valor (Markdown para description)'
        New-DevToolParam ValueJson -Help 'Valor JSON exacto ("null" vacia el campo)'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Set-JiraField (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Field (Get-JiraTextInput $p.Value $p.ValueFile 'valor') $p.ValueJson $p.Target }
    New-DevToolAction 'Comment' 'Agrega un comentario' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Comment -Help 'Texto en Markdown (\n = salto de linea)'
        New-DevToolParam CommentFile -Help 'Archivo Markdown con el comentario'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Add-JiraComment (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue (Get-JiraTextInput $p.Comment $p.CommentFile 'comentario') $p.Target }
)
