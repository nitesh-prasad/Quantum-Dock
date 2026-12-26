<#
  Quantum Dock 2 - "Now playing" helper.

  Runs hidden in the background while Now playing is turned on. It reads the song that
  Windows shows in its media controls (Spotify, browsers, Apple Music, VLC and most other
  players) and writes it to <Dir>\state.txt for the dock to read:

      title, artist, status (playing / paused / none), pos and dur (seconds),
      prev and next (1 when the player allows that button),
      t (time written, Unix seconds), art (album art PNG)

  The dock asks for play/pause, next and previous by writing the word to <Dir>\cmd.txt.
  The dock writes <Dir>\alive.txt every few seconds; when that stops (the dock was closed,
  Now playing was turned off, or Rainmeter quit) this helper exits by itself.

  It also keeps the small window that draws the progress wave or the visualizer
  (<Root>\NowPlaying) stacked just above the dock. Clicking the dock brings the dock's
  window forward; without this the dock would then cover it and the wave or bars would
  look faded through the dock's background.

  With -Windows 1 it also writes <Dir>\windows.txt every second: the programs (process
  names) that have a window open, as the taskbar shows them. The dock uses it for the
  running dots, so an app that keeps running in the background after its window is closed
  (Chrome, Spotify, Discord...) loses its dot. Apps whose program the dock cannot tell from
  their path are listed by the dock in <Dir>\watch.txt, one path per line: Store apps (a
  shortcut or shell:AppsFolder path) and launchers. The helper adds "=<path>" to windows.txt
  while one of them has a window open. With -Media 0 the song is not read: the
  helper then only does this.
#>
param([Parameter(Mandatory = $true)][string]$Dir, [string]$Root = '', [int]$Media = 1, [int]$Windows = 0)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

# Only one helper at a time. A helper from before a skin refresh may still be closing, so wait a little.
$mutex = New-Object System.Threading.Mutex($false, 'Local\QuantumDock2-NowPlaying')
try { if (-not $mutex.WaitOne(4000)) { exit } } catch [System.Threading.AbandonedMutexException] { }

Add-Type -AssemblyName System.Drawing
if ($Media) {
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]

$asTaskGeneric = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Wait-WinRT($op, [Type]$type) {
    $task = $asTaskGeneric.MakeGenericMethod($type).Invoke($null, @($op))
    if (-not $task.Wait(3000)) { return $null }
    $task.Result
}

$asStreamForRead = [System.IO.WindowsRuntimeStreamExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsStreamForRead' -and $_.GetParameters().Count -eq 1
} | Select-Object -First 1

$mgrType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]
$manager = Wait-WinRT ($mgrType::RequestAsync()) $mgrType
$propsType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]
$streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType]
}

$statePath = Join-Path $Dir 'state.txt'
$windowsPath = Join-Path $Dir 'windows.txt'
$cmdPath = Join-Path $Dir 'cmd.txt'
$watchPath = Join-Path $Dir 'watch.txt'
$alivePath = Join-Path $Dir 'alive.txt'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Get-UnixTime { [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
$inv = [Globalization.CultureInfo]::InvariantCulture

function Get-Session {
    $s = $manager.GetCurrentSession()
    if ($s) { return $s }
    # No "current" session: take any that is playing, then any at all.
    $all = @($manager.GetSessions())
    $playing = $all | Where-Object { $_.GetPlaybackInfo().PlaybackStatus -eq 'Playing' } | Select-Object -First 1
    if ($playing) { return $playing }
    $all | Select-Object -First 1
}

# Saves the album art as a square PNG and returns its path.
$artCounter = 0
function Save-Art($thumb) {
    if (-not $thumb) { return $null }
    $ras = Wait-WinRT ($thumb.OpenReadAsync()) $streamType
    if (-not $ras) { return $null }
    # Called through reflection: PowerShell loses the stream's type and cannot pick the overload itself.
    $net = $asStreamForRead.Invoke($null, @($ras))
    $mem = New-Object System.IO.MemoryStream
    $net.CopyTo($mem); $net.Dispose()
    if ($mem.Length -eq 0) { return $null }
    $mem.Position = 0
    $src = [System.Drawing.Image]::FromStream($mem)
    try {
        # Crop to the middle square (video thumbnails are wide), at most 256 px.
        $side = [Math]::Min($src.Width, $src.Height)
        $out = [Math]::Min($side, 256)
        $sx = [int](($src.Width - $side) / 2); $sy = [int](($src.Height - $side) / 2)
        $bmp = New-Object System.Drawing.Bitmap($out, $out)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.DrawImage($src, (New-Object System.Drawing.Rectangle(0, 0, $out, $out)), (New-Object System.Drawing.Rectangle($sx, $sy, $side, $side)), 'Pixel')
        $g.Dispose()

        # A new file name each time, so Rainmeter never shows a cached older picture.
        $script:artCounter = ($script:artCounter + 1) % 4
        $path = Join-Path $Dir ("art{0}.png" -f $script:artCounter)
        $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        return $path
    } finally { $src.Dispose(); $mem.Dispose() }
}

# Turns the dock's watch.txt into rules for TaskbarApps: "pkg|<family>|<path>" for a Store
# app, "dir|<folder>|<path>" for a launcher, whose real program is in the same folder.
function Get-WatchRules([string[]]$paths) {
    $broad = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:SystemRoot, "$env:SystemRoot\System32",
        $env:LOCALAPPDATA, "$env:LOCALAPPDATA\Programs", $env:APPDATA, $env:USERPROFILE,
        [Environment]::GetFolderPath('Desktop'), "$env:USERPROFILE\Downloads") | Where-Object { $_ }
    foreach ($p in $paths) {
        try {
            if ($p -like '*.exe') {
                $folder = [IO.Path]::GetDirectoryName($p)
                if ($folder -and [IO.Path]::GetPathRoot($p).TrimEnd('\') -ne $folder.TrimEnd('\') -and $broad -notcontains $folder) { "dir|$folder\|$p" }
                continue
            }
            $id = $p -replace '^shell:appsfolder\\', ''
            if ($p -like '*.lnk') {
                $folder = (New-Object -ComObject Shell.Application).NameSpace([IO.Path]::GetDirectoryName($p))
                $id = $folder.ParseName([IO.Path]::GetFileName($p)).ExtendedProperty('System.Link.TargetParsingPath')
            }
            if ($id -match '^([^\\/!|]+_[a-z0-9]{13})!') { "pkg|$($Matches[1])|$p" }
        } catch { }
    }
}

# Window stacking (see above).
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class QDStack {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int ht, uint f);
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int size);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, uint flags, System.Text.StringBuilder s, ref int size);
    static string PathOf(uint pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);                                     // query limited information
        if (h == IntPtr.Zero) return "";
        try {
            var sb = new System.Text.StringBuilder(1024); int size = sb.Capacity;
            return QueryFullProcessImageName(h, 0, sb, ref size) ? sb.ToString() : "";
        } finally { CloseHandle(h); }
    }
    // Is a program at this path part of the Store app with this family name (Name_publisher)?
    // Its folder is ...\WindowsApps\Name_version_arch_resource_publisher\...
    static bool InPackage(string path, string family) {
        int cut = family.LastIndexOf('_');
        foreach (string part in path.Split('\\'))
            if (part.StartsWith(family.Substring(0, cut + 1), StringComparison.OrdinalIgnoreCase)
                && part.EndsWith(family.Substring(cut), StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }
    // Programs with a window in the last look: process id -> name, path.
    static System.Collections.Generic.Dictionary<uint, string[]> known = new System.Collections.Generic.Dictionary<uint, string[]>();
    // Process names (lower case, no ".exe") that have a window the taskbar would show:
    // visible, not owned by another window, not a tool window, not cloaked, with a title.
    // Adds "=<path>" for each rule (see Get-WatchRules) that one of those programs matches.
    public static string TaskbarApps(string[] rules) {
        var found = new System.Collections.Generic.SortedSet<string>();
        var now = new System.Collections.Generic.Dictionary<uint, string[]>();
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero) return true;     // GW_OWNER
            int ex = GetWindowLong(h, -20);
            if ((ex & 0x80) != 0 && (ex & 0x40000) == 0) return true;                   // tool window, not app window
            int cloaked; if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            if (GetWindowTextLength(h) == 0) return true;
            uint pid; GetWindowThreadProcessId(h, out pid);
            string[] p = Look(pid, now);
            if (p[0] == "applicationframehost") {                                       // frame around a Store app's own window
                EnumChildWindows(h, (c, m) => {
                    uint cp; GetWindowThreadProcessId(c, out cp);
                    if (cp != pid) found.Add(Look(cp, now)[0]);
                    return true;
                }, IntPtr.Zero);
            }
            found.Add(p[0]);
            return true;
        }, IntPtr.Zero);
        found.Remove("");
        known = now;                                                                    // forgets closed programs: Windows reuses their ids
        foreach (string rule in rules) {
            string[] r = rule.Split(new[] { '|' }, 3);
            foreach (string[] p in now.Values)
                if (r[0] == "pkg" ? InPackage(p[1], r[1]) : p[1].StartsWith(r[1], StringComparison.OrdinalIgnoreCase)) { found.Add("=" + r[2]); break; }
        }
        return string.Join("\r\n", found);
    }
    static string[] Look(uint pid, System.Collections.Generic.Dictionary<uint, string[]> now) {
        string[] p;
        if (now.TryGetValue(pid, out p)) return p;
        if (!known.TryGetValue(pid, out p)) {
            string n = "";
            try { n = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName.ToLowerInvariant(); } catch { }
            p = new[] { n, PathOf(pid) };
        }
        now[pid] = p;
        return p;
    }
    static IntPtr dock, over;
    static void Find(string root) {
        const string cls = "RainmeterMeterWindow";
        dock = FindWindow(cls, root + "\\Taskbar.ini");
        over = FindWindow(cls, root + "\\NowPlaying\\Bars.ini");
        if (over == IntPtr.Zero) over = FindWindow(cls, root + "\\NowPlaying\\Wave.ini");
    }
    // Puts the wave/visualizer window directly above the dock when something else got
    // between them or the dock went above it. Never activates or moves it.
    public static void Fix(string root) {
        if (!IsWindow(dock) || !IsWindow(over)) Find(root);
        if (dock == IntPtr.Zero || over == IntPtr.Zero || !IsWindowVisible(over)) return;
        IntPtr above = GetWindow(dock, 3);                  // GW_HWNDPREV: the window just above the dock
        if (above == over) return;
        bool topmost = (GetWindowLong(dock, -20) & 8) != 0; // WS_EX_TOPMOST
        if (above == IntPtr.Zero) above = topmost ? new IntPtr(-1) : IntPtr.Zero;   // HWND_TOPMOST / HWND_TOP
        SetWindowPos(over, above, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0200);  // no size, move, activate, owner order
    }
}
'@

$last = ''; $lastWrite = 0; $songKey = $null; $art = $null
$lastWin = $null; $lastWinWrite = 0; $nextWin = [DateTime]::MinValue
$started = Get-Date
$watchText = $null; [string[]]$rules = @()
$nextPoll = [DateTime]::MinValue
while ($true) {
    $now = Get-Date

    # The dock stopped saying it is alive: exit.
    # (The first time ever, this script has only just made the folder, so give the dock a moment.)
    $seen = if (Test-Path $alivePath) { (Get-Item $alivePath).LastWriteTime } else { $started }
    if (($now - $seen).TotalSeconds -gt 20) { break }

    # Commands from the dock.
    $cmd = $null
    if (Test-Path $cmdPath) {
        try { $cmd = ([IO.File]::ReadAllText($cmdPath)).Trim(); Remove-Item $cmdPath -Force } catch { $cmd = $null }
    }
    if ($cmd -and $Media) {
        try {
            $s = Get-Session
            if ($s) {
                $op = switch ($cmd) {
                    'playpause' { $s.TryTogglePlayPauseAsync() }
                    'next' { $s.TrySkipNextAsync() }
                    'previous' { $s.TrySkipPreviousAsync() }
                }
                if ($op) { $null = Wait-WinRT $op ([bool]) }
                Start-Sleep -Milliseconds 250
            }
        } catch { }
        $nextPoll = [DateTime]::MinValue
    }

    if ($Windows -and $now -ge $nextWin) {
        $nextWin = $now.AddSeconds(1)
        try {
            $text = if (Test-Path $watchPath) { [IO.File]::ReadAllText($watchPath, $utf8) } else { '' }
            if ($text -ne $watchText) { $watchText = $text; $rules = @(Get-WatchRules @($text -split "`r?`n" | Where-Object { $_ })) }
            $apps = [QDStack]::TaskbarApps($rules); $t = Get-UnixTime
            if ($apps -ne $lastWin -or ($t - $lastWinWrite) -ge 4) {
                [IO.File]::WriteAllText($windowsPath, "t=$t`r`n$apps`r`n", $utf8); $lastWin = $apps; $lastWinWrite = $t
            }
        } catch { }
    }

    if ($Media -and $now -ge $nextPoll) {
        $nextPoll = $now.AddSeconds(1)
        $title = ''; $artist = ''; $status = 'none'; $pos = 0; $dur = 0; $canPrev = 1; $canNext = 1
        try {
            $s = Get-Session
            if ($s) {
                $info = $s.GetPlaybackInfo()
                $canPrev = [int]$info.Controls.IsPreviousEnabled
                $canNext = [int]$info.Controls.IsNextEnabled
                $status = if ($info.PlaybackStatus -eq 'Playing') { 'playing' } elseif ($info.PlaybackStatus -eq 'Paused') { 'paused' } else { 'none' }
                $props = Wait-WinRT ($s.TryGetMediaPropertiesAsync()) $propsType
                if ($props) {
                    $title = $props.Title; $artist = $props.Artist
                    if (-not $artist) { $artist = $props.AlbumArtist }
                    $key = "$title|$artist|$($props.AlbumTitle)"
                    if ($key -ne $songKey) {
                        $songKey = $key
                        $art = $null
                        try { $art = Save-Art $props.Thumbnail } catch { $art = $null }
                    } elseif (-not $art -and $props.Thumbnail) {
                        # Some players add the picture a moment after the song starts.
                        try { $art = Save-Art $props.Thumbnail } catch { $art = $null }
                    }
                }
                $tl = $s.GetTimelineProperties()
                $dur = [Math]::Max(0, ($tl.EndTime - $tl.StartTime).TotalSeconds)
                $pos = ($tl.Position - $tl.StartTime).TotalSeconds
                if ($status -eq 'playing' -and $tl.LastUpdatedTime.Year -gt 2000) {
                    $pos += ([DateTimeOffset]::Now - $tl.LastUpdatedTime).TotalSeconds
                }
                if ($dur -gt 0) { $pos = [Math]::Min([Math]::Max(0, $pos), $dur) } else { $pos = 0 }
            }
        } catch { $status = 'none' }
        if (-not $title) { $status = 'none' }

        $lines = @(
            "status=$status"
            "title=$($title -replace '[\r\n]', ' ')"
            "artist=$($artist -replace '[\r\n]', ' ')"
            "art=$art"
            [string]::Format($inv, 'dur={0:0}', $dur)
            "prev=$canPrev"
            "next=$canNext"
        )
        $body = $lines -join "`r`n"
        $t = Get-UnixTime
        # Write when something changed, and every few seconds anyway to keep the position exact.
        if ($body -ne $last -or ($t - $lastWrite) -ge 4) {
            $full = $body + "`r`n" + [string]::Format($inv, 'pos={0:0.0}', $pos) + "`r`nt=$t`r`n"
            try { [IO.File]::WriteAllText($statePath, $full, $utf8); $last = $body; $lastWrite = $t } catch { }
        }
    }
    if ($Root) { try { [QDStack]::Fix($Root) } catch { } }
    Start-Sleep -Milliseconds 150
}
$mutex.ReleaseMutex()
