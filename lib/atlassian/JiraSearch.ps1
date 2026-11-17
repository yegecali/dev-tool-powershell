# Busqueda de tickets por JQL (o por tipo, proyecto y estado) con /rest/api/3/search/jql.

# JQL de "mis issues", con tipo opcional (para el menu: subtareas, bugs, historias, lo que pida la persona).
function Get-JiraAssignedToMeJql([string]$Type) {
    $jql = 'assignee = currentUser()'
    if ($Type) { $jql += ' AND issuetype = "' + $Type.Replace('\', '\\').Replace('"', '\"') + '"' }
    $jql + ' ORDER BY updated DESC'
}

# JQL a partir de los filtros. Jira Cloud rechaza las consultas sin ninguna restriccion ("unbounded").
function Get-JiraSearchJql([string]$Jql, [string]$Type, [string]$Project, [string]$Status) {
    if ($Jql) { return $Jql }
    $quote = { param($v) '"' + $v.Replace('\', '\\').Replace('"', '\"') + '"' }
    $where = @()
    if ($Project) { $where += "project = $(& $quote $Project)" }
    if ($Type) { $where += "issuetype = $(& $quote $Type)" }
    if ($Status) { $where += "status = $(& $quote $Status)" }
    if (-not $where) { throw (New-UsageError 'Indica -Jql, o al menos uno de -Type, -Project o -Status.') }
    ($where -join ' AND ') + ' ORDER BY updated DESC'
}

function Find-JiraIssues {
    param($Cfg, [string]$Jql, [int]$Max = 50)
    $fields = 'summary,status,issuetype,assignee,parent,subtasks,updated'
    $issues = New-Object System.Collections.Generic.List[object]
    $token = $null
    do {
        $query = @{ jql = $Jql; fields = $fields; maxResults = [Math]::Min(100, $Max - $issues.Count) }
        if ($token) { $query.nextPageToken = $token }
        $page = Invoke-JiraApi $Cfg -Path '/rest/api/3/search/jql' -Query $query
        foreach ($i in @($page.issues)) { $issues.Add($i) }
        $token = Get-ConfigValue $page 'nextPageToken'
    } while ($token -and $issues.Count -lt $Max)
    , @($issues | ForEach-Object {
            [ordered]@{
                key      = $_.key
                type     = Get-ConfigValue $_ 'fields.issuetype.name' ''
                status   = Get-ConfigValue $_ 'fields.status.name' ''
                summary  = Get-ConfigValue $_ 'fields.summary' ''
                assignee = Get-ConfigValue $_ 'fields.assignee.displayName'
                parent   = Get-ConfigValue $_ 'fields.parent.key'
                subtasks = @(Get-ConfigValue $_ 'fields.subtasks' @()).Count
                updated  = Get-ConfigValue $_ 'fields.updated'
                url      = "$($Cfg.BaseUrl)/browse/$($_.key)"
            }
        })
}

function Show-JiraSearch {
    param($Cfg, [string]$Jql, [string]$Type, [string]$Project, [string]$Status, [int]$Max = 50)
    $query = Get-JiraSearchJql $Jql $Type $Project $Status
    Write-Log "JQL: $query" -Level Step
    $rows = Find-JiraIssues $Cfg $query $Max
    if ($rows.Count -eq 0) { Write-Log 'No hay tickets para esa busqueda.' -Level Warn }
    else {
        $rows | ForEach-Object { [pscustomobject]$_ } | Format-Table key, type, status, subtasks, summary -AutoSize | Out-Host
        Write-Log "$($rows.Count) ticket(s)." -Level Ok
    }
    , $rows
}
