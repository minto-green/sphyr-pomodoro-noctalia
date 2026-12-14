--!nonstrict
-- Full-screen break overlay [[layer]] for sphyr/pomodoro.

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

local function render()
  local s = snap
  if not s then
    layer.render(ui.box({ fill = "#000000e6" }))
    return
  end

  local cfg = s.config or Pomo.DEFAULTS
  local isReady = (s.phase == "ready")
  local isFreedomBreak = (s.phase == "freedom_break")
  local isTimedBreak = (s.phase == "short" or s.phase == "long")

  local centerValue = isReady and ((s.readyNext == "break") and "Break Time" or "Focus Next") or (s.clock or "00:00")
  local subtitle = ""
  if isReady then
    subtitle = (s.readyNext == "break") and "Nice work. Take the break." or "Ready when you are."
  elseif s.paused then
    subtitle = "Paused."
  else
    subtitle = s.tip or ""
  end

  local buttons = {}
  if isReady then
    local primaryText = (s.readyNext == "break")
      and "Start break"
      or ("Start " .. Pomo.formatPreset(cfg.focus) .. " focus")
    table.insert(buttons, ui.button({
      key = "btn-ready",
      text = primaryText,
      glyph = (s.readyNext == "break") and "coffee" or "player-play",
      variant = "primary",
      controlSize = "lg",
      onClick = function() sendCmd("toggle") end,
    }))
  end
  if isFreedomBreak then
    table.insert(buttons, ui.button({
      key = "btn-back-study",
      text = "Back to Study",
      glyph = "player-play",
      variant = "primary",
      controlSize = "lg",
      onClick = function() sendCmd("back_to_freedom") end,
    }))
  end
  if s.isBreak then
    table.insert(buttons, ui.button({
      key = "btn-pause-resume",
      text = s.running and "Pause" or "Resume",
      glyph = s.running and "player-pause" or "player-play",
      variant = "secondary",
      controlSize = "lg",
      onClick = function() sendCmd("toggle") end,
    }))
  end
  if isTimedBreak then
    table.insert(buttons, ui.button({
      key = "btn-plus5",
      text = "+5m",
      variant = "outline",
      controlSize = "lg",
      onClick = function() sendCmd("extend", { minutes = 5 }) end,
    }))
    table.insert(buttons, ui.button({
      key = "btn-skip",
      text = "Skip break",
      glyph = "player-skip-forward",
      variant = "outline",
      controlSize = "lg",
      onClick = function() sendCmd("skip") end,
    }))
  end
  if s.chimeActive then
    table.insert(buttons, ui.button({
      key = "btn-silence",
      text = "Silence",
      glyph = "volume-off",
      variant = "secondary",
      controlSize = "lg",
      onClick = function() sendCmd("stop_chime") end,
    }))
  end
  table.insert(buttons, ui.button({
    key = "btn-hide",
    text = "Hide Screen",
    glyph = "eye-off",
    variant = "ghost",
    controlSize = "lg",
    onClick = function() sendCmd("dismiss_overlay") end,
  }))
  table.insert(buttons, ui.button({
    key = "btn-stop",
    text = "Stop",
    glyph = "player-stop",
    variant = "destructive",
    controlSize = "lg",
    onClick = function() sendCmd("stop") end,
  }))

  local progressVal = 1.0
  if isTimedBreak then
    progressVal = math.max(0, math.min(1, 1 - (tonumber(s.progress) or 0)))
  end

  layer.render(ui.column({
    fill = "#06080bea",
    align = "center",
    justify = "center",
    padding = 32,
  }, {
    ui.column({
      width = 560,
      padding = 28,
      gap = 18,
      radius = 20,
      fill = "surface_container/0.92",
      border = "outline_variant/0.4",
      borderWidth = 1,
      align = "center",
    }, {
      ui.label({
        text = string.upper(tostring(s.phaseLabel or "BREAK")),
        fontSize = 15,
        fontWeight = "bold",
        color = "primary",
        textAlign = "center",
      }),
      ui.label({
        text = centerValue,
        fontSize = isReady and 36 or 64,
        fontWeight = "bold",
        color = s.paused and "on_surface_variant" or "on_surface",
        textAlign = "center",
      }),
      ui.progress({
        width = 360,
        height = 8,
        radius = 4,
        progress = progressVal,
        fill = "primary",
        track = "surface_container_highest",
      }),
      ui.label({
        text = subtitle,
        fontSize = 15,
        color = "on_surface_variant",
        textAlign = "center",
        maxWidth = 460,
        maxLines = 3,
      }),
      ui.row({ gap = 8, align = "center", justify = "center" }, buttons),
    }),
  }))
end

noctalia.state.watch(STATE_KEY, function(val)
  snap = val
  render()
end)

render()
