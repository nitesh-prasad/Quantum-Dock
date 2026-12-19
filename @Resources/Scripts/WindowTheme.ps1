# Quantum Dock 2 - look shared by the skin's own windows (Manage apps, colour picker):
# a dark title bar matching the window and the Quantum Dock icon instead of PowerShell's.

if (-not ('QD.Dwm' -as [type])) {
    Add-Type -Namespace QD -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);'
}

function Set-QDWindowTheme($window, [string]$resources) {
    try {
        $iconPath = Join-Path $resources 'Images\System\quantum-dock.ico'
        if (Test-Path -LiteralPath $iconPath) { $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $iconPath)) }
    } catch { }
    # Windows draws the title bar light unless asked. Windows 11 also takes the exact
    # background and text colours; older Windows 10 builds just ignore what they lack.
    $window.Add_SourceInitialized({
        param($sender)
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $sender).Handle
        $on = 1
        if ([QD.Dwm]::DwmSetWindowAttribute($hwnd, 20, [ref]$on, 4) -ne 0) {   # DWMWA_USE_IMMERSIVE_DARK_MODE
            [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 19, [ref]$on, 4)      # same, Windows 10 before 20H1
        }
        $caption = 0x00271C1F                                                   # #1F1C27 as 0x00BBGGRR
        [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 35, [ref]$caption, 4)     # DWMWA_CAPTION_COLOR
        $text = 0x00F7F0F2                                                      # #F2F0F7
        [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 36, [ref]$text, 4)        # DWMWA_TEXT_COLOR
    })
}
