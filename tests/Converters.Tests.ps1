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
    It 'parsea un update' { (ConvertFrom-H2ShellOutput @('(Update count: 3, 4 ms)')).updateCount | Should -Be 3 }
    It 'consulta sin filas' {
        $rows = ConvertFrom-H2ShellOutput @('ID', '(0 rows, 1 ms)')
        $rows.Count | Should -Be 0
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
