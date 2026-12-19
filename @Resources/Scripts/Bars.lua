--[[
  Quantum Dock 2 - audio visualizer (NowPlaying\Bars.ini)
  Five rounded bars that follow the loudness of five frequency bands of what the PC is
  playing. Windows passes the sound on after the volume is applied, and the bands differ a
  lot in loudness, so each bar has its own automatic range: it follows the band's recent
  loudest and quietest moments and spreads that span over the full height. The bars move
  the same at any volume, and every bar uses its whole height. The dock calls Set() with the size, colour and whether music is playing.
  While playing, the bars update about 30 times a second; when it stops they sink to dots
  and the timer stops.
]]

local B = { w = 0, h = 0, pad = 0, playing = false, color = '250,250,250', lv = {}, running = false,
  hi = {}, lo = {} }      -- each band's recent loudest and quietest level, in dB
local DRIFT = 0.25        -- dB per frame that hi falls and lo rises back towards the sound
local MIN_SPAN = 8        -- dB; a steadier band still moves, without magnifying noise
local SILENCE = -92       -- below this there is no sound at all
-- Which band each bar shows, left to right: the lowest band in the middle, the highest
-- at the ends, so the bars rise and fall from the centre.
local ORDER = { 4, 2, 0, 1, 3 }
local N = #ORDER

function Initialize()
  for i = 1, N do B.lv[i], B.hi[i], B.lo[i] = 0, -100, 0 end
end

local function run(on)
  if on == B.running then return end
  B.running = on
  SKIN:Bang('!CommandMeasure', 'BarsTimer', on and 'Execute 1' or 'Stop 1')
end

local function draw()
  local box = SKIN:GetMeter('Box')
  box:SetW(math.max(1, math.floor(B.w + 2 * B.pad + 0.5)))
  box:SetH(math.max(1, math.floor(B.h + 2 * B.pad + 0.5)))
  -- Bars and the gaps between them are equally wide.
  local bw = B.w / (2 * N - 1)
  local cy = B.pad + B.h / 2
  for i = 1, N do
    local x = B.pad + (i - 1) * 2 * bw + bw / 2
    -- A dot at rest, up to the full height at full loudness.
    local len = math.max(0.5, (B.h - bw) * B.lv[i])
    SKIN:Bang('!SetOption', 'Bars', i == 1 and 'Shape' or ('Shape' .. i), string.format(
      'Line %.2f,%.2f,%.2f,%.2f | StrokeWidth %.2f | Stroke Color %s,180 | StrokeStartCap Round | StrokeEndCap Round',
      x, cy - len / 2, x, cy + len / 2, bw, B.color))
  end
  SKIN:Bang('!UpdateMeter', '*')
  SKIN:Bang('!Redraw')
end

-- w, h: area of the bars; pad: room for the round ends; playing: 1 or 0; color: "r,g,b".
function Set(w, h, pad, playing, color)
  B.w, B.h, B.pad = w, h, pad
  B.playing = playing == 1
  B.color = color or B.color
  draw()
  run(true)
end

function Frame()
  if B.playing then SKIN:Bang('!UpdateMeasureGroup', 'Audio') end
  -- Band values are 0..1 over -100..0 dB (Sensitivity=100 in Bars.ini).
  local db, loudest = {}, -100
  for i = 1, N do
    local m = SKIN:GetMeasure('Band' .. ORDER[i])
    db[i] = (m and math.min(1, math.max(0, m:GetValue())) or 0) * 100 - 100
    if db[i] > loudest then loudest = db[i] end
  end
  local moving = false
  for i = 1, N do
    local target = 0
    if B.playing and loudest > SILENCE then
      B.hi[i] = math.max(db[i], B.hi[i] - DRIFT)
      B.lo[i] = math.min(db[i], B.lo[i] + DRIFT)
      local span = math.max(MIN_SPAN, B.hi[i] - B.lo[i])
      local lo = math.min(B.lo[i], B.hi[i] - span)
      target = math.min(1, math.max(0, (db[i] - lo) / span))
      target = 0.08 + 0.92 * target ^ 1.4     -- quiet moments sink low, beats stand out
    end
    -- Rise at once on a beat, fall quickly after it.
    local k = (target > B.lv[i]) and 0.8 or 0.35
    B.lv[i] = B.lv[i] + (target - B.lv[i]) * k
    if B.lv[i] < 0.01 then B.lv[i] = 0 end
    if B.lv[i] > 0 then moving = true end
  end
  draw()
  if not B.playing and not moving then run(false) end
end
