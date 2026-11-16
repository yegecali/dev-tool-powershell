BeforeAll { . "$PSScriptRoot\_Load.ps1" }

Describe 'Copilot Install / Status / Uninstall' {
    BeforeEach {
        $script:proj = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory (Join-Path $proj '.github\workflows'), (Join-Path $proj '.github\prompts') -Force | Out-Null
        Set-Content (Join-Path $proj '.github\workflows\build.yml') 'name: build'
        Set-Content (Join-Path $proj '.github\prompts\diagnostico.prompt.md') 'propio'
        Mock Get-DevToolCommandText { 'C:\tools\dev-tool\dev-tool.cmd' }
    }
    It 'copia las plantillas con la ruta de dev-tool y sin tocar archivos propios' {
        $r = Install-CopilotConfig $proj
        Test-Path (Join-Path $proj '.github\agents\dev-tool.agent.md') | Should -BeTrue
        Test-Path (Join-Path $proj '.github\skills\dev-tool-cli\SKILL.md') | Should -BeTrue
        Test-Path (Join-Path $proj '.github\instructions\dev-tool.instructions.md') | Should -BeTrue
        @(Get-ChildItem (Join-Path $proj '.github') -Recurse -File | Select-String '\{\{DEVTOOL\}\}').Count | Should -Be 0
        (Get-Content (Join-Path $proj '.github\instructions\dev-tool.instructions.md') -Raw) | Should -Match ([regex]::Escape('C:\tools\dev-tool\dev-tool.cmd Help -Json'))
        Get-Content (Join-Path $proj '.github\prompts\diagnostico.prompt.md') | Should -Be 'propio'
        Get-Content (Join-Path $proj '.github\workflows\build.yml') | Should -Be 'name: build'
        ($r.files | Where-Object { $_.file -like '*diagnostico*' }).status | Should -BeLike '*usa -Force*'
    }
    It 'no copia scripts ni rutas de esta maquina (solo instrucciones, agentes, prompts y skills)' {
        [void](Install-CopilotConfig $proj)
        @(Get-ChildItem (Join-Path $proj '.github') -Recurse -File -Include *.ps1, *.cmd).Count | Should -Be 0
        @(Get-ChildItem (Join-Path $proj '.github') -Recurse -File | Select-String 'C:\\binarios|scripts-ps1').Count | Should -Be 0
    }
    It '-Only instala solo esos tipos' {
        $r = Install-CopilotConfig $proj -Only skills
        @($r.files.kind | Select-Object -Unique) | Should -Be @('skills')
        Test-Path (Join-Path $proj '.github\agents') | Should -BeFalse
    }
    It 'con -DryRun no escribe nada' {
        $script:DryRun = $true
        try { [void](Install-CopilotConfig $proj) } finally { $script:DryRun = $false }
        Test-Path (Join-Path $proj '.github\agents') | Should -BeFalse
        Test-Path (Join-Path $proj '.github\dev-tool-copilot.json') | Should -BeFalse
    }
    It 'reinstalar respeta lo que modificaste y Uninstall lo conserva salvo -Force' {
        [void](Install-CopilotConfig $proj)
        $agent = Join-Path $proj '.github\agents\dev-tool.agent.md'
        Add-Content $agent 'regla propia'
        $r = Install-CopilotConfig $proj
        ($r.files | Where-Object { $_.file -like '*dev-tool.agent.md' }).status | Should -BeLike 'modificado*'
        (Get-Content $agent -Raw) | Should -Match 'regla propia'
        (Get-CopilotConfigStatus $proj).files | Where-Object { $_.file -like '*diagnostico*' } | ForEach-Object { $_.status | Should -BeLike 'existe un archivo propio*' }

        [void](Uninstall-CopilotConfig $proj)
        Test-Path $agent | Should -BeTrue
        Test-Path (Join-Path $proj '.github\skills') | Should -BeFalse
        Test-Path (Join-Path $proj '.github\prompts\diagnostico.prompt.md') | Should -BeTrue

        [void](Uninstall-CopilotConfig $proj -Force)
        Test-Path $agent | Should -BeFalse
        Test-Path (Join-Path $proj '.github\dev-tool-copilot.json') | Should -BeFalse
        Test-Path (Join-Path $proj '.github\workflows\build.yml') | Should -BeTrue
    }
    It 'una carpeta inexistente es error de uso' {
        $err = { Install-CopilotConfig (Join-Path $TestDrive 'no-existe') } | Should -Throw -PassThru
        $err.Exception | Should -BeOfType [System.ArgumentException]
    }
}

Describe 'Env con la carpeta de una instalacion que no esta en settings.json' {
    BeforeAll {
        $script:jdk = Join-Path $TestDrive 'otro-jdk'
        New-Item -ItemType Directory (Join-Path $jdk 'bin') -Force | Out-Null
        New-Item (Join-Path $jdk 'bin\java.exe') | Out-Null
        Set-Content (Join-Path $jdk 'release') 'JAVA_VERSION="17.0.12"'
        $script:cfg = [pscustomobject]@{ java = [pscustomobject]@{ versions = @() } }
    }
    It 'acepta la carpeta del JDK aunque no este configurada' {
        $v = Select-ToolVersion -Config $cfg -ConfigDir $TestDrive -Tool java -Requested $jdk
        $v.Home | Should -Be $jdk
        $v.Name | Should -Be '17'
    }
    It 'acepta tambien la carpeta bin' {
        (Select-ToolVersion -Config $cfg -ConfigDir $TestDrive -Tool java -Requested (Join-Path $jdk 'bin')).Home | Should -Be $jdk
    }
    It 'una carpeta que no es una instalacion da un error claro' {
        { Select-ToolVersion -Config $cfg -ConfigDir $TestDrive -Tool java -Requested $TestDrive } | Should -Throw '*no tiene bin\java.exe*'
        { Select-ToolVersion -Config $cfg -ConfigDir $TestDrive -Tool java -Requested 'C:\no\existe\jdk' } | Should -Throw '*No existe la carpeta*'
    }
    It 'un nombre que no existe sigue listando las disponibles' {
        { Select-ToolVersion -Config $cfg -ConfigDir $TestDrive -Tool java -Requested '99' } | Should -Throw '*carpeta de la instalacion*'
    }
}