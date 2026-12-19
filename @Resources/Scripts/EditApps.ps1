# Quantum Dock 2 - "Manage apps" window.
# A visual editor for the dock's app list: reorder, add, remove and rename apps and change their icons.
# Prints "saved" when the list was saved, so the dock knows to refresh.
param([string]$AppsFile)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms

$Resources = Split-Path -Parent $PSScriptRoot          # ...\@Resources
if (-not $AppsFile) { $AppsFile = Join-Path $Resources 'Apps.ini' }
$ImagesDir = Join-Path $Resources 'Images'
$FallbackIcon = Join-Path $ImagesDir 'System\app.png'

# ---------------------------------------------------------------------------
# Icons of programs, shortcuts, folders and shell locations, at full quality.
# ---------------------------------------------------------------------------
if (-not ('QDItem' -as [type])) {
Add-Type -ReferencedAssemblies PresentationCore, WindowsBase, System.Xaml -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;

public class QDItem : System.ComponentModel.INotifyPropertyChanged {
    public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
    void Set<T>(ref T field, T value, string name) {
        field = value;
        if (PropertyChanged != null) PropertyChanged(this, new System.ComponentModel.PropertyChangedEventArgs(name));
    }
    string _section, _type, _name, _path, _args, _icon, _process, _label, _sub;
    ImageSource _preview;
    public string Section { get { return _section; } set { Set(ref _section, value, "Section"); } }
    public string Type { get { return _type; } set { Set(ref _type, value, "Type"); } }
    public string Name { get { return _name; } set { Set(ref _name, value, "Name"); } }
    public string Path { get { return _path; } set { Set(ref _path, value, "Path"); } }
    public string Args { get { return _args; } set { Set(ref _args, value, "Args"); } }
    public string Icon { get { return _icon; } set { Set(ref _icon, value, "Icon"); } }
    public string Process { get { return _process; } set { Set(ref _process, value, "Process"); } }
    public string Label { get { return _label; } set { Set(ref _label, value, "Label"); } }
    public string Sub { get { return _sub; } set { Set(ref _sub, value, "Sub"); } }
    public ImageSource Preview { get { return _preview; } set { Set(ref _preview, value, "Preview"); } }
    public System.Collections.Specialized.OrderedDictionary Extra = new System.Collections.Specialized.OrderedDictionary();
}

public static class QDShellIcon {
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm); }

    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; }
    [StructLayout(LayoutKind.Sequential)] struct BITMAP {
        public int bmType, bmWidth, bmHeight, bmWidthBytes;
        public ushort bmPlanes, bmBitsPixel;
        public IntPtr bmBits;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr pbc,
        [MarshalAs(UnmanagedType.LPStruct)] Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory ppv);
    [DllImport("gdi32.dll")] static extern int GetObject(IntPtr h, int c, ref BITMAP b);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);

    public static BitmapSource Get(string path, int size) {
        IntPtr hbm = IntPtr.Zero;
        try {
            IShellItemImageFactory f;
            SHCreateItemFromParsingName(path, IntPtr.Zero, typeof(IShellItemImageFactory).GUID, out f);
            // 0x4 = icon only (no thumbnails), 0x1 = a bigger size is fine
            if (f.GetImage(new SIZE { cx = size, cy = size }, 0x5, out hbm) != 0 || hbm == IntPtr.Zero) return null;
            BITMAP bm = new BITMAP();
            GetObject(hbm, Marshal.SizeOf(bm), ref bm);
            if (bm.bmBits == IntPtr.Zero || bm.bmBitsPixel != 32) return null;
            int h = Math.Abs(bm.bmHeight), stride = bm.bmWidthBytes;
            byte[] raw = new byte[stride * h];
            Marshal.Copy(bm.bmBits, raw, 0, raw.Length);
            byte[] px = raw;
            if (bm.bmHeight > 0) {               // bottom-up DIB: flip rows
                px = new byte[raw.Length];
                for (int y = 0; y < h; y++) Buffer.BlockCopy(raw, (h - 1 - y) * stride, px, y * stride, stride);
            }
            BitmapSource src = BitmapSource.Create(bm.bmWidth, h, 96, 96, PixelFormats.Pbgra32, null, px, stride);
            src.Freeze();
            return src;
        } catch { return null; }
        finally { if (hbm != IntPtr.Zero) DeleteObject(hbm); }
    }
}
'@
}

function Expand-QDPath([string]$p) {
    if (-not $p) { return $p }
    return [regex]::Replace($p, '%([\w\(\)]+)%', { param($m) $v = [Environment]::GetEnvironmentVariable($m.Groups[1].Value); if ($v) { $v } else { $m.Value } })
}

function Resolve-QDImagePath([string]$icon) {
    if (-not $icon) { return $null }
    $p = $icon -replace '^#@#', ($Resources + '\')
    return (Expand-QDPath $p)
}

function Get-QDImage([string]$file, [int]$px = 64) {
    try {
        if (-not $file -or -not (Test-Path -LiteralPath $file)) { return $null }
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = 'OnLoad'
        $bmp.DecodePixelWidth = $px
        $bmp.UriSource = New-Object System.Uri($file)
        $bmp.EndInit()
        $bmp.Freeze()
        return $bmp
    } catch { return $null }
}

function Get-QDPreview($item, [int]$px = 64) {
    if ($item.Type -eq 'Separator') { return $null }
    if ($item.Icon) {
        $img = Get-QDImage (Resolve-QDImagePath $item.Icon) $px
        if ($img) { return $img }
    }
    $path = Expand-QDPath $item.Path
    if ($path -and $path -notmatch '^[a-z][a-z0-9+.-]*://' -and $path -notmatch '^ms-[a-z-]+:') {
        $parse = $path
        if ($parse -match '^shell:::') { $parse = $parse -replace '^shell:', '' }
        $img = [QDShellIcon]::Get($parse, $px)
        if ($img) { return $img }
    }
    return (Get-QDImage $FallbackIcon $px)
}

# ---------------------------------------------------------------------------
# Reading and writing Apps.ini
# ---------------------------------------------------------------------------
$script:Header = @()
function Read-QDApps {
    $items = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    $script:Header = @()
    if (-not (Test-Path -LiteralPath $AppsFile)) { return ,$items }
    $lines = [System.IO.File]::ReadAllLines($AppsFile)   # detects UTF-8/UTF-16 BOMs
    $cur = $null; $inHeader = $true
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t -match '^\[(.+)\]$') {
            $inHeader = $false
            $cur = [ordered]@{ Section = $Matches[1]; Keys = [ordered]@{} }
            $items.Add($cur) | Out-Null
            continue
        }
        if ($inHeader) { $script:Header += $line; continue }
        if ($cur -and $t -and -not $t.StartsWith(';') -and $t -match '^([^=]+?)\s*=\s*(.*)$') {
            $cur.Keys[$Matches[1].Trim()] = $Matches[2]
        }
    }
    $out = New-Object System.Collections.ObjectModel.ObservableCollection[object]
    foreach ($e in $items) {
        $k = $e.Keys
        $get = { param($n) foreach ($key in $k.Keys) { if ($key -ieq $n) { return $k[$key] } }; return '' }
        $type = if ((& $get 'Type') -ieq 'Separator') { 'Separator' } else { 'App' }
        $extra = [ordered]@{}
        foreach ($key in $k.Keys) { if ($key -notin @('Type', 'Name', 'Path', 'Args', 'Icon', 'Process')) { $extra[$key] = $k[$key] } }
        $out.Add((New-QDItem $e.Section $type (& $get 'Name') (& $get 'Path') (& $get 'Args') (& $get 'Icon') (& $get 'Process') $extra)) | Out-Null
    }
    return ,$out
}

function New-QDItem($section, $type, $name, $path, $args_, $icon, $process, $extra) {
    $it = New-Object QDItem
    $it.Section = $section; $it.Type = $type; $it.Name = $name; $it.Path = $path; $it.Args = $args_
    $it.Icon = $icon; $it.Process = $process
    if ($extra) { foreach ($k in $extra.Keys) { $it.Extra[$k] = $extra[$k] } }
    Update-QDItemDisplay $it
    return $it
}

function Update-QDItemDisplay($it) {
    if ($it.Type -eq 'Separator') {
        $it.Label = 'Divider'; $it.Sub = ''; $it.Preview = $null
    } else {
        $it.Label = if ($it.Name) { $it.Name } else { '(no name)' }
        $it.Sub = $it.Path
        $img = Get-QDPreview $it 64
        $it.Preview = if ($img) { [System.Windows.Media.ImageSource]$img.psobject.BaseObject } else { $null }
    }
}

function Save-QDApps($items) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($h in $script:Header) { [void]$sb.AppendLine($h) }
    $used = @{}
    foreach ($it in $items) {
        $sec = $it.Section
        if (-not $sec -or $used.ContainsKey($sec.ToLower())) {
            $base = if ($it.Type -eq 'Separator') { 'Divider' } else { 'App' }
            $n = 1; do { $sec = "$base$n"; $n++ } while ($used.ContainsKey($sec.ToLower()))
            $it.Section = $sec
        }
        $used[$sec.ToLower()] = $true
        [void]$sb.AppendLine("[$sec]")
        if ($it.Type -eq 'Separator') {
            [void]$sb.AppendLine('Type=Separator')
        } else {
            if ($it.Name)    { [void]$sb.AppendLine("Name=$($it.Name)") }
            [void]$sb.AppendLine("Path=$($it.Path)")
            if ($it.Args)    { [void]$sb.AppendLine("Args=$($it.Args)") }
            if ($it.Icon)    { [void]$sb.AppendLine("Icon=$($it.Icon)") }
            if ($it.Process) { [void]$sb.AppendLine("Process=$($it.Process)") }
        }
        if ($it.Extra) { foreach ($k in $it.Extra.Keys) { [void]$sb.AppendLine("$k=$($it.Extra[$k])") } }
        [void]$sb.AppendLine('')
    }
    [System.IO.File]::WriteAllText($AppsFile, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
}

# Turns a chosen file into a new app entry. A shortcut is replaced by what it points to
# (Shortcut.ps1), so deleting the shortcut later does not break the dock.
. (Join-Path $PSScriptRoot 'Shortcut.ps1')
function New-QDAppFromFile([string]$file) {
    $name = [System.IO.Path]::GetFileNameWithoutExtension($file)
    if ($file -like '*.exe') {
        try {
            $d = (Get-Item -LiteralPath $file).VersionInfo.FileDescription
            if ($d -and $d.Trim()) { $name = $d.Trim() }
        } catch { }
    }
    $r = Resolve-QDShortcut $file
    return (New-QDItem $null 'App' $name $r.Path $r.Args '' $r.Process ([ordered]@{}))
}

# ---------------------------------------------------------------------------
# Window
# ---------------------------------------------------------------------------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Quantum Dock 2 - Manage apps" Width="980" Height="720" MinWidth="800" MinHeight="600"
        WindowStartupLocation="CenterScreen" Background="#1F1C27" Foreground="#F2F0F7"
        FontFamily="Segoe UI" FontSize="13" UseLayoutRounding="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Field" Color="#2D2938"/>
    <SolidColorBrush x:Key="FieldHover" Color="#3A3547"/>
    <SolidColorBrush x:Key="Line" Color="#433D52"/>
    <SolidColorBrush x:Key="Accent" Color="#7C5CFF"/>
    <SolidColorBrush x:Key="Muted" Color="#A29DB0"/>

    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F2F0F7"/>
      <Setter Property="Background" Value="{StaticResource Field}"/>
      <Setter Property="Padding" Value="12,6"/>
      <Setter Property="Margin" Value="0,0,6,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="{StaticResource FieldHover}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource Accent}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Danger" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#B23A48"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#CC4655"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#F2F0F7"/>
      <Setter Property="Background" Value="{StaticResource Field}"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
      <Setter Property="CaretBrush" Value="#F2F0F7"/>
      <Setter Property="SelectionBrush" Value="{StaticResource Accent}"/>
      <Setter Property="Padding" Value="6,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="5">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Caption" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Margin" Value="0,12,0,4"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#2D2938"/>
      <Setter Property="Foreground" Value="#F2F0F7"/>
      <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
    </Style>
  </Window.Resources>

  <Grid Margin="16">
    <Grid.ColumnDefinitions>
      <ColumnDefinition Width="320"/>
      <ColumnDefinition Width="20"/>
      <ColumnDefinition Width="*"/>
    </Grid.ColumnDefinitions>
    <Grid.RowDefinitions>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- App list -->
    <DockPanel Grid.Column="0" Grid.Row="0">
      <TextBlock DockPanel.Dock="Top" Text="Apps on your dock" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,2"/>
      <TextBlock DockPanel.Dock="Top" Text="Drag to reorder. Top of the list = start of the dock." Foreground="{StaticResource Muted}" FontSize="12" Margin="0,0,0,8"/>
      <WrapPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
        <Button x:Name="BtnAdd" Content="+ Add app" Style="{StaticResource Primary}" Margin="0,0,6,6"/>
        <Button x:Name="BtnDivider" Content="+ Divider" Margin="0,0,6,6"/>
        <Button x:Name="BtnUp" Content="&#xE70E;" FontFamily="Segoe MDL2 Assets" ToolTip="Move up" Margin="0,0,6,6"/>
        <Button x:Name="BtnDown" Content="&#xE70D;" FontFamily="Segoe MDL2 Assets" ToolTip="Move down" Margin="0,0,6,6"/>
        <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Danger}" Margin="0,0,6,6"/>
      </WrapPanel>
      <ListBox x:Name="List" Background="#26222F" BorderBrush="{StaticResource Line}" BorderThickness="1"
               Foreground="#F2F0F7" AllowDrop="True" ScrollViewer.HorizontalScrollBarVisibility="Disabled" Padding="4">
        <ListBox.ItemContainerStyle>
          <Style TargetType="ListBoxItem">
            <Setter Property="Padding" Value="6,4"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ListBoxItem">
                  <Border x:Name="bd" Background="Transparent" CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="0,1">
                    <ContentPresenter/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#332E40"/></Trigger>
                    <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#4A3D86"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </ListBox.ItemContainerStyle>
        <ListBox.ItemTemplate>
          <DataTemplate>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="40"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Image Source="{Binding Preview}" Width="30" Height="30" RenderOptions.BitmapScalingMode="HighQuality"/>
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="6,0,0,0">
                <TextBlock Text="{Binding Label}" TextTrimming="CharacterEllipsis"/>
                <TextBlock Text="{Binding Sub}" Foreground="#8F8A9E" FontSize="11" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
            </Grid>
          </DataTemplate>
        </ListBox.ItemTemplate>
      </ListBox>
    </DockPanel>

    <!-- Details -->
    <!-- Everything is a fixed height except the preset gallery, which takes all remaining space. -->
    <DockPanel Grid.Column="2" Grid.Row="0" x:Name="Details" LastChildFill="True">
        <TextBlock x:Name="DetailTitle" DockPanel.Dock="Top" Text="Select an app" FontSize="16" FontWeight="SemiBold"/>
        <TextBlock x:Name="SepNote" DockPanel.Dock="Top" Text="A divider draws a line between groups of icons. Drag it in the list to move it." Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>

        <DockPanel x:Name="AppFields" LastChildFill="True">
          <StackPanel DockPanel.Dock="Top">
          <TextBlock Style="{StaticResource Caption}" Text="Name (shown when hovering)"/>
          <TextBox x:Name="TxtName"/>

          <TextBlock Style="{StaticResource Caption}" Text="Opens (program, shortcut, folder, website or command)"/>
          <DockPanel>
            <Button x:Name="BtnBrowsePath" DockPanel.Dock="Right" Content="Browse..." Margin="6,0,0,0"/>
            <TextBox x:Name="TxtPath"/>
          </DockPanel>

          <Grid Margin="0,0,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
              <TextBlock Style="{StaticResource Caption}" Text="Extra options (optional)"/>
              <TextBox x:Name="TxtArgs"/>
            </StackPanel>
            <StackPanel Grid.Column="2">
              <TextBlock Style="{StaticResource Caption}" Text="Process for the running dot (optional)"/>
              <TextBox x:Name="TxtProcess" ToolTip="For example chrome.exe. Type none to never show a dot."/>
            </StackPanel>
          </Grid>

          <TextBlock Style="{StaticResource Caption}" Text="Icon"/>
          <Border Background="#26222F" CornerRadius="8" Padding="12" BorderBrush="{StaticResource Line}" BorderThickness="1">
            <DockPanel>
              <Border DockPanel.Dock="Left" Width="84" Height="84" Background="#1F1C27" CornerRadius="8" Margin="0,0,14,0">
                <Image x:Name="ImgPreview" Width="64" Height="64" RenderOptions.BitmapScalingMode="HighQuality"/>
              </Border>
              <StackPanel VerticalAlignment="Center">
                <TextBlock x:Name="IconSource" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,0,0,8"/>
                <WrapPanel>
                  <Button x:Name="BtnIconAuto" Content="Use the app's own icon" Margin="0,0,6,6"/>
                  <Button x:Name="BtnIconFile" Content="Choose an image..." Margin="0,0,6,6"/>
                </WrapPanel>
              </StackPanel>
            </DockPanel>
          </Border>

          <TextBlock Style="{StaticResource Caption}" Text="Or pick a preset icon"/>
          </StackPanel>
          <Border Background="#26222F" CornerRadius="8" BorderBrush="{StaticResource Line}" BorderThickness="1" MinHeight="110">
            <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="6">
              <ItemsControl x:Name="Gallery">
                <ItemsControl.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ItemsControl.ItemsPanel>
              </ItemsControl>
            </ScrollViewer>
          </Border>
        </DockPanel>
    </DockPanel>

    <!-- Footer -->
    <DockPanel Grid.Row="1" Grid.ColumnSpan="3" Margin="0,14,0,0" LastChildFill="False">
      <TextBlock x:Name="Status" DockPanel.Dock="Left" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
      <Button x:Name="BtnCancel" DockPanel.Dock="Right" Content="Cancel" Margin="6,0,0,0"/>
      <Button x:Name="BtnSave" DockPanel.Dock="Right" Content="Save and update dock" Style="{StaticResource Primary}" Margin="6,0,0,0"/>
    </DockPanel>
  </Grid>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))

# The Quantum Dock icon in the title bar and taskbar (instead of PowerShell's).
try {
    $iconPath = Join-Path $Resources 'Images\System\quantum-dock.ico'
    if (Test-Path -LiteralPath $iconPath) { $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $iconPath)) }
} catch { }

# Dark title bar to match the window (Windows draws it light unless asked). Windows 11 also
# takes the exact background colour; older Windows 10 builds just ignore what they lack.
Add-Type -Namespace QD -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);'
$window.Add_SourceInitialized({
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $window).Handle
    $on = 1
    if ([QD.Dwm]::DwmSetWindowAttribute($hwnd, 20, [ref]$on, 4) -ne 0) {         # DWMWA_USE_IMMERSIVE_DARK_MODE
        [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 19, [ref]$on, 4)            # same, Windows 10 before 20H1
    }
    $caption = 0x00271C1F                                                         # #1F1C27 as 0x00BBGGRR
    [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 35, [ref]$caption, 4)           # DWMWA_CAPTION_COLOR
    $text = 0x00F7F0F2                                                            # #F2F0F7
    [void][QD.Dwm]::DwmSetWindowAttribute($hwnd, 36, [ref]$text, 4)              # DWMWA_TEXT_COLOR
})
$ui = @{}
$xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
    $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    if ($n) { $ui[$n] = $window.FindName($n) }
}

$script:Items = Read-QDApps
$script:Dirty = $false
$script:Loading = $false
$script:Saved = $false
$ui.List.ItemsSource = $script:Items

function Set-Dirty { $script:Dirty = $true; $ui.Status.Text = 'Unsaved changes' }
function Get-Selected { return $ui.List.SelectedItem }

function Refresh-QDRow($it) {
    Update-QDItemDisplay $it            # the row updates itself through change notification
}

function Show-QDDetails {
    $it = Get-Selected
    $script:Loading = $true
    $hasSel = $null -ne $it
    $ui.BtnRemove.IsEnabled = $hasSel
    $ui.BtnUp.IsEnabled = $hasSel -and $ui.List.SelectedIndex -gt 0
    $ui.BtnDown.IsEnabled = $hasSel -and $ui.List.SelectedIndex -lt $script:Items.Count - 1
    if (-not $hasSel) {
        $ui.DetailTitle.Text = 'Select an app'
        $ui.AppFields.Visibility = 'Collapsed'; $ui.SepNote.Visibility = 'Collapsed'
    } elseif ($it.Type -eq 'Separator') {
        $ui.DetailTitle.Text = 'Divider'
        $ui.AppFields.Visibility = 'Collapsed'; $ui.SepNote.Visibility = 'Visible'
    } else {
        $ui.DetailTitle.Text = $it.Label
        $ui.AppFields.Visibility = 'Visible'; $ui.SepNote.Visibility = 'Collapsed'
        $ui.TxtName.Text = $it.Name
        $ui.TxtPath.Text = $it.Path
        $ui.TxtArgs.Text = $it.Args
        $ui.TxtProcess.Text = $it.Process
        Show-QDIconInfo $it
    }
    $script:Loading = $false
}

function Show-QDIconInfo($it) {
    $img = Get-QDPreview $it 128
    $ui.ImgPreview.Source = if ($img) { [System.Windows.Media.ImageSource]$img.psobject.BaseObject } else { $null }
    if (-not $it.Icon) {
        $ui.IconSource.Text = "Using the app's own icon."
    } elseif ($it.Icon -match '^#@#Images\\') {
        $ui.IconSource.Text = 'Preset: ' + ($it.Icon -replace '^#@#Images\\', '' -replace '\.\w+$', '')
    } else {
        $ui.IconSource.Text = 'Image: ' + $it.Icon
    }
}

function Set-QDIcon([string]$value) {
    $it = Get-Selected
    if (-not $it -or $it.Type -eq 'Separator') { return }
    $it.Icon = $value
    Set-Dirty
    Refresh-QDRow $it
    Show-QDIconInfo $it
}

# Field edits
foreach ($pair in @(@('TxtName', 'Name'), @('TxtPath', 'Path'), @('TxtArgs', 'Args'), @('TxtProcess', 'Process'))) {
    $box = $ui[$pair[0]]
    $box.Tag = $pair[1]          # which property this box edits
    $box.Add_TextChanged({
        if ($script:Loading) { return }
        $it = Get-Selected
        if (-not $it) { return }
        $prop = $this.Tag
        $it.$prop = $this.Text
        Set-Dirty
        if ($prop -eq 'Name') { $it.Label = if ($it.Name) { $it.Name } else { '(no name)' }; $ui.DetailTitle.Text = $it.Label }
        if ($prop -eq 'Path') { $it.Sub = $it.Path }
    })
    # Redraw the list row (and icon, if it comes from the program) once the user leaves the box.
    $box.Add_LostFocus({ $it = Get-Selected; if ($it -and $it.Type -ne 'Separator') { Refresh-QDRow $it; Show-QDIconInfo $it } })
}

$ui.List.Add_SelectionChanged({ if (-not $script:Loading) { Show-QDDetails } })

function Pick-QDFile([string]$title, [string]$filter, [string]$dir) {
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Title = $title; $d.Filter = $filter; $d.DereferenceLinks = $false
    if ($dir -and (Test-Path -LiteralPath $dir)) { $d.InitialDirectory = $dir }
    if ($d.ShowDialog($window)) { return $d.FileName }
    return $null
}
$ProgramFilter = 'Programs and shortcuts|*.exe;*.lnk;*.url;*.bat;*.cmd;*.appref-ms|All files|*.*'
$StartMenu = Join-Path ([Environment]::GetFolderPath('CommonStartMenu')) 'Programs'

$ui.BtnAdd.Add_Click({
    $f = Pick-QDFile 'Add an app to the dock' $ProgramFilter $StartMenu
    if (-not $f) { return }
    $it = New-QDAppFromFile $f
    $at = if ($ui.List.SelectedIndex -ge 0) { $ui.List.SelectedIndex + 1 } else { $script:Items.Count }
    $script:Items.Insert($at, $it)
    $ui.List.SelectedIndex = $at
    $ui.List.ScrollIntoView($it)
    Set-Dirty
})
$ui.BtnDivider.Add_Click({
    $it = New-QDItem $null 'Separator' '' '' '' '' '' ([ordered]@{})
    $at = if ($ui.List.SelectedIndex -ge 0) { $ui.List.SelectedIndex + 1 } else { $script:Items.Count }
    $script:Items.Insert($at, $it)
    $ui.List.SelectedIndex = $at
    Set-Dirty
})
$ui.BtnRemove.Add_Click({
    $i = $ui.List.SelectedIndex
    if ($i -lt 0) { return }
    $script:Items.RemoveAt($i)
    if ($script:Items.Count -gt 0) { $ui.List.SelectedIndex = [Math]::Min($i, $script:Items.Count - 1) }
    Set-Dirty
})
function Move-QDItem([int]$from, [int]$to) {
    if ($from -lt 0 -or $to -lt 0 -or $from -ge $script:Items.Count -or $to -ge $script:Items.Count -or $from -eq $to) { return }
    $script:Items.Move($from, $to)
    $ui.List.SelectedIndex = $to
    Set-Dirty
    Show-QDDetails
}
$ui.BtnUp.Add_Click({ Move-QDItem $ui.List.SelectedIndex ($ui.List.SelectedIndex - 1) })
$ui.BtnDown.Add_Click({ Move-QDItem $ui.List.SelectedIndex ($ui.List.SelectedIndex + 1) })

$ui.BtnBrowsePath.Add_Click({
    $it = Get-Selected
    if (-not $it) { return }
    $f = Pick-QDFile 'Choose what this icon opens' $ProgramFilter $StartMenu
    if (-not $f) { return }
    $new = New-QDAppFromFile $f
    $it.Path = $new.Path
    $it.Args = $new.Args
    if (-not $it.Name) { $it.Name = $new.Name }
    $it.Process = $new.Process
    Set-Dirty
    Refresh-QDRow $it
    Show-QDDetails
})

$ui.BtnIconAuto.Add_Click({ Set-QDIcon '' })
$ui.BtnIconFile.Add_Click({
    $f = Pick-QDFile 'Choose an icon image' 'Images|*.png;*.ico;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff|All files|*.*' ([Environment]::GetFolderPath('MyPictures'))
    if ($f) { Set-QDIcon $f }
})

# Preset gallery
$presets = Get-ChildItem -LiteralPath $ImagesDir -Recurse -File -Include *.png |
    Where-Object { $_.Name -notlike '*_hover.png' } | Sort-Object { $_.Directory.Name }, Name
foreach ($p in $presets) {
    $rel = $p.FullName.Substring($ImagesDir.Length + 1)
    $btn = New-Object System.Windows.Controls.Button
    $btn.Margin = '3'; $btn.Padding = '6'
    $btn.ToolTip = ($rel -replace '\.png$', '' -replace '\\', ' / ')
    $btn.Tag = '#@#Images\' + $rel
    $img = New-Object System.Windows.Controls.Image
    $img.Width = 34; $img.Height = 34
    $g = Get-QDImage $p.FullName 68
    if ($g) { $img.Source = [System.Windows.Media.ImageSource]$g.psobject.BaseObject }
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
    $btn.Content = $img
    $btn.Add_Click({ Set-QDIcon $this.Tag })
    [void]$ui.Gallery.Items.Add($btn)
}

# Drag to reorder
$script:DragStart = $null
$script:DragItem = $null
$ui.List.Add_PreviewMouseLeftButtonDown({
    $script:DragStart = $_.GetPosition($null)
    $src = $_.OriginalSource
    while ($src -and -not ($src -is [System.Windows.Controls.ListBoxItem])) { $src = [System.Windows.Media.VisualTreeHelper]::GetParent($src) }
    $script:DragItem = if ($src) { $src.DataContext } else { $null }
})
$ui.List.Add_PreviewMouseMove({
    if ($_.LeftButton -ne 'Pressed' -or -not $script:DragItem -or -not $script:DragStart) { return }
    $p = $_.GetPosition($null)
    if ([Math]::Abs($p.Y - $script:DragStart.Y) -lt 6 -and [Math]::Abs($p.X - $script:DragStart.X) -lt 6) { return }
    $item = $script:DragItem
    $script:DragStart = $null
    [void][System.Windows.DragDrop]::DoDragDrop($ui.List, $item, 'Move')
})
$ui.List.Add_Drop({
    $item = $script:DragItem
    $script:DragItem = $null
    if (-not $item) { return }
    $target = $_.OriginalSource
    while ($target -and -not ($target -is [System.Windows.Controls.ListBoxItem])) { $target = [System.Windows.Media.VisualTreeHelper]::GetParent($target) }
    $from = $script:Items.IndexOf($item)
    $to = if ($target) { $script:Items.IndexOf($target.DataContext) } else { $script:Items.Count - 1 }
    Move-QDItem $from $to
})

# Save / cancel
$ui.BtnSave.Add_Click({
    $missing = @($script:Items | Where-Object { $_.Type -ne 'Separator' -and -not $_.Path })
    if ($missing.Count -gt 0) {
        [System.Windows.MessageBox]::Show($window, "Some apps don't say what they open yet. Fill in `"Opens`" for: $(($missing | ForEach-Object { $_.Label }) -join ', ')", 'Quantum Dock 2', 'OK', 'Warning') | Out-Null
        $ui.List.SelectedItem = $missing[0]
        return
    }
    try {
        Save-QDApps $script:Items
        $script:Saved = $true
        $script:Dirty = $false
        $window.Close()
    } catch {
        [System.Windows.MessageBox]::Show($window, "Could not save the app list:`n$($_.Exception.Message)", 'Quantum Dock 2', 'OK', 'Error') | Out-Null
    }
})
$ui.BtnCancel.Add_Click({ $window.Close() })
$window.Add_Closing({
    if ($script:Dirty) {
        $r = [System.Windows.MessageBox]::Show($window, 'Discard your changes to the app list?', 'Quantum Dock 2', 'YesNo', 'Question')
        if ($r -ne 'Yes') { $_.Cancel = $true }
    }
})

if ($script:Items.Count -gt 0) { $ui.List.SelectedIndex = 0 }
Show-QDDetails
$ui.Status.Text = "$($script:Items.Count) items"
$window.Add_ContentRendered({ $window.Activate() | Out-Null; $window.Topmost = $true; $window.Topmost = $false })
[void]$window.ShowDialog()

if ($script:Saved) { Write-Output 'saved' }
