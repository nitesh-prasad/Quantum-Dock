# Quantum Dock 2 - one-time update of the app list: entries that open a shortcut file (for
# example on the desktop) are changed to open what the shortcut points to, so deleting the
# shortcut no longer breaks the dock. See Shortcut.ps1. Prints how many entries changed.
param([Parameter(Mandatory = $true)][string]$AppsFile)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'Shortcut.ps1')

if (-not (Test-Path -LiteralPath $AppsFile)) { Write-Output 0; exit }
$bytes = [System.IO.File]::ReadAllBytes($AppsFile)
$utf16 = $bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE
$enc = if ($utf16) { New-Object System.Text.UnicodeEncoding($false, $true) } else { New-Object System.Text.UTF8Encoding($false) }
$text = if ($utf16) { [System.Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2) } else { [System.Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) }
$lines = [System.Collections.Generic.List[string]]($text -split "`r?`n")

# Section start indexes, and the keys each section has.
$changed = 0
$i = 0
while ($i -lt $lines.Count) {
    if ($lines[$i] -notmatch '^\s*\[.+\]\s*$') { $i++; continue }
    $start = $i; $end = $i + 1
    while ($end -lt $lines.Count -and $lines[$end] -notmatch '^\s*\[.+\]\s*$') { $end++ }
    $pathIdx = -1; $hasArgs = $false; $hasProc = $false
    for ($j = $start + 1; $j -lt $end; $j++) {
        if ($lines[$j] -match '^\s*Path\s*=') { $pathIdx = $j }
        elseif ($lines[$j] -match '^\s*Args\s*=\s*\S') { $hasArgs = $true }
        elseif ($lines[$j] -match '^\s*Process\s*=\s*\S') { $hasProc = $true }
    }
    if ($pathIdx -ge 0) {
        $raw = ($lines[$pathIdx] -replace '^\s*Path\s*=\s*', '').Trim()
        $file = [Environment]::ExpandEnvironmentVariables($raw)
        if ($file -match '\.(lnk|url|appref-ms)$' -and [System.IO.Path]::IsPathRooted($file) -and (Test-Path -LiteralPath $file)) {
            $r = Resolve-QDShortcut $file
            if ($r.Path -ne $file) {
                $lines[$pathIdx] = "Path=$($r.Path)"
                $insert = @()
                if ($r.Args -and -not $hasArgs) { $insert += "Args=$($r.Args)" }
                if ($r.Process -and -not $hasProc) { $insert += "Process=$($r.Process)" }
                if ($insert.Count) { $lines.InsertRange($pathIdx + 1, [string[]]$insert); $end += $insert.Count }
                $changed++
            }
        }
    }
    $i = $end
}

if ($changed -gt 0) {
    $out = $lines -join "`r`n"
    [byte[]]$data = @($enc.GetPreamble()) + @($enc.GetBytes($out))
    [System.IO.File]::WriteAllBytes($AppsFile, $data)
}
Write-Output $changed
