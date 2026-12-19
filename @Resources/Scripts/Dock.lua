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
  npHover = false,          -- cursor is over the now-playing card
  npBtn = nil,              -- hovered card button (1 prev, 2 play/pause, 3 next)
}
-- Now playing: what the helper (Scripts\NowPlaying.ps1) last reported.
local Np = { status = 'none', title = '', artist = '', art = '', color = '', dur = 0, pos = 0, t = 0 }
local NP_FALLBACK_COLOR = '124,92,255'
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
      if proc and proc:lower() ~= 'none' and proc ~= '' then it.process = proc end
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
  -- Now playing: Off, Tile (album art icon) or Card (art, song, progress and buttons).
  -- A card needs a horizontal dock; on a vertical dock it is shown as a tile.
  local np = var('NowPlaying', 'Off'):lower()
  if np ~= 'tile' and np ~= 'card' then np = 'off' end
  if np == 'card' and not Cfg.horizontal then np = 'tile' end
  Cfg.np = np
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

-- Size of the now-playing card, which sits inside the bar like a wide icon.
local function cardGeometry()
  local S, T = Cfg.S, Geo.T
  local inset = clamp(math.floor(math.min(Cfg.padEdge, Cfg.padFar) / 2), 2, 6)
  local H = math.max(S, T - 2 * inset)
  local ip = math.max(3, round(H * 0.1))
  local K = { H = H, inset = inset, ip = ip, art = H - 2 * ip, gapA = math.max(6, round(H * 0.22)),
    textW = math.max(110, round(H * 2.9)), btn = math.max(16, round(H * 0.62)),
    titlePt = math.max(7, round(H * 0.235)), artistPt = math.max(6, round(H * 0.19)) }
  K.len = ip + K.art + K.gapA + K.textW + 6 + 3 * K.btn + ip
  K.radius = clamp(Cfg.radius - inset, 3, H / 2)
  Geo.card = K
end

local function itemLen(it)
  if it.sep then return sepLen() end
  if it.np and Cfg.np == 'card' then return Geo.card.len end
  return Cfg.S
end

local function computeGeometry()
  local S, G = Cfg.S, Cfg.G
  Geo.T = S + Cfg.padEdge + Cfg.padFar             -- bar thickness
  if Cfg.np ~= 'off' then cardGeometry() end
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
        w('Index=1')
        w('UpdateDivider=-1')
        w('')
      end
    end
  end
  if Cfg.np ~= 'off' then
    local i = Geo.npIndex
    local tile = Cfg.np == 'tile'
    w('; ---- Now playing (' .. Cfg.np .. ') ----')
    w('[NpHelper]')
    w('Measure=Plugin')
    w('Plugin=RunCommand')
    w('Program=powershell.exe')
    w('Parameter=-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "#@#Scripts\\NowPlaying.ps1" -Dir "' .. NpDir() .. '"')
    w('State=Hide')
    w('OutputType=UTF8')
    w('Timeout=-1')
    w('')
    w('[NpSep]')
    w('Meter=Image')
    w('SolidColor=#IndicatorColor#,90')
    w('W=1')
    w('H=1')
    w('Hidden=1')
    w('Group=DockContent | NowPlaying')
    w('')
    if not tile then
      w('[NpCard]')
      w('Meter=Shape')
      w('Shape=Rectangle 0,0,1,1 | StrokeWidth 0 | Fill Color 0,0,0,0')
      w('NpGrad=0 | ' .. NP_FALLBACK_COLOR .. ',120 ; 0.0 | ' .. NP_FALLBACK_COLOR .. ',40 ; 1.0')
      w('Hidden=1')
      w('Group=DockContent | NowPlaying')
      w('')
    end
    w('[NpMask]')
    w('; Rounds the corners of the album art below.')
    w('Meter=Shape')
    w('Shape=Rectangle 0,0,1,1 | StrokeWidth 0 | Fill Color 255,255,255,255')
    w('Hidden=1')
    w('Group=DockContent | NowPlaying')
    w('')
    w('[NpArt]')
    w('Meter=Image')
    w('Container=NpMask')
    w('ImageName=#@#Images\\System\\music.png')
    w('PreserveAspectRatio=2')
    w('X=0')
    w('Y=0')
    w('W=' .. S)
    w('H=' .. S)
    w('AntiAlias=1')
    w('Group=DockContent | NowPlaying')
    w('')
    w('[NpHit]')
    w('Meter=Image')
    w('SolidColor=0,0,0,1')
    w('W=1')
    w('H=1')
    w('Hidden=1')
    w('Group=DockContent | NowPlaying')
    if tile then
      w('MouseOverAction=[!CommandMeasure ScriptDock "Hover(' .. i .. ')"]')
      w('MouseLeaveAction=[!CommandMeasure ScriptDock "Leave(' .. i .. ')"]')
    else
      w('MouseOverAction=[!CommandMeasure ScriptDock "NpEnter()"]')
      w('MouseLeaveAction=[!CommandMeasure ScriptDock "NpLeave()"]')
    end
    w('LeftMouseUpAction=[!CommandMeasure ScriptDock "NpCommand(\'playpause\')"]')
    w('MouseScrollUpAction=[!CommandMeasure ScriptDock "NpCommand(\'previous\')"]')
    w('MouseScrollDownAction=[!CommandMeasure ScriptDock "NpCommand(\'next\')"]')
    w('')
    if tile then
      w('[NpDot]')
      w('Meter=Shape')
      w('Shape=Ellipse 3,3,2.5 | Fill Color #IndicatorColor#,235 | StrokeWidth 0')
      w('Hidden=1')
      w('Group=DockContent | NowPlaying')
      w('')
    else
      local K = Geo.card
      local function text(name, pt, alpha, weight)
        w('[' .. name .. ']')
        w('Meter=String')
        w('FontFace=Segoe UI Variable Text')
        w('FontSize=' .. pt)
        w('FontWeight=' .. weight)
        w('FontColor=#LabelTextColor#,' .. alpha)
        w('StringEffect=Shadow')
        w('FontEffectColor=0,0,0,70')
        w('ClipString=1')
        w('W=' .. K.textW)
        w('AntiAlias=1')
        w('Hidden=1')
        w('Group=DockContent | NowPlaying')
        w('')
      end
      text('NpTitle', K.titlePt, 255, 600)
      text('NpArtist', K.artistPt, 190, 400)
      w('[NpProg]')
      w('Meter=Shape')
      w('Shape=Rectangle 0,0,1,1 | StrokeWidth 0 | Fill Color 0,0,0,0')
      w('Hidden=1')
      w('Group=DockContent | NowPlaying')
      w('')
      w('[NpBtnHi]')
      w('Meter=Shape')
      w('Shape=Ellipse 0,0,1 | StrokeWidth 0 | Fill Color 255,255,255,40')
      w('Hidden=1')
      w('Group=DockContent | NowPlaying')
      w('')
      local btns = { { 'NpPrev', 0xE892, 'previous' }, { 'NpPlay', 0xE768, 'playpause' }, { 'NpNext', 0xE893, 'next' } }
      for k, b in ipairs(btns) do
        w('[' .. b[1] .. ']')
        w('Meter=String')
        w('FontFace=Segoe MDL2 Assets')
        w('FontSize=' .. math.max(7, round(K.btn * 0.36)))
        w('FontColor=#LabelTextColor#,235')
        w('StringEffect=Shadow')
        w('FontEffectColor=0,0,0,70')
        w('StringAlign=CenterCenter')
        w('SolidColor=0,0,0,1')
        w('W=' .. K.btn)
        w('H=' .. K.btn)
        w('Text=' .. utf8char(b[2]))
        w('AntiAlias=1')
        w('Hidden=1')
        w('Group=DockContent | NowPlaying')
        w('MouseOverAction=[!CommandMeasure ScriptDock "NpButton(' .. k .. ', true)"]')
        w('MouseLeaveAction=[!CommandMeasure ScriptDock "NpButton(' .. k .. ', false)"]')
        w('LeftMouseUpAction=[!CommandMeasure ScriptDock "NpCommand(\'' .. b[3] .. '\')"]')
        w('')
      end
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
  if Cfg.np ~= 'off' then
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
      if it.np and Cfg.np == 'tile' then it.dot = SKIN:GetMeter('NpDot') end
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

  if Cfg.np ~= 'off' then NpStart() end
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

-- Called every skin update (once a second): running indicators, late icons, dock side.
function Update()
  if State.needRefresh or not Meters.bg then return 0 end
  CheckSide(false)
  local changed = false
  for i, it in ipairs(Items) do
    if it.runMeasure then
      local r = it.runMeasure:GetValue() > 0
      if r ~= it.isRunning then it.isRunning = r; changed = true end
    end
    if it.extract and not it.iconSet then
      it.pendingPolls = (it.pendingPolls or 0) + 1
      if IconReady(i, true) then changed = true
      elseif it.pendingPolls > 4 then
        SetIconImage(i, SKIN:GetVariable('@') .. 'Images\\System\\app.png')
        changed = true
      end
    end
  end
  if Cfg.np ~= 'off' and NpPoll() then changed = true end
  if changed and not State.running then Layout() end
  return 0
end

function SetIconImage(i, path)
  local it = Items[i]
  it.iconSet = true
  SKIN:Bang('!SetOption', 'Icon' .. i, 'ImageName', path)
  SKIN:Bang('!UpdateMeter', 'Icon' .. i)
end

function IconReady(i, quiet)
  local it = Items[i]
  if not it or it.iconSet then return false end
  local m = SKIN:GetMeasure('IconChild' .. i)
  if not m then return false end
  local p = m:GetStringValue()
  if p == nil or p == '' then return false end
  SetIconImage(i, p)
  if not quiet and not State.running then Layout() end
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
  local path, target, name = lines[1], lines[2], lines[3]
  if not path or path == '' or path == '-' then return end
  if target == '-' then target = nil end
  if not name or name == '-' or name == '' then name = basename(path):gsub('%.%w+$', '') end

  local section = 'App' .. os.time()
  local o = { '', '[' .. section .. ']', 'Name=' .. name, 'Path=' .. path }
  local proc = target and target:lower():match('%.exe$') and basename(target) or nil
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

local NP_METERS = { 'NpCard', 'NpMask', 'NpHit', 'NpDot', 'NpTitle', 'NpArtist', 'NpProg', 'NpBtnHi', 'NpPrev', 'NpPlay', 'NpNext' }

function NpStart()
  Np.meters = {}
  for _, name in ipairs(NP_METERS) do Np.meters[name] = SKIN:GetMeter(name) end
  NpKeepAlive(true)
  State.npLaunch = os.time()
  SKIN:Bang('!CommandMeasure', 'NpHelper', 'Run')
end

-- Tells the helper the dock still wants it; the helper exits when this stops.
function NpKeepAlive(force)
  local t = os.time()
  if force or t - (State.npAlive or 0) >= 5 then
    State.npAlive = t
    writeSmall(NpDir() .. '\\alive.txt', tostring(t))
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
  local title, artist = npClean(s.title), npClean(s.artist)
  local art = s.art or ''
  if art ~= '' and not readFile(art) then art = '' end
  local color = (s.color and s.color:match('^%d+,%d+,%d+$')) and s.color or ''
  local canPrev, canNext = s.prev ~= '0', s.next ~= '0'
  if canPrev ~= Np.canPrev or canNext ~= Np.canNext then
    Np.canPrev, Np.canNext = canPrev, canNext
    changed = true
  end
  Np.dur = tonumber(s.dur) or 0
  Np.pos = tonumber(s.pos) or 0
  Np.t = tonumber(s.t) or now

  if status ~= Np.status then
    Np.status = status
    changed = true
  end
  if title ~= Np.title or artist ~= Np.artist then
    Np.title, Np.artist = title, artist
    changed = true
  end
  if art ~= Np.art or color ~= Np.color then
    Np.art, Np.color = art, color
    changed = true
  end
  if changed then NpApply() end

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
  local it = Items[Geo.npIndex]
  if not it then return end
  local playing = Np.status == 'playing'
  local name = Np.title
  if Np.artist ~= '' then name = name .. '  \194\183  ' .. Np.artist end
  it.name = name
  it.isRunning = playing
  if State.labelFor == Geo.npIndex then State.labelFor = nil end

  SKIN:Bang('!SetOption', 'NpArt', 'ImageName', Np.art ~= '' and Np.art or (SKIN:GetVariable('@') .. 'Images\\System\\music.png'))
  SKIN:Bang('!SetOption', 'NpArt', 'ImageAlpha', (Cfg.np == 'tile' and not playing) and '150' or '255')
  SKIN:Bang('!UpdateMeter', 'NpArt')

  if Cfg.np == 'card' then
    local col = Np.color ~= '' and Np.color or NP_FALLBACK_COLOR
    SKIN:Bang('!SetOption', 'NpCard', 'NpGrad', '0 | ' .. col .. ',130 ; 0.0 | ' .. col .. ',45 ; 1.0')
    SKIN:Bang('!SetOption', 'NpTitle', 'Text', Np.title)
    SKIN:Bang('!SetOption', 'NpArtist', 'Text', Np.artist)
    SKIN:Bang('!SetOption', 'NpPlay', 'Text', utf8char(playing and 0xE769 or 0xE768))
    -- Dim the buttons the player does not allow (a single file has no previous or next song).
    local tc = var('LabelTextColor', '250,250,250')
    SKIN:Bang('!SetOption', 'NpPrev', 'FontColor', tc .. (Np.canPrev ~= false and ',235' or ',70'))
    SKIN:Bang('!SetOption', 'NpNext', 'FontColor', tc .. (Np.canNext ~= false and ',235' or ',70'))
    for _, m in ipairs({ 'NpCard', 'NpTitle', 'NpArtist', 'NpPlay', 'NpPrev', 'NpNext' }) do SKIN:Bang('!UpdateMeter', m) end
  end
end

function NpCommand(cmd)
  if (cmd == 'previous' and Np.canPrev == false) or (cmd == 'next' and Np.canNext == false) then return end
  writeSmall(NpDir() .. '\\cmd.txt', cmd)
  if cmd == 'playpause' and Np.status ~= 'none' then
    -- Show the change straight away; the helper confirms it a moment later.
    Np.status = (Np.status == 'playing') and 'paused' or 'playing'
    NpApply()
    if not State.running then Layout() end
  end
end

-- Card hover: the card does not magnify, so hovering it settles the icons.
function NpEnter()
  State.npHover = true
  State.hovered = nil
  State.At = 0
  if not State.entered then DockEnter() end
  Kick()
end

function NpLeave()
  State.npHover = false
end

local function npAllowed(k)
  return not ((k == 1 and Np.canPrev == false) or (k == 3 and Np.canNext == false))
end

function NpButton(k, over)
  if over and not npAllowed(k) then
    NpEnter()
    return
  end
  if over then
    State.npBtn = k
    NpEnter()
  elseif State.npBtn == k then
    State.npBtn = nil
  end
  if not State.running then Layout() end
end

function NpHideAll()
  for _, m in pairs(Np.meters or {}) do if m then m:Hide() end end
end

local function npShow(name, x, y, w, h)
  local m = Np.meters[name]
  if not m then return end
  if x then m:SetX(round(x)); m:SetY(round(y)) end
  if w then m:SetW(math.max(1, round(w))); m:SetH(math.max(1, round(h))) end
  m:Show()
end

local function npArt(x, y, size, radius)
  SKIN:Bang('!SetOption', 'NpMask', 'Shape',
    string.format('Rectangle 0,0,%.1f,%.1f,%.1f | StrokeWidth 0 | Fill Color 255,255,255,255', size, size, radius))
  SKIN:Bang('!UpdateMeter', 'NpMask')
  npShow('NpMask', x, y)
  local art = SKIN:GetMeter('NpArt')
  art:SetX(0); art:SetY(0); art:SetW(math.max(1, round(size))); art:SetH(math.max(1, round(size)))
end

function NpLayoutTile(x, y, w, h)
  if not Np.meters then return end
  npArt(x, y, w, w * 0.22)
end

function NpLayoutCard(x, y, w, h, P)
  if not Np.meters then return end
  local K = Geo.card
  SKIN:Bang('!SetOption', 'NpCard', 'Shape',
    string.format('Rectangle %.1f,%.1f,%.1f,%.1f,%.1f | Fill LinearGradient NpGrad | StrokeWidth 1 | Stroke Color 255,255,255,55',
      x + 0.5, y + 0.5, math.max(1, w - 1), h - 1, math.min(K.radius, w / 2)))
  SKIN:Bang('!UpdateMeter', 'NpCard')
  npShow('NpCard')
  npShow('NpHit', x, y, w, h)

  -- The contents appear once the card has nearly finished growing.
  if P < 0.9 then
    for _, m in ipairs({ 'NpMask', 'NpTitle', 'NpArtist', 'NpProg', 'NpBtnHi', 'NpPrev', 'NpPlay', 'NpNext' }) do
      if Np.meters[m] then Np.meters[m]:Hide() end
    end
    return
  end
  local ip = K.ip
  npArt(x + ip, y + ip, K.art, math.max(2, K.radius - ip))
  local tx = x + ip + K.art + K.gapA
  npShow('NpTitle', tx, y + h * 0.1)
  npShow('NpArtist', tx, y + h * 0.4)
  State.npProg = { x = tx, y = y + h - ip - 4, w = K.textW }
  NpProgress()

  local bx = x + w - ip - 3 * K.btn
  local cy = y + h / 2
  for k, name in ipairs({ 'NpPrev', 'NpPlay', 'NpNext' }) do
    npShow(name, bx + (k - 0.5) * K.btn, cy)
  end
  if State.npBtn then
    local r = K.btn * 0.46
    SKIN:Bang('!SetOption', 'NpBtnHi', 'Shape',
      string.format('Ellipse %.1f,%.1f,%.1f | StrokeWidth 0 | Fill Color 255,255,255,45', bx + (State.npBtn - 0.5) * K.btn, cy, r))
    SKIN:Bang('!UpdateMeter', 'NpBtnHi')
    npShow('NpBtnHi')
  else
    Np.meters.NpBtnHi:Hide()
  end
end

-- Progress bar under the song name (card only). Players that report no length get none.
function NpProgress()
  local p = State.npProg
  if Cfg.np ~= 'card' or not p or not Np.meters or not Np.meters.NpProg then return end
  if Np.dur <= 0 or State.npP < 0.9 or State.hiddenApplied then Np.meters.NpProg:Hide(); return end
  local pos = Np.pos
  if Np.status == 'playing' then pos = pos + (os.time() - Np.t) end
  local frac = clamp(pos / Np.dur, 0, 1)
  SKIN:Bang('!SetOption', 'NpProg', 'Shape',
    string.format('Rectangle %.1f,%.1f,%.1f,3,1.5 | StrokeWidth 0 | Fill Color 255,255,255,60', p.x, p.y, p.w))
  SKIN:Bang('!SetOption', 'NpProg', 'Shape2',
    string.format('Rectangle %.1f,%.1f,%.1f,3,1.5 | StrokeWidth 0 | Fill Color 255,255,255,230', p.x, p.y, math.max(3, p.w * frac)))
  SKIN:Bang('!UpdateMeter', 'NpProg')
  Np.meters.NpProg:Show()
  if not State.running then SKIN:Bang('!Redraw') end
end

function Layout()
  if not Meters.bg then return end
  local S, G, n = Cfg.S, Cfg.G, #Items
  local A, f = State.A, State.f
  local unit = S + G

  -- Item lengths along the dock after magnification.
  -- The now-playing part grows in and out (P) and only magnifies as a tile.
  local P = State.npP
  local len, gap = {}, {}
  for i, it in ipairs(Items) do
    if it.sep then len[i] = sepLen()
    elseif it.np and Cfg.np == 'card' then len[i] = Geo.card.len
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
    elseif it.np and Cfg.np == 'card' then
      local K = Geo.card
      local x, y, w, h = toCanvas(v - len[i] / 2, len[i], EM - sink + (T - K.H) / 2, K.H)
      NpLayoutCard(x, y, w, h, P)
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
      if it.np then NpLayoutTile(x, y, w, h) end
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
  local showLabel = Cfg.labels and labelItem and not State.hiddenApplied
    and (not Cfg.magnify or State.A > 0.55)
  if showLabel then
    local it = Items[labelItem.i]
    if State.labelFor ~= labelItem.i then
      State.labelFor = labelItem.i
      Meters.label:Show()
      SKIN:Bang('!SetOption', 'Label', 'Text', it.name)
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
