# Conversion Markdown <-> formato de almacenamiento de Confluence.

function ConvertTo-StorageInline([string]$Text) {
    $codes = New-Object System.Collections.Generic.List[string]
    # Protege `codigo` para no aplicar formato dentro
    $Text = [regex]::Replace($Text, '`([^`]+)`', { param($m) $codes.Add($m.Groups[1].Value); "@@CODE$($codes.Count - 1)@@" })
    $Text = [System.Net.WebUtility]::HtmlEncode($Text)
    $Text = [regex]::Replace($Text, '\[([^\]]+)\]\(([^)\s]+)\)', '<a href="$2">$1</a>')
    $Text = [regex]::Replace($Text, '\*\*(.+?)\*\*', '<strong>$1</strong>')
    $Text = [regex]::Replace($Text, '(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', '<em>$1</em>')
    $Text = [regex]::Replace($Text, '@@CODE(\d+)@@', { param($m) '<code>' + [System.Net.WebUtility]::HtmlEncode($codes[[int]$m.Groups[1].Value]) + '</code>' })
    $Text
}

function ConvertTo-ConfluenceStorage {
    param([string]$Markdown)
    $languages = @{ ps1 = 'powershell'; pwsh = 'powershell'; powershell = 'powershell'; sh = 'bash'; bash = 'bash'; shell = 'bash'
        json = 'js'; js = 'js'; javascript = 'js'; ts = 'js'; java = 'java'; sql = 'sql'; xml = 'xml'; html = 'xml'; yaml = 'yaml'; yml = 'yaml'
        python = 'py'; py = 'py'; cs = 'csharp'; csharp = 'csharp'; properties = 'text'; text = 'text' }
    $out = New-Object System.Text.StringBuilder
    $lines = @(($Markdown -replace "`r`n", "`n") -split "`n")
    $para = New-Object System.Collections.Generic.List[string]
    $list = $null   # 'ul' | 'ol'
    $flushPara = { if ($para.Count) { [void]$out.Append('<p>' + (ConvertTo-StorageInline ($para -join ' ')) + '</p>'); $para.Clear() } }
    $closeList = { if ($list) { [void]$out.Append("</$list>"); Set-Variable -Name list -Value $null -Scope 1 } }

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*```\s*([\w+-]*)\s*$') {
            & $flushPara; & $closeList
            $lang = $Matches[1].ToLowerInvariant()
            $code = New-Object System.Collections.Generic.List[string]
            for ($i++; $i -lt $lines.Count -and $lines[$i] -notmatch '^\s*```\s*$'; $i++) { $code.Add($lines[$i]) }
            $langParam = if ($languages.ContainsKey($lang)) { "<ac:parameter ac:name=`"language`">$($languages[$lang])</ac:parameter>" } else { '' }
            $body = ($code -join "`n") -replace ']]>', ']]]]><![CDATA[>'
            [void]$out.Append("<ac:structured-macro ac:name=`"code`">$langParam<ac:plain-text-body><![CDATA[$body]]></ac:plain-text-body></ac:structured-macro>")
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
            for (; $i -lt $lines.Count -and $lines[$i] -match '^\s*\|'; $i++) { $rows.Add($lines[$i]) }
            $i--
            [void]$out.Append('<table><tbody>')
            $header = $rows.Count -gt 1 -and $rows[1] -match '^\s*\|?\s*:?-{2,}'
            for ($r = 0; $r -lt $rows.Count; $r++) {
                if ($header -and $r -eq 1) { continue }
                $cells = @(($rows[$r].Trim() -replace '^\||\|$', '') -split '(?<!\\)\|')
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

# Storage format -> texto tipo Markdown para leer en consola o guardar como .md
function ConvertFrom-ConfluenceStorage {
    param([string]$Storage)
    $t = $Storage
    $t = [regex]::Replace($t, '(?s)<ac:structured-macro ac:name="code"[^>]*>.*?<ac:plain-text-body><!\[CDATA\[(.*?)\]\]></ac:plain-text-body>\s*</ac:structured-macro>', { param($m) "`n``````n$($m.Groups[1].Value)`n``````n" })
    $t = [regex]::Replace($t, '<h([1-6])[^>]*>(.*?)</h\1>', { param($m) "`n" + ('#' * [int]$m.Groups[1].Value) + ' ' + $m.Groups[2].Value + "`n" })
    $t = $t -replace '<li[^>]*>', "`n- " -replace '</(ul|ol)>', "`n"
    $t = $t -replace '</t[hd]>\s*<t[hd][^>]*>', ' | ' -replace '<tr[^>]*>\s*<t[hd][^>]*>', "`n| " -replace '</t[hd]>\s*</tr>', ' |'
    $t = $t -replace '<br\s*/?>', "`n" -replace '</p>', "`n" -replace '<hr\s*/?>', "`n---`n"
    $t = $t -replace '</?(strong|b)>', '**' -replace '</?(em|i)>', '*' -replace '</?code>', '`'
    $t = [regex]::Replace($t, '<a [^>]*href="([^"]+)"[^>]*>(.*?)</a>', '[$2]($1)')
    $t = $t -replace '<[^>]+>', ''
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    ($t -replace "`n{3,}", "`n`n").Trim()
}

function Get-ConfluenceBodyFromInput {
    param([string]$InputFile, [string]$Content)
    if ($InputFile) {
        if (-not (Test-Path $InputFile)) { throw "No existe el archivo: $InputFile" }
        $raw = Get-Content $InputFile -Raw -Encoding UTF8
        $ext = [IO.Path]::GetExtension($InputFile).ToLowerInvariant()
        if ($ext -in @('.html', '.htm', '.xml')) { return $raw }
        return ConvertTo-ConfluenceStorage $raw
    }
    if ($Content) { return ConvertTo-ConfluenceStorage $Content }
    throw 'Falta el contenido (-InputFile con un .md/.txt/.html o -Content).'
}
