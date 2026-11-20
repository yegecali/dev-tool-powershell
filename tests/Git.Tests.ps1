BeforeAll {
    . "$PSScriptRoot\_Load.ps1"

    function New-TestRepo {
        $dir = Join-Path $TestDrive ([Guid]::NewGuid())
        New-Item -ItemType Directory -Force $dir | Out-Null
        Push-Location $dir
        try {
            git init -q -b main .
            git config user.email 'test@example.com'
            git config user.name 'Test'
            'uno' | Set-Content 'a.txt'
            git add a.txt
            git commit -q -m 'primero'
            'dos' | Set-Content 'a.txt'
            'tres' | Set-Content 'b.txt'
            git add a.txt b.txt
            git commit -q -m 'segundo'
        }
        finally { Pop-Location }
        $dir
    }
}

Describe 'Git File' {
    It 'lee un archivo del repo en HEAD y lo guarda' {
        $repo = New-TestRepo
        $out = Join-Path $TestDrive 'a-out.txt'
        $r = Invoke-GitGetFile -FilePath 'a.txt' -OutFile $out -Repo $repo -Ref 'HEAD'
        $r.path | Should -BeExactly 'a.txt'
        Get-Content $out -Raw | Should -Match 'dos'
    }
    It 'lee un archivo de un commit anterior' {
        $repo = New-TestRepo
        $first = (git -C $repo log --format=%H --reverse | Select-Object -First 1)
        $out = Join-Path $TestDrive 'a-first.txt'
        Invoke-GitGetFile -FilePath 'a.txt' -OutFile $out -Repo $repo -Ref $first
        Get-Content $out -Raw | Should -Match 'uno'
    }
    It 'falla si el archivo no existe en ese ref' {
        $repo = New-TestRepo
        { Invoke-GitGetFile -FilePath 'no-existe.txt' -OutFile (Join-Path $TestDrive 'x.txt') -Repo $repo -Ref 'HEAD' } | Should -Throw
    }
}

Describe 'Git Commit' {
    It 'devuelve metadatos y archivos cambiados' {
        $repo = New-TestRepo
        $sha = (git -C $repo log -1 --format=%H)
        $r = Invoke-GitShowCommit -Commit $sha -Repo $repo -Stat
        $r.commit | Should -BeExactly $sha
        $r.subject | Should -BeExactly 'segundo'
        ($r.filesChanged -join "`n") | Should -Match 'a\.txt'
        ($r.filesChanged -join "`n") | Should -Match 'b\.txt'
    }
}

Describe 'Git ChangesSince' {
    It 'lista los commits y archivos entre una referencia y HEAD' {
        $repo = New-TestRepo
        $first = (git -C $repo log --format=%H --reverse | Select-Object -First 1)
        $r = Invoke-GitChangesSince -Since $first -Repo $repo -Stat
        $r.commits.Count | Should -Be 1
        $r.commits[0].subject | Should -BeExactly 'segundo'
    }
    It 'falla si la referencia no existe' {
        $repo = New-TestRepo
        { Invoke-GitChangesSince -Since 'no-existe' -Repo $repo -Stat } | Should -Throw
    }
}
