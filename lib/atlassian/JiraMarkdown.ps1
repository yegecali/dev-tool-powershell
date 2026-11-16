# Markdown -> Atlassian Document Format (ADF), el formato de description y comentarios en la API v3 de Jira.
#
# Bloques:  # a ###### titulos | ```lenguaje ... ``` codigo | :::info ... ::: panel (info, note, warning,
#           success, error) | tablas "| a | b |" (con "|---|" la primera fila es encabezado) | listas "- x" y
#           "1. x" | "---" separador | lineas seguidas = un parrafo con saltos de linea; linea en blanco = otro.
# En linea: **negrita**, *cursiva*, `codigo`, [texto](url) y {status:TEXTO} o {status:TEXTO|color}
#           (color: neutral, purple, blue, red, yellow, green).
# Texto plano sin marcas sigue dando los mismos parrafos de antes.

$script:AdfPanelTypes = @('info', 'note', 'warning', 'success', 'error')
$script:AdfStatusColors = @('neutral', 'purple', 'blue', 'red', 'yellow', 'green')

# Texto de una linea -> nodos inline (text con marks, status). Quien llama los junta con @(...).
function ConvertTo-AdfInline([string]$Text) {
    $nodes = New-Object System.Collections.Generic.List[object]
    $pattern = '\{status:(?<st>[^}|]+)(\|(?<sc>\w+))?\}|\*\*(?<b>.+?)\*\*|`(?<c>[^`]+)`|\[(?<lt>[^\]]+)\]\((?<lu>[^)\s]+)\)|(?<![\w*])\*(?<i>[^*\s][^*]*?)\*(?![\w*])'
    $pos = 0
    foreach ($m in [regex]::Matches($Text, $pattern)) {
        if ($m.Index -gt $pos) { $nodes.Add(@{ type = 'text'; text = $Text.Substring($pos, $m.Index - $pos) }) }
        if ($m.Groups['st'].Success) {
            $color = $m.Groups['sc'].Value.ToLowerInvariant()
            if ($color -notin $script:AdfStatusColors) { $color = 'neutral' }
            $nodes.Add(@{ type = 'status'; attrs = @{ text = $m.Groups['st'].Value.Trim(); color = $color } })
        }
        elseif ($m.Groups['b'].Success) { $nodes.Add(@{ type = 'text'; text = $m.Groups['b'].Value; marks = @(@{ type = 'strong' }) }) }
        elseif ($m.Groups['c'].Success) { $nodes.Add(@{ type = 'text'; text = $m.Groups['c'].Value; marks = @(@{ type = 'code' }) }) }
        elseif ($m.Groups['lt'].Success) { $nodes.Add(@{ type = 'text'; text = $m.Groups['lt'].Value; marks = @(@{ type = 'link'; attrs = @{ href = $m.Groups['lu'].Value } }) }) }
        else { $nodes.Add(@{ type = 'text'; text = $m.Groups['i'].Value; marks = @(@{ type = 'em' }) }) }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Text.Length) { $nodes.Add(@{ type = 'text'; text = $Text.Substring($pos) }) }
    $nodes.ToArray()
}

# Varias lineas -> un parrafo con hardBreak entre ellas.
function New-AdfParagraph([string[]]$Lines) {
    $content = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        foreach ($n in ConvertTo-AdfInline $Lines[$i]) { $content.Add($n) }
        if ($i -lt $Lines.Count - 1) { $content.Add(@{ type = 'hardBreak' }) }
    }
    if ($content.Count) { @{ type = 'paragraph'; content = $content.ToArray() } } else { @{ type = 'paragraph' } }
}

function Split-AdfTableRow([string]$Line) {
    $cells = $Line.Trim()
    if ($cells.StartsWith('|')) { $cells = $cells.Substring(1) }
    if ($cells.EndsWith('|')) { $cells = $cells.Substring(0, $cells.Length - 1) }
    @($cells -split '(?<!\\)\|(?![^{]*\})' | ForEach-Object { $_.Trim().Replace('\|', '|') })
}

function New-AdfTable([string[]]$Lines) {
    $hasHeader = $Lines.Count -gt 1 -and $Lines[1] -match '^\s*\|?\s*:?-{3,}'
    $rows = New-Object System.Collections.Generic.List[object]
    for ($r = 0; $r -lt $Lines.Count; $r++) {
        if ($hasHeader -and $r -eq 1) { continue }
        $cellType = if ($hasHeader -and $r -eq 0) { 'tableHeader' } else { 'tableCell' }
        $cells = @(Split-AdfTableRow $Lines[$r] | ForEach-Object { @{ type = $cellType; content = @(New-AdfParagraph @($_)) } })
        $rows.Add(@{ type = 'tableRow'; content = $cells })
    }
    @{ type = 'table'; attrs = @{ isNumberColumnEnabled = $false; layout = 'default' }; content = $rows.ToArray() }
}

function New-AdfList([string[]]$Lines, [bool]$Ordered) {
    $items = @($Lines | ForEach-Object {
            $text = $_ -replace '^\s*([-*+]|\d+[.)])\s+', ''
            @{ type = 'listItem'; content = @(New-AdfParagraph @($text)) }
        })
    @{ type = $(if ($Ordered) { 'orderedList' } else { 'bulletList' }); content = $items }
}

# Markdown -> lista de bloques ADF (se usa recursivamente para el contenido de los paneles).
function ConvertTo-AdfBlocks([string[]]$Lines) {
    $blocks = New-Object System.Collections.Generic.List[object]
    $para = New-Object System.Collections.Generic.List[string]
    $flush = { if ($para.Count) { $blocks.Add((New-AdfParagraph $para.ToArray())); $para.Clear() } }
    $i = 0
    while ($i -lt $Lines.Count) {
        $line = $Lines[$i]
        if ($line -match '^\s*```\s*([\w#+.-]*)\s*$') {
            & $flush
            $lang = $Matches[1]; $code = New-Object System.Collections.Generic.List[string]; $i++
            while ($i -lt $Lines.Count -and $Lines[$i] -notmatch '^\s*```\s*$') { $code.Add($Lines[$i]); $i++ }
            $node = @{ type = 'codeBlock'; attrs = @{} }
            if ($lang) { $node.attrs.language = $lang }
            if ($code.Count) { $node.content = @(@{ type = 'text'; text = ($code -join "`n") }) }
            $blocks.Add($node); $i++; continue
        }
        if ($line -match '^\s*:::\s*(\w+)\s*$' -and $Matches[1].ToLowerInvariant() -in $script:AdfPanelTypes) {
            & $flush
            $panelType = $Matches[1].ToLowerInvariant(); $inner = New-Object System.Collections.Generic.List[string]; $i++
            while ($i -lt $Lines.Count -and $Lines[$i] -notmatch '^\s*:::\s*$') { $inner.Add($Lines[$i]); $i++ }
            $content = @(ConvertTo-AdfBlocks $inner.ToArray())
            if (-not $content.Count) { $content = @(@{ type = 'paragraph' }) }
            $blocks.Add(@{ type = 'panel'; attrs = @{ panelType = $panelType }; content = $content }); $i++; continue
        }
        if ($line -match '^(#{1,6})\s+(.+)$') {
            & $flush
            $blocks.Add(@{ type = 'heading'; attrs = @{ level = $Matches[1].Length }; content = @(ConvertTo-AdfInline $Matches[2].Trim()) })
            $i++; continue
        }
        if ($line -match '^\s*(-{3,}|\*{3,})\s*$') { & $flush; $blocks.Add(@{ type = 'rule' }); $i++; continue }
        if ($line -match '^\s*\|.*\|\s*$') {
            & $flush
            $rows = New-Object System.Collections.Generic.List[string]
            while ($i -lt $Lines.Count -and $Lines[$i] -match '^\s*\|.*\|\s*$') { $rows.Add($Lines[$i]); $i++ }
            $blocks.Add((New-AdfTable $rows.ToArray())); continue
        }
        if ($line -match '^\s*([-*+]|\d+[.)])\s+\S') {
            & $flush
            $ordered = $line -match '^\s*\d+[.)]\s'
            $listPattern = if ($ordered) { '^\s*\d+[.)]\s+\S' } else { '^\s*[-*+]\s+\S' }
            $items = New-Object System.Collections.Generic.List[string]
            while ($i -lt $Lines.Count -and $Lines[$i] -match $listPattern) { $items.Add($Lines[$i]); $i++ }
            $blocks.Add((New-AdfList $items.ToArray() $ordered)); continue
        }
        if (-not $line.Trim()) { & $flush; $i++; continue }
        $para.Add($line); $i++
    }
    & $flush
    $blocks.ToArray()
}

function ConvertTo-JiraAdf {
    param([string]$Text)
    $normalized = ($Text -replace '\\n', "`n") -replace "`r`n", "`n"
    @{ type = 'doc'; version = 1; content = @(ConvertTo-AdfBlocks ($normalized -split "`n")) }
}
