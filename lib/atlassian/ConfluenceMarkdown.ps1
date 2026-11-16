# Conversion Markdown <-> formato de almacenamiento (storage) de Confluence.
# Mismo Markdown que Jira (JiraMarkdown.ps1): titulos, ```lenguaje, :::info/note/warning/success/error ... :::,
# tablas (|---| = encabezado), listas, ---, **negrita**, *cursiva*, `codigo`, [texto](url), {status:TEXTO|color}.
# Lineas seguidas = un parrafo con saltos de linea; linea en blanco = otro parrafo.

# Paneles: tipo de Jira/Markdown -> macro de Confluence (info azul, tip verde, note amarillo, warning rojo)
$script:ConfluencePanelMacros = [ordered]@{ info = 'info'; success = 'tip'; note = 'note'; warning = 'note'; error = 'warning' }
$script:ConfluencePanelFromMacro = @{ info = 'info'; tip = 'success'; note = 'note'; warning = 'error' }
$script:ConfluenceStatusColours = @{ neutral = 'Grey'; purple = 'Purple'; blue = 'Blue'; red = 'Red'; yellow = 'Yellow'; green = 'Green' }
$script:ConfluenceCodeLanguages = @{ ps1 = 'powershell'; pwsh = 'powershell'; powershell = 'powershell'; sh = 'bash'; bash = 'bash'; shell = 'bash'
    json = 'js'; js = 'js'; javascript = 'js'; ts = 'js'; java = 'java'; sql = 'sql'; xml = 'xml'; html = 'xml'; yaml = 'yaml'; yml = 'yaml'
    python = 'py'; py = 'py'; cs = 'csharp'; csharp = 'csharp'; properties = 'text'; text = 'text'; kotlin = 'kotlin'; groovy = 'groovy'; css = 'css'; diff = 'diff'
}

function ConvertTo-StorageInline([string]$Text) {
    $saved = New-Object System.Collections.Generic.List[string]
    $keep = { param($html) $saved.Add($html); "@@KEEP$($saved.Count - 1)@@" }
    # Protege `codigo` y {status:...} para no aplicar formato ni escapar su HTML
    $Text = [regex]::Replace($Text, '`([^`]+)`', { param($m) & $keep ('<code>' + [System.Net.WebUtility]::HtmlEncode($m.Groups[1].Value) + '</code>') })
    $Text = [regex]::Replace($Text, '\{status:([^}|]+)(?:\|(\w+))?\}', {
            param($m)
            $colour = $script:ConfluenceStatusColours[$m.Groups[2].Value.ToLowerInvariant()]
            if (-not $colour) { $colour = 'Grey' }
            & $keep ('<ac:structured-macro ac:name="status"><ac:parameter ac:name="title">' + [System.Net.WebUtility]::HtmlEncode($m.Groups[1].Value.Trim()) +
                '</ac:parameter><ac:parameter ac:name="colour">' + $colour + '</ac:parameter></ac:structured-macro>')
        })
    $Text = [System.Net.WebUtility]::HtmlEncode($Text)
    $Text = [regex]::Replace($Text, '\[([^\]]+)\]\(([^)\s]+)\)', '<a href="$2">$1</a>')
    $Text = [regex]::Replace($Text, '\*\*(.+?)\*\*', '<strong>$1</strong>')
    $Text = [regex]::Replace($Text, '(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', '<em>$1</em>')
    [regex]::Replace($Text, '@@KEEP(\d+)@@', { param($m) $saved[[int]$m.Groups[1].Value] })
}

function ConvertTo-StorageBlocks([string[]]$Lines) {
    $out = New-Object System.Text.StringBuilder
    $para = New-Object System.Collections.Generic.List[string]
    $list = $null   # 'ul' | 'ol'
    $flushPara = { if ($para.Count) { [void]$out.Append('<p>' + (($para | ForEach-Object { ConvertTo-StorageInline $_ }) -join '<br />') + '</p>'); $para.Clear() } }
    $closeList = { if ($list) { [void]$out.Append("</$list>"); Set-Variable -Name list -Value $null -Scope 1 } }

    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($line -match '^\s*```\s*([\w#+.-]*)\s*$') {
            & $flushPara; & $closeList
            $lang = $Matches[1].ToLowerInvariant()
            $code = New-Object System.Collections.Generic.List[string]
            for ($i++; $i -lt $Lines.Count -and $Lines[$i] -notmatch '^\s*```\s*$'; $i++) { $code.Add($Lines[$i]) }
            $langParam = if ($script:ConfluenceCodeLanguages.ContainsKey($lang)) { "<ac:parameter ac:name=`"language`">$($script:ConfluenceCodeLanguages[$lang])</ac:parameter>" } else { '' }
            $body = ($code -join "`n") -replace ']]>', ']]]]><![CDATA[>'
            [void]$out.Append("<ac:structured-macro ac:name=`"code`">$langParam<ac:plain-text-body><![CDATA[$body]]></ac:plain-text-body></ac:structured-macro>")
            continue
        }
        if ($line -match '^\s*:::\s*(\w+)\s*$' -and $script:ConfluencePanelMacros.Contains($Matches[1].ToLowerInvariant())) {
            & $flushPara; & $closeList
            $macro = $script:ConfluencePanelMacros[$Matches[1].ToLowerInvariant()]
            $inner = New-Object System.Collections.Generic.List[string]
            for ($i++; $i -lt $Lines.Count -and $Lines[$i] -notmatch '^\s*:::\s*$'; $i++) { $inner.Add($Lines[$i]) }
            [void]$out.Append("<ac:structured-macro ac:name=`"$macro`"><ac:rich-text-body>$(ConvertTo-StorageBlocks $inner.ToArray())</ac:rich-text-body></ac:structured-macro>")
            continue
        }
        if ($line -match '^\s*$') { & $flushPara; & $closeList; continue }
        if ($line -match '^(#{1,6})\s+(.+?)\s*#*\s*$') {
            & $flushPara; & $closeList
            $n = $Matches[1].Length
            [void]$out.Append("<h$n>$(ConvertTo-StorageInline $Matches[2])</h$n>")
            continue
        }
        if ($line -match '^\s*(-{3,}|\*{3,}|_{3,})\s*$') { & $flushPara; & $closeList; [void]$out.Append('<hr />'); continue }
        if ($line -match '^\s*\|') {
            & $flushPara; & $closeList
            $rows = New-Object System.Collections.Generic.List[string]
            for (; $i -lt $Lines.Count -and $Lines[$i] -match '^\s*\|'; $i++) { $rows.Add($Lines[$i]) }
            $i--
            [void]$out.Append('<table><tbody>')
            $header = $rows.Count -gt 1 -and $rows[1] -match '^\s*\|?\s*:?-{2,}'
            for ($r = 0; $r -lt $rows.Count; $r++) {
                if ($header -and $r -eq 1) { continue }
                $cells = @(($rows[$r].Trim() -replace '^\||\|$', '') -split '(?<!\\)\|(?![^{]*\})')
                $tag = if ($header -and $r -eq 0) { 'th' } else { 'td' }
                [void]$out.Append('<tr>' + (($cells | ForEach-Object { "<$tag>$(ConvertTo-StorageInline ($_.Trim() -replace '\\\|', '|'))</$tag>" }) -join '') + '</tr>')
            }
            [void]$out.Append('</tbody></table>')
            continue
        }
        if ($line -match '^\s*>\s?(.*)$') { & $flushPara; & $closeList; [void]$out.Append("<blockquote><p>$(ConvertTo-StorageInline $Matches[1])</p></blockquote>"); continue }
        if ($line -match '^\s*([-*+]|\d+[.)])\s+(.*)$') {
            & $flushPara
            # Guardar los grupos antes del siguiente -match, que sobrescribe $Matches
            $marker, $item = $Matches[1], $Matches[2]
            $type = if ($marker -match '\d') { 'ol' } else { 'ul' }
            if ($list -ne $type) { & $closeList; [void]$out.Append("<$type>"); $list = $type }
            [void]$out.Append("<li>$(ConvertTo-StorageInline $item)</li>")
            continue
        }
        & $closeList
        $para.Add($line.Trim())
    }
    & $flushPara; & $closeList
    $out.ToString()
}

function ConvertTo-ConfluenceStorage {
    param([string]$Markdown)
    ConvertTo-StorageBlocks @(($Markdown -replace "`r`n", "`n") -split "`n")
}

# Storage format -> el mismo Markdown (para leer en consola, revisar y volver a publicar con Update).
function ConvertFrom-ConfluenceStorage {
    param([string]$Storage)
    $t = $Storage
    $t = [regex]::Replace($t, '(?s)<ac:structured-macro ac:name="code"[^>]*>(.*?)<ac:plain-text-body><!\[CDATA\[(.*?)\]\]></ac:plain-text-body>\s*</ac:structured-macro>', {
            param($m)
            $lang = if ($m.Groups[1].Value -match '<ac:parameter ac:name="language">([^<]+)</ac:parameter>') { $Matches[1] } else { '' }
            # El texto del codigo se protege para que el resto de reemplazos no lo toque
            "`n``````$lang`n" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($m.Groups[2].Value)).Insert(0, '@@B64:') + "@@`n```````n"
        })
    $t = [regex]::Replace($t, '(?s)<ac:structured-macro ac:name="status"[^>]*>(.*?)</ac:structured-macro>', {
            param($m)
            $title = if ($m.Groups[1].Value -match '<ac:parameter ac:name="title">([^<]*)</ac:parameter>') { $Matches[1] } else { '' }
            $colour = if ($m.Groups[1].Value -match '<ac:parameter ac:name="colour">([^<]*)</ac:parameter>') { $Matches[1].ToLowerInvariant() } else { 'grey' }
            $color = if ($colour -eq 'grey') { 'neutral' } else { $colour }
            "{status:$title|$color}"
        })
    $t = [regex]::Replace($t, '(?s)<ac:structured-macro ac:name="(info|tip|note|warning)"[^>]*>.*?<ac:rich-text-body>(.*?)</ac:rich-text-body>\s*</ac:structured-macro>', {
            param($m) "`n:::$($script:ConfluencePanelFromMacro[$m.Groups[1].Value])`n" + $m.Groups[2].Value + "`n:::`n"
        })
    $t = [regex]::Replace($t, '<h([1-6])[^>]*>(.*?)</h\1>', { param($m) "`n" + ('#' * [int]$m.Groups[1].Value) + ' ' + $m.Groups[2].Value + "`n" })
    $t = $t -replace '<li[^>]*>', "`n- " -replace '</(ul|ol)>', "`n"
    # Tablas: la primera fila con <th> lleva la linea |---| debajo
    $t = [regex]::Replace($t, '(?s)<tr[^>]*>(.*?)</tr>', {
            param($m)
            $cells = @([regex]::Matches($m.Groups[1].Value, '(?s)<t([hd])[^>]*>(.*?)</t\1>'))
            $row = "`n| " + (($cells | ForEach-Object { $_.Groups[2].Value -replace '</?p>', '' }) -join ' | ') + ' |'
            if ($cells.Count -and $cells[0].Groups[1].Value -eq 'h') { $row += "`n|" + ('---|' * $cells.Count) }
            $row
        })
    $t = $t -replace '</table>', "`n`n"
    $t = $t -replace '<br\s*/?>', "`n" -replace '</p>', "`n" -replace '<hr\s*/?>', "`n---`n"
    $t = $t -replace '</?(strong|b)>', '**' -replace '</?(em|i)>', '*' -replace '</?code>', '`'
    $t = [regex]::Replace($t, '<a [^>]*href="([^"]+)"[^>]*>(.*?)</a>', '[$2]($1)')
    $t = $t -replace '<[^>]+>', ''
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    $t = [regex]::Replace($t, '@@B64:([A-Za-z0-9+/=]*)@@', { param($m) [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($m.Groups[1].Value)) })
    ($t -replace "`n{3,}", "`n`n").Trim()
}
function Get-ConfluenceBodyFromInput {
    param([string]$InputFile, [string]$Content)
    if ($InputFile) {
        if (-not (Test-Path $InputFile)) { throw "No existe el archivo: $InputFile" }
        $raw = Get-Content $InputFile -Raw -Encoding UTF8
        $ext = [IO.Path]::GetExtension($InputFile).ToLowerInvariant()
        if ($ext -in @('.html', '.htm', '.xml')) { return $raw }
        # Archivo bajado con "Read -OutFile": el comentario de la fuente y el "# Titulo" no son parte del cuerpo
        $raw = $raw -replace '^\uFEFF?<!-- Fuente: [^\r\n]*-->\r?\n# [^\r\n]*\r?\n(\r?\n)?', ''
        return ConvertTo-ConfluenceStorage $raw
    }
    if ($Content) { return ConvertTo-ConfluenceStorage ($Content -replace '\\n', "`n") }
    throw 'Falta el contenido (-InputFile con un .md/.txt/.html o -Content).'
}
