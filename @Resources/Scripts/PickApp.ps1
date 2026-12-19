# Quantum Dock 2 - "Add app..." file picker.
# Prints four lines for Dock.lua:
#   1. what the dock should open: for a shortcut, the program it points to (see Shortcut.ps1),
#      so deleting the shortcut later does not break the dock
#   2. the process name for the running dot, or "-"
#   3. a display name for the dock label
#   4. extra arguments taken from the shortcut, or "-"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $PSScriptRoot 'Shortcut.ps1')

$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false }
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Title = 'Quantum Dock 2 - add an app'
$dialog.Filter = 'Programs and shortcuts|*.exe;*.lnk;*.url;*.bat;*.cmd;*.appref-ms|All files|*.*'
$dialog.InitialDirectory = Join-Path ([Environment]::GetFolderPath('CommonStartMenu')) 'Programs'
$dialog.DereferenceLinks = $false

if ($dialog.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }

$chosen = $dialog.FileName
# A shortcut keeps its own name (e.g. "Blender 5.2"); a program uses its description.
$name = [System.IO.Path]::GetFileNameWithoutExtension($chosen)
if ($chosen -like '*.exe') {
    try {
        $description = (Get-Item -LiteralPath $chosen).VersionInfo.FileDescription
        if ($description -and $description.Trim()) { $name = $description.Trim() }
    } catch { }
}
$r = Resolve-QDShortcut $chosen

Write-Output $r.Path
Write-Output $(if ($r.Process) { $r.Process } else { '-' })
Write-Output $name
Write-Output $(if ($r.Args) { $r.Args } else { '-' })
