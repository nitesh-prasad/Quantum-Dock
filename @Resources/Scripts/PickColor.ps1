# Quantum Dock 2 - colour picker for the Style settings, in the skin's dark look.
# Shows the colour in <Var> of <File> (an "r,g,b" value), lets the user change it with a
# saturation/brightness square, a hue bar, RGB or hex fields, a preset, or the eyedropper
# (any pixel on screen), and on Save writes it back as "r,g,b". Prints "saved" when it did.
param([Parameter(Mandatory = $true)][string]$Var, [Parameter(Mandatory = $true)][string]$File, [string]$Title = 'Color')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, System.Drawing
# Real pixels (not scaled ones) for the eyedropper's screenshot; also keeps the window sharp.
Add-Type -Namespace QD -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
'@
[void][QD.Native]::SetProcessDPIAware()
$Resources = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'WindowTheme.ps1')

# ---------------------------------------------------------------------------
# The setting
# ---------------------------------------------------------------------------
$bytes = [IO.File]::ReadAllBytes($File)
$hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
$text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
$m = [regex]::Match($text, "(?m)^$([regex]::Escape($Var))=\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)")
$start = if ($m.Success) { @([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value) } else { @(255, 255, 255) }

# ---------------------------------------------------------------------------
# Colour maths (h 0-360, s and v 0-1, r g b 0-255)
# ---------------------------------------------------------------------------
function ConvertTo-Rgb([double]$h, [double]$s, [double]$v) {
    $c = $v * $s; $hp = ($h % 360) / 60; $x = $c * (1 - [Math]::Abs(($hp % 2) - 1)); $m0 = $v - $c
    $r, $g, $b = switch ([Math]::Floor($hp)) { 0 { $c, $x, 0 } 1 { $x, $c, 0 } 2 { 0, $c, $x } 3 { 0, $x, $c } 4 { $x, 0, $c } default { $c, 0, $x } }
    @([int][Math]::Round(($r + $m0) * 255), [int][Math]::Round(($g + $m0) * 255), [int][Math]::Round(($b + $m0) * 255))
}
function ConvertTo-Hsv([int]$r, [int]$g, [int]$b) {
    $rf = $r / 255.0; $gf = $g / 255.0; $bf = $b / 255.0
    $max = [Math]::Max($rf, [Math]::Max($gf, $bf)); $min = [Math]::Min($rf, [Math]::Min($gf, $bf)); $d = $max - $min
    $h = 0
    if ($d -gt 0) {
        if ($max -eq $rf) { $h = 60 * ((($gf - $bf) / $d) % 6) } elseif ($max -eq $gf) { $h = 60 * ((($bf - $rf) / $d) + 2) } else { $h = 60 * ((($rf - $gf) / $d) + 4) }
    }
    if ($h -lt 0) { $h += 360 }
    @($h, $(if ($max -gt 0) { $d / $max } else { 0 }), $max)
}
function New-Brush([int]$r, [int]$g, [int]$b) { New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb($r, $g, $b)) }

# ---------------------------------------------------------------------------
# Window
# ---------------------------------------------------------------------------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Quantum Dock 2 - Color" SizeToContent="WidthAndHeight" ResizeMode="NoResize"
        WindowStartupLocation="CenterScreen" Topmost="True" Background="#1F1C27" Foreground="#F2F0F7"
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
      <Setter Property="Padding" Value="16,6"/>
      <Setter Property="Margin" Value="6,0,0,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{StaticResource Accent}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Swatch" TargetType="Button">
      <Setter Property="Width" Value="22"/>
      <Setter Property="Height" Value="22"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="5" BorderBrush="{StaticResource Line}" BorderThickness="1"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#F2F0F7"/></Trigger>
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
      <Setter Property="Padding" Value="6,4"/>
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
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Width" Value="40"/>
    </Style>
  </Window.Resources>

  <StackPanel Margin="18">
    <TextBlock x:Name="Heading" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,12"/>
    <StackPanel Orientation="Horizontal">
      <!-- Saturation (across) and brightness (down) for the chosen hue -->
      <Grid x:Name="SV" Width="220" Height="220" Cursor="Cross" ClipToBounds="True">
        <Border x:Name="SVHue" CornerRadius="6" Background="Red"/>
        <Border CornerRadius="6">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
              <GradientStop Color="#FFFFFFFF" Offset="0"/><GradientStop Color="#00FFFFFF" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <Border CornerRadius="6">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#00000000" Offset="0"/><GradientStop Color="#FF000000" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <Canvas IsHitTestVisible="False">
          <Ellipse x:Name="SVThumb" Width="14" Height="14" Stroke="White" StrokeThickness="2">
            <Ellipse.Effect><DropShadowEffect BlurRadius="3" ShadowDepth="0" Opacity="0.8"/></Ellipse.Effect>
          </Ellipse>
        </Canvas>
      </Grid>
      <!-- Hue -->
      <Grid x:Name="Hue" Width="20" Height="220" Margin="12,0,0,0" Cursor="Hand">
        <Border CornerRadius="6">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#FF0000" Offset="0"/><GradientStop Color="#FFFF00" Offset="0.1667"/>
              <GradientStop Color="#00FF00" Offset="0.3333"/><GradientStop Color="#00FFFF" Offset="0.5"/>
              <GradientStop Color="#0000FF" Offset="0.6667"/><GradientStop Color="#FF00FF" Offset="0.8333"/>
              <GradientStop Color="#FF0000" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <Canvas IsHitTestVisible="False">
          <Border x:Name="HueThumb" Width="26" Height="6" Canvas.Left="-3" CornerRadius="3" BorderBrush="White" BorderThickness="2">
            <Border.Effect><DropShadowEffect BlurRadius="3" ShadowDepth="0" Opacity="0.8"/></Border.Effect>
          </Border>
        </Canvas>
      </Grid>
      <!-- Preview and numbers -->
      <StackPanel Margin="18,0,0,0" Width="150">
        <Grid Height="64">
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
          <Border x:Name="NewSwatch" CornerRadius="6,0,0,6" ToolTip="New"/>
          <Border x:Name="OldSwatch" Grid.Column="1" CornerRadius="0,6,6,0" ToolTip="Current (click to go back)" Cursor="Hand"/>
        </Grid>
        <Grid Margin="0,4,0,14">
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
          <TextBlock Text="New" Foreground="{StaticResource Muted}" FontSize="11"/>
          <TextBlock Grid.Column="1" Text="Current" Foreground="{StaticResource Muted}" FontSize="11"/>
        </Grid>
        <DockPanel Margin="0,0,0,6"><TextBlock Text="Red" Style="{StaticResource Label}"/><TextBox x:Name="R"/></DockPanel>
        <DockPanel Margin="0,0,0,6"><TextBlock Text="Green" Style="{StaticResource Label}"/><TextBox x:Name="G"/></DockPanel>
        <DockPanel Margin="0,0,0,6"><TextBlock Text="Blue" Style="{StaticResource Label}"/><TextBox x:Name="B"/></DockPanel>
        <DockPanel><TextBlock Text="Hex" Style="{StaticResource Label}"/><TextBox x:Name="Hex"/></DockPanel>
        <Button x:Name="BtnDrop" Margin="0,12,0,0" Padding="8,6" ToolTip="Pick a color from any window or the desktop (Esc cancels)">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xEF3C;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="15" VerticalAlignment="Center" Margin="0,0,8,0"/>
            <TextBlock Text="Pick from screen" VerticalAlignment="Center"/>
          </StackPanel>
        </Button>
      </StackPanel>
    </StackPanel>

    <TextBlock Text="Presets" Foreground="{StaticResource Muted}" Margin="0,16,0,6"/>
    <WrapPanel x:Name="Presets" Width="252" HorizontalAlignment="Left"/>

    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Primary}" IsDefault="True"/>
      <Button x:Name="BtnCancel" Content="Cancel" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
Set-QDWindowTheme $window $Resources
$window.Title = "Quantum Dock 2 - $Title"
$ui = @{}
foreach ($n in 'Heading', 'SV', 'SVHue', 'SVThumb', 'Hue', 'HueThumb', 'NewSwatch', 'OldSwatch', 'R', 'G', 'B', 'Hex', 'BtnDrop', 'Presets', 'BtnSave', 'BtnCancel') { $ui[$n] = $window.FindName($n) }
$ui.Heading.Text = $Title
$ui.OldSwatch.Background = New-Brush $start[0] $start[1] $start[2]

# ---------------------------------------------------------------------------
# State: the colour as HSV (so dragging through grey keeps the hue) and as RGB
# ---------------------------------------------------------------------------
$script:hsv = ConvertTo-Hsv $start[0] $start[1] $start[2]
$script:rgb = $start
$script:busy = $false

# Shows the current colour everywhere; $from names the field being typed in, left alone.
function Show-QDColor([string]$from = '') {
    $script:busy = $true
    $h, $s, $v = $script:hsv; $r, $g, $b = $script:rgb
    $hr = ConvertTo-Rgb $h 1 1
    $ui.SVHue.Background = New-Brush $hr[0] $hr[1] $hr[2]
    [System.Windows.Controls.Canvas]::SetLeft($ui.SVThumb, $s * 220 - 7)
    [System.Windows.Controls.Canvas]::SetTop($ui.SVThumb, (1 - $v) * 220 - 7)
    [System.Windows.Controls.Canvas]::SetTop($ui.HueThumb, $h / 360 * 220 - 3)
    $ui.NewSwatch.Background = New-Brush $r $g $b
    if ($from -ne 'rgb') { $ui.R.Text = "$r"; $ui.G.Text = "$g"; $ui.B.Text = "$b" }
    if ($from -ne 'hex') { $ui.Hex.Text = '#{0:X2}{1:X2}{2:X2}' -f $r, $g, $b }
    $script:busy = $false
}
function Set-QDRgb([int]$r, [int]$g, [int]$b, [string]$from = '') {
    $script:rgb = @($r, $g, $b)
    $new = ConvertTo-Hsv $r $g $b
    # Keep the hue (and saturation) when the colour is grey or black: they are undefined there.
    if ($new[2] -eq 0) { $new[0] = $script:hsv[0]; $new[1] = $script:hsv[1] } elseif ($new[1] -eq 0) { $new[0] = $script:hsv[0] }
    $script:hsv = $new
    Show-QDColor $from
}
function Set-QDHsv([double]$h, [double]$s, [double]$v) {
    $script:hsv = @($h, $s, $v)
    $script:rgb = ConvertTo-Rgb $h $s $v
    Show-QDColor
}

# Square and hue bar: click or drag. (Math::Min/Max get decimal numbers on purpose: given a
# whole number first, PowerShell picks the whole-number version and rounds the position.)
function Update-QDSV($e) { $p = $e.GetPosition($ui.SV); Set-QDHsv $script:hsv[0] ([Math]::Min(1.0, [Math]::Max(0.0, $p.X / 220.0))) ([Math]::Min(1.0, [Math]::Max(0.0, 1.0 - $p.Y / 220.0))) }
function Update-QDHue($e) { $p = $e.GetPosition($ui.Hue); Set-QDHsv ([Math]::Min(359.9, [Math]::Max(0.0, $p.Y / 220.0 * 360.0))) $script:hsv[1] $script:hsv[2] }
$ui.SV.Add_MouseLeftButtonDown({ param($s, $e) [void]$ui.SV.CaptureMouse(); Update-QDSV $e })
$ui.SV.Add_MouseMove({ param($s, $e) if ($ui.SV.IsMouseCaptured) { Update-QDSV $e } })
$ui.SV.Add_MouseLeftButtonUp({ $ui.SV.ReleaseMouseCapture() })
$ui.Hue.Add_MouseLeftButtonDown({ param($s, $e) [void]$ui.Hue.CaptureMouse(); Update-QDHue $e })
$ui.Hue.Add_MouseMove({ param($s, $e) if ($ui.Hue.IsMouseCaptured) { Update-QDHue $e } })
$ui.Hue.Add_MouseLeftButtonUp({ $ui.Hue.ReleaseMouseCapture() })
$ui.OldSwatch.Add_MouseLeftButtonUp({ Set-QDRgb $start[0] $start[1] $start[2] })

# Typing: RGB fields (0-255) and hex (#RRGGBB or RRGGBB).
$onRgb = {
    if ($script:busy) { return }
    $vals = @($ui.R.Text, $ui.G.Text, $ui.B.Text) | ForEach-Object { $n = 0; if ([int]::TryParse($_.Trim(), [ref]$n) -and $n -ge 0 -and $n -le 255) { $n } else { $null } }
    if (@($vals | Where-Object { $_ -ne $null }).Count -eq 3) { Set-QDRgb $vals[0] $vals[1] $vals[2] 'rgb' }
}
foreach ($t in 'R', 'G', 'B') { $ui[$t].Add_TextChanged($onRgb) }
$ui.Hex.Add_TextChanged({
    if ($script:busy) { return }
    $h = $ui.Hex.Text.Trim().TrimStart('#')
    if ($h -match '^[0-9A-Fa-f]{6}$') { Set-QDRgb ([Convert]::ToInt32($h.Substring(0, 2), 16)) ([Convert]::ToInt32($h.Substring(2, 2), 16)) ([Convert]::ToInt32($h.Substring(4, 2), 16)) 'hex' }
})
foreach ($t in 'R', 'G', 'B', 'Hex') { $ui[$t].Add_GotKeyboardFocus({ param($s) $s.SelectAll() }) }

# Presets: the dock's own swatches, then a few more.
$presets = @('231,76,60', '230,126,34', '241,196,15', '46,204,113', '52,152,219', '155,89,182', '255,255,255', '127,127,127', '20,20,20',
    '124,92,255', '236,72,153', '20,184,166', '99,102,241', '251,113,133', '250,204,21', '30,41,59', '31,28,39', '0,0,0')
foreach ($p in $presets) {
    $c = $p -split ',' | ForEach-Object { [int]$_ }
    $btn = New-Object System.Windows.Controls.Button
    $btn.Style = $window.FindResource('Swatch'); $btn.Background = New-Brush $c[0] $c[1] $c[2]; $btn.ToolTip = $p; $btn.Tag = $c
    $btn.Add_Click({ param($s) Set-QDRgb $s.Tag[0] $s.Tag[1] $s.Tag[2] })
    [void]$ui.Presets.Children.Add($btn)
}

# ---------------------------------------------------------------------------
# Eyedropper: a still picture of all screens with a crosshair and a magnifier; click a pixel
# to take its color, Esc or right-click to cancel. Returns a System.Drawing.Color or $null.
# ---------------------------------------------------------------------------
function Get-QDScreenColor {
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $shot = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
    $g = [System.Drawing.Graphics]::FromImage($shot); $g.CopyFromScreen($vs.Left, $vs.Top, 0, 0, $vs.Size); $g.Dispose()
    $hb = $shot.GetHbitmap()
    $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHBitmap($hb, [IntPtr]::Zero, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    [void][QD.Native]::DeleteObject($hb)

    [xml]$ox = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" ResizeMode="NoResize" ShowInTaskbar="False" Topmost="True" Cursor="Cross" Background="Black">
  <Grid>
    <Image x:Name="Shot" Stretch="Fill"/>
    <Canvas IsHitTestVisible="False">
      <Border x:Name="Loupe" Width="180" CornerRadius="8" Background="#1F1C27" BorderBrush="#433D52" BorderThickness="1" Padding="6">
        <Border.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="2" Opacity="0.6"/></Border.Effect>
        <StackPanel>
          <Grid Width="165" Height="165" ClipToBounds="True">
            <Image x:Name="Zoom" Width="165" Height="165" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
            <Rectangle Width="17" Height="17" Stroke="White" StrokeThickness="1.5"/>
            <Rectangle Width="19" Height="19" Stroke="Black" StrokeThickness="1" Opacity="0.6"/>
          </Grid>
          <DockPanel Margin="0,6,0,0">
            <Border x:Name="Chip" Width="16" Height="16" CornerRadius="3" BorderBrush="#433D52" BorderThickness="1" Margin="0,0,6,0"/>
            <TextBlock x:Name="HexText" Foreground="#F2F0F7" FontFamily="Segoe UI" FontSize="13" VerticalAlignment="Center"/>
          </DockPanel>
        </StackPanel>
      </Border>
    </Canvas>
  </Grid>
</Window>
'@
    $ov = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $ox))
    $ov.Left = [System.Windows.SystemParameters]::VirtualScreenLeft; $ov.Top = [System.Windows.SystemParameters]::VirtualScreenTop
    $ov.Width = [System.Windows.SystemParameters]::VirtualScreenWidth; $ov.Height = [System.Windows.SystemParameters]::VirtualScreenHeight
    $o = @{ Shot = $ov.FindName('Shot'); Loupe = $ov.FindName('Loupe'); Zoom = $ov.FindName('Zoom'); Chip = $ov.FindName('Chip'); HexText = $ov.FindName('HexText') }
    $o.Shot.Source = $src
    $script:dropColor = $null
    $script:dropPx = $null

    # Screen pixel under the mouse (the picture fills the overlay, whatever the display scale).
    $toPixel = {
        param($e)
        $pt = $e.GetPosition($ov)
        $x = [int][Math]::Floor($pt.X / $ov.ActualWidth * $shot.Width); $y = [int][Math]::Floor($pt.Y / $ov.ActualHeight * $shot.Height)
        @([Math]::Min($shot.Width - 1, [Math]::Max(0, $x)), [Math]::Min($shot.Height - 1, [Math]::Max(0, $y)), $pt)
    }
    $ov.Add_MouseMove({
        param($sender, $e)
        $x, $y, $pt = & $toPixel $e
        $script:dropPx = @($x, $y)
        # 11 x 11 pixels around the cursor, kept inside the picture.
        $cx = [Math]::Min($shot.Width - 6, [Math]::Max(5, $x)); $cy = [Math]::Min($shot.Height - 6, [Math]::Max(5, $y))
        $o.Zoom.Source = New-Object System.Windows.Media.Imaging.CroppedBitmap $src, (New-Object System.Windows.Int32Rect ($cx - 5), ($cy - 5), 11, 11)
        $c = $shot.GetPixel($x, $y)
        $o.Chip.Background = New-Brush $c.R $c.G $c.B
        $o.HexText.Text = '#{0:X2}{1:X2}{2:X2}   {0},{1},{2}' -f $c.R, $c.G, $c.B
        # Beside the cursor, flipped near the right and bottom edges.
        $lx = $pt.X + 22; $ly = $pt.Y + 22
        if ($lx + 186 -gt $ov.ActualWidth) { $lx = $pt.X - 202 }
        if ($ly + 208 -gt $ov.ActualHeight) { $ly = $pt.Y - 224 }
        [System.Windows.Controls.Canvas]::SetLeft($o.Loupe, $lx); [System.Windows.Controls.Canvas]::SetTop($o.Loupe, $ly)
    })
    $ov.Add_MouseLeftButtonUp({
        param($sender, $e)
        $x, $y, $pt = & $toPixel $e
        $script:dropColor = $shot.GetPixel($x, $y)
        $ov.Close()
    })
    $ov.Add_MouseRightButtonUp({ $ov.Close() })
    $ov.Add_KeyDown({ param($sender, $e) if ($e.Key -eq 'Escape') { $ov.Close() } })
    $ov.Add_ContentRendered({ $ov.Activate(); [void]$ov.Focus() })
    [void]$ov.ShowDialog()
    $shot.Dispose()
    return $script:dropColor
}

$ui.BtnDrop.Add_Click({
    # Step out of the way (off screen, so the dialog stays open) while the screens are captured.
    $left = $window.Left
    $window.Left = -32000
    $window.Dispatcher.Invoke([Action] {}, [System.Windows.Threading.DispatcherPriority]::Render)
    Start-Sleep -Milliseconds 200
    $c = Get-QDScreenColor
    $window.Left = $left
    $window.Activate()
    if ($c) { Set-QDRgb $c.R $c.G $c.B }
})

# Save: write "r,g,b" back into the setting, keeping the rest of the file as it was.
$script:saved = $false
$ui.BtnSave.Add_Click({
    $value = '{0},{1},{2}' -f $script:rgb[0], $script:rgb[1], $script:rgb[2]
    $current = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($File)).TrimStart([char]0xFEFF)
    $pattern = "(?m)^$([regex]::Escape($Var))=[^\r\n]*"
    $out = if ([regex]::IsMatch($current, $pattern)) { [regex]::Replace($current, $pattern, "$Var=$value", 1) } else { $current.TrimEnd() + "`r`n$Var=$value`r`n" }
    $data = [Text.Encoding]::UTF8.GetBytes($out)
    if ($hasBom) { $data = [byte[]](@(0xEF, 0xBB, 0xBF) + $data) }
    [IO.File]::WriteAllBytes($File, $data)
    $script:saved = $true
    $window.Close()
})
$ui.BtnCancel.Add_Click({ $window.Close() })

Show-QDColor
$window.Add_ContentRendered({ $window.Activate(); $window.Topmost = $false; $window.Topmost = $true })
[void]$window.ShowDialog()
if ($script:saved) { Write-Output 'saved' }
