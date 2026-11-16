BeforeAll {
    . "$PSScriptRoot\_Load.ps1"
    # JDKs y Mavens falsos (solo los archivos que dev-tool inspecciona)
    function New-FakeJdk([string]$Dir, [string]$Version, [string]$Vendor = 'Test') {
        New-Item -ItemType Directory -Force (Join-Path $Dir 'bin') | Out-Null
        Set-Content (Join-Path $Dir 'bin\java.exe') ''
        Set-Content (Join-Path $Dir 'release') "JAVA_VERSION=`"$Version`"`nIMPLEMENTOR=`"$Vendor`""
        $Dir
    }
    function New-FakeMaven([string]$Dir, [string]$Version) {
        New-Item -ItemType Directory -Force (Join-Path $Dir 'bin'), (Join-Path $Dir 'lib') | Out-Null
        Set-Content (Join-Path $Dir 'bin\mvn.cmd') ''
        Set-Content (Join-Path $Dir "lib\maven-core-$Version.jar") ''
        $Dir
    }
}

Describe 'Versiones de Java/Maven' {
    BeforeAll {
        $jdk21 = New-FakeJdk (Join-Path $TestDrive 'jdk-21') '21.0.5' 'Eclipse Adoptium'
        $jdk8 = New-FakeJdk (Join-Path $TestDrive 'jdk1.8') '1.8.0_402'
        $mvn = New-FakeMaven (Join-Path $TestDrive 'maven') '3.9.9'
        $config = [pscustomobject]@{
            scope = 'User'
            java  = [pscustomobject]@{ default = '21'; versions = @(
                    [pscustomobject]@{ name = '21'; home = $jdk21 },
                    [pscustomobject]@{ home = $jdk8 },
                    [pscustomobject]@{ name = 'roto'; home = (Join-Path $TestDrive 'no-existe') }) }
            maven = [pscustomobject]@{ versions = @([pscustomobject]@{ home = $mvn }) }
        }
        $script:NonInteractive = $true
    }

    It 'detecta version y proveedor desde el archivo release' {
        $v = Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool java | Where-Object Name -eq '21'
        $v.Version | Should -Be '21.0.5'
        $v.Vendor | Should -Be 'Eclipse Adoptium'
        $v.IsDefault | Should -BeTrue
    }
    It 'sin name usa el numero mayor (1.8 -> 8)' {
        (Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool java | Where-Object Home -eq $jdk8).Name | Should -Be '8'
    }
    It 'marca las rutas inexistentes' {
        (Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool java | Where-Object Name -eq 'roto').Valid | Should -BeFalse
    }
    It 'busca por version parcial' {
        (Find-ToolVersion @(Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool java) '21.0').Home | Should -Be $jdk21
        (Find-ToolVersion @(Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool java) '8').Home | Should -Be $jdk8
    }
    It 'detecta la version de Maven por maven-core' {
        (Get-ToolVersions -Config $config -ConfigDir $TestDrive -Tool maven).Version | Should -Be '3.9.9'
    }
    It 'en modo no interactivo usa la default sin preguntar' {
        Mock Read-Host { throw 'no deberia preguntar' }
        (Select-ToolVersion -Config $config -ConfigDir $TestDrive -Tool java).Name | Should -Be '21'
    }
    It 'falla si la version pedida no existe o no esta en disco' {
        { Select-ToolVersion -Config $config -ConfigDir $TestDrive -Tool java -Requested '11' } | Should -Throw '*No hay Java*'
        { Select-ToolVersion -Config $config -ConfigDir $TestDrive -Tool java -Requested 'roto' } | Should -Throw '*no existe*'
    }
    It '-AllowAll devuelve solo las versiones validas' {
        @(Select-ToolVersion -Config $config -ConfigDir $TestDrive -Tool java -Requested 'all' -AllowAll).Count | Should -Be 2
    }
}

Describe 'Perfiles de settings.xml' {
    BeforeAll {
        $base = Join-Path $TestDrive 'm2'
        New-Item -ItemType Directory -Force "$base\profiles" | Out-Null
        '<settings><mirrors><mirror><id>a</id><url>https://a/repo</url></mirror></mirrors></settings>' | Set-Content "$base\profiles\empresa-a.xml"
        '<settings><localRepository>C:/repo-actual</localRepository></settings>' | Set-Content "$base\settings.xml"
        $cfg = Get-M2SettingsConfig ([pscustomobject]@{
                mavenSettings = [pscustomobject]@{ target = "$base\settings.xml"; backupDir = "$base\backups"; profilesDir = "$base\profiles"; maxBackups = 2 }
            }) $base
    }

    It 'el settings.xml actual no coincide con ningun perfil' { Get-M2ActiveProfile $cfg | Should -BeNullOrEmpty }
    It 'Save guarda el actual como perfil' {
        (Save-M2SettingsProfile $cfg 'empresa-b').profile | Should -Be 'empresa-b'
        $cfg = Get-M2SettingsConfig ([pscustomobject]@{ mavenSettings = [pscustomobject]@{ target = "$base\settings.xml"; backupDir = "$base\backups"; profilesDir = "$base\profiles"; maxBackups = 2 } }) $base
        (Get-M2ActiveProfile $cfg).Name | Should -Be 'empresa-b'
    }
    It 'Use respalda y reemplaza' {
        $cfg = Get-M2SettingsConfig ([pscustomobject]@{ mavenSettings = [pscustomobject]@{ target = "$base\settings.xml"; backupDir = "$base\backups"; profilesDir = "$base\profiles"; maxBackups = 2 } }) $base
        $r = Use-M2SettingsProfile $cfg 'empresa-a'
        $r.changed | Should -BeTrue
        Test-Path $r.backup | Should -BeTrue
        (Get-M2ActiveProfile $cfg).Name | Should -Be 'empresa-a'
    }
    It 'Use es idempotente' {
        $cfg = Get-M2SettingsConfig ([pscustomobject]@{ mavenSettings = [pscustomobject]@{ target = "$base\settings.xml"; backupDir = "$base\backups"; profilesDir = "$base\profiles"; maxBackups = 2 } }) $base
        (Use-M2SettingsProfile $cfg 'empresa-a').changed | Should -BeFalse
    }
    It 'Restore last vuelve al anterior y conserva solo maxBackups' {
        $cfg = Get-M2SettingsConfig ([pscustomobject]@{ mavenSettings = [pscustomobject]@{ target = "$base\settings.xml"; backupDir = "$base\backups"; profilesDir = "$base\profiles"; maxBackups = 2 } }) $base
        Start-Sleep -Seconds 1
        [void](Restore-M2Settings $cfg 'last')
        (Get-M2ActiveProfile $cfg).Name | Should -Be 'empresa-b'
        @(Get-M2Backups $cfg).Count | Should -BeLessOrEqual 2
    }
    It 'rechaza un perfil inexistente' {
        { Use-M2SettingsProfile $cfg 'nada' } | Should -Throw '*No existe el perfil*'
    }
}

Describe 'Truststore de usuario (JAVA_TOOL_OPTIONS)' {
    BeforeAll {
        $script:FakeReg = @{ JAVA_TOOL_OPTIONS = '-Xmx512m' }
        Mock Get-EnvRegistryValue { $script:FakeReg[$Name] }
        Mock Set-EnvRegistryValue { $script:FakeReg[$Name] = $Value }
        Mock Remove-EnvRegistryValue { $script:FakeReg.Remove($Name) }
        Mock Send-EnvironmentChange { }
        $savedLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $TestDrive
        $jdk = New-FakeJdk (Join-Path $TestDrive 'jdk-x') '17.0.1'
        $store = Get-UserTruststorePath $jdk
        New-Item -ItemType Directory -Force (Split-Path $store) | Out-Null
        Set-Content $store 'x'
        $cfg = [pscustomobject]@{ scope = 'User' }
    }
    AfterAll { $env:LOCALAPPDATA = $savedLocal }

    It 'agrega el truststore conservando las demas opciones' {
        Sync-JavaTruststoreEnv -Config $cfg -JavaHome $jdk
        $script:FakeReg.JAVA_TOOL_OPTIONS | Should -Match '^-Xmx512m -Djavax\.net\.ssl\.trustStore='
        $script:FakeReg.JAVA_TOOL_OPTIONS | Should -Match 'trustStorePassword=changeit$'
    }
    It 'no duplica las opciones al repetir' {
        Sync-JavaTruststoreEnv -Config $cfg -JavaHome $jdk
        ([regex]::Matches($script:FakeReg.JAVA_TOOL_OPTIONS, 'trustStore=')).Count | Should -Be 1
    }
    It 'las quita al cambiar a un JDK sin truststore de usuario' {
        Sync-JavaTruststoreEnv -Config $cfg -JavaHome (Join-Path $TestDrive 'otro-jdk')
        $script:FakeReg.JAVA_TOOL_OPTIONS | Should -BeExactly '-Xmx512m'
    }
}
