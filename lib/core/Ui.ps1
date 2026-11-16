# Salida en consola: iconos (emoji o texto), Write-Log y formato de duraciones.

# Se generan desde codepoints para que los .ps1 sigan siendo ASCII (Windows PowerShell 5.1 lee los
# scripts sin BOM como ANSI). Se activan en Windows Terminal / VS Code; DEVTOOL_EMOJI=0|1 lo fuerza.

function Initialize-DevToolUi {
    param([switch]$NoEmoji)
    $forced = $env:DEVTOOL_EMOJI
    $capable = [bool]($env:WT_SESSION -or $env:TERM_PROGRAM -eq 'vscode' -or $env:ConEmuANSI -eq 'ON')
    $script:UseEmoji = if ($NoEmoji -or $forced -eq '0') { $false } elseif ($forced -eq '1') { $true } else { $capable }
    $script:PrevOutputEncoding = [Console]::OutputEncoding
    if ($script:UseEmoji) { try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { $script:UseEmoji = $false } }

    $e = { param([int[]]$cp) -join ($cp | ForEach-Object { [char]::ConvertFromUtf32($_) }) }
    $script:Icons = if ($script:UseEmoji) {
        @{
            Ok = (& $e 0x2705); Error = (& $e 0x274C); Warn = (& $e 0x26A0, 0xFE0F); Step = (& $e 0x1F539); Info = ' '
            Run = (& $e 0x25B6, 0xFE0F); Http = (& $e 0x1F310); Launch = (& $e 0x1F680); Tool = (& $e 0x1F6E0, 0xFE0F)
            Hint = (& $e 0x1F4A1); Time = (& $e 0x23F1, 0xFE0F); Skip = (& $e 0x23ED, 0xFE0F); Neutral = (& $e 0x26AA)
            Log = (& $e 0x1F4C4); Party = (& $e 0x1F389)
        }
    }
    else {
        @{
            Ok = '[OK]'; Error = '[ERROR]'; Warn = '[!]'; Step = '==>'; Info = '  '
            Run = '>'; Http = '>'; Launch = '>'; Tool = '#'; Hint = '->'; Time = ''; Skip = '[--]'; Neutral = '[ ]'
            Log = ''; Party = '[OK]'
        }
    }
}

function Restore-DevToolUi {
    if ($script:PrevOutputEncoding) { try { [Console]::OutputEncoding = $script:PrevOutputEncoding } catch { } }
}

function Get-Icon([string]$Name) {
    if (-not (Get-Variable -Name Icons -Scope Script -ErrorAction SilentlyContinue)) { Initialize-DevToolUi }
    $script:Icons[$Name]
}

function Write-Log {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('Info', 'Step', 'Ok', 'Warn', 'Error')][string]$Level = 'Info'
    )
    $colors = @{ Info = 'Gray'; Step = 'Cyan'; Ok = 'Green'; Warn = 'Yellow'; Error = 'Red' }
    Write-Host "$(Get-Icon $Level) $Message" -ForegroundColor $colors[$Level]
    Add-LogLine ("{0} {1,-5} {2}" -f (Get-Date -Format 'HH:mm:ss'), $Level.ToUpper(), $Message)
}

function Format-Duration([TimeSpan]$Elapsed) {
    if ($Elapsed.TotalSeconds -lt 1) { '{0}ms' -f [int]$Elapsed.TotalMilliseconds }
    elseif ($Elapsed.TotalMinutes -lt 1) { '{0:N1}s' -f $Elapsed.TotalSeconds }
    else { '{0}m {1}s' -f [int][math]::Floor($Elapsed.TotalMinutes), $Elapsed.Seconds }
}

function Format-RelativeTime([TimeSpan]$Span) {
    $s = [math]::Abs($Span.TotalSeconds)
    $text = if ($s -lt 60) { '{0}s' -f [int]$s }
    elseif ($s -lt 3600) { '{0}m {1}s' -f [int][math]::Floor($s / 60), ([int]$s % 60) }
    elseif ($s -lt 86400) { '{0}h {1}m' -f [int][math]::Floor($s / 3600), ([int][math]::Floor($s / 60) % 60) }
    else { '{0}d {1}h' -f [int][math]::Floor($s / 86400), ([int][math]::Floor($s / 3600) % 24) }
    if ($Span.TotalSeconds -ge 0) { "en $text" } else { "hace $text" }
}
