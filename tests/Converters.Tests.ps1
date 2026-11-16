BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Markdown -> formato Confluence' {
    It 'genera XML bien formado a partir del README' {
        $storage = ConvertTo-ConfluenceStorage (Get-Content (Join-Path $script:Root 'README.md') -Raw -Encoding UTF8)
        $wrapped = "<root xmlns:ac='http://atlassian.com/content' xmlns:ri='http://atlassian.com/resource'>$storage</root>"
        { [xml]$wrapped } | Should -Not -Throw
    }
    It 'convierte titulos, enfasis, codigo y enlaces' {
        $s = ConvertTo-ConfluenceStorage "## Titulo`nTexto **b** *i* ``c <x>`` [l](https://a.com?x=1&y=2)"
        $s | Should -Match '<h2>Titulo</h2>'
        $s | Should -Match '<strong>b</strong>'
        $s | Should -Match '<em>i</em>'
        $s | Should -Match '<code>c &lt;x&gt;</code>'
        $s | Should -Match '<a href="https://a.com\?x=1&amp;y=2">l</a>'
    }
    It 'convierte listas numeradas y con vinetas (con contenido)' {
        ConvertTo-ConfluenceStorage "1. a`n2. b`n`n- x" | Should -BeExactly '<ol><li>a</li><li>b</li></ol><ul><li>x</li></ul>'
    }
    It 'convierte tablas con encabezado' {
        ConvertTo-ConfluenceStorage "| A | B |`n|---|---|`n| 1 | 2 |" | Should -Match '<tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr>'
    }
    It 'protege ]]> dentro de bloques de codigo' {
        $s = ConvertTo-ConfluenceStorage "``````ps1`nWrite-Host ']]>'`n``````"
        $s | Should -Match 'ac:name="language">powershell'
        $s | Should -Match '\]\]\]\]><!\[CDATA\[>'
    }
    It 'vuelve a Markdown' {
        $md = ConvertFrom-ConfluenceStorage (ConvertTo-ConfluenceStorage "## T`nTexto **b**.`n`n- uno")
        $md | Should -Match '## T'
        $md | Should -Match '\*\*b\*\*'
        $md | Should -Match '- uno'
    }
}

Describe 'Jira: texto -> ADF y valores de campos' {
    It 'genera parrafos y saltos de linea' {
        $adf = ConvertTo-JiraAdf "L1\nL2`n`nP2"
        $adf.content.Count | Should -Be 2
        $adf.content[0].content[1].type | Should -Be 'hardBreak'
    }
    It 'un array de un elemento sigue siendo array (labels)' {
        $meta = [pscustomobject]@{ schema = [pscustomobject]@{ type = 'array'; items = 'string' } }
        (@{ labels = (ConvertTo-JiraFieldValue $null $meta 'api') } | ConvertTo-Json -Compress) | Should -BeExactly '{"labels":["api"]}'
    }
    It 'convierte numeros, opciones y prioridad' {
        $m = { param($t) [pscustomobject]@{ schema = [pscustomobject]@{ type = $t } } }
        ConvertTo-JiraFieldValue $null (& $m 'number') '5.5' | Should -Be 5.5
        (ConvertTo-JiraFieldValue $null (& $m 'option') 'A').value | Should -Be 'A'
        (ConvertTo-JiraFieldValue $null (& $m 'priority') 'High').name | Should -Be 'High'
    }
    It 'arma el header Cookie desde una variable de entorno' {
        $f = Join-Path $TestDrive 'jira.json'
        '{"baseUrl":"https://x.atlassian.net/","cookie":"%DEVTOOL_TEST_COOKIE%"}' | Set-Content $f
        $env:DEVTOOL_TEST_COOKIE = 'abc.def'
        try { (Get-JiraConfig $f).Headers.Cookie | Should -Be 'tenant.session.token=abc.def' }
        finally { Remove-Item Env:DEVTOOL_TEST_COOKIE }
    }
    It 'falla con mensaje claro si la cookie no esta definida' {
        $f = Join-Path $TestDrive 'jira2.json'
        '{"baseUrl":"https://x.atlassian.net","cookie":"%DEVTOOL_NO_EXISTE%"}' | Set-Content $f
        { Get-JiraConfig $f } | Should -Throw '*falta la cookie*'
    }
}

Describe 'H2: salida del Shell -> filas' {
    It 'parsea una consulta' {
        $rows = ConvertFrom-H2ShellOutput @('ID | NOMBRE     | EMAIL', '1  | Ana Torres | ana@x.com', '2  | Luis       | null', '(2 rows, 3 ms)')
        $rows.Count | Should -Be 2
        $rows[0].NOMBRE | Should -Be 'Ana Torres'
        $rows[1].EMAIL | Should -BeNullOrEmpty
    }
    It 'parsea una consulta de una sola columna' {
        $rows = ConvertFrom-H2ShellOutput @('V', '2.5.252', '(1 row, 2 ms)')
        $rows.Count | Should -Be 1
        $rows[0].V | Should -Be '2.5.252'
    }
    It 'parsea un update' { (ConvertFrom-H2ShellOutput @('(Update count: 3, 4 ms)')).updateCount | Should -Be 3 }
    It 'consulta sin filas' {
        $rows = ConvertFrom-H2ShellOutput @('ID', '(0 rows, 1 ms)')
        $rows.Count | Should -Be 0
    }
}

Describe 'Redis: rutas para builds Cygwin' {
    It 'convierte C:\... a /cygdrive/c/... si hay cygwin1.dll' {
        $dir = Join-Path $TestDrive 'redis-cyg'; New-Item -ItemType Directory $dir | Out-Null
        New-Item (Join-Path $dir 'cygwin1.dll') | Out-Null
        ConvertTo-RedisPath ([pscustomobject]@{ Home = $dir }) 'C:\Projects\x\redis.conf' | Should -Be '/cygdrive/c/Projects/x/redis.conf'
    }
    It 'deja la ruta igual en builds nativos' {
        ConvertTo-RedisPath ([pscustomobject]@{ Home = $TestDrive }) 'C:\x\redis.conf' | Should -Be 'C:\x\redis.conf'
    }
}

Describe 'Kafka: lanzar con java (sin los .bat)' {
    BeforeAll {
        $kh = Join-Path $TestDrive 'kafka'
        New-Item -ItemType Directory (Join-Path $kh 'bin\windows'), (Join-Path $kh 'libs'), (Join-Path $kh 'config') | Out-Null
        Set-Content (Join-Path $kh 'bin\windows\kafka-topics.bat') '"%~dp0kafka-run-class.bat" org.example.TopicTool %*'
        New-Item (Join-Path $kh 'libs\kafka-clients-4.4.0.jar'), (Join-Path $kh 'config\tools-log4j2.yaml') | Out-Null
        $jh = Join-Path $TestDrive 'jdk'; New-Item -ItemType Directory (Join-Path $jh 'bin') | Out-Null; New-Item (Join-Path $jh 'bin\java.exe') | Out-Null
        $script:kcfg = [pscustomobject]@{ Home = $kh; BinDir = Join-Path $kh 'bin\windows'; LibDir = Join-Path $kh 'libs'; LogDir = Join-Path $TestDrive 'klogs'; JavaHome = $jh }
    }
    It 'lee la clase principal del .bat y usa la tabla si no hay .bat' {
        Get-KafkaMainClass $kcfg 'kafka-topics' | Should -Be 'org.example.TopicTool'
        Get-KafkaMainClass $kcfg 'kafka-server-start' | Should -Be 'kafka.Kafka'
    }
    It 'arma java -cp libs\* <clase> <args> con log4j de herramientas' {
        $c = Get-KafkaJavaCommand $kcfg 'kafka-topics' @('--list')
        $c.FilePath | Should -Be (Join-Path $kcfg.JavaHome 'bin\java.exe')
        $c.ArgumentList[0] | Should -Be '-Xmx256M'
        $c.ArgumentList | Should -Contain "-Dlog4j2.configurationFile=$(Join-Path $kcfg.Home 'config\tools-log4j2.yaml')"
        $i = [array]::IndexOf($c.ArgumentList, '-cp')
        $c.ArgumentList[$i + 1] | Should -Be (Join-Path $kcfg.LibDir '*')
        @($c.ArgumentList)[-2..-1] | Should -Be @('org.example.TopicTool', '--list')
    }
    It 'el broker usa heap de servidor y deja los logs en LogDir' {
        $c = Get-KafkaJavaCommand $kcfg 'kafka-server-start' @('server.properties') -Server
        $c.ArgumentList | Should -Contain '-Xmx1G'
        $c.ArgumentList | Should -Contain "-Dkafka.logs.dir=$($kcfg.LogDir)"
        Test-Path $kcfg.LogDir | Should -BeTrue
    }
    It 'usa --formatter-property / --reader-property desde Kafka 4.1' {
        Get-KafkaPropertyFlag $kcfg 'formatter' | Should -Be '--formatter-property'
        Get-KafkaPropertyFlag $kcfg 'reader' | Should -Be '--reader-property'
        $old = [pscustomobject]@{ LibDir = Join-Path $TestDrive 'libs-vacio' }
        Get-KafkaPropertyFlag $old 'formatter' | Should -Be '--property'
    }
    It 'al borrar un topico limpia solo sus carpetas de particion' {
        $data = Join-Path $TestDrive 'kdata'
        foreach ($d in 'pedidos-0', 'pedidos-1', 'pedidos-0.abc123-delete', 'pedidos-x-0', 'otro-0', '__consumer_offsets-0') { New-Item -ItemType Directory (Join-Path $data $d) -Force | Out-Null }
        Mock Get-KafkaDataDirs { $data }
        Remove-KafkaTopicDirs $kcfg 'pedidos'
        @(Get-ChildItem $data -Directory | ForEach-Object Name | Sort-Object) | Should -Be @('__consumer_offsets-0', 'otro-0', 'pedidos-x-0')
    }
}

Describe 'Kafka: linea del consumer -> mensaje' {
    It 'separa timestamp, particion, clave y valor' {
        $m = ConvertFrom-KafkaConsumerLine "CreateTime:1700000000000`tPartition:2`tk1`t{`"id`":1}"
        $m.partition | Should -Be '2'
        $m.key | Should -Be 'k1'
        $m.value | Should -Be '{"id":1}'
        $m.timestamp | Should -Match '^2023-11-14T'
    }
}

Describe 'Jira Search: JQL desde filtros' {
    It 'combina tipo, proyecto y estado con comillas' {
        Get-JiraSearchJql '' 'Task' 'KAN' 'En curso' | Should -Be 'project = "KAN" AND issuetype = "Task" AND status = "En curso" ORDER BY updated DESC'
    }
    It 'usa la JQL tal cual si se indica' { Get-JiraSearchJql 'assignee = currentUser()' 'Task' '' '' | Should -Be 'assignee = currentUser()' }
    It 'sin filtros es error de uso (Jira rechaza JQL sin restricciones)' {
        { Get-JiraSearchJql '' '' '' '' } | Should -Throw '*-Jql*'
    }
}

Describe 'Jira: Markdown -> ADF' {
    It 'texto plano: parrafos y saltos de linea como antes' {
        $adf = ConvertTo-JiraAdf 'linea 1\nlinea 2\n\notro parrafo'
        @($adf.content).Count | Should -Be 2
        @($adf.content[0].content).type | Should -Be @('text', 'hardBreak', 'text')
    }
    It 'bloque de codigo con lenguaje' {
        $b = @((ConvertTo-JiraAdf "``````bash`nmvn verify`necho ok`n``````").content)[0]
        $b.type | Should -Be 'codeBlock'
        $b.attrs.language | Should -Be 'bash'
        $b.content[0].text | Should -Be "mvn verify`necho ok"
    }
    It 'panel, titulo y separador' {
        $c = @((ConvertTo-JiraAdf ":::warning`ncuidado`n:::`n## Titulo`n---").content)
        $c[0].type | Should -Be 'panel'; $c[0].attrs.panelType | Should -Be 'warning'
        $c[0].content[0].content[0].text | Should -Be 'cuidado'
        $c[1].type | Should -Be 'heading'; $c[1].attrs.level | Should -Be 2
        $c[2].type | Should -Be 'rule'
    }
    It 'tabla con encabezado' {
        $tbl = @((ConvertTo-JiraAdf "| A | B |`n|---|---|`n| 1 | 2 |").content)[0]
        $tbl.type | Should -Be 'table'
        @($tbl.content).Count | Should -Be 2
        @($tbl.content[0].content).type | Should -Be @('tableHeader', 'tableHeader')
        $tbl.content[1].content[1].content[0].content[0].text | Should -Be '2'
    }
    It 'listas' {
        $c = @((ConvertTo-JiraAdf "- a`n- b`n`n1. x`n2. y").content)
        $c[0].type | Should -Be 'bulletList'; @($c[0].content).Count | Should -Be 2
        $c[1].type | Should -Be 'orderedList'
    }
    It 'en linea: negrita, cursiva, codigo, enlace y estado' {
        $n = @(@((ConvertTo-JiraAdf '**b** *i* `c` [t](https://x.y) {status:hecho|green} {status:otro|rosa}').content)[0].content)
        ($n | Where-Object { $_.marks.type -eq 'strong' }).text | Should -Be 'b'
        ($n | Where-Object { $_.marks.type -eq 'em' }).text | Should -Be 'i'
        ($n | Where-Object { $_.marks.type -eq 'code' }).text | Should -Be 'c'
        ($n | Where-Object { $_.marks.type -eq 'link' }).marks[0].attrs.href | Should -Be 'https://x.y'
        $st = @($n | Where-Object { $_.type -eq 'status' })
        $st[0].attrs.text | Should -Be 'hecho'; $st[0].attrs.color | Should -Be 'green'
        $st[1].attrs.color | Should -Be 'neutral'
    }
}

Describe 'Confluence: mismo Markdown que Jira' {
    It 'paneles -> macros (info, tip, note, warning) con contenido convertido' {
        $s = ConvertTo-ConfluenceStorage ":::info`nUsa **dev-tool**`n:::`n:::success`nok`n:::`n:::warning`nojo`n:::`n:::error`nmal`n:::"
        $s | Should -Match '<ac:structured-macro ac:name="info"><ac:rich-text-body><p>Usa <strong>dev-tool</strong></p></ac:rich-text-body></ac:structured-macro>'
        $s | Should -Match 'ac:name="tip"'
        $s | Should -Match 'ac:name="note"><ac:rich-text-body><p>ojo'
        $s | Should -Match 'ac:name="warning"><ac:rich-text-body><p>mal'
    }
    It 'estado -> macro status (tambien dentro de una tabla)' {
        $s = ConvertTo-ConfluenceStorage "| C | E |`n|---|---|`n| API | {status:OK|green} |"
        $s | Should -Match '<td><ac:structured-macro ac:name="status"><ac:parameter ac:name="title">OK</ac:parameter><ac:parameter ac:name="colour">Green</ac:parameter></ac:structured-macro></td>'
        $s | Should -Match '<tr><td>API</td><td>'
    }
    It 'lineas seguidas = saltos de linea y \n literal en -Content' {
        ConvertTo-ConfluenceStorage "a`nb" | Should -BeExactly '<p>a<br />b</p>'
        Get-ConfluenceBodyFromInput '' 'x\ny' | Should -BeExactly '<p>x<br />y</p>'
    }
    It 'ida y vuelta conserva paneles, estados, tablas y lenguaje del codigo' {
        $md = ":::info`nNota`n:::`n`n| A | B |`n|---|---|`n| 1 | {status:EN CURSO|blue} |`n`n``````bash`nmvn verify`n``````"
        $back = ConvertFrom-ConfluenceStorage (ConvertTo-ConfluenceStorage $md)
        $back | Should -Match ':::info\s+Nota\s+:::'
        $back | Should -Match '\| A \| B \|\s+\|---\|---\|'
        $back | Should -Match '\{status:EN CURSO\|blue\}'
        $back | Should -Match '```bash\s+mvn verify\s+```'
    }
    It 'un .md bajado con Read -OutFile no repite la fuente ni el titulo' {
        $f = Join-Path $TestDrive 'pagina.md'
        [IO.File]::WriteAllText($f, "<!-- Fuente: https://x.atlassian.net/wiki/spaces/D/pages/1/T -->`n# T`n`nCuerpo", (New-Object Text.UTF8Encoding $false))
        Get-ConfluenceBodyFromInput $f '' | Should -BeExactly '<p>Cuerpo</p>'
    }
    It 'acepta el id o la URL de la pagina' {
        Resolve-ConfluencePageId '123456' | Should -Be '123456'
        Resolve-ConfluencePageId 'https://x.atlassian.net/wiki/spaces/DEV/pages/123456/Mi+Pagina' | Should -Be '123456'
        Resolve-ConfluencePageId 'https://x.atlassian.net/wiki/pages/viewpage.action?pageId=987' | Should -Be '987'
        Resolve-ConfluencePageId 'https://x.atlassian.net/wiki/spaces/DEV/pages/edit-v2/555' | Should -Be '555'
        { Resolve-ConfluencePageId 'no-es-una-pagina' } | Should -Throw '*id o la URL*'
    }
}

Describe 'Jira: estado dentro de una tabla' {
    It 'el | del estado no separa celdas' {
        $row = @((ConvertTo-JiraAdf "| A | B |`n|---|---|`n| x | {status:OK|green} |").content)[0].content[1]
        @($row.content).Count | Should -Be 2
        $row.content[1].content[0].content[0].type | Should -Be 'status'
    }
}