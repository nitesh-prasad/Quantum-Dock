--[[
  Quantum Dock 2 - dock engine
  ---------------------------------------------------------------
  * Reads the app list (#AppsFile#, in Rainmeter's settings folder) and writes the dock's
    meters/measures to @Resources\Generated\Dock.inc, refreshing the
    skin when that file changes.
  * Lays out the dock along a screen edge and animates it:
    magnification, labels, launch bounce, running dots, auto-hide.
  * Animation frames are driven by the [MeasureAnim] ActionTimer, which
    only runs while something is moving, so the dock is idle otherwise.
]]

local Cfg, Items, Geo = {}, {}, {}
local State = {
  A = 0, At = 0,            -- magnification strength (0..1) and target
  f = 0, ft = 0,            -- focus position along the dock (base coordinates)
  hovered = nil,            -- index of the hovered item
  entered = false,          -- cursor is over the dock
  hideP = 0, hideT = 0,     -- auto-hide progress (0 shown .. 1 hidden) and target
  hideCountdown = 0,        -- frames left before hiding
  hiddenApplied = false,    -- content meters are hidden
  bounce = {},              -- item index -> frame counter
  running = false,          -- ActionTimer loop active
  needRefresh = false,
  labelFor = nil,
  npP = 0, npT = 0,         -- now playing: shown amount (0..1) and target
  npHover = false,          -- cursor is over the now-playing part
  npBtn = nil,              -- hovered button (1 previous, 2 play/pause, 3 next)
  npWaveOn = false,         -- the wave window (NowPlaying\Wave.ini) is shown
}
-- Now playing: what the helper (Scripts\NowPlaying.ps1) last reported.
local Np = { status = 'none', title = '', artist = '', art = '', dur = 0, pos = 0, t = 0 }
local Meters = {}
local BOUNCE_FRAMES = 48
local LABEL_PAD_X, LABEL_PAD_Y = 9, 4

-- ------------------------------------------------------------------
-- Helpers
-- ------------------------------------------------------------------
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local function num(name, default)
  local v = tonumber(SKIN:GetVariable(name))
  if v == nil then return default end
  return v
end

local function var(name, default)
  local v = SKIN:GetVariable(name)
  if v == nil or v == '' then return default end
  return v
end

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function round(v) return math.floor(v + 0.5) end

local function expandEnv(s)
  return (s:gsub('%%([%w_%(%)]+)%%', function(v)
    return os.getenv(v) or ('%' .. v .. '%')
  end))
end

local function basename(p) return p:match('([^\\/]+)$') or p end
local function dirname(p) return p:match('^(.*[\\/])[^\\/]+$') end
local function isAbsolute(p) return p:match('^%a:[\\/]') ~= nil or p:match('^\\\\') ~= nil end

local function readFile(path)
  local fh = io.open(path, 'rb')
  if not fh then return nil end
  local data = fh:read('*a')
  fh:close()
  return data
end

local function utf8char(cp)
  if cp < 0x80 then return string.char(cp)
  elseif cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  elseif cp < 0x10000 then
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  else
    return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40,
      0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
end

-- UTF-16LE (with BOM) -> UTF-8. Lets people save Apps.ini as "Unicode" in Notepad.
local function utf16leToUtf8(data)
  local out, i, n = {}, 3, #data
  while i < n do
    local cp = data:byte(i) + data:byte(i + 1) * 256
    i = i + 2
    if cp >= 0xD800 and cp <= 0xDBFF and i < n then
      local lo = data:byte(i) + data:byte(i + 1) * 256
      i = i + 2
      cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
    end
    out[#out + 1] = utf8char(cp)
  end
  return table.concat(out)
end


-- UTF-8 -> UTF-16LE with BOM, the Unicode encoding Rainmeter reads skin files in.
local function utf8ToUtf16le(s)
  local out = { '\255\254' }
  local i, n = 1, #s
  local function put(cp) out[#out + 1] = string.char(cp % 256, math.floor(cp / 256)) end
  while i <= n do
    local c = s:byte(i)
    local cp, len
    if c < 0x80 then cp, len = c, 1
    elseif c >= 0xF0 then cp, len = c % 0x08, 4
    elseif c >= 0xE0 then cp, len = c % 0x10, 3
    elseif c >= 0xC0 then cp, len = c % 0x20, 2
    else cp, len = 0xFFFD, 1 end
    for k = 1, len - 1 do
      local b = s:byte(i + k) or 0x80
      cp = cp * 0x40 + (b % 0x40)
    end
    i = i + len
    if cp >= 0x10000 then
      cp = cp - 0x10000
      put(0xD800 + math.floor(cp / 0x400))
      put(0xDC00 + cp % 0x400)
    else
      put(cp)
    end
  end
  return table.concat(out)
end

-- ------------------------------------------------------------------
-- App list
-- ------------------------------------------------------------------
local function parseApps(path)
  local data = readFile(path)
  if not data then
    print('Quantum Dock 2: could not read app list at ' .. path)
    return {}
  end
  if data:sub(1, 2) == '\255\254' then data = utf16leToUtf8(data)
  elseif data:sub(1, 3) == '\239\187\191' then data = data:sub(4) end

  local list, cur = {}, nil
  for line in (data .. '\n'):gmatch('([^\r\n]*)\r?\n') do
    local l = trim(line)
    if l ~= '' and not l:match('^;') then
      local sec = l:match('^%[(.-)%]$')
      if sec then
        cur = { section = sec }
        list[#list + 1] = cur
      elseif cur then
        local k, v = l:match('^([^=]-)%s*=%s*(.-)$')
        if k then cur[trim(k):lower()] = v end
      end
    end
  end

  local items = {}
  for _, e in ipairs(list) do
    local it = {}
    if (e.type or ''):lower() == 'separator' then
      it.sep = true
    elseif e.path and e.path ~= '' then
      it.name = (e.name and e.name ~= '') and e.name or basename(e.path):gsub('%.%w+$', '')
      it.rawPath = e.path
      it.path = expandEnv(e.path)
      it.args = e.args
      it.icon = (e.icon and e.icon ~= '') and e.icon or nil
      local proc = e.process
      if proc == nil or proc == '' then
        if it.path:lower():match('%.exe$') then proc = basename(it.path) end
      end
      -- Apps installed by Squirrel (Discord and others) open through Update.exe.
      if proc and proc:lower() == 'update.exe' then
        proc = (e.args or ''):match('%-%-processStart[=%s]+"?([^"%s]+)') or proc
      end
      if proc and proc:lower() ~= 'none' and proc ~= '' then it.process = proc end
      -- Some apps' windows belong to a program the dock cannot name from the path. The
      -- helper finds those (see watch.txt in NowPlaying.ps1): Store apps, opened through a
      -- shortcut, and launchers that start the real program (blender-launcher.exe).
      local lp = it.path:lower()
      if proc == nil or proc == '' then
        if lp:match('%.lnk$') or lp:match('^shell:appsfolder\\') then it.watch = lp end
      elseif lp:match('%.exe$') and basename(lp):find('launcher', 1, true) and proc:lower() == basename(lp) then
        it.watch = lp
      end
      -- Take the icon from the program itself when no image is given.
      if not it.icon and isAbsolute(it.path) and dirname(it.path) then
        it.extract = true
      end
    end
    if it.sep or it.path then items[#items + 1] = it end
  end
  return items
end

-- ------------------------------------------------------------------
-- Geometry
-- ------------------------------------------------------------------
local function readConfig()
  local edge = var('DockEdge', 'Bottom'):lower()
  if edge ~= 'top' and edge ~= 'left' and edge ~= 'right' then edge = 'bottom' end
  Cfg.edge = edge
  Cfg.horizontal = (edge == 'bottom' or edge == 'top')
  Cfg.S = clamp(round(num('IconSize', 40)), 12, 256)
  Cfg.G = clamp(round(num('IconGap', 12)), 0, 200)
  Cfg.EM = clamp(round(num('EdgeMargin', 8)), 0, 400)
  Cfg.magnify = num('Magnify', 1) == 1
  Cfg.M = Cfg.magnify and clamp(num('MagnifyAmount', 1.6), 1, 3) or 1
  Cfg.labels = num('ShowLabels', 1) == 1
  Cfg.dots = num('RunningIndicators', 1) == 1
  Cfg.autoHide = num('AutoHide', 0) == 1
  Cfg.hideFrames = math.max(1, round(num('AutoHideDelay', 700) / 16))
  Cfg.bounce = num('LaunchBounce', 1) == 1
  Cfg.autoPos = num('AutoPosition', 1) == 1
  Cfg.onTop = num('AlwaysOnTop', 1) == 1
  Cfg.radius = math.max(0, num('CornerRadius', 18))
  -- Each screen corner of the dock can have its own radius; a blank value uses CornerRadius.
  Cfg.corners = {
    tl = math.max(0, num('CornerTopLeft', Cfg.radius)),
    tr = math.max(0, num('CornerTopRight', Cfg.radius)),
    br = math.max(0, num('CornerBottomRight', Cfg.radius)),
    bl = math.max(0, num('CornerBottomLeft', Cfg.radius)),
  }
  Cfg.borderOpacity = clamp(num('BorderOpacity', 50), 0, 255)
  Cfg.pad = { top = num('PadTop', 10), right = num('PadRight', 14), bottom = num('PadBottom', 10), left = num('PadLeft', 14) }
  -- Now playing: album art, song, artist, a wave progress bar and buttons, drawn on the
  -- dock after the apps. On a Left or Right dock: the art with the buttons under it, and
  -- the song shown on hover.
  Cfg.np = num('NowPlaying', 0) == 1
  ApplyEdge(edge)
end

-- Sets the side the dock hugs. Without snapping this can change at runtime,
-- following where the dock has been dragged.
function ApplyEdge(edge)
  Cfg.edge = edge
  local p = Cfg.pad
  if Cfg.horizontal then
    Cfg.padStart, Cfg.padEnd = p.left, p.right
    Cfg.padEdge = (edge == 'bottom') and p.bottom or p.top
    Cfg.padFar = (edge == 'bottom') and p.top or p.bottom
    Cfg.padCrossMax = math.max(p.top, p.bottom)
  else
    Cfg.padStart, Cfg.padEnd = p.top, p.bottom
    Cfg.padEdge = (edge == 'left') and p.left or p.right
    Cfg.padFar = (edge == 'left') and p.right or p.left
    Cfg.padCrossMax = math.max(p.left, p.right)
  end
end

local function sepLen() return 2 end

-- Sizes of the now-playing part. Everything follows the icon size, so it fits any dock.
local function npGeometry()
  local S = Cfg.S
  local K = {
    gapArt = math.max(7, round(S * 0.3)),          -- art to text
    textW = math.max(84, round(S * 3.2)),          -- song name, artist and progress bar
    gapCtl = math.max(4, round(S * 0.18)),         -- text to buttons
    chev = math.max(14, round(S * 0.5)),           -- previous / next
    play = math.max(18, round(S * 0.8)),           -- play / pause circle
    -- Song, artist and progress bar fit exactly in the height of the art (= icon size).
    titlePt = math.max(7, round(S * 0.25)),
    artistPt = math.max(6, round(S * 0.2)),
    amp = math.max(1.2, S * 0.056),              -- wave height
    wave = math.max(10, S * 0.42),               -- wavelength
  }
  if Cfg.horizontal then
    K.len = S + K.gapArt + K.textW + K.gapCtl + 2 * K.chev + K.play
  else
    -- Left/Right dock: under the art, an audio visualizer and then < (play) >, both no
    -- wider than the icons so they stay inside the dock's padding.
    K.play = math.max(12, round(S * 0.52))
    K.chev = math.max(8, math.floor((S - K.play) / 2))
    K.vizW = round(S * 0.62)
    K.vizH = round(S * 0.55)
    K.gapCtl = math.max(4, round(S * 0.2))
    K.len = S + K.gapCtl + K.vizH + K.gapCtl + K.play
  end
  Geo.np = K
end

local function itemLen(it)
  if it.sep then return sepLen() end
  if it.np then return Geo.np.len end
  return Cfg.S
end

local function computeGeometry()
  local S, G = Cfg.S, Cfg.G
  Geo.T = S + Cfg.padEdge + Cfg.padFar             -- bar thickness
  if Cfg.np then npGeometry() end
  Geo.base = {}         -- base center of each item (base-local coordinates, 0 = first item start)
  Geo.npExtra = 0       -- room the now-playing part takes when shown (it is reserved in the window)
  local pos = 0
  for i, it in ipairs(Items) do
    local len = itemLen(it)
    Geo.base[i] = pos + len / 2
    pos = pos + len + G
    if it.npPart then Geo.npExtra = Geo.npExtra + len + G end
  end
  Geo.Lb = math.max(0, pos - G)
  local growth = math.ceil(S * (Cfg.M - 1) * 2.6)
  Geo.labelSpace = Cfg.horizontal and 34 or 210
  if Cfg.horizontal then
    Geo.Xm = math.max(growth, 110)
  else
    Geo.Xm = math.max(growth, 18)
  end
  Geo.mainLen = Geo.Lb + Cfg.padStart + Cfg.padEnd + 2 * Geo.Xm
  Geo.cross = Cfg.EM + math.max(Geo.T, Cfg.padCrossMax + S * Cfg.M + S * 0.45) + Geo.labelSpace + 4
  Geo.cross = math.ceil(Geo.cross)
  Geo.origin = Geo.Xm + Cfg.padStart                -- canvas main coordinate of base-local 0
  if Cfg.horizontal then
    Geo.W, Geo.H = Geo.mainLen, Geo.cross
  else
    Geo.W, Geo.H = Geo.cross, Geo.mainLen
  end
end

-- Convert a rectangle in dock coordinates (v along the dock, u away from the screen edge)
-- into canvas x, y, w, h.
local function toCanvas(v, vlen, u, ulen)
  local e, C = Cfg.edge, Geo.cross
  if e == 'bottom' then return v, C - u - ulen, vlen, ulen
  elseif e == 'top' then return v, u, vlen, ulen
  elseif e == 'left' then return u, v, ulen, vlen
  else return C - u - ulen, v, ulen, vlen end
end

-- ------------------------------------------------------------------
-- Generated include
-- ------------------------------------------------------------------
local function buildInclude()
  local S = Cfg.S
  local o = {}
  local function w(s) o[#o + 1] = s end
  w('; AUTO-GENERATED by Scripts\\Dock.lua from Apps.ini.')
  w('; Do not edit: this file is rewritten whenever the app list or settings change.')
  w('')
  w('[Canvas]')
  w('Meter=Image')
  w('X=0')
  w('Y=0')
  w('W=' .. Geo.W)
  w('H=' .. Geo.H)
  w('SolidColor=0,0,0,0')
  w('')
  for i, it in ipairs(Items) do
    if it.npPart then
      -- Written with the now-playing meters below.
    elseif it.sep then
      w('[Sep' .. i .. ']')
      w('Meter=Image')
      w('SolidColor=#IndicatorColor#,90')
      w('W=1')
      w('H=1')
      w('Group=DockContent')
      w('')
    else
      local action = '"' .. it.path .. '"'
      if it.args and it.args ~= '' then action = action .. ' ' .. it.args end
      w('[Icon' .. i .. ']')
      w('Meter=Image')
      w('W=' .. S)
      w('H=' .. S)
      w('PreserveAspectRatio=1')
      w('AntiAlias=1')
      w('ImageRotate=#RotationAngle#')
      if it.icon then w('ImageName=' .. it.icon) end
      w('Group=DockContent | DockIcons')
      w('MouseOverAction=[!CommandMeasure ScriptDock "Hover(' .. i .. ')"]')
      w('MouseLeaveAction=[!CommandMeasure ScriptDock "Leave(' .. i .. ')"]')
      w('LeftMouseUpAction=[!CommandMeasure ScriptDock "Launch(' .. i .. ')"][' .. action .. ']')
      w('')
      w('[Dot' .. i .. ']')
      w('Meter=Shape')
      w('Shape=Ellipse 3,3,2.5 | Fill Color #IndicatorColor#,235 | StrokeWidth 0')
      w('Hidden=1')
      w('Group=DockContent')
      w('')
      if it.process and Cfg.dots then
        w('[Run' .. i .. ']')
        w('Measure=Plugin')
        w('Plugin=Process')
        w('ProcessName=' .. it.process)
        w('UpdateDivider=2')
        w('')
      end
      if it.extract then
        local dir, file = dirname(it.path), basename(it.path)
        w('[IconParent' .. i .. ']')
        w('Measure=Plugin')
        w('Plugin=FileView')
        w('Path=' .. dir)
        w('WildcardSearch=' .. file)
        w('ShowDotDot=0')
        w('ShowFolder=1')
        w('Count=1')
        w('UpdateDivider=-1')
        w('FinishAction=[!UpdateMeasure IconChild' .. i .. '][!CommandMeasure ScriptDock "IconReady(' .. i .. ')"]')
        w('')
        w('[IconChild' .. i .. ']')
        w('Measure=Plugin')
        w('Plugin=FileView')
        w('Path=[IconParent' .. i .. ']')
        w('Type=Icon')
        w('IconSize=ExtraLarge')
        -- One file per app: by default every measure here would write the same icon1.ico.
        w('IconPath=#@#Generated\\icon' .. i .. '.ico')
        w('Index=1')
        w('UpdateDivider=-1')
        w('')
      end
    end
  end
  if Cfg.np or Cfg.dots then
    -- Background helper (Scripts\NowPlaying.ps1): reads the song for Now playing, and lists
    -- the apps that have a window open, for the running dots.
    w('[NpHelper]')
    w('Measure=Plugin')
    w('Plugin=RunCommand')
    w('Program=powershell.exe')
    w('Parameter=-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "#@#Scripts\\NowPlaying.ps1" -Dir "' .. NpDir()
      .. '" -Root "#SKINSPATH##ROOTCONFIG#" -Media ' .. (Cfg.np and 1 or 0) .. ' -Windows ' .. (Cfg.dots and 1 or 0))
    w('State=Hide')
    w('OutputType=UTF8')
    w('Timeout=-1')
    w('')
  end
  if Cfg.np then
    local K = Geo.np
    local function m(name, lines)
      w('[' .. name .. ']')
      for _, l in ipairs(lines) do w(l) end
      w('Hidden=1')
      w('Group=DockContent | NowPlaying')
      w('')
    end
    w('; ---- Now playing ----')
    m('NpSep', { 'Meter=Image', 'SolidColor=#IndicatorColor#,90', 'W=1', 'H=1' })
    m('NpMask', { '; Rounds the corners of the album art below.', 'Meter=Shape',
      'Shape=Rectangle 0,0,1,1 | StrokeWidth 0 | Fill Color 255,255,255,255' })
    -- NpArtOld holds the previous song's picture while it fades out over the new one.
    for _, name in ipairs({ 'NpArt', 'NpArtOld' }) do
      w('[' .. name .. ']')
      w('Meter=Image')
      w('Container=NpMask')
      w('ImageName=#@#Images\\System\\music.png')
      w('PreserveAspectRatio=2')
      w('X=0')
      w('Y=0')
      w('W=' .. S)
      w('H=' .. S)
      w('AntiAlias=1')
      if name == 'NpArtOld' then w('Hidden=1') end
      w('Group=DockContent | NowPlaying')
      w('')
    end
    -- Clicking the art or the song plays/pauses; the mouse wheel skips.
    m('NpHit', { 'Meter=Image', 'SolidColor=0,0,0,1', 'W=1', 'H=1',
      'MouseOverAction=[!CommandMeasure ScriptDock "NpEnter()"]',
      'MouseLeaveAction=[!CommandMeasure ScriptDock "NpLeave()"]',
      'LeftMouseUpAction=[!CommandMeasure ScriptDock "NpCommand(\'playpause\')"]',
      'MouseScrollUpAction=[!CommandMeasure ScriptDock "NpCommand(\'previous\')"]',
      'MouseScrollDownAction=[!CommandMeasure ScriptDock "NpCommand(\'next\')"]' })
    local function text(name, pt, alpha, weight)
      m(name, { 'Meter=String', 'FontFace=Segoe UI Variable Text', 'FontSize=' .. pt, 'FontWeight=' .. weight,
        'FontColor=#LabelTextColor#,' .. alpha, 'StringEffect=Shadow', 'FontEffectColor=0,0,0,70',
        'ClipString=1', 'W=' .. K.textW, 'AntiAlias=1' })
    end
    text('NpTitle', K.titlePt, 255, 600)
    text('NpArtist', K.artistPt, 200, 400)
    -- The previous song's name and artist, faded out when the song changes.
    text('NpTitleOld', K.titlePt, 255, 600)
    text('NpArtistOld', K.artistPt, 200, 400)
    m('NpBtnHi', { 'Meter=Shape', 'Shape=Ellipse 0,0,1 | StrokeWidth 0 | Fill Color 255,255,255,40' })
    m('NpRing', { 'Meter=Shape', 'Shape=Ellipse 0,0,1 | StrokeWidth 0 | Fill Color 0,0,0,0' })
    -- The buttons' click areas. NpIcons draws the circle and the icons, in NpRing.
    local btns = { { 'NpPrev', 'previous', K.chev }, { 'NpPlay', 'playpause', K.play }, { 'NpNext', 'next', K.chev } }
    for k, b in ipairs(btns) do
      m(b[1], { 'Meter=Image', 'SolidColor=0,0,0,1', 'W=' .. b[3], 'H=' .. K.play,
        'MouseOverAction=[!CommandMeasure ScriptDock "NpButton(' .. k .. ', true)"]',
        'MouseLeaveAction=[!CommandMeasure ScriptDock "NpButton(' .. k .. ', false)"]',
        'LeftMouseUpAction=[!CommandMeasure ScriptDock "NpCommand(\'' .. b[2] .. '\')"]' })
    end
  end
  return table.concat(o, '\r\n')
end

local function includePath() return SKIN:GetVariable('@') .. 'Generated\\Dock.inc' end

local function syncInclude()
  local bytes = utf8ToUtf16le(buildInclude())
  local path = includePath()
  if readFile(path) == bytes then return false end
  local fh = io.open(path, 'wb')
  if not fh then
    print('Quantum Dock 2: could not write ' .. path)
    return false
  end
  fh:write(bytes)
  fh:close()
  return true
end

-- ------------------------------------------------------------------
-- Rainmeter entry points
-- ------------------------------------------------------------------
-- The app list lives in Rainmeter's settings folder (#AppsFile#), where installing a
-- new version of the skin cannot overwrite it. On first run it is created from:
--   1. the list a previous version kept in the skin, which the skin installer moves to
--      Skins\@Backup\<skin>\ when upgrading, or else
--   2. the skin's own @Resources\Apps.ini (the default list, or a list from before v2.1).
function AppsFilePath()
  if AppsFile then return AppsFile end
  local target = SKIN:GetVariable('AppsFile')
  local skinList = SKIN:GetVariable('@') .. 'Apps.ini'
  if not target or target == '' then AppsFile = skinList; return AppsFile end
  if readFile(target) then AppsFile = target; return AppsFile end

  local backup = SKIN:GetVariable('SKINSPATH') .. '@Backup\\' .. SKIN:GetVariable('ROOTCONFIG') .. '\\@Resources\\Apps.ini'
  local data = readFile(backup) or readFile(skinList)
  if data then
    local fh = io.open(target, 'wb')
    if fh then
      fh:write(data)
      fh:close()
      AppsFile = target
      return AppsFile
    end
    print('Quantum Dock 2: could not create ' .. target .. ', using the list inside the skin')
  end
  AppsFile = skinList
  return AppsFile
end

function Initialize()
  readConfig()
  Items = parseApps(AppsFilePath())
  if Cfg.np then
    -- A divider and the now-playing item go after the apps. Both are only shown while music plays.
    Items[#Items + 1] = { sep = true, npPart = true }
    Items[#Items + 1] = { np = true, npPart = true, name = '' }
    Geo.npIndex = #Items
  end
  computeGeometry()
  State.needRefresh = syncInclude()
  State.f = Geo.Lb / 2
  State.ft = State.f
end

-- Called from OnRefreshAction, once the skin and its meters exist.
function Start()
  if State.needRefresh then
    State.needRefresh = false
    SKIN:Bang('!Refresh')
    return
  end

  Meters.bg = SKIN:GetMeter('Background')
  Meters.hit = SKIN:GetMeter('HitArea')
  Meters.reveal = SKIN:GetMeter('RevealStrip')
  Meters.label = SKIN:GetMeter('Label')
  for i, it in ipairs(Items) do
    if it.npPart then
      it.meter = SKIN:GetMeter(it.sep and 'NpSep' or 'NpHit')
    elseif it.sep then
      it.meter = SKIN:GetMeter('Sep' .. i)
    else
      it.meter = SKIN:GetMeter('Icon' .. i)
      it.dot = SKIN:GetMeter('Dot' .. i)
      if it.process and Cfg.dots then it.runMeasure = SKIN:GetMeasure('Run' .. i) end
      if it.extract then it.pendingPolls = 0 end
    end
  end

  if Cfg.onTop then SKIN:Bang('!ZPos', '1') end
  if Cfg.autoPos then
    SKIN:Bang('!Draggable', '0')
    PlaceWindow()
  else
    SKIN:Bang('!Draggable', '1')
    CheckSide(true)
  end

  if Cfg.np then NpStart()
  else SKIN:Bang('!DeactivateConfig', SKIN:GetVariable('ROOTCONFIG') .. '\\NowPlaying') end
  if Cfg.np or Cfg.dots then HelperStart() end
  CheckShortcuts()
  Update()
  Layout()
  if Cfg.autoHide then
    State.hideCountdown = Cfg.hideFrames * 2
    Kick()
  end
end

function PlaceWindow()
  local wx = tonumber(SKIN:ReplaceVariables('#WORKAREAX#')) or 0
  local wy = tonumber(SKIN:ReplaceVariables('#WORKAREAY#')) or 0
  local ww = tonumber(SKIN:ReplaceVariables('#WORKAREAWIDTH#')) or 1920
  local wh = tonumber(SKIN:ReplaceVariables('#WORKAREAHEIGHT#')) or 1080
  local x, y
  local e = Cfg.edge
  if e == 'bottom' then x, y = wx + (ww - Geo.W) / 2, wy + wh - Geo.H
  elseif e == 'top' then x, y = wx + (ww - Geo.W) / 2, wy
  elseif e == 'left' then x, y = wx, wy + (wh - Geo.H) / 2
  else x, y = wx + ww - Geo.W, wy + (wh - Geo.H) / 2 end
  SKIN:Bang('!Move', tostring(round(x)), tostring(round(y)))
end

-- Work area of the monitor containing a point (falls back to the skin's own monitor).
local function workAreaAt(px, py)
  for n = 1, 16 do
    local x = tonumber(SKIN:ReplaceVariables('#WORKAREAX@' .. n .. '#'))
    local y = tonumber(SKIN:ReplaceVariables('#WORKAREAY@' .. n .. '#'))
    local w = tonumber(SKIN:ReplaceVariables('#WORKAREAWIDTH@' .. n .. '#'))
    local h = tonumber(SKIN:ReplaceVariables('#WORKAREAHEIGHT@' .. n .. '#'))
    if not (x and y and w and h) then break end
    if px >= x and px < x + w and py >= y and py < y + h then return x, y, w, h end
  end
  return tonumber(SKIN:ReplaceVariables('#WORKAREAX#')) or 0, tonumber(SKIN:ReplaceVariables('#WORKAREAY#')) or 0,
    tonumber(SKIN:ReplaceVariables('#WORKAREAWIDTH#')) or 1920, tonumber(SKIN:ReplaceVariables('#WORKAREAHEIGHT#')) or 1080
end

local function baseBarRect()
  return toCanvas(Geo.origin - Cfg.padStart, Geo.Lb + Cfg.padStart + Cfg.padEnd, Cfg.EM, Geo.T)
end

-- Without snapping, the dock opens labels and magnifies towards the middle of the
-- screen: a vertical dock on the right half behaves as a Right dock, and so on.
-- Only checked once the dock has stopped moving, so it never fights a drag.
function CheckSide(force)
  if Cfg.autoPos then return end
  local wx = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGX#'))
  local wy = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGY#'))
  if not (wx and wy) then return end
  local moved = (wx ~= State.lastWX or wy ~= State.lastWY)
  State.lastWX, State.lastWY = wx, wy
  if moved and not force then return end

  local bx, by, bw, bh = baseBarRect()
  local cx, cy = wx + bx + bw / 2, wy + by + bh / 2
  local ax, ay, aw, ah = workAreaAt(cx, cy)
  local want
  if Cfg.horizontal then want = (cy < ay + ah / 2) and 'top' or 'bottom'
  else want = (cx < ax + aw / 2) and 'left' or 'right' end
  if want == Cfg.edge then return end

  -- Flip sides, moving the window so the bar itself stays where it is on screen.
  ApplyEdge(want)
  local nx, ny = baseBarRect()
  local nwx, nwy = round(wx + bx - nx), round(wy + by - ny)
  SKIN:Bang('!Move', tostring(nwx), tostring(nwy))
  State.lastWX, State.lastWY = nwx, nwy
  State.labelFor = nil
  if not State.running then Layout() end
end

-- "chrome.exe" -> "chrome", as the helper lists programs.
local function procKey(p) return (p:lower():gsub('^.*[\\/]', ''):gsub('%.exe$', '')) end

-- Called every skin update (once a second): running indicators, late icons, dock side.
function Update()
  if State.needRefresh or not Meters.bg then return 0 end
  CheckSide(false)
  local changed = false
  HelperTick()
  for i, it in ipairs(Items) do
    if it.runMeasure or (it.watch and Cfg.dots) then
      -- Running = has a window open (helper's list); else the process is running at all.
      local r = it.isRunning or false
      if State.winSet then
        r = (it.process and State.winSet[procKey(it.process)] or it.watch and State.winSet['=' .. it.watch]) == true
      elseif it.runMeasure then r = it.runMeasure:GetValue() > 0 end
      if r ~= it.isRunning then it.isRunning = r; changed = true end
    end
    if it.extract and not it.iconSet then
      it.pendingPolls = (it.pendingPolls or 0) + 1
      if it.pendingPolls == 5 then
        -- A stand-in until the icon arrives.
        SetIconImage(i, SKIN:GetVariable('@') .. 'Images\\System\\app.png')
        changed = true
      end
      -- Just after Windows starts it may not hand out icons yet, so ask again: after 2, 4,
      -- 8, 16 and then every 30 seconds, for about five minutes.
      if it.pendingPolls >= (it.iconRetryAt or 2) and it.pendingPolls < 300 then
        it.iconWait = math.min(30, (it.iconWait or 1) * 2)
        it.iconRetryAt = it.pendingPolls + it.iconWait
        SKIN:Bang('!CommandMeasure', 'IconParent' .. i, 'Update')
        SKIN:Bang('!UpdateMeasure', 'IconParent' .. i)
      end
    end
  end
  if Cfg.np and NpPoll() then changed = true end
  if changed and not State.running then Layout() end
  return 0
end

function SetIconImage(i, path)
  SKIN:Bang('!SetOption', 'Icon' .. i, 'ImageName', path)
  SKIN:Bang('!UpdateMeter', 'Icon' .. i)
end

-- Called when FileView has finished with an app's icon. When Windows gives it no icon,
-- FileView writes an empty file and still reports success, so the file is checked.
function IconReady(i)
  local it = Items[i]
  if not it or it.iconSet then return false end
  local m = SKIN:GetMeasure('IconChild' .. i)
  if not m then return false end
  local p = m:GetStringValue()
  if p == nil or p == '' then return false end
  local data = readFile(p)
  if not data or #data < 100 then return false end
  it.iconSet = true
  SetIconImage(i, p)
  if not State.running then Layout() end
  return true
end

-- ------------------------------------------------------------------
-- Mouse events
-- ------------------------------------------------------------------
function Kick()
  if not State.running then
    State.running = true
    SKIN:Bang('!CommandMeasure', 'MeasureAnim', 'Execute 1')
  end
end

local function showContent()
  if State.hiddenApplied then
    State.hiddenApplied = false
    SKIN:Bang('!ShowMeterGroup', 'DockBase')
    SKIN:Bang('!ShowMeterGroup', 'DockContent')
    Meters.reveal:Hide()
    for _, it in ipairs(Items) do
      if it.dot and not (Cfg.dots and it.isRunning) then it.dot:Hide() end
    end
  end
end

function DockEnter()
  State.entered = true
  State.hideCountdown = 0
  State.hideT = 0
  if State.hiddenApplied then
    showContent()
    SKIN:Bang('!SetTransparency', '255')
  end
  if Cfg.magnify and not State.npHover then State.At = 1 end
  Kick()
end

function DockLeave()
  State.entered = false
  State.At = 0
  State.hovered = nil
  State.npHover = false
  if Cfg.autoHide then State.hideCountdown = Cfg.hideFrames end
  Kick()
end

function Hover(i)
  if Items[i] == nil then return end
  State.hovered = i
  State.ft = Geo.base[i]
  if State.A < 0.05 then State.f = State.ft end
  if Cfg.magnify then State.At = 1 end
  if not Cfg.magnify then
    local m = Items[i].np and 'NpArt' or ('Icon' .. i)
    SKIN:Bang('!SetOption', m, 'ColorMatrix5', '0.18;0.18;0.18;0;1')
    SKIN:Bang('!UpdateMeter', m)
  end
  if not State.entered then DockEnter() end
  Kick()
end

function Leave(i)
  if State.hovered == i then State.hovered = nil end
  if not Cfg.magnify and Items[i] then
    local m = Items[i].np and 'NpArt' or ('Icon' .. i)
    SKIN:Bang('!SetOption', m, 'ColorMatrix5', '0;0;0;0;1')
    SKIN:Bang('!UpdateMeter', m)
  end
  Kick()
end

function Launch(i)
  if Cfg.bounce then
    State.bounce[i] = 0
    Kick()
  end
end

-- ------------------------------------------------------------------
-- Adding apps
-- ------------------------------------------------------------------
function AddApp()
  local m = SKIN:GetMeasure('MeasureAddApp')
  local out = m and m:GetStringValue() or ''
  local lines = {}
  for line in (out .. '\n'):gmatch('([^\r\n]*)\r?\n') do
    local l = trim(line)
    if l ~= '' then lines[#lines + 1] = l end
  end
  -- PickApp.ps1: what to open (a shortcut's target, not the shortcut), process, name, args.
  local path, proc, name, args = lines[1], lines[2], lines[3], lines[4]
  if not path or path == '' or path == '-' then return end
  if proc == '-' then proc = nil end
  if args == '-' then args = nil end
  if not name or name == '-' or name == '' then name = basename(path):gsub('%.%w+$', '') end

  local section = 'App' .. os.time()
  local o = { '', '[' .. section .. ']', 'Name=' .. name, 'Path=' .. path }
  if args then o[#o + 1] = 'Args=' .. args end
  if proc then o[#o + 1] = 'Process=' .. proc end

  local appsPath = AppsFilePath()
  local existing = readFile(appsPath) or ''
  if existing:sub(1, 2) == '\255\254' then
    -- The list was saved as UTF-16 ("Unicode"); keep that encoding.
    local fh = io.open(appsPath, 'wb')
    if not fh then return end
    local text = utf16leToUtf8(existing) .. table.concat(o, '\r\n') .. '\r\n'
    fh:write(utf8ToUtf16le(text))
    fh:close()
  else
    local fh = io.open(appsPath, 'ab')
    if not fh then
      print('Quantum Dock 2: could not write ' .. appsPath)
      return
    end
    if existing ~= '' and not existing:match('\n$') then fh:write('\r\n') end
    fh:write(table.concat(o, '\r\n') .. '\r\n')
    fh:close()
  end
  SKIN:Bang('!Refresh')
end

-- The "Manage apps" window prints "saved" when the list was changed.
function AppsEdited()
  local m = SKIN:GetMeasure('MeasureEditApps')
  local out = m and m:GetStringValue() or ''
  if out:find('saved', 1, true) then SKIN:Bang('!Refresh') end
end

-- ------------------------------------------------------------------
-- Animation + layout
-- ------------------------------------------------------------------
local function approach(cur, target, k, eps)
  local d = target - cur
  if math.abs(d) < eps then return target, true end
  return cur + d * k, false
end

function Tick()
  local settled = true
  local done

  State.A, done = approach(State.A, State.At, 0.24, 0.003); settled = settled and done
  State.f, done = approach(State.f, State.ft, 0.28, 0.05); settled = settled and done
  State.npP, done = approach(State.npP, State.npT, 0.18, 0.004); settled = settled and done

  for i, fr in pairs(State.bounce) do
    fr = fr + 1
    if fr >= BOUNCE_FRAMES then State.bounce[i] = nil else State.bounce[i] = fr; settled = false end
  end

  if State.hideCountdown > 0 then
    settled = false
    State.hideCountdown = State.hideCountdown - 1
    if State.hideCountdown == 0 and not State.entered and Cfg.autoHide then State.hideT = 1 end
  end

  if not State.hiddenApplied then
    local prev = State.hideP
    State.hideP, done = approach(State.hideP, State.hideT, 0.2, 0.01); settled = settled and done
    -- Fade out while hiding; reveal is a slide only (the window stays opaque so it keeps the cursor).
    if State.hideT == 1 and State.hideP ~= prev then
      SKIN:Bang('!SetTransparency', tostring(round(255 * (1 - State.hideP))))
    end
    if State.hideP >= 1 then
      -- Fully faded: hide everything except a thin invisible strip at the screen edge.
      State.hiddenApplied = true
      SKIN:Bang('!HideMeterGroup', 'DockContent')
      SKIN:Bang('!HideMeterGroup', 'DockBase')
      Meters.label:Hide()
      SKIN:Bang('!HideMeter', 'LabelBg')
      Meters.reveal:Show()
      SKIN:Bang('!SetTransparency', '255')
    end
  end

  if NpFadeTick() then settled = false end

  State.labelSettling = false
  Layout()
  if State.labelSettling then settled = false end

  if settled then
    State.running = false
    SKIN:Bang('!CommandMeasure', 'MeasureAnim', 'Stop 1')
  end
end

local function setRect(m, x, y, w, h)
  m:SetX(round(x)); m:SetY(round(y)); m:SetW(math.max(1, round(w))); m:SetH(math.max(1, round(h)))
end

-- Shortens text with "…" until the label shows it within maxW pixels (measured with the
-- label meter itself, so the font is exactly right). Keeps whole UTF-8 characters.
function npFitLabel(text, maxW)
  local function width(t)
    SKIN:Bang('!SetOption', 'Label', 'Text', t)
    SKIN:Bang('!UpdateMeter', 'Label')
    return Meters.label:GetW()
  end
  if text == '' or width(text) <= maxW then return text end
  local starts = {}
  for pos in text:gmatch('()[%z\1-\127\194-\244][\128-\191]*') do starts[#starts + 1] = pos end
  local lo, hi = 0, #starts - 1          -- number of characters kept
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if width(text:sub(1, starts[mid + 1] - 1) .. '\226\128\166') <= maxW then lo = mid else hi = mid - 1 end
  end
  local kept = (lo > 0) and text:sub(1, starts[lo + 1] - 1):gsub('%s+$', '') or ''
  return kept .. '\226\128\166'
end

local function gauss(d) if d > 3 then return 0 end return math.exp(-d * d / 2) end

-- Outline of a rectangle whose four corners each have their own radius, as a Shape meter path.
-- Radii are limited so neighbouring corners never overlap.
function RoundedRectPath(x, y, w, h, c)
  local maxR = math.max(0, math.min(w, h) / 2)
  local tl, tr = math.min(c.tl, maxR), math.min(c.tr, maxR)
  local br, bl = math.min(c.br, maxR), math.min(c.bl, maxR)
  local p = { string.format('%.2f,%.2f', x + tl, y) }
  local function line(px, py) p[#p + 1] = string.format('LineTo %.2f,%.2f', px, py) end
  local function arc(px, py, r)
    if r > 0 then p[#p + 1] = string.format('ArcTo %.2f,%.2f,%.2f,%.2f,0,0', px, py, r, r)
    else line(px, py) end
  end
  line(x + w - tr, y);  arc(x + w, y + tr, tr)
  line(x + w, y + h - br); arc(x + w - br, y + h, br)
  line(x + bl, y + h);  arc(x, y + h - bl, bl)
  line(x, y + tl);      arc(x + tl, y, tl)
  p[#p + 1] = 'ClosePath 1'
  return table.concat(p, ' | ')
end

-- ------------------------------------------------------------------
-- Now playing
-- ------------------------------------------------------------------
-- The helper and the dock talk through small files in %TEMP%\QuantumDock2.
function NpDir()
  return (os.getenv('TEMP') or os.getenv('TMP') or SKIN:GetVariable('@')) .. '\\QuantumDock2'
end

local function writeSmall(path, text)
  local fh = io.open(path, 'wb')
  if not fh then return false end
  fh:write(text)
  fh:close()
  return true
end

local NP_METERS = { 'NpMask', 'NpHit', 'NpTitle', 'NpArtist', 'NpTitleOld', 'NpArtistOld', 'NpBtnHi', 'NpRing', 'NpPrev', 'NpPlay', 'NpNext' }

local function waveConfig() return SKIN:GetVariable('ROOTCONFIG') .. '\\NowPlaying' end

function NpStart()
  -- The moving wave is drawn in its own small window, so each frame only redraws that strip.
  -- Top/Bottom: the moving progress wave; Left/Right: the audio visualizer.
  SKIN:Bang('!ActivateConfig', waveConfig(), Cfg.horizontal and 'Wave.ini' or 'Bars.ini')
  Np.meters = {}
  for _, name in ipairs(NP_METERS) do Np.meters[name] = SKIN:GetMeter(name) end
end

-- Apps that open a shortcut file (added from the desktop before this was handled) break
-- when the shortcut is deleted. If there are any, FixShortcuts.ps1 changes them once to open
-- what the shortcut points to; the dock's own copies of shortcuts are left alone.
function CheckShortcuts()
  local own = ((os.getenv('APPDATA') or '') .. '\\Rainmeter\\QuantumDock2-Shortcuts\\'):lower()
  for _, it in ipairs(Items) do
    local p = it.path and it.path:lower() or ''
    if (p:match('%.lnk$') or p:match('%.url$') or p:match('%.appref%-ms$'))
      and p:sub(1, #own) ~= own and readFile(it.path) then
      SKIN:Bang('!CommandMeasure', 'MeasureFixShortcuts', 'Run')
      return
    end
  end
end

function ShortcutsFixed()
  local m = SKIN:GetMeasure('MeasureFixShortcuts')
  local n = tonumber(trim(m and m:GetStringValue() or '')) or 0
  if n > 0 then SKIN:Bang('!Refresh') end
end

-- Starts the background helper (song for Now playing, open windows for the running dots).
function HelperStart()
  State.helperOn = true
  local watch = {}
  for _, it in ipairs(Items) do watch[#watch + 1] = it.watch end
  State.watchText = table.concat(watch, '\r\n')
  NpKeepAlive(true)
  State.npLaunch = os.time()
  SKIN:Bang('!CommandMeasure', 'NpHelper', 'Run')
end

-- Once a second: keeps the helper alive and reads which apps have a window open. Without a
-- fresh list (helper starting or stopped) the dots fall back to "the process is running".
function HelperTick()
  if not State.helperOn then return end
  NpKeepAlive(false)
  if not Cfg.dots then return end
  local data = readFile(NpDir() .. '\\windows.txt')
  local t, set = nil, {}
  if data then
    for line in data:gmatch('[^\r\n]+') do
      local v = line:match('^t=(%d+)$')
      if v then t = tonumber(v) else set[line:lower()] = true end
    end
  end
  local now = os.time()
  if t and now - t < 10 then
    State.winSet = set
  else
    State.winSet = nil
    -- Now playing restarts a stopped helper itself (NpPoll); otherwise do it here.
    if not Cfg.np and now - (State.npLaunch or 0) > 20 then
      State.npLaunch = now
      SKIN:Bang('!CommandMeasure', 'NpHelper', 'Run')
    end
  end
end


-- Tells the helper the dock still wants it; the helper exits when this stops.
function NpKeepAlive(force)
  local t = os.time()
  if force or t - (State.npAlive or 0) >= 5 then
    -- The very first time the folder does not exist until the helper makes it: keep trying.
    if State.watchText and writeSmall(NpDir() .. '\\watch.txt', State.watchText) then State.watchText = nil end
    if writeSmall(NpDir() .. '\\alive.txt', tostring(t)) then State.npAlive = t end
  end
end

local function npClean(s)
  -- Keep song names from being read as Rainmeter variables or breaking quoted options.
  return (s or ''):gsub('"', '\226\128\157'):gsub('#', '\239\188\131')
end

-- Reads the helper's latest report. Returns true when the dock needs a new layout.
function NpPoll()
  NpKeepAlive(false)
  local data = readFile(NpDir() .. '\\state.txt')
  local s = {}
  if data then
    for line in data:gmatch('[^\r\n]+') do
      local k, v = line:match('^(%w+)=(.*)$')
      if k then s[k] = v end
    end
  end
  -- Caught the file while the helper was writing it: try again next second.
  if data and data ~= '' and not s.t then return false end
  local now = os.time()
  local fresh = s.t and tonumber(s.t) and (now - tonumber(s.t)) < 15
  if not fresh then
    -- No report for a while: the helper stopped, so start it again.
    if now - (State.npLaunch or 0) > 20 then
      State.npLaunch = now
      SKIN:Bang('!CommandMeasure', 'NpHelper', 'Run')
    end
    s = { status = 'none' }
  end

  local changed = false
  local status = s.status or 'none'
  if status ~= 'playing' and status ~= 'paused' then status = 'none' end
  -- After a play/pause click, reports from before the player caught up would flip the
  -- button back for a moment. Keep the clicked state until the player confirms it
  -- (or for a few seconds, in case the click did not reach it).
  local ex = State.npExpect
  if ex then
    if status == ex.status or status == 'none' or now > ex.untilT then
      State.npExpect = nil
    else
      status = ex.status
    end
  end
  local title, artist = npClean(s.title), npClean(s.artist)
  local art = s.art or ''
  if art ~= '' and not readFile(art) then art = '' end
  local canPrev, canNext = s.prev ~= '0', s.next ~= '0'

  -- Between songs most players report nothing for a moment. Keep showing the last song
  -- until the player has been silent for a few seconds, so the dock does not shrink and
  -- grow again at every song change.
  if status == 'none' and Np.status ~= 'none' then
    State.npGoneSince = State.npGoneSince or now
    if now - State.npGoneSince < 4 then
      NpProgress()
      return false
    end
  else
    State.npGoneSince = nil
  end
  -- A new song whose picture has not arrived yet keeps the previous picture for a moment,
  -- rather than flashing the music-note placeholder.
  if art == '' and Np.art ~= '' and status ~= 'none' and (title ~= Np.title or State.npArtFor == title) then
    if State.npArtFor ~= title then State.npArtFor, State.npArtWait = title, now end
    if now - State.npArtWait < 3 then art = Np.art end
  else
    State.npArtFor, State.npArtWait = nil, nil
  end

  if status ~= Np.status or title ~= Np.title or artist ~= Np.artist or art ~= Np.art
    or canPrev ~= Np.canPrev or canNext ~= Np.canNext then
    Np.status, Np.title, Np.artist, Np.art = status, title, artist, art
    Np.canPrev, Np.canNext = canPrev, canNext
    changed = true
    NpApply()
  end
  Np.dur = tonumber(s.dur) or 0
  Np.pos = tonumber(s.pos) or 0
  Np.t = tonumber(s.t) or now

  local target = (status ~= 'none') and 1 or 0
  if target ~= State.npT then
    State.npT = target
    Kick()
  end
  NpProgress()
  return changed
end

-- Puts the current song into the meters.
function NpApply()
  if not Np.meters then return end
  local artPath = Np.art ~= '' and Np.art or (SKIN:GetVariable('@') .. 'Images\\System\\music.png')
  local cur = State.npCur
  -- A new song while the strip is showing: cross-fade from what was there before.
  if cur and State.npP >= 0.85 and not State.hiddenApplied then
    local textChanged = cur.title ~= Np.title or cur.artist ~= Np.artist
    local artChanged = cur.art ~= artPath
    if not Cfg.horizontal then textChanged = false end    -- no text on a Left/Right dock
    if textChanged or artChanged then NpFadeStart(cur, textChanged, artChanged) end
  end
  State.npCur = { title = Np.title, artist = Np.artist, art = artPath }
  -- Hover label (Left/Right dock).
  local it = Items[Geo.npIndex]
  if it then
    it.name = Np.title
    if State.labelFor == Geo.npIndex then State.labelFor = nil end
  end
  SKIN:Bang('!SetOption', 'NpArt', 'ImageName', artPath)
  SKIN:Bang('!SetOption', 'NpTitle', 'Text', Np.title)
  SKIN:Bang('!SetOption', 'NpArtist', 'Text', Np.artist)
  for _, m in ipairs({ 'NpArt', 'NpTitle', 'NpArtist' }) do SKIN:Bang('!UpdateMeter', m) end
  NpIcons()
end

-- Song-change cross-fade (about half a second, run by the animation clock in Tick):
-- the old picture fades out over the new one; the old text fades out, then the new fades in.
local NP_FADE_STEP = 1 / 30

function NpFadeStart(old, text, art)
  -- A change during a fade starts it again; text that is not changing is shown at once.
  State.npFade = 0
  State.npFadeText = text
  State.npFadeArt = art
  if art then
    SKIN:Bang('!SetOption', 'NpArtOld', 'ImageName', old.art)
    SKIN:Bang('!UpdateMeter', 'NpArtOld')
  end
  if text then
    SKIN:Bang('!SetOption', 'NpTitleOld', 'Text', old.title)
    SKIN:Bang('!SetOption', 'NpArtistOld', 'Text', old.artist)
  end
  NpFadeApply(0)
  Kick()
end

local function npTextAlpha(name, a, full)
  local tc = var('LabelTextColor', '250,250,250')
  SKIN:Bang('!SetOption', name, 'FontColor', tc .. ',' .. round(full * a))
  SKIN:Bang('!SetOption', name, 'FontEffectColor', '0,0,0,' .. round(70 * a))
  SKIN:Bang('!UpdateMeter', name)
end

-- f: 0 at the start of the fade, 1 at the end (also used to reset everything).
function NpFadeApply(f)
  local done = f >= 1
  local m = Np.meters or {}
  local artOld = SKIN:GetMeter('NpArtOld')
  if State.npFadeArt and not done then
    SKIN:Bang('!SetOption', 'NpArtOld', 'ImageAlpha', tostring(round(255 * (1 - f))))
    SKIN:Bang('!UpdateMeter', 'NpArtOld')
    artOld:Show()
  else
    artOld:Hide()
  end
  local aOld = State.npFadeText and not done and math.max(0, 1 - f * 2) or 0
  local aNew = State.npFadeText and not done and math.max(0, f * 2 - 1) or 1
  npTextAlpha('NpTitle', aNew, 255)
  npTextAlpha('NpArtist', aNew, 200)
  for _, name in ipairs({ 'NpTitleOld', 'NpArtistOld' }) do
    if m[name] then
      if aOld > 0 then
        npTextAlpha(name, aOld, name == 'NpTitleOld' and 255 or 200)
        m[name]:Show()
      else
        m[name]:Hide()
      end
    end
  end
  if done then State.npFade, State.npFadeText, State.npFadeArt = nil, nil, nil end
end

-- One frame of the fade; returns true while it is still running.
function NpFadeTick()
  if not State.npFade then return false end
  State.npFade = State.npFade + NP_FADE_STEP
  NpFadeApply(math.min(1, State.npFade))
  return State.npFade ~= nil
end

function NpCommand(cmd)
  if (cmd == 'previous' and Np.canPrev == false) or (cmd == 'next' and Np.canNext == false) then return end
  writeSmall(NpDir() .. '\\cmd.txt', cmd)
  if cmd == 'playpause' and Np.status ~= 'none' then
    -- Show the change straight away; the helper confirms it a moment later.
    Np.status = (Np.status == 'playing') and 'paused' or 'playing'
    State.npExpect = { status = Np.status, untilT = os.time() + 3 }
    NpApply()
    NpProgress()
    if not State.running then Layout() end
  end
end

-- The now-playing part does not magnify, so hovering it settles the icons.
function NpEnter()
  State.npHover = true
  -- On a Left/Right dock the song is shown as a label, like app names.
  State.hovered = (not Cfg.horizontal) and Geo.npIndex or nil
  State.At = 0
  if not State.entered then DockEnter() end
  Kick()
end

function NpLeave()
  State.npHover = false
  if State.hovered == Geo.npIndex then
    State.hovered = nil
    Kick()
  end
end

local function npAllowed(k)
  return not ((k == 1 and Np.canPrev == false) or (k == 3 and Np.canNext == false))
end

function NpButton(k, over)
  if over then
    NpEnter()
    if State.hovered == Geo.npIndex then State.hovered = nil end
    State.npBtn = npAllowed(k) and k or nil
  elseif State.npBtn == k then
    State.npBtn = nil
  end
  if not State.running then Layout() end
end

function NpHideAll()
  for _, m in pairs(Np.meters or {}) do if m then m:Hide() end end
  NpWaveShow(false)
end

local function npShow(name, x, y, w, h)
  local m = Np.meters[name]
  if not m then return end
  if x then m:SetX(round(x)); m:SetY(round(y)) end
  if w then m:SetW(math.max(1, round(w))); m:SetH(math.max(1, round(h))) end
  m:Show()
end

-- x, y, w, h: the now-playing slot on the canvas; artY: top of the icons (and the art).
function NpLayout(x, artY, P)
  if not Np.meters then return end
  local K, S = Geo.np, Cfg.S
  -- Everything appears once the room for it has nearly opened.
  if P < 0.85 then NpHideAll(); return end

  SKIN:Bang('!SetOption', 'NpMask', 'Shape',
    string.format('Rectangle 0,0,%d,%d,%.1f | StrokeWidth 0 | Fill Color 255,255,255,255', S, S, S * 0.22))
  SKIN:Bang('!UpdateMeter', 'NpMask')
  npShow('NpMask', x, artY)
  for _, name in ipairs({ 'NpArt', 'NpArtOld' }) do
    local art = SKIN:GetMeter(name)
    art:SetX(0); art:SetY(0); art:SetW(S); art:SetH(S)
  end

  local centers, cy
  if not Cfg.horizontal then
    -- Left/Right dock: just the art (hover it for the song) and the buttons under it.
    npShow('NpHit', x, artY, S, S)
    for _, name in ipairs({ 'NpTitle', 'NpArtist', 'NpTitleOld', 'NpArtistOld' }) do Np.meters[name]:Hide() end
    if State.npFade then NpFadeApply(math.min(1, State.npFade)) else SKIN:GetMeter('NpArtOld'):Hide() end
    State.npProg = nil
    local cx = x + S / 2
    State.npViz = { x = cx - K.vizW / 2, y = artY + S + K.gapCtl }
    NpBars()
    cy = artY + S + K.gapCtl + K.vizH + K.gapCtl + K.play / 2
    centers = { cx - K.play / 2 - K.chev / 2, cx, cx + K.play / 2 + K.chev / 2 }
    NpButtons(centers, cy)
    return
  end

  -- Song name level with the top of the art, the progress bar level with its foot and
  -- the artist evenly between them (offsets measured on screen; they follow the icon size).
  local tx = x + S + K.gapArt
  npShow('NpHit', x, artY, S + K.gapArt + K.textW, S)
  npShow('NpTitle', tx, artY - round(K.titlePt * 0.4))
  npShow('NpArtist', tx, artY + round(S * 0.34))
  -- The fading copies sit exactly over the current text; NpFadeApply shows them.
  for _, pair in ipairs({ { 'NpTitleOld', 'NpTitle' }, { 'NpArtistOld', 'NpArtist' } }) do
    local o, n = Np.meters[pair[1]], Np.meters[pair[2]]
    if o and n then o:SetX(n:GetX()); o:SetY(n:GetY()) end
  end
  if State.npFade then NpFadeApply(math.min(1, State.npFade))
  else
    SKIN:GetMeter('NpArtOld'):Hide()
    Np.meters.NpTitleOld:Hide()
    Np.meters.NpArtistOld:Hide()
  end
  State.npProg = { x = tx + 1, y = artY + S - math.ceil(K.amp) - 1, w = K.textW - 2 }
  NpProgress()

  -- Buttons: < (play) >
  cy = artY + S / 2
  local bx = tx + K.textW + K.gapCtl
  centers = { bx + K.chev / 2, bx + K.chev + K.play / 2, bx + K.chev + K.play + K.chev / 2 }
  NpButtons(centers, cy)
end

-- Draws < (play) >. The icons are shapes around the same centres as the circle, not font
-- characters: where a character lands depends on the font, its size and Rainmeter's version.
function NpIcons()
  local at = State.npIconsAt
  if not at then return end
  local K = Geo.np
  local tc = var('LabelTextColor', '250,250,250')
  local cx, cy = at.centers[2], at.cy
  local n = 0
  local function shape(def)
    n = n + 1
    SKIN:Bang('!SetOption', 'NpRing', n == 1 and 'Shape' or ('Shape' .. n), def)
  end
  local function path(name, def, close, width, alpha)
    SKIN:Bang('!SetOption', 'NpRing', name, def .. ' | ClosePath ' .. close)
    shape(string.format('Path %s | StrokeWidth %.1f | Stroke Color %s,%d | Fill Color 0,0,0,0 | StrokeLineJoin Round | StrokeStartCap Round | StrokeEndCap Round',
      name, width, tc, alpha))
  end
  shape(string.format('Ellipse %.1f,%.1f,%.1f | StrokeWidth 1.4 | Stroke Color %s,200 | Fill Color 0,0,0,0', cx, cy, K.play / 2 - 1, tc))
  -- Arrows; dimmed when the player does not allow them (a single file has no next song).
  local hh = math.max(3, round(K.play * 0.19))
  for k, dir in pairs({ [1] = 1, [3] = -1 }) do
    local x, w = at.centers[k], hh / 4 * dir * (Cfg.horizontal and 2 or 1)
    local allowed
    if k == 1 then allowed = Np.canPrev ~= false else allowed = Np.canNext ~= false end
    path('Arrow' .. k, string.format('%.2f,%.2f | LineTo %.2f,%.2f | LineTo %.2f,%.2f', x + w, cy - hh, x - w, cy, x + w, cy + hh),
      0, 1.2, allowed and 235 or 70)
  end
  if Np.status == 'playing' then
    -- Two bars on whole pixels (cx is on a half pixel, so the gap is an odd number).
    local bw = math.max(1, round(K.play * 0.05))
    local half = math.floor(K.play * 0.05) + 0.5
    for _, x in ipairs({ cx - half - bw, cx + half }) do
      shape(string.format('Rectangle %.1f,%.1f,%d,%d | StrokeWidth 0 | Fill Color %s,235', x, cy - hh, bw, 2 * hh, tc))
    end
  else
    -- A triangle with its three corners equally far from the circle.
    local r = 2 * hh / math.sqrt(3)
    path('PlayIcon', string.format('%.2f,%.2f | LineTo %.2f,%.2f | LineTo %.2f,%.2f', cx - r / 2, cy - hh, cx + r, cy, cx - r / 2, cy + hh), 1, 1.4, 235)
    shape('Rectangle 0,0,0,0 | StrokeWidth 0')    -- replaces the second pause bar
  end
  SKIN:Bang('!UpdateMeter', 'NpRing')
end

-- Places < (play) > with their centres at centers[1..3], all at height cy.
function NpButtons(centers, cy)
  local K = Geo.np
  -- Snapped so that the pause bars fall on whole pixels and stay sharp.
  centers = { round(centers[1]) + 0.5, round(centers[2]) + 0.5, round(centers[3]) + 0.5 }
  cy = round(cy)
  for k, name in ipairs({ 'NpPrev', 'NpPlay', 'NpNext' }) do
    npShow(name, centers[k] - (k == 2 and K.play or K.chev) / 2, cy - K.play / 2)
  end
  State.npIconsAt = { centers = centers, cy = cy }
  NpIcons()
  npShow('NpRing')
  if State.npBtn then
    local r = (State.npBtn == 2) and (K.play / 2 - 1) or (K.chev / 2 + 1)
    SKIN:Bang('!SetOption', 'NpBtnHi', 'Shape',
      string.format('Ellipse %.1f,%.1f,%.1f | StrokeWidth 0 | Fill Color 255,255,255,50', centers[State.npBtn], cy, r))
    SKIN:Bang('!UpdateMeter', 'NpBtnHi')
    npShow('NpBtnHi')
  else
    Np.meters.NpBtnHi:Hide()
  end
end

-- Progress bar in the style of Android's Material 3 wavy progress: the played part is a
-- moving wave (flat while paused), the rest a thin straight line. It is drawn by the wave
-- window (NowPlaying\Wave.ini), which this places over the dock. Players that report no
-- length get no bar.
function NpWaveShow(on)
  if on == State.npWaveOn then return end
  State.npWaveOn = on
  SKIN:Bang(on and '!Show' or '!Hide', waveConfig())
  if on then SKIN:Bang('!ZPos', Cfg.onTop and '1' or '0', waveConfig()) end
end

-- The wave window has just loaded: send it everything again.
function NpWaveReady()
  State.waveKey, State.waveX, State.waveY, State.npWaveOn = nil, nil, nil, nil
  SKIN:Bang('!ClickThrough', '1', waveConfig())
  SKIN:Bang('!Draggable', '0', waveConfig())
  SKIN:Bang('!SnapEdges', '0', waveConfig())
  SKIN:Bang('!KeepOnScreen', '0', waveConfig())
  NpProgress()
  if not State.npWaveOn then NpWaveShow(false) end
end

-- Left/Right dock: places the visualizer window (NowPlaying\Bars.ini) between the art and
-- the buttons and tells it whether music is playing.
function NpBars()
  local p = State.npViz
  if not Cfg.np then return end
  if not p or Np.status == 'none' or State.npP < 0.85 or State.hiddenApplied or State.hideT == 1 then
    NpWaveShow(false)
    return
  end
  local K = Geo.np
  local pad = 2
  local wx = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGX#')) or 0
  local wy = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGY#')) or 0
  local X, Y = round(wx + p.x - pad), round(wy + p.y - pad)
  if X ~= State.waveX or Y ~= State.waveY then
    State.waveX, State.waveY = X, Y
    SKIN:Bang('!Move', tostring(X), tostring(Y), waveConfig())
  end
  local key = string.format('Set(%d,%d,%d,%d,\'%s\')', K.vizW, K.vizH, pad,
    Np.status == 'playing' and 1 or 0, var('LabelTextColor', '250,250,250'))
  if key ~= State.waveKey then
    State.waveKey = key
    SKIN:Bang('!CommandMeasure', 'BarsScript', key, waveConfig())
  end
  NpWaveShow(true)
end

function NpProgress()
  if not Cfg.horizontal then return NpBars() end
  local p = State.npProg
  if not Cfg.np then return end
  if not p or Np.dur <= 0 or State.npP < 0.85 or State.hiddenApplied or State.hideT == 1 then
    NpWaveShow(false)
    return
  end
  local pos = Np.pos
  if Np.status == 'playing' then pos = pos + (os.time() - Np.t) end
  local played = round(p.w * clamp(pos / Np.dur, 0, 1) * 2) / 2
  local K = Geo.np
  local amp = K.amp
  local pad = 3
  local h = math.ceil(2 * amp + 6)

  local wx = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGX#')) or 0
  local wy = tonumber(SKIN:ReplaceVariables('#CURRENTCONFIGY#')) or 0
  local X, Y = round(wx + p.x - pad), round(wy + p.y - h / 2)
  if X ~= State.waveX or Y ~= State.waveY then
    State.waveX, State.waveY = X, Y
    SKIN:Bang('!Move', tostring(X), tostring(Y), waveConfig())
  end
  local key = string.format('Set(%d,%d,%d,%.1f,%d,%.2f,%.2f,\'%s\')', p.w, h, pad, played,
    Np.status == 'playing' and 1 or 0, amp, K.wave, var('LabelTextColor', '250,250,250'))
  if key ~= State.waveKey then
    State.waveKey = key
    SKIN:Bang('!CommandMeasure', 'WaveScript', key, waveConfig())
  end
  NpWaveShow(true)
end

function Layout()
  if not Meters.bg then return end
  local S, G, n = Cfg.S, Cfg.G, #Items
  local A, f = State.A, State.f
  local unit = S + G

  -- Item lengths along the dock after magnification.
  -- The now-playing part grows in and out (P) and never magnifies.
  local P = State.npP
  local len, gap = {}, {}
  for i, it in ipairs(Items) do
    if it.sep then len[i] = sepLen()
    elseif it.np then len[i] = Geo.np.len
    else
      local d = math.abs(Geo.base[i] - f) / unit
      len[i] = S * (1 + (Cfg.M - 1) * A * gauss(d))
    end
    gap[i] = G
    if it.npPart then len[i] = len[i] * P; gap[i] = G * P end
  end

  -- Sequential magnified centers, then shift so that the focus point stays put.
  local c, pos = {}, 0
  for i = 1, n do
    if i > 1 then pos = pos + gap[i] end
    c[i] = pos + len[i] / 2
    pos = pos + len[i]
  end
  local shift = 0
  if n > 0 then
    local b = Geo.base
    local mapped
    if f <= b[1] then mapped = c[1] + (f - b[1])
    elseif f >= b[n] then mapped = c[n] + (f - b[n])
    else
      for k = 1, n - 1 do
        if f >= b[k] and f <= b[k + 1] then
          local t = (b[k + 1] > b[k]) and (f - b[k]) / (b[k + 1] - b[k]) or 0
          mapped = c[k] + t * (c[k + 1] - c[k])
          break
        end
      end
    end
    shift = f - (mapped or f)
  end
  -- Keep the dock centred while the now-playing part grows or shrinks.
  shift = shift + (1 - P) * Geo.npExtra / 2

  local O = Geo.origin
  local EM, padEdge, T = Cfg.EM, Cfg.padEdge, Geo.T
  local sink = EM * State.hideP

  -- Bar
  local firstStart = n > 0 and (c[1] - len[1] / 2 + shift) or 0
  local lastEnd = n > 0 and (c[n] + len[n] / 2 + shift) or 0
  local barV = O + firstStart - Cfg.padStart
  local barLen = (lastEnd - firstStart) + Cfg.padStart + Cfg.padEnd
  local bx, by, bw, bh = toCanvas(barV, barLen, EM - sink, T)
  SKIN:Bang('!SetOption', 'Background', 'BgPath', RoundedRectPath(bx + 0.5, by + 0.5, bw - 1, bh - 1, Cfg.corners))
  SKIN:Bang('!SetOption', 'Background', 'Shape',
    string.format('Path BgPath | Fill LinearGradient BgGrad | StrokeWidth 1 | Stroke Color 255,255,255,%d', Cfg.borderOpacity))
  SKIN:Bang('!UpdateMeter', 'Background')

  -- Mouse catcher: the bar plus the gap to the screen edge.
  local hx, hy, hw, hh = toCanvas(barV, barLen, 0, EM + T)
  setRect(Meters.hit, hx, hy, hw, hh)
  -- Reveal strip at the very edge, used while hidden.
  local base0 = O - Cfg.padStart
  local rx, ry, rw, rh = toCanvas(base0, Geo.Lb + Cfg.padStart + Cfg.padEnd, 0, 4)
  setRect(Meters.reveal, rx, ry, rw, rh)

  -- Items
  local labelItem = nil
  local npShown = P > 0.02 and not State.hiddenApplied
  for i, it in ipairs(Items) do
    local v = O + c[i] + shift
    if it.npPart and not npShown then
      it.meter:Hide()
      if it.np then NpHideAll() end
    elseif it.np then
      local x, y = toCanvas(v - len[i] / 2, len[i], EM - sink + padEdge, S)
      NpLayout(x, y, P)
      if State.hovered == i and P >= 0.85 then
        labelItem = { i = i, v = v - len[i] / 2 + S / 2, top = EM - sink + padEdge + S, np = true }
      end
    elseif it.sep then
      local L = S * 0.7
      local x, y, w, h = toCanvas(v - 0.5, 1, EM - sink + padEdge + (S - L) / 2, L)
      setRect(it.meter, x, y, w, h)
      if it.npPart then it.meter:Show() end
    else
      local s = len[i]
      local b = 0
      local fr = State.bounce[i]
      if fr then
        local p = fr / BOUNCE_FRAMES
        b = S * 0.45 * math.abs(math.sin(p * math.pi * 2)) * (1 - p)
      end
      local x, y, w, h = toCanvas(v - s / 2, s, EM - sink + padEdge + b, s)
      setRect(it.meter, x, y, w, h)
      if it.npPart then it.meter:Show() end
      if it.dot then
        if Cfg.dots and it.isRunning and not State.hiddenApplied then
          local dx, dy = toCanvas(v - 3, 6, EM - sink + math.max(1, padEdge / 2 - 3), 6)
          it.dot:SetX(round(dx)); it.dot:SetY(round(dy))
          it.dot:Show()
        else
          it.dot:Hide()
        end
      end
      if State.hovered == i then labelItem = { i = i, v = v, top = EM - sink + padEdge + b + s } end
    end
  end

  -- Label
  -- The song label (Left/Right dock) shows even with app names turned off: there is
  -- nowhere else to read it.
  local showLabel = labelItem and not State.hiddenApplied
    and (labelItem.np or (Cfg.labels and (not Cfg.magnify or State.A > 0.55)))
  if showLabel then
    local it = Items[labelItem.i]
    if State.labelFor ~= labelItem.i then
      State.labelFor = labelItem.i
      Meters.label:Show()
      if labelItem.np then
        -- Song on the first line, artist on the second, each shortened with "…" to fit.
        local maxW = Geo.labelSpace - LABEL_PAD_X * 2 - 12
        local lines = { npFitLabel(Np.title, maxW) }
        if Np.artist ~= '' then lines[2] = npFitLabel(Np.artist, maxW) end
        SKIN:Bang('!SetOption', 'Label', 'Text', table.concat(lines, '#CRLF#'))
      else
        SKIN:Bang('!SetOption', 'Label', 'Text', it.name)
      end
    end
    -- Measure the text only after the meter is visible and updated; a hidden meter
    -- reports a stale size. Keep animating until the measured size stops changing.
    SKIN:Bang('!UpdateMeter', 'Label')
    local tw, th = Meters.label:GetW(), Meters.label:GetH()
    if tw ~= State.labelW or th ~= State.labelH then
      State.labelW, State.labelH = tw, th
      State.labelSettling = true
    end
    local lw, lh = tw + LABEL_PAD_X * 2, th + LABEL_PAD_Y * 2
    local mainL, crossL = lw, lh
    if not Cfg.horizontal then mainL, crossL = lh, lw end
    local lx, ly, w2, h2 = toCanvas(labelItem.v - mainL / 2, mainL, labelItem.top + 8, crossL)
    SKIN:Bang('!SetOption', 'LabelBg', 'Shape',
      string.format('Rectangle %d,%d,%d,%d,%d | Fill Color %s,225 | StrokeWidth 0',
        round(lx), round(ly), round(w2), round(h2), round(math.min(8, h2 / 2)), var('LabelColor', '30,30,30')))
    SKIN:Bang('!UpdateMeter', 'LabelBg')
    SKIN:Bang('!ShowMeter', 'LabelBg')
    Meters.label:SetX(round(lx + LABEL_PAD_X)); Meters.label:SetY(round(ly + LABEL_PAD_Y))
    Meters.label:Show()
  else
    State.labelFor = nil
    Meters.label:Hide()
    SKIN:Bang('!HideMeter', 'LabelBg')
  end

  SKIN:Bang('!Redraw')
end
