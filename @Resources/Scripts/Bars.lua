--[[
  Quantum Dock 2 - audio visualizer (NowPlaying\Bars.ini)
  Five rounded bars that follow the loudness of five frequency bands of what the PC is
  playing. Windows passes the sound on after the volume is applied, so the bars follow
  loudness relative to the recent peak (automatic gain): they move the same at any volume. The dock calls Set() with the size, colour and whether music is playing.
  While playing, the bars update about 30 times a second; when it stops they sink to dots
  and the timer stops.
]]

local B = { w = 0, h = 0, pad = 0, playing = false, color = '250,250,250', lv = {}, running = false,
  peak = -100 }           -- loudest band lately, in dB (falls slowly)
local RANGE = 30          -- dB below the recent peak that still shows as a bar
local SILENCE = -92       -- below this there is no sound at all
-- Which band each bar shows, left to right: the lowest band in the middle, the highest
-- at the ends, so the bars rise and fall from the centre.
local ORDER = { 4, 2, 0, 1, 3 }
local N = #ORDER

function Initialize()
  for i = 1, N do B.lv[i] = 0 end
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
      'Line %.2f,%.2f,%.2f,%.2f | StrokeWidth %.2f | Stroke Color %s,235 | StrokeStartCap Round | StrokeEndCap Round',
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
  B.peak = math.max(loudest, B.peak - 0.15)
  local moving = false
  for i = 1, N do
    local target = 0
    if B.playing and B.peak > SILENCE then
      target = math.min(1, math.max(0, (db[i] - (B.peak - RANGE)) / RANGE))
    end
    -- Rise quickly, fall more slowly, like a level meter.
    local k = (target > B.lv[i]) and 0.55 or 0.2
    B.lv[i] = B.lv[i] + (target - B.lv[i]) * k
    if B.lv[i] < 0.01 then B.lv[i] = 0 end
    if B.lv[i] > 0 then moving = true end
  end
  draw()
  if not B.playing and not moving then run(false) end
end
