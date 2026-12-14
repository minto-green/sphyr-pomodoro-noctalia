--!nonstrict
-- Bar widget for sphyr/pomodoro.

local Pomo = require("./model.luau")

local STATE_KEY = "pomo.snapshot"
local CMD_KEY = "pomo.cmd"

local snap = noctalia.state.get(STATE_KEY)
local cmdSeq = 0

local function sendCmd(op, extra)
  cmdSeq = cmdSeq + 1
  local tbl = extra or {}
  tbl.seq = tostring(noctalia.nowMs()) .. "-" .. tostring(cmdSeq)
  tbl.op = op
  noctalia.state.set(CMD_KEY, tbl)
end

local function buildTooltip(s)
  if not s then
    return "Pomodoro"
  end
  local cfg = s.config or Pomo.DEFAULTS
  if s.phase == "idle" then
    if s.mode == "freedom" then
      return "Freedom Study — click to open, right-click to start indefinite study"
    end
    return "Pomodoro — click to open, right-click to start " .. Pomo.formatPreset(cfg.focus)
  end
  if s.phase == "ready" then
    return tostring(s.phaseLabel) .. " — right-click to continue"
  end
  local pausedStr = s.paused and " (paused)" or ""
  if s.isFreedom then
    return string.format("%s%s · %s elapsed", tostring(s.phaseLabel), pausedStr, tostring(s.clock))
  end
  return string.format(
    "%s%s · %s · %d/%d this set",
    tostring(s.phaseLabel),
    pausedStr,
    tostring(s.clock),
    tonumber(s.cyclesDone) or 0,
    tonumber(cfg.longEvery) or 4
  )
end

local function render()
  local s = snap
  local vertical = barWidget.isVertical()
  local glyphName = "clock"
  local labelText = nil
  local colorRole = "on_surface"

  if s then
    glyphName = s.glyph or "clock"
    if s.isFocus and s.running then
      colorRole = "primary"
    elseif s.paused then
      colorRole = "on_surface_variant"
    elseif s.phase == "ready" then
      colorRole = "tertiary"
    end

    if s.phase == "ready" then
      labelText = (s.readyNext == "break") and "break?" or "focus?"
    elseif s.phase ~= "idle" then
      labelText = s.clock
    end
  end

  if vertical or not labelText then
    barWidget.render(ui.row({ align = "center", paddingH = 2 }, {
      ui.glyph({ name = glyphName, size = 16, color = colorRole }),
    }))
  else
    barWidget.render(ui.row({ gap = 6, align = "center", paddingH = 2 }, {
      ui.glyph({ name = glyphName, size = 15, color = colorRole }),
      ui.label({ text = labelText, fontSize = 13, fontWeight = "semibold", color = colorRole }),
    }))
  end

  barWidget.setTooltip(buildTooltip(s))
end

function onClick()
  if snap and snap.chimeActive then
    sendCmd("stop_chime")
  end
  noctalia.togglePanel("sphyr/pomodoro:panel")
end

function onRightClick()
  sendCmd("toggle")
end

function onMiddleClick()
  sendCmd("skip")
end

function onScroll(axis, steps, _startsGesture)
  if axis ~= "vertical" or not snap then
    return
  end
  if snap.active and not snap.isFreedom then
    local delta = (tonumber(steps) or 0) < 0 and 1 or -1
    sendCmd("extend", { minutes = delta })
  end
end

function update()
  render()
end

noctalia.state.watch(STATE_KEY, function(val)
  snap = val
  render()
end)

render()
