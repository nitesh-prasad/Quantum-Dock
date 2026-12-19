# Quantum Dock 2 - shortcut handling, shared by PickApp.ps1, EditApps.ps1 and FixShortcuts.ps1.
#
# An app added from a shortcut (for example one on the desktop) must keep working when that
# shortcut is deleted. So instead of the shortcut, the dock stores what it points to: the
# program and its options. Shortcuts that do not point to a file (Store apps, web links,
# ClickOnce apps) are copied to the dock's own folder next to the app list, and the dock
# uses that copy.

function Get-QDShortcutDir {
    Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Rainmeter\QuantumDock2-Shortcuts'
}

# Returns @{ Path; Args; Process } for a chosen file. For anything that is not a shortcut,
# Path is the file itself.
function Resolve-QDShortcut([string]$file) {
    $r = @{ Path = $file; Args = ''; Process = '' }
    $ext = [System.IO.Path]::GetExtension($file).ToLowerInvariant()
    if ($ext -eq '.exe') { $r.Process = [System.IO.Path]::GetFileName($file) }
    if ($ext -ne '.lnk' -and $ext -ne '.url' -and $ext -ne '.appref-ms') { return $r }

    if ($ext -eq '.lnk') {
        try {
            $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($file)
            $target = $sc.TargetPath
            if ($target -and (Test-Path -LiteralPath $target)) {
                $r.Path = $target
                $r.Args = ($sc.Arguments -replace '[\r\n]', ' ').Trim()
                if ($target -like '*.exe') { $r.Process = [System.IO.Path]::GetFileName($target) }
                return $r
            }
        } catch { }
    }

    # No file to point to: keep a private copy of the shortcut.
    $dir = Get-QDShortcutDir
    $full = [System.IO.Path]::GetFullPath($file)
    if ($full.StartsWith($dir + '\', [StringComparison]::OrdinalIgnoreCase)) { return $r }
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $name = [System.IO.Path]::GetFileNameWithoutExtension($file)
        $dest = Join-Path $dir ($name + $ext)
        $n = 2
        while ((Test-Path -LiteralPath $dest) -and
               ((Get-FileHash -LiteralPath $dest).Hash -ne (Get-FileHash -LiteralPath $file).Hash)) {
            $dest = Join-Path $dir ("$name ($n)$ext"); $n++
        }
        Copy-Item -LiteralPath $file -Destination $dest -Force
        $r.Path = $dest
    } catch { }
    return $r
}
