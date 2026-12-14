--!nonstrict
-- Background engine for sphyr/pomodoro.
-- Owns timer state, persistence, DND sync, sound chimes, notifications,
-- tasks/history, 30-day tag pie SVG generation, and break overlay visibility.

local Pomo = require("./model.luau")

local STATE_KEY = "pomo.snapshot"
local CMD_KEY = "pomo.cmd"
local TAB_KEY = "pomo.requested_tab"
local PIE_ACTIVE_KEY = "pomo.pie_active_tag"

local dataDir = nil
do
  local dir = noctalia.pluginDataDir()
  if type(dir) == "string" and dir ~= "" then
    noctalia.mkdirAll(dir)
    dataDir = dir
  end
end

local statePath = dataDir and (dataDir .. "/state.json") or nil
local pieSvgPath = dataDir and (dataDir .. "/tag-pie.svg") or nil

local overrides = {}
local mode = "timed" -- "timed" | "freedom"
local phase = "idle" -- "idle" | "focus" | "short" | "long" | "ready" | "freedom_focus" | "freedom_break"
local readyNext = "focus" -- "focus" | "break"
local running = false
local endsAt = 0
local remainingMs = 0
local plannedMs = 0
local startedAt = 0
local elapsedMs = 0
local cyclesDone = 0
local dndBefore = false
local dndApplied = false
local overlayDismissed = false
local overlayShown = false
local tipIndex = 0
local lastTipRotateMs = 0

local history = {}
local tasks = {}
local savedTags = nil
local currentDayKey = Pomo.todayKey()
local saveError = ""
local activePieTag = ""

local chimeActive = false
local chimePath = ""
local chimeRemaining = 0
local chimeNextPlayMs = 0
local chimePlaying = false

local lastProcessedCmdSeq = nil
local dndCheckInFlight = false

local function getConfig()
  local function pick(key, defVal, isBool, minVal, maxVal)
    local raw = overrides[key]
    if raw == nil then
      raw = noctalia.getConfig(key)
    end
    if isBool then
      return Pomo.toBool(raw, defVal)
    end
    return Pomo.clampInt(raw, defVal, minVal, maxVal)
  end

  return {
    focus = pick("focus", Pomo.DEFAULTS.focus, false, 1, 720),
    shortBreak = pick("shortBreak", Pomo.DEFAULTS.shortBreak, false, 1, 180),
    longBreak = pick("longBreak", Pomo.DEFAULTS.longBreak, false, 1, 240),
    longEvery = pick("longEvery", Pomo.DEFAULTS.longEvery, false, 0, 12),
    dnd = pick("dnd", Pomo.DEFAULTS.dnd, true),
    overlay = pick("overlay", Pomo.DEFAULTS.overlay, true),
    sound = pick("sound", Pomo.DEFAULTS.sound, true),
    notify = pick("notify", Pomo.DEFAULTS.notify, true),
    autoStartBreak = pick("autoStartBreak", Pomo.DEFAULTS.autoStartBreak, true),
    autoStartFocus = pick("autoStartFocus", Pomo.DEFAULTS.autoStartFocus, true),
    staleAfter = pick("staleAfter", Pomo.DEFAULTS.staleAfter, false, 1, 1440),
    presets = Pomo.DEFAULTS.presets,
    soundFocusEnd = Pomo.DEFAULTS.soundFocusEnd,
    soundBreakEnd = Pomo.DEFAULTS.soundBreakEnd,
  }
end

local function writePieSvg()
  if not pieSvgPath then
    return
  end
  local pie = Pomo.monthlyTagPie(tasks, currentDayKey, 30)
  local fg = noctalia.getColor("on_surface") or "#E5E7EB"
  local bg = noctalia.getColor("surface_container") or "#181B20"
  local svg = Pomo.buildPieSvg(pie, activePieTag, fg, bg)
  noctalia.writeFile(pieSvgPath, svg)
end

local function buildPersistedState(overrideTasks, overrideTags)
  local out = {
    version = 1,
    mode = mode,
    phase = phase,
    readyNext = readyNext,
    running = running,
    endsAt = endsAt,
    remainingMs = remainingMs,
    plannedMs = plannedMs,
    startedAt = startedAt,
    elapsedMs = elapsedMs,
    cyclesDone = cyclesDone,
    dndBefore = dndBefore,
    dndApplied = dndApplied,
    tipIndex = tipIndex,
    overrides = overrides,
    history = history,
    tasks = (overrideTasks ~= nil) and overrideTasks or tasks,
  }
  local tagsVal = (overrideTags ~= nil) and overrideTags or savedTags
  if type(tagsVal) == "table" then
    out.tags = tagsVal
  end
  return out
end

local function persist()
  if not statePath then
    return true
  end
  local obj = buildPersistedState(tasks, savedTags)
  local encoded, err = noctalia.json.encode(obj, false)
  if not encoded then
    saveError = "Encode failed: " .. tostring(err)
    return false
  end
  if #encoded > Pomo.STATE_MAX_BYTES then
    saveError = "Storage budget reached (256 KiB) — delete old tasks to add more"
    return false
  end
  local ok, werr = noctalia.writeFile(statePath, encoded .. "\n")
  if not ok then
    saveError = "State write failed: " .. tostring(werr)
    return false
  end
  saveError = ""
  return true
end

local function computeOverlayVisible(cfg)
  return cfg.overlay and (not overlayDismissed) and (Pomo.isBreak(phase) or phase == "ready")
end

local function syncLayer(cfg)
  local want = computeOverlayVisible(cfg)
  if want and not overlayShown then
    overlayShown = true
    lastTipRotateMs = noctalia.nowMs()
    noctalia.layer.show("break-screen")
  elseif (not want) and overlayShown then
    overlayShown = false
    noctalia.layer.hide("break-screen")
  end
end

local function syncDnd(cfg)
  local dndWanted = cfg.dnd and Pomo.isFocus(phase) and running
  if dndWanted and not dndApplied and not dndCheckInFlight then
    dndCheckInFlight = true
    noctalia.runAsync({ "noctalia", "msg", "notification-dnd-status" }, function(res)
      dndCheckInFlight = false
      local curCfg = getConfig()
      local stillWanted = curCfg.dnd and Pomo.isFocus(phase) and running
      if not stillWanted or dndApplied then
        return
      end
      local out = (res and res.stdout) and string.lower(noctalia.string.trim(res.stdout)) or ""
      local prior = (string.find(out, "on", 1, true) ~= nil) and (string.find(out, "off", 1, true) == nil)
      dndBefore = prior
      dndApplied = true
      if not prior then
        noctalia.runAsync({ "noctalia", "msg", "notification-dnd-set", "on" })
      end
      persist()
    end)
  elseif (not dndWanted) and dndApplied then
    noctalia.runAsync({ "noctalia", "msg", "notification-dnd-set", dndBefore and "on" or "off" })
    dndApplied = false
    persist()
  end
end

local function publish()
  local cfg = getConfig()
  local isFreedom = Pomo.isFreedom(phase)
  local isFocus = Pomo.isFocus(phase)
  local isBreak = Pomo.isBreak(phase)
  local active = isFocus or isBreak
  local paused = active and (not running)
  local progress = 0
  if isFreedom then
    progress = active and 1 or 0
  elseif plannedMs > 0 then
    progress = math.min(1, math.max(0, 1 - remainingMs / plannedMs))
  end

  local clock = isFreedom and Pomo.formatClock(elapsedMs, true) or Pomo.formatClock(remainingMs, false)
  local todayStats = Pomo.dayEntry(history, currentDayKey)
  local streakStats = Pomo.computeStreakStats(history, currentDayKey)
  local todayTaskSummary = Pomo.dayTaskSummary(tasks, currentDayKey)
  local overlayVisible = computeOverlayVisible(cfg)

  syncLayer(cfg)
  syncDnd(cfg)
  noctalia.setUpdateInterval(running and 500 or 5000)

  noctalia.state.set(STATE_KEY, {
    mode = mode,
    phase = phase,
    readyNext = readyNext,
    running = running,
    paused = paused,
    active = active,
    isFreedom = isFreedom,
    isFocus = isFocus,
    isBreak = isBreak,
    clock = clock,
    phaseLabel = Pomo.phaseLabel(phase, readyNext, mode),
    glyph = Pomo.phaseGlyph(phase, running, mode),
    progress = progress,
    remainingMs = remainingMs,
    plannedMs = plannedMs,
    elapsedMs = elapsedMs,
    cyclesDone = cyclesDone,
    dots = Pomo.sessionDots(cyclesDone, cfg.longEvery, phase, mode),
    tipIndex = tipIndex,
    tip = Pomo.tipFor(tipIndex),
    chimeActive = chimeActive,
    dndApplied = dndApplied,
    overlayDismissed = overlayDismissed,
    overlayVisible = overlayVisible,
    currentDayKey = currentDayKey,
    config = cfg,
    overrides = overrides,
    todayStats = todayStats,
    streakStats = streakStats,
    todayTaskSummary = todayTaskSummary,
    history = history,
    tasks = tasks,
    savedTags = savedTags,
    pieSvgPath = pieSvgPath,
    activePieTag = activePieTag,
    saveError = saveError,
  })
end

local function ensureStreakReconciled()
  local today = Pomo.todayKey()
  if today ~= currentDayKey then
    currentDayKey = today
  end
  local rec = Pomo.reconcileFreezes(history, today)
  if rec.changed then
    history = rec.history
    return true
  end
  return false
end

local function recordDaySeconds(dateKey, focusSec, breakSec, sessionsDelta)
  if focusSec <= 0 and breakSec <= 0 and sessionsDelta <= 0 then
    return
  end
  history = Pomo.addHistorySeconds(history, dateKey, focusSec, breakSec, sessionsDelta)
  ensureStreakReconciled()
end

local function stopChime()
  chimeActive = false
  chimeRemaining = 0
  chimeNextPlayMs = 0
end

local function playOneChime(path)
  if chimePlaying or type(path) ~= "string" or path == "" then
    return
  end
  chimePlaying = true
  local cmd = string.format(
    'if command -v pw-play >/dev/null 2>&1; then pw-play --volume=0.9 %q; elif command -v paplay >/dev/null 2>&1; then paplay %q; fi',
    path, path
  )
  noctalia.runAsync(cmd, function()
    chimePlaying = false
  end, 10000)
end

local function startChime(path, repeats)
  local cfg = getConfig()
  if (not cfg.sound) or type(path) ~= "string" or path == "" or mode == "freedom" or Pomo.isFreedom(phase) then
    return
  end
  stopChime()
  chimePath = path
  chimeRemaining = math.max(0, (tonumber(repeats) or 6) - 1)
  chimeActive = true
  chimeNextPlayMs = noctalia.nowMs() + 3000
  playOneChime(path)
end

local function notifyUser(title, body, actions)
  local cfg = getConfig()
  if not cfg.notify then
    return
  end
  if type(actions) == "table" and #actions > 0 then
    noctalia.notify(title, body, {
      actions = actions,
      onAction = "onNotifyAction",
    })
  else
    noctalia.notify(title, body)
  end
end

local function commitActiveElapsed(completedBlock)
  local today = Pomo.todayKey()
  if phase == "focus" then
    local spent = math.max(0, plannedMs - remainingMs)
    if spent >= 1000 or completedBlock then
      recordDaySeconds(today, math.floor(spent / 1000 + 0.5), 0, completedBlock and 1 or 0)
    end
  elseif phase == "short" or phase == "long" then
    local spent = math.max(0, plannedMs - remainingMs)
    if spent >= 1000 then
      recordDaySeconds(today, 0, math.floor(spent / 1000 + 0.5), 0)
    end
  elseif phase == "freedom_focus" then
    local spent = running and math.max(0, noctalia.nowMs() - startedAt) or elapsedMs
    if spent >= 1000 then
      recordDaySeconds(today, math.floor(spent / 1000 + 0.5), 0, spent >= 60000 and 1 or 0)
    end
  elseif phase == "freedom_break" then
    local spent = running and math.max(0, noctalia.nowMs() - startedAt) or elapsedMs
    if spent >= 1000 then
      recordDaySeconds(today, 0, math.floor(spent / 1000 + 0.5), 0)
    end
  end
end

local function beginTimed(nextPhase, minutes, keepChime)
  if not keepChime then
    stopChime()
  end
  commitActiveElapsed(false)
  local now = noctalia.nowMs()
  mode = "timed"
  phase = nextPhase
  plannedMs = math.max(1, tonumber(minutes) or 1) * 60000
  remainingMs = plannedMs
  endsAt = now + plannedMs
  startedAt = 0
  elapsedMs = 0
  running = true
  overlayDismissed = false
  tipIndex = tipIndex + 1
  persist()
  publish()
end

local function startFocus(minutes, keepChime)
  local cfg = getConfig()
  local m = (tonumber(minutes) and tonumber(minutes) > 0) and tonumber(minutes) or cfg.focus
  beginTimed("focus", m, keepChime)
end

local function startBreak(kind, minutes, keepChime)
  local cfg = getConfig()
  local k = (kind == "long" or kind == "short") and kind or Pomo.nextBreakKind(cyclesDone, cfg.longEvery)
  local defaultMins = (k == "long") and cfg.longBreak or cfg.shortBreak
  local m = (tonumber(minutes) and tonumber(minutes) > 0) and tonumber(minutes) or defaultMins
  beginTimed(k, m, keepChime)
end

local function startFreedomFocus()
  stopChime()
  commitActiveElapsed(false)
  mode = "freedom"
  phase = "freedom_focus"
  plannedMs = 0
  remainingMs = 0
  endsAt = 0
  elapsedMs = 0
  startedAt = noctalia.nowMs()
  running = true
  overlayDismissed = false
  tipIndex = tipIndex + 1
  persist()
  publish()
end

local function startFreedomBreak()
  stopChime()
  commitActiveElapsed(false)
  mode = "freedom"
  phase = "freedom_break"
  plannedMs = 0
  remainingMs = 0
  endsAt = 0
  elapsedMs = 0
  startedAt = noctalia.nowMs()
  running = true
  overlayDismissed = false
  tipIndex = tipIndex + 1
  persist()
  publish()
end

local function enterReady(nextTarget)
  phase = "ready"
  readyNext = (nextTarget == "break") and "break" or "focus"
  running = false
  remainingMs = 0
  plannedMs = 0
  endsAt = 0
  startedAt = 0
  elapsedMs = 0
  overlayDismissed = false
  persist()
  publish()
end

local function stopTimer()
  stopChime()
  commitActiveElapsed(false)
  phase = "idle"
  readyNext = "focus"
  running = false
  remainingMs = 0
  plannedMs = 0
  endsAt = 0
  startedAt = 0
  elapsedMs = 0
  cyclesDone = 0
  overlayDismissed = false
  persist()
  publish()
end

local function completePhase()
  local cfg = getConfig()
  running = false
  if phase == "focus" then
    commitActiveElapsed(true)
    cyclesDone = cyclesDone + 1
    startChime(cfg.soundFocusEnd, cfg.autoStartBreak and 6 or 10)
    local kind = Pomo.nextBreakKind(cyclesDone, cfg.longEvery)
    local mins = (kind == "long") and cfg.longBreak or cfg.shortBreak
    local durLabel = Pomo.formatPreset(mins)
    local bodyKey = (kind == "long") and "notify.focus_done_long" or "notify.focus_done_short"
    notifyUser(noctalia.tr("notify.focus_done_title"), noctalia.tr(bodyKey, { duration = durLabel }), {
      { id = "silence", label = noctalia.tr("notify.silence") },
      { id = "skip", label = noctalia.tr("notify.skip") },
    })
    if cfg.autoStartBreak then
      startBreak(kind, 0, true)
    else
      enterReady("break")
    end
  elseif phase == "short" or phase == "long" then
    commitActiveElapsed(true)
    if phase == "long" then
      cyclesDone = 0
    end
    startChime(cfg.soundBreakEnd, cfg.autoStartFocus and 4 or 10)
    notifyUser(noctalia.tr("notify.break_done_title"), noctalia.tr("notify.break_done_body", { duration = Pomo.formatPreset(cfg.focus) }), {
      { id = "silence", label = noctalia.tr("notify.silence") },
      { id = "start", label = noctalia.tr("notify.start") },
    })
    if cfg.autoStartFocus then
      startFocus(0, true)
    else
      enterReady("focus")
    end
  else
    stopTimer()
  end
end

local function pauseTimer()
  stopChime()
  if (not (Pomo.isFocus(phase) or Pomo.isBreak(phase))) or (not running) then
    return
  end
  local now = noctalia.nowMs()
  if Pomo.isFreedom(phase) then
    elapsedMs = math.max(0, now - startedAt)
  else
    remainingMs = math.max(0, endsAt - now)
  end
  running = false
  persist()
  publish()
end

local function resumeTimer()
  stopChime()
  if (not (Pomo.isFocus(phase) or Pomo.isBreak(phase))) or running then
    return
  end
  local now = noctalia.nowMs()
  if Pomo.isFreedom(phase) then
    startedAt = now - elapsedMs
  else
    endsAt = now + remainingMs
  end
  running = true
  persist()
  publish()
end

local function toggleTimer()
  if phase == "idle" then
    if mode == "freedom" then
      startFreedomFocus()
    else
      startFocus(0)
    end
  elseif phase == "ready" then
    if readyNext == "break" then
      startBreak("", 0)
    else
      startFocus(0)
    end
  elseif running then
    pauseTimer()
  else
    resumeTimer()
  end
end

local function skipPhase()
  local cfg = getConfig()
  stopChime()
  if phase == "focus" then
    running = false
    commitActiveElapsed(false)
    cyclesDone = cyclesDone + 1
    local kind = Pomo.nextBreakKind(cyclesDone, cfg.longEvery)
    if cfg.autoStartBreak then
      startBreak(kind, 0)
    else
      enterReady("break")
    end
  elseif phase == "short" or phase == "long" then
    if phase == "long" then
      cyclesDone = 0
    end
    startFocus(0)
  elseif phase == "freedom_focus" then
    startFreedomBreak()
  elseif phase == "freedom_break" then
    startFreedomFocus()
  elseif phase == "ready" then
    toggleTimer()
  end
end

local function extendMinutes(minutes)
  local ms = (tonumber(minutes) or 0) * 60000
  if ms == 0 or (not (Pomo.isFocus(phase) or Pomo.isBreak(phase))) or Pomo.isFreedom(phase) then
    return
  end
  local now = noctalia.nowMs()
  if running then
    endsAt = endsAt + ms
    remainingMs = math.max(0, endsAt - now)
  else
    remainingMs = math.max(0, remainingMs + ms)
  end
  plannedMs = math.max(plannedMs + ms, remainingMs, 60000)
  if running and remainingMs <= 0 then
    completePhase()
    return
  end
  persist()
  publish()
end

local function commitTaskMutation(nextTasks, nextTags, allowShrinkBypass)
  local prevTasks, prevTags = tasks, savedTags
  tasks = nextTasks
  if nextTags ~= nil then
    savedTags = nextTags
  end
  local probe = buildPersistedState(tasks, savedTags)
  local encoded = noctalia.json.encode(probe, false)
  if (not allowShrinkBypass) and encoded and #encoded > Pomo.STATE_MAX_BYTES then
    tasks = prevTasks
    savedTags = prevTags
    saveError = "Storage budget reached (256 KiB) — delete old tasks to add more"
    publish()
    return false
  end
  writePieSvg()
  persist()
  publish()
  return true
end

local function handleCommand(cmd)
  if type(cmd) ~= "table" or type(cmd.op) ~= "string" then
    return
  end
  if cmd.seq ~= nil and cmd.seq == lastProcessedCmdSeq then
    return
  end
  lastProcessedCmdSeq = cmd.seq

  local op = cmd.op
  if op == "toggle" then
    toggleTimer()
  elseif op == "start" then
    if not ((Pomo.isFocus(phase) or Pomo.isBreak(phase)) and running) then
      toggleTimer()
    end
  elseif op == "pause" then
    pauseTimer()
  elseif op == "resume" then
    resumeTimer()
  elseif op == "stop" then
    stopTimer()
  elseif op == "skip" then
    skipPhase()
  elseif op == "extend" then
    extendMinutes(cmd.minutes)
  elseif op == "set_mode" then
    local nextMode = (cmd.mode == "freedom") and "freedom" or "timed"
    if mode ~= nextMode then
      stopChime()
      mode = nextMode
      persist()
      publish()
    end
  elseif op == "start_focus" then
    startFocus(cmd.minutes)
  elseif op == "start_break" then
    startBreak(cmd.kind, cmd.minutes)
  elseif op == "start_freedom" then
    startFreedomFocus()
  elseif op == "start_freedom_break" then
    startFreedomBreak()
  elseif op == "back_to_freedom" then
    startFreedomFocus()
  elseif op == "dismiss_overlay" then
    stopChime()
    overlayDismissed = true
    publish()
  elseif op == "show_overlay" then
    overlayDismissed = false
    publish()
  elseif op == "stop_chime" then
    stopChime()
    publish()
  elseif op == "set_override" then
    local k = cmd.key
    if type(k) == "string" and k ~= "" then
      overrides[k] = cmd.value
      local cfg = getConfig()
      if k == "sound" and (not cfg.sound) and chimeActive then
        stopChime()
      end
      persist()
      publish()
    end
  elseif op == "add_task" then
    local dateKey = cmd.dateKey or currentDayKey
    local normTag = Pomo.normalizeTag(cmd.tag)
    local nextTags = savedTags
    if normTag ~= "" and type(savedTags) == "table" then
      nextTags = Pomo.addSavedTag(savedTags, tasks, normTag, currentDayKey, 30)
    end
    local nextTasks = Pomo.addTask(tasks, dateKey, cmd.title, normTag, noctalia.nowMs())
    commitTaskMutation(nextTasks, nextTags, false)
  elseif op == "toggle_task" then
    local dateKey = cmd.dateKey or currentDayKey
    local nextTasks = Pomo.toggleTask(tasks, dateKey, cmd.id, noctalia.nowMs())
    commitTaskMutation(nextTasks, savedTags, false)
  elseif op == "update_task_tag" then
    local dateKey = cmd.dateKey or currentDayKey
    local nextTasks = Pomo.updateTaskTag(tasks, dateKey, cmd.id, cmd.tag)
    commitTaskMutation(nextTasks, savedTags, false)
  elseif op == "delete_task" then
    local dateKey = cmd.dateKey or currentDayKey
    local nextTasks = Pomo.deleteTask(tasks, dateKey, cmd.id)
    commitTaskMutation(nextTasks, savedTags, true)
  elseif op == "carry_over" then
    local yesterday = Pomo.shiftDateKey(currentDayKey, -1)
    local src = cmd.fromDateKey or yesterday
    local nextTasks = Pomo.carryOverUnfinished(tasks, src, currentDayKey, noctalia.nowMs())
    commitTaskMutation(nextTasks, savedTags, false)
  elseif op == "add_tag" then
    local nextTags = Pomo.addSavedTag(savedTags, tasks, cmd.tag, currentDayKey, 30)
    commitTaskMutation(tasks, nextTags, false)
  elseif op == "remove_tag" then
    local nextTags = Pomo.removeSavedTag(savedTags, tasks, cmd.tag, currentDayKey, 30)
    commitTaskMutation(tasks, nextTags, true)
  elseif op == "refresh_pie" then
    activePieTag = tostring(cmd.activeTag or "")
    writePieSvg()
    publish()
  end
end

local function hydrate()
  if statePath and noctalia.fileExists(statePath) then
    local raw = noctalia.readFile(statePath)
    if type(raw) == "string" and raw ~= "" then
      local s = noctalia.json.decode(raw)
      if type(s) == "table" then
        mode = (s.mode == "freedom") and "freedom" or "timed"
        cyclesDone = math.max(0, math.floor((tonumber(s.cyclesDone) or 0) + 0.5))
        tipIndex = math.max(0, math.floor((tonumber(s.tipIndex) or 0) + 0.5))
        dndBefore = (s.dndBefore == true)
        dndApplied = (s.dndApplied == true)
        if type(s.overrides) == "table" then
          overrides = s.overrides
        end
        history = Pomo.cloneHistory(s.history)
        tasks = Pomo.cloneTasks(s.tasks)
        if type(s.tags) == "table" then
          savedTags = Pomo.cloneTagList(s.tags)
        end
        ensureStreakReconciled()

        local cfg = getConfig()
        local now = noctalia.nowMs()
        local p = tostring(s.phase or "idle")
        if p == "focus" or p == "short" or p == "long" then
          plannedMs = tonumber(s.plannedMs) or 0
          if s.running == true then
            endsAt = tonumber(s.endsAt) or 0
            local left = endsAt - now
            if left < -(cfg.staleAfter * 60000) then
              if plannedMs > 0 then
                recordDaySeconds(
                  currentDayKey,
                  p == "focus" and math.floor(plannedMs / 1000 + 0.5) or 0,
                  p ~= "focus" and math.floor(plannedMs / 1000 + 0.5) or 0,
                  p == "focus" and 1 or 0
                )
              end
              phase = "idle"
              cyclesDone = 0
              running = false
            else
              phase = p
              remainingMs = math.max(0, left)
              running = true
            end
          else
            phase = p
            remainingMs = math.max(0, tonumber(s.remainingMs) or 0)
            running = false
          end
        elseif p == "freedom_focus" or p == "freedom_break" then
          mode = "freedom"
          phase = p
          if s.running == true then
            startedAt = tonumber(s.startedAt) or now
            elapsedMs = math.max(0, now - startedAt)
            running = true
          else
            elapsedMs = math.max(0, tonumber(s.elapsedMs) or 0)
            running = false
          end
        elseif p == "ready" then
          phase = "ready"
          readyNext = (s.readyNext == "break") and "break" or "focus"
          running = false
        else
          phase = "idle"
          running = false
        end
      end
    end
  end
  writePieSvg()
  persist()
  publish()
end

function onNotifyAction(actionId, _ctx)
  if actionId == "silence" then
    stopChime()
    publish()
  elseif actionId == "skip" then
    skipPhase()
  elseif actionId == "start" then
    if phase == "ready" then
      toggleTimer()
    end
  end
end

function update()
  local now = noctalia.nowMs()
  local needPublish = false

  if running then
    if Pomo.isFreedom(phase) then
      elapsedMs = math.max(0, now - startedAt)
      needPublish = true
    else
      local left = endsAt - now
      if left <= 0 then
        remainingMs = 0
        completePhase()
        return
      else
        remainingMs = left
        needPublish = true
      end
    end
  end

  if overlayShown and (now - lastTipRotateMs) >= 20000 then
    lastTipRotateMs = now
    tipIndex = tipIndex + 1
    needPublish = true
  end

  if chimeActive and now >= chimeNextPlayMs then
    local cfg = getConfig()
    if cfg.sound and chimeRemaining > 0 and mode ~= "freedom" and (not Pomo.isFreedom(phase)) then
      chimeRemaining = chimeRemaining - 1
      chimeNextPlayMs = now + 3000
      playOneChime(chimePath)
    else
      stopChime()
      needPublish = true
    end
  end

  if ensureStreakReconciled() then
    writePieSvg()
    persist()
    needPublish = true
  end

  if needPublish then
    publish()
  end
end

function onConfigChanged()
  local cfg = getConfig()
  if (not cfg.sound) and chimeActive then
    stopChime()
  end
  publish()
end

function onIpc(event, payload)
  local ev = tostring(event or "")
  if ev == "toggle" then
    toggleTimer()
  elseif ev == "start" then
    if not ((Pomo.isFocus(phase) or Pomo.isBreak(phase)) and running) then
      toggleTimer()
    end
  elseif ev == "pause" then
    pauseTimer()
  elseif ev == "resume" then
    resumeTimer()
  elseif ev == "stop" then
    stopTimer()
  elseif ev == "skip" then
    skipPhase()
  elseif ev == "focus" then
    startFocus(tonumber(payload))
  elseif ev == "short_break" then
    startBreak("short", tonumber(payload))
  elseif ev == "long_break" then
    startBreak("long", tonumber(payload))
  elseif ev == "freedom" then
    startFreedomFocus()
  elseif ev == "freedom_break" then
    startFreedomBreak()
  elseif ev == "extend" then
    extendMinutes(tonumber(payload) or 5)
  elseif ev == "hide_break" then
    stopChime()
    overlayDismissed = true
    publish()
  elseif ev == "show_break" then
    overlayDismissed = false
    publish()
  elseif ev == "stop_chime" then
    stopChime()
    publish()
  elseif ev == "open" then
    noctalia.togglePanel("sphyr/pomodoro:panel")
  elseif ev == "open_tasks" then
    noctalia.state.set(TAB_KEY, "tasks")
    noctalia.togglePanel("sphyr/pomodoro:panel")
  elseif ev == "open_stats" then
    noctalia.state.set(TAB_KEY, "stats")
    noctalia.togglePanel("sphyr/pomodoro:panel")
  elseif ev == "add_task" and type(payload) == "string" and payload ~= "" then
    local title, tag = string.match(payload, "^(.-)|(.*)$")
    if not title then
      title = payload
      tag = "Study"
    end
    local nextTasks = Pomo.addTask(tasks, currentDayKey, title, tag, noctalia.nowMs())
    commitTaskMutation(nextTasks, savedTags, false)
  end
end

function onExit(_signal, _reason)
  if dndApplied then
    noctalia.runAsync({ "noctalia", "msg", "notification-dnd-set", dndBefore and "on" or "off" })
    dndApplied = false
  end
  if overlayShown then
    overlayShown = false
    noctalia.layer.hide("break-screen")
  end
  stopChime()
  persist()
end

noctalia.state.watch(CMD_KEY, handleCommand)
noctalia.state.watch(PIE_ACTIVE_KEY, function(tag)
  local nextTag = tostring(tag or "")
  if nextTag ~= activePieTag then
    activePieTag = nextTag
    writePieSvg()
    publish()
  end
end)

hydrate()
