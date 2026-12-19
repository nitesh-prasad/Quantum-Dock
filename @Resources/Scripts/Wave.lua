--[[
  Quantum Dock 2 - moving progress wave (NowPlaying\Wave.ini)
  The dock calls Set() whenever the song's progress, play state or size changes.
  While playing, the wave travels along the bar about 30 times a second; on pause its
  height eases down to a flat line and the timer stops.
]]

local W = { w = 0, h = 0, pad = 0, played = 0, playing = false, amp = 0, wave = 10, color = '250,250,250',
  level = 0, phase = 0, running = false }

function Initialize() end

local function run(on)
  if on == W.running then return end
  W.running = on
  SKIN:Bang('!CommandMeasure', 'WaveTimer', on and 'Execute 1' or 'Stop 1')
end

local function draw()
  local box = SKIN:GetMeter('Box')
  box:SetW(math.max(1, math.floor(W.w + 2 * W.pad + 0.5)))
  box:SetH(math.max(1, math.floor(W.h + 0.5)))

  local x0, cy, w, played = W.pad, W.h / 2, W.w, math.min(W.played, W.w)
  local amp, ph = W.amp * W.level, W.phase
  local shapes = {}
  if played >= 2 then
    local function y(x) return cy - amp * math.sin(2 * math.pi * x / W.wave - ph) end
    local pts = { string.format('%.2f,%.2f', x0, y(0)) }
    local x = 1.5
    while x < played do
      pts[#pts + 1] = string.format('LineTo %.2f,%.2f', x0 + x, y(x))
      x = x + 1.5
    end
    pts[#pts + 1] = string.format('LineTo %.2f,%.2f', x0 + played, y(played))
    SKIN:Bang('!SetOption', 'Wave', 'WavePath', table.concat(pts, ' | '))
    shapes[#shapes + 1] = string.format(
      'Path WavePath | StrokeWidth 2 | Stroke Color %s,240 | Fill Color 0,0,0,0 | StrokeStartCap Round | StrokeEndCap Round | StrokeLineJoin Round', W.color)
  end
  -- The rest of the song: a thin straight line after a small gap.
  local rest = x0 + (played >= 2 and played + 4 or 0)
  if rest < x0 + w - 1 then
    shapes[#shapes + 1] = string.format('Line %.2f,%.2f,%.2f,%.2f | StrokeWidth 2 | Stroke Color %s,80 | StrokeStartCap Round | StrokeEndCap Round',
      rest, cy, x0 + w, cy, W.color)
  end
  local empty = 'Rectangle 0,0,1,1 | StrokeWidth 0 | Fill Color 0,0,0,0'
  SKIN:Bang('!SetOption', 'Wave', 'Shape', shapes[1] or empty)
  SKIN:Bang('!SetOption', 'Wave', 'Shape2', shapes[2] or empty)
  SKIN:Bang('!UpdateMeter', '*')
  SKIN:Bang('!Redraw')
end

-- w: bar length, h: window height, pad: room for the round ends, played: length played,
-- playing: 1 or 0, amp: wave height, wave: wavelength, color: "r,g,b".
function Set(w, h, pad, played, playing, amp, wave, color)
  W.w, W.h, W.pad, W.played = w, h, pad, played
  W.playing = playing == 1
  W.amp, W.wave, W.color = amp, wave, color or W.color
  draw()
  run(W.playing or W.level > 0.01)
end

function Frame()
  local target = W.playing and 1 or 0
  W.level = W.level + (target - W.level) * 0.12
  if math.abs(target - W.level) < 0.01 then W.level = target end
  W.phase = (W.phase + 2 * math.pi * 0.033 / 1.1) % (2 * math.pi)
  draw()
  if not W.playing and W.level == 0 then run(false) end
end
