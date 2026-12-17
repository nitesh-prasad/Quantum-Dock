# Quantum Dock 2 - "Add app..." file picker.
# Prints three lines for Dock.lua:
#   1. the chosen file
#   2. the shortcut's target, or "-" when it isn't a shortcut
#   3. a display name for the dock label
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms

$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false }
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Title = 'Quantum Dock 2 - add an app'
$dialog.Filter = 'Programs and shortcuts|*.exe;*.lnk;*.url;*.bat;*.cmd;*.appref-ms|All files|*.*'
$dialog.InitialDirectory = Join-Path ([Environment]::GetFolderPath('CommonStartMenu')) 'Programs'
$dialog.DereferenceLinks = $false

if ($dialog.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }

$path = $dialog.FileName
$target = '-'
$name = [System.IO.Path]::GetFileNameWithoutExtension($path)

if ($path -like '*.lnk') {
    try {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
        if ($shortcut.TargetPath) { $target = $shortcut.TargetPath }
    } catch { }
} elseif ($path -like '*.exe') {
    $target = $path
    try {
        $description = (Get-Item -LiteralPath $path).VersionInfo.FileDescription
        if ($description -and $description.Trim()) { $name = $description.Trim() }
    } catch { }
}

Write-Output $path
Write-Output $target
Write-Output $name
