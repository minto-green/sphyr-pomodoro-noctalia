--!nonstrict
-- Interactive Focus Ring & Side Rail panel for sphyr/pomodoro.

local Pomo = require("./model.luau")

local STATE_KEY = "pomo.snapshot"
local CMD_KEY = "pomo.cmd"
local TAB_KEY = "pomo.requested_tab"
local PIE_ACTIVE_KEY = "pomo.pie_active_tag"

local snap = noctalia.state.get(STATE_KEY)
local activeTab = "timed" -- "timed" | "free" | "tasks" | "stats"
local cmdSeq = 0

-- Taskpad UI state
local selectedDateKey = Pomo.todayKey()
local selectedTag = "Study"
local taskInputText = ""
local taskInputRev = 0
local customTagOpen = false
local customTagText = ""
local customTagRev = 0
local manageTags = false
local activePieTag = ""

-- Stats UI state
local nowT = os.date("*t")
local viewYear = nowT.year
local viewMonth = nowT.month
local selectedDayKey = Pomo.todayKey()
local expandedDayKey = ""
local inspectedCell = nil

local function sendCmd(op, extra)
  cmdSeq = cmdSeq + 1
  local tbl = extra or {}
  tbl.seq = tostring(noctalia.nowMs()) .. "-" .. tostring(cmdSeq)
  tbl.op = op
  noctalia.state.set(CMD_KEY, tbl)
end

local function stepTaskDate(delta)
  local curToday = (snap and snap.currentDayKey) or Pomo.todayKey()
  local nextKey = Pomo.shiftDateKey(selectedDateKey, delta)
  if delta > 0 and nextKey > curToday then
    return
  end
  selectedDateKey = nextKey
end

local function stepStatsMonth(delta)
  local m = viewMonth + delta
  local y = viewYear
  while m > 12 do
    m = m - 12
    y = y + 1
  end
  while m < 1 do
    m = m + 12
    y = y - 1
  end
  viewYear = y
  viewMonth = m
end

local function selectStatsDay(y, m, dateKey)
  viewYear = y
  viewMonth = m
  selectedDayKey = dateKey
  expandedDayKey = dateKey
end

local function heatmapFill(level, isFuture, isFrozen)
  if isFuture then
    return "on_surface/0.04"
  end
  if isFrozen and level == 0 then
    return "#38BDF855"
  end
  if level == 1 then
    return "primary/0.28"
  elseif level == 2 then
    return "primary/0.52"
  elseif level == 3 then
    return "primary/0.78"
  elseif level >= 4 then
    return "primary"
  end
  return "on_surface/0.10"
end

local function buildRail(s)
  local items = {
    { id = "timed", glyph = "clock", label = "Timed" },
    { id = "free", glyph = "infinity", label = "Free" },
    { id = "tasks", glyph = "checklist", label = "Tasks" },
    { id = "stats", glyph = "chart-bar", label = "Stats" },
  }

  local nodes = {}
  for _, item in ipairs(items) do
    local isSel = (activeTab == item.id)
    local isLive = false
    if s then
      if item.id == "timed" and s.active and (not s.isFreedom) then
        isLive = true
      elseif item.id == "free" and s.active and s.isFreedom then
        isLive = true
      end
    end

    table.insert(nodes, ui.column({
      key = "rail-" .. item.id,
      paddingV = 8,
      paddingH = 6,
      radius = 10,
      align = "center",
      gap = 3,
      fill = isSel and "primary/0.18" or "#00000000",
      border = isSel and "primary/0.60" or (isLive and "primary/0.35" or "#00000000"),
      borderWidth = 1,
      onClick = function()
        activeTab = item.id
        render()
      end,
    }, {
      ui.glyph({
        name = item.glyph,
        size = 18,
        color = (isSel or isLive) and "primary" or "on_surface_variant",
      }),
      ui.label({
        text = item.label,
        fontSize = 11,
        fontWeight = isSel and "bold" or "medium",
        color = isSel and "on_surface" or "on_surface_variant",
      }),
    }))
  end

  return ui.column({
    width = 68,
    gap = 6,
    padding = 6,
    radius = 12,
    fill = "surface_container/0.55",
    border = "outline_variant/0.25",
    borderWidth = 1,
  }, nodes)
end

local function buildTimedStage(s)
  local cfg = s.config or Pomo.DEFAULTS
  local activeTimed = s.active and (not s.isFreedom)
  local ringClock = activeTimed and s.clock or (s.phase == "ready" and "--:--" or Pomo.formatClock(cfg.focus * 60000, false))
  local ringSub = (activeTimed or s.phase == "ready") and s.phaseLabel or Pomo.formatPreset(cfg.focus)
  local ringProgress = activeTimed and s.progress or (s.phase == "ready" and 1 or 0)

  local dotNodes = {}
  for i, dotState in ipairs(s.dots or {}) do
    table.insert(dotNodes, ui.box({
      key = "dot-" .. tostring(i),
      width = 9,
      height = 9,
      radius = 5,
      fill = dotState == "done" and "primary" or (dotState == "current" and "primary/0.45" or "on_surface/0.16"),
      border = dotState == "current" and "primary" or nil,
      borderWidth = dotState == "current" and 1 or 0,
    }))
  end

  local nextText = ""
  if activeTimed then
    if s.isFocus then
      local nextK = Pomo.nextBreakKind((tonumber(s.cyclesDone) or 0) + 1, cfg.longEvery)
      local nextM = (nextK == "long") and cfg.longBreak or cfg.shortBreak
      nextText = "Next: " .. Pomo.formatPreset(nextM) .. " " .. nextK
    else
      nextText = "Next: " .. Pomo.formatPreset(cfg.focus) .. " focus"
    end
  else
    nextText = string.format(
      "Default %s · %s short · %s long",
      Pomo.formatPreset(cfg.focus),
      Pomo.formatPreset(cfg.shortBreak),
      Pomo.formatPreset(cfg.longBreak)
    )
  end

  local primaryBtnText = "Start"
  local primaryGlyph = "player-play"
  if s.phase == "ready" then
    primaryBtnText = "Continue"
  elseif activeTimed then
    primaryBtnText = s.running and "Pause" or "Resume"
    primaryGlyph = s.running and "player-pause" or "player-play"
  end

  local transportRow = {
    ui.button({
      key = "timed-primary",
      text = primaryBtnText,
      glyph = primaryGlyph,
      variant = (not s.isFreedom and s.running) and "primary" or "outline",
      controlSize = "sm",
      onClick = function()
        if s.phase == "idle" or s.isFreedom then
          sendCmd("start_focus", { minutes = 0 })
        else
          sendCmd("toggle")
        end
      end,
    }),
    ui.button({
      key = "timed-plus5",
      text = "+5",
      variant = "outline",
      controlSize = "sm",
      enabled = activeTimed,
      tooltip = "Add 5 minutes",
      onClick = function() sendCmd("extend", { minutes = 5 }) end,
    }),
    ui.button({
      key = "timed-skip",
      glyph = "player-skip-forward",
      variant = "outline",
      controlSize = "sm",
      enabled = activeTimed or s.phase == "ready",
      tooltip = "Skip this block",
      onClick = function() sendCmd("skip") end,
    }),
    ui.button({
      key = "timed-stop",
      glyph = "player-stop",
      variant = "outline",
      controlSize = "sm",
      enabled = (s.phase ~= "idle") and (not s.isFreedom),
      tooltip = "Stop and reset",
      onClick = function() sendCmd("stop") end,
    }),
  }

  if s.isBreak and (not s.isFreedom) and s.overlayDismissed and cfg.overlay then
    table.insert(transportRow, 4, ui.button({
      key = "timed-show-overlay",
      glyph = "device-desktop",
      variant = "outline",
      controlSize = "sm",
      tooltip = "Show break screen",
      onClick = function() sendCmd("show_overlay") end,
    }))
  end

  -- Presets
  local presetBtns = {}
  for _, mins in ipairs(cfg.presets or Pomo.DEFAULTS.presets) do
    local isDefault = (mins == cfg.focus)
    table.insert(presetBtns, ui.button({
      key = "preset-" .. tostring(mins),
      text = Pomo.formatPreset(mins),
      variant = isDefault and "primary" or "outline",
      controlSize = "sm",
      flexGrow = 1,
      tooltip = "Start " .. Pomo.formatPreset(mins) .. " (right-click sets default)",
      onClick = function() sendCmd("start_focus", { minutes = mins }) end,
      onRightClick = function() sendCmd("set_override", { key = "focus", value = mins }) end,
    }))
  end

  return ui.column({ gap = 8 }, {
    -- Hero card
    ui.column({
      padding = 12,
      gap = 8,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ align = "center", justify = "space_between" }, {
        ui.column({ gap = 2 }, {
          ui.label({ text = ringClock, fontSize = 30, fontWeight = "bold", color = s.paused and "on_surface_variant" or "on_surface" }),
          ui.label({ text = ringSub, fontSize = 12, color = s.isBreak and "on_surface_variant" or "primary" }),
        }),
        (#dotNodes > 0) and ui.row({ gap = 5, align = "center" }, dotNodes) or ui.spacer(),
      }),
      ui.progress({
        height = 6,
        radius = 3,
        progress = ringProgress,
        fill = s.isBreak and "tertiary" or "primary",
        track = "on_surface/0.12",
      }),
      ui.label({ text = nextText, fontSize = 12, color = "on_surface_variant" }),
      ui.row({ gap = 6 }, transportRow),
    }),

    -- Study Duration card
    ui.column({
      padding = 10,
      gap = 8,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ align = "center", justify = "space_between" }, {
        ui.label({ text = "STUDY DURATION", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
        ui.row({ gap = 4, align = "center" }, {
          ui.button({
            key = "focus-dec",
            text = "-5m",
            variant = "outline",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "focus", value = math.max(5, cfg.focus - 5) })
            end,
          }),
          ui.label({ text = Pomo.formatPreset(cfg.focus), fontSize = 12, fontWeight = "bold", color = "primary" }),
          ui.button({
            key = "focus-inc",
            text = "+5m",
            variant = "outline",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "focus", value = math.min(720, cfg.focus + 5) })
            end,
          }),
        }),
      }),
      ui.row({ gap = 5 }, presetBtns),
    }),

    -- Breaks card
    ui.column({
      padding = 10,
      gap = 8,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.label({ text = "BREAKS", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
      ui.row({ gap = 8, align = "center", justify = "space_between" }, {
        ui.row({ gap = 4, align = "center" }, {
          ui.button({
            key = "short-start",
            text = "Short " .. Pomo.formatPreset(cfg.shortBreak),
            glyph = "coffee",
            variant = "outline",
            controlSize = "sm",
            tooltip = "Start a short break",
            onClick = function() sendCmd("start_break", { kind = "short", minutes = cfg.shortBreak }) end,
          }),
          ui.button({
            key = "short-dec",
            text = "-",
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "shortBreak", value = math.max(1, cfg.shortBreak - 1) })
            end,
          }),
          ui.button({
            key = "short-inc",
            text = "+",
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "shortBreak", value = math.min(180, cfg.shortBreak + 1) })
            end,
          }),
        }),
        ui.row({ gap = 4, align = "center" }, {
          ui.button({
            key = "long-start",
            text = "Long " .. Pomo.formatPreset(cfg.longBreak),
            glyph = "coffee",
            variant = "outline",
            controlSize = "sm",
            tooltip = "Start a long break",
            onClick = function() sendCmd("start_break", { kind = "long", minutes = cfg.longBreak }) end,
          }),
          ui.button({
            key = "long-dec",
            text = "-",
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "longBreak", value = math.max(5, cfg.longBreak - 5) })
            end,
          }),
          ui.button({
            key = "long-inc",
            text = "+",
            variant = "ghost",
            controlSize = "sm",
            onClick = function()
              sendCmd("set_override", { key = "longBreak", value = math.min(240, cfg.longBreak + 5) })
            end,
          }),
        }),
      }),
    }),

    -- Automation & Toggles card
    ui.column({
      padding = 10,
      gap = 8,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.label({ text = "AUTOMATION & ALERTS", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
      ui.row({ gap = 8, justify = "space_between", align = "center" }, {
        ui.row({ gap = 6, align = "center" }, {
          ui.label({ text = "Auto-break", fontSize = 12 }),
          ui.toggle({
            key = "tog-autobreak",
            checked = cfg.autoStartBreak,
            onChange = function(v) sendCmd("set_override", { key = "autoStartBreak", value = (v == "true") }) end,
          }),
        }),
        ui.row({ gap = 6, align = "center" }, {
          ui.label({ text = "Auto-focus", fontSize = 12 }),
          ui.toggle({
            key = "tog-autofocus",
            checked = cfg.autoStartFocus,
            onChange = function(v) sendCmd("set_override", { key = "autoStartFocus", value = (v == "true") }) end,
          }),
        }),
      }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "tog-dnd",
          text = "DND",
          glyph = "bell-off",
          variant = cfg.dnd and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "dnd", value = not cfg.dnd }) end,
        }),
        ui.button({
          key = "tog-overlay",
          text = "Screen",
          glyph = "device-desktop",
          variant = cfg.overlay and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "overlay", value = not cfg.overlay }) end,
        }),
        ui.button({
          key = "tog-sound",
          text = "Chime",
          glyph = "volume",
          variant = cfg.sound and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "sound", value = not cfg.sound }) end,
        }),
        ui.button({
          key = "tog-notify",
          text = "Alerts",
          glyph = "bell",
          variant = cfg.notify and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "notify", value = not cfg.notify }) end,
        }),
      }),
    }),
  })
end

local function buildFreeStage(s)
  local cfg = s.config or Pomo.DEFAULTS
  local activeFree = s.active and s.isFreedom
  local ringClock = activeFree and s.clock or "00:00"
  local ringSub = activeFree and s.phaseLabel or "Free"

  local transport = {}
  if s.phase == "freedom_focus" then
    table.insert(transport, ui.button({
      key = "free-take-break",
      text = "Take Break",
      glyph = "coffee",
      variant = "primary",
      controlSize = "sm",
      onClick = function() sendCmd("start_freedom_break") end,
    }))
    table.insert(transport, ui.button({
      key = "free-pause-resume",
      text = s.running and "Pause" or "Resume",
      glyph = s.running and "player-pause" or "player-play",
      variant = "outline",
      controlSize = "sm",
      onClick = function() sendCmd("toggle") end,
    }))
  elseif s.phase == "freedom_break" then
    table.insert(transport, ui.button({
      key = "free-back-study",
      text = "Back to Study",
      glyph = "player-play",
      variant = "primary",
      controlSize = "sm",
      onClick = function() sendCmd("back_to_freedom") end,
    }))
    table.insert(transport, ui.button({
      key = "free-pause-resume-b",
      text = s.running and "Pause" or "Resume",
      glyph = s.running and "player-pause" or "player-play",
      variant = "outline",
      controlSize = "sm",
      onClick = function() sendCmd("toggle") end,
    }))
  else
    table.insert(transport, ui.button({
      key = "free-start",
      text = "Start Study",
      glyph = "player-play",
      variant = "primary",
      controlSize = "sm",
      onClick = function() sendCmd("start_freedom") end,
    }))
  end

  if activeFree then
    table.insert(transport, ui.button({
      key = "free-stop",
      glyph = "player-stop",
      variant = "destructive",
      controlSize = "sm",
      onClick = function() sendCmd("stop") end,
    }))
  end

  return ui.column({ gap = 10 }, {
    ui.column({
      padding = 14,
      gap = 10,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.label({ text = ringClock, fontSize = 34, fontWeight = "bold", color = s.paused and "on_surface_variant" or "on_surface" }),
      ui.label({ text = ringSub, fontSize = 13, color = s.isBreak and "on_surface_variant" or "primary" }),
      ui.label({
        text = "Count-up indefinite focus & break blocks with auto DND and break overlay.",
        fontSize = 12,
        color = "on_surface_variant",
        maxLines = 2,
      }),
      ui.row({ gap = 6 }, transport),
    }),
    ui.column({
      padding = 12,
      gap = 8,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.label({ text = "FREEDOM OPTIONS", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
      ui.row({ gap = 8 }, {
        ui.button({
          key = "free-dnd",
          text = cfg.dnd and "DND On" or "DND Off",
          glyph = "bell-off",
          variant = cfg.dnd and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "dnd", value = not cfg.dnd }) end,
        }),
        ui.button({
          key = "free-overlay",
          text = cfg.overlay and "Screen On" or "Screen Off",
          glyph = "device-desktop",
          variant = cfg.overlay and "primary" or "outline",
          controlSize = "sm",
          flexGrow = 1,
          onClick = function() sendCmd("set_override", { key = "overlay", value = not cfg.overlay }) end,
        }),
      }),
    }),
  })
end

local function submitTask()
  local trimmed = noctalia.string.trim(taskInputText)
  if trimmed == "" then
    return
  end
  local tag = selectedTag
  if customTagOpen then
    local c = Pomo.normalizeTag(customTagText)
    if c ~= "" then
      tag = c
      selectedTag = c
      customTagText = ""
      customTagRev = customTagRev + 1
      customTagOpen = false
    end
  end
  sendCmd("add_task", { title = trimmed, tag = tag, dateKey = selectedDateKey })
  taskInputText = ""
  taskInputRev = taskInputRev + 1
  render()
end

local function commitCustomTag()
  local clean = Pomo.normalizeTag(customTagText)
  if clean == "" then
    return
  end
  sendCmd("add_tag", { tag = clean })
  selectedTag = clean
  customTagText = ""
  customTagRev = customTagRev + 1
  customTagOpen = false
  render()
end

local function cycleTaskTag(item, availableTags)
  if not availableTags or #availableTags == 0 then
    return
  end
  local low = string.lower(tostring(item.tag or ""))
  local idx = 0
  for i, t in ipairs(availableTags) do
    if string.lower(t) == low then
      idx = i
      break
    end
  end
  local nextTag = availableTags[(idx % #availableTags) + 1]
  sendCmd("update_task_tag", { dateKey = selectedDateKey, id = item.id, tag = nextTag })
end

local function buildTasksStage(s)
  local curToday = s.currentDayKey or Pomo.todayKey()
  local isToday = (selectedDateKey == curToday)
  local yesterdayKey = Pomo.shiftDateKey(curToday, -1)
  local daySummary = Pomo.dayTaskSummary(s.tasks, selectedDateKey)
  local carryCount = isToday and Pomo.dayTaskSummary(s.tasks, yesterdayKey).pending or 0
  local availableTags = Pomo.recentTaskTags(s.tasks, curToday, 30, s.savedTags)
  local pieData = Pomo.monthlyTagPie(s.tasks, curToday, 30)

  local composerChildren = {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.row({ gap = 5, align = "center" }, {
        ui.button({
          key = "task-prev-day",
          glyph = "chevron-left",
          variant = "outline",
          controlSize = "sm",
          onClick = function() stepTaskDate(-1); render() end,
        }),
        ui.label({
          text = Pomo.formatDateHeader(selectedDateKey, curToday),
          fontSize = 13,
          fontWeight = "bold",
        }),
        ui.button({
          key = "task-next-day",
          glyph = "chevron-right",
          variant = "outline",
          controlSize = "sm",
          enabled = not isToday,
          onClick = function() stepTaskDate(1); render() end,
        }),
        (not isToday) and ui.button({
          key = "task-jump-today",
          text = "Today",
          variant = "primary",
          controlSize = "sm",
          onClick = function() selectedDateKey = curToday; render() end,
        }) or ui.spacer(),
      }),
      ui.label({
        text = string.format("%d / %d done", daySummary.done, daySummary.total),
        fontSize = 12,
        fontWeight = daySummary.done > 0 and "bold" or "normal",
        color = (daySummary.total > 0 and daySummary.done == daySummary.total) and "primary" or "on_surface_variant",
      }),
    }),
  }

  if isToday then
    table.insert(composerChildren, ui.row({ gap = 6, align = "center" }, {
      ui.input({
        key = "task-input-" .. tostring(taskInputRev),
        value = taskInputText,
        placeholder = "Add a task for today…",
        controlSize = "sm",
        flexGrow = 1,
        submitOnEnter = true,
        onChange = function(v) taskInputText = v end,
        onSubmit = function(v) taskInputText = v; submitTask() end,
      }),
      ui.button({
        key = "task-add-btn",
        text = "Add",
        variant = "primary",
        controlSize = "sm",
        onClick = submitTask,
      }),
    }))

    -- Tag chips (wrapped into rows of 4 for clean layout)
    local tagChipRows = {}
    local curRow = {}
    for i, tagName in ipairs(availableTags) do
      local tColor = Pomo.tagColor(tagName)
      local isSel = (string.lower(selectedTag) == string.lower(tagName))
      table.insert(curRow, ui.button({
        key = "tag-chip-" .. tagName,
        text = manageTags and ("× #" .. tagName) or ("#" .. tagName),
        variant = (not manageTags and isSel) and "primary" or (manageTags and "destructive" or "outline"),
        controlSize = "sm",
        tooltip = manageTags and ("Remove #" .. tagName) or ("Tag with #" .. tagName .. " (right-click removes)"),
        onClick = function()
          if manageTags then
            sendCmd("remove_tag", { tag = tagName })
            if string.lower(selectedTag) == string.lower(tagName) then
              selectedTag = ""
            end
          else
            selectedTag = (string.lower(selectedTag) == string.lower(tagName)) and "" or tagName
            render()
          end
        end,
        onRightClick = function()
          sendCmd("remove_tag", { tag = tagName })
        end,
      }))
      if #curRow >= 4 or i == #availableTags then
        table.insert(tagChipRows, ui.row({ gap = 4 }, curRow))
        curRow = {}
      end
    end

    table.insert(composerChildren, ui.column({ gap = 4 }, tagChipRows))

    table.insert(composerChildren, ui.row({ gap = 6, align = "center" }, {
      ui.button({
        key = "tag-custom-toggle",
        text = customTagOpen and "Close tag" or "+ Custom tag",
        variant = customTagOpen and "primary" or "ghost",
        controlSize = "sm",
        onClick = function() customTagOpen = not customTagOpen; render() end,
      }),
      ui.button({
        key = "tag-manage-toggle",
        text = manageTags and "Done" or "Manage tags",
        variant = manageTags and "secondary" or "ghost",
        controlSize = "sm",
        onClick = function() manageTags = not manageTags; render() end,
      }),
    }))

    if customTagOpen then
      table.insert(composerChildren, ui.row({ gap = 6, align = "center" }, {
        ui.input({
          key = "custom-tag-" .. tostring(customTagRev),
          value = customTagText,
          placeholder = "Custom tag…",
          controlSize = "sm",
          flexGrow = 1,
          submitOnEnter = true,
          onChange = function(v) customTagText = v end,
          onSubmit = function(v) customTagText = v; commitCustomTag() end,
        }),
        ui.button({
          key = "custom-tag-ok",
          text = "Save",
          variant = "primary",
          controlSize = "sm",
          onClick = commitCustomTag,
        }),
      }))
    end

    if carryCount > 0 then
      table.insert(composerChildren, ui.button({
        key = "task-carry-over",
        text = string.format("Carry over %d from yesterday", carryCount),
        glyph = "arrow-forward-up",
        variant = "outline",
        controlSize = "sm",
        onClick = function() sendCmd("carry_over", { fromDateKey = yesterdayKey }) end,
      }))
    end
  end

  -- Task rows
  local listNodes = {}
  if #daySummary.items == 0 then
    table.insert(listNodes, ui.row({ paddingV = 6 }, {
      ui.label({
        text = isToday and "No tasks set for today yet" or ("No tasks recorded on " .. Pomo.formatShortDate(selectedDateKey)),
        fontSize = 12,
        color = "on_surface_variant",
      }),
    }))
  else
    for _, item in ipairs(daySummary.items) do
      local tagLabel = (item.tag ~= "") and ("#" .. item.tag) or "+ #"
      table.insert(listNodes, ui.row({
        key = "task-row-" .. item.id,
        paddingH = 8,
        paddingV = 5,
        gap = 6,
        radius = 8,
        align = "center",
        fill = item.done and "on_surface/0.03" or "on_surface/0.06",
      }, {
        ui.button({
          key = "task-chk-" .. item.id,
          glyph = item.done and "square-check" or "square",
          variant = item.done and "primary" or "ghost",
          controlSize = "sm",
          onClick = function()
            sendCmd("toggle_task", { dateKey = selectedDateKey, id = item.id })
          end,
        }),
        ui.label({
          text = item.title,
          fontSize = 12,
          color = item.done and "on_surface_variant" or "on_surface",
          flexGrow = 1,
          maxLines = 2,
        }),
        ui.button({
          key = "task-tag-" .. item.id,
          text = tagLabel,
          variant = "outline",
          controlSize = "sm",
          tooltip = "Click to cycle tag · Right-click clears tag",
          onClick = function() cycleTaskTag(item, availableTags) end,
          onRightClick = function()
            sendCmd("update_task_tag", { dateKey = selectedDateKey, id = item.id, tag = "" })
          end,
        }),
        ui.button({
          key = "task-del-" .. item.id,
          glyph = "trash",
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Remove task",
          onClick = function()
            sendCmd("delete_task", { dateKey = selectedDateKey, id = item.id })
          end,
        }),
      }))
    end
  end

  -- 30-day Pie Card (dynamic SVG via ui.image + interactive tag legend)
  local legendNodes = {}
  if pieData.totalDone == 0 then
    table.insert(legendNodes, ui.label({
      text = "Check off tagged tasks to build your 30-day chart",
      fontSize = 12,
      color = "on_surface_variant",
      maxLines = 2,
    }))
  else
    for idx, sl in ipairs(pieData.slices) do
      if idx <= 6 then
        local isHi = (activePieTag == sl.tag)
        table.insert(legendNodes, ui.row({
          key = "pie-leg-" .. sl.tag,
          gap = 6,
          paddingH = 6,
          paddingV = 3,
          radius = 6,
          align = "center",
          fill = isHi and "primary/0.14" or "#00000000",
          onClick = function()
            activePieTag = (activePieTag == sl.tag) and "" or sl.tag
            noctalia.state.set(PIE_ACTIVE_KEY, activePieTag)
            render()
          end,
        }, {
          ui.box({ width = 10, height = 10, radius = 5, fill = sl.color }),
          ui.label({ text = sl.tag, fontSize = 12, fontWeight = isHi and "bold" or "medium", flexGrow = 1 }),
          ui.label({ text = string.format("%d (%d%%)", sl.count, sl.pct), fontSize = 11, color = "on_surface_variant" }),
        }))
      end
    end
  end

  local pieRowChildren = {}
  if type(s.pieSvgPath) == "string" and s.pieSvgPath ~= "" and noctalia.fileExists(s.pieSvgPath) then
    table.insert(pieRowChildren, ui.image({
      key = "pie-svg-" .. tostring(pieData.totalDone) .. "-" .. activePieTag,
      path = s.pieSvgPath,
      width = 120,
      height = 120,
      fit = "contain",
    }))
  end
  table.insert(pieRowChildren, ui.column({ gap = 3, flexGrow = 1 }, legendNodes))

  return ui.column({ gap = 8 }, {
    ui.column({
      padding = 10,
      gap = 7,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, composerChildren),
    ui.column({
      padding = 10,
      gap = 5,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, listNodes),
    ui.column({
      padding = 10,
      gap = 6,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ justify = "space_between", align = "center" }, {
        ui.label({ text = "PAST 30 DAYS BY TAG", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
        ui.label({ text = string.format("%d done", pieData.totalDone), fontSize = 11, color = "primary" }),
      }),
      ui.row({ gap = 10, align = "center" }, pieRowChildren),
    }),
  })
end

local function buildStatsStage(s)
  local curToday = s.currentDayKey or Pomo.todayKey()
  local streakStats = s.streakStats or Pomo.computeStreakStats(s.history, curToday)
  local tierColor = (streakStats.tier and streakStats.tier.color ~= "") and streakStats.tier.color or "#F59E0B"
  local freezeColor = "#38BDF8"
  local heatmapWeeks = Pomo.buildHeatmapWeeks(s.history, curToday, 16)
  local prefix = string.format("%04d-%02d", viewYear, viewMonth)
  local ensure = (string.sub(selectedDayKey, 1, 7) == prefix) and selectedDayKey or ""
  local monthSummary = Pomo.monthDaysList(s.history, viewYear, viewMonth, ensure)

  -- 1. Weekly strip
  local dayLetters = { "M", "T", "W", "T", "F", "S", "S" }
  local weekNodes = {}
  for _, wd in ipairs(streakStats.weekDays) do
    local isStudied = (wd.status == "studied")
    local isFrozen = (wd.status == "frozen")
    local isMissed = (wd.status == "missed")
    local glyphOrNum
    if isStudied then
      glyphOrNum = ui.glyph({ name = "flame", size = 14, color = tierColor })
    elseif isFrozen then
      glyphOrNum = ui.glyph({ name = "snowflake", size = 14, color = freezeColor })
    else
      glyphOrNum = ui.label({
        text = isMissed and "–" or tostring(wd.day),
        fontSize = 12,
        fontWeight = wd.isToday and "bold" or "normal",
        color = isMissed and "on_surface/0.35" or (wd.isFuture and "on_surface/0.30" or "on_surface"),
      })
    end

    table.insert(weekNodes, ui.column({
      key = "wk-" .. wd.dateKey,
      flexGrow = 1,
      paddingV = 6,
      radius = 8,
      align = "center",
      gap = 2,
      fill = isStudied and "primary/0.16" or (isFrozen and "#38BDF826" or (wd.isToday and "primary/0.10" or "on_surface/0.04")),
      border = (wd.isToday or isStudied) and (isFrozen and freezeColor or (isStudied and tierColor or "primary")) or "outline_variant/0.25",
      borderWidth = 1,
      onClick = function()
        if not wd.isFuture then
          selectStatsDay(wd.year, wd.month, wd.dateKey)
          render()
        end
      end,
    }, {
      ui.label({
        text = dayLetters[wd.weekdayIndex] or "",
        fontSize = 10,
        fontWeight = wd.isToday and "bold" or "normal",
        color = wd.isToday and "primary" or "on_surface_variant",
      }),
      glyphOrNum,
    }))
  end

  -- 2. Streak hero
  local streakSub = "Max Tier 300!"
  if streakStats.tier.nextTarget > 0 then
    streakSub = string.format("%dd to Tier %d · Best %dd", streakStats.tier.remaining, streakStats.tier.nextTarget, streakStats.bestStreak)
  elseif streakStats.bestStreak > 0 then
    streakSub = string.format("Best %dd", streakStats.bestStreak)
  end
  local freezeSub = (streakStats.freezes >= streakStats.maxFreezes)
    and "Freeze bank full"
    or string.format("+1 freeze in %dd", streakStats.daysToNextFreeze)

  -- 3. 16-week Heatmap
  local hmCols = {}
  for wIdx, col in ipairs(heatmapWeeks) do
    local cellNodes = {}
    for _, cell in ipairs(col) do
      local isSel = (cell.dateKey == selectedDayKey)
      local props = {
        key = "hm-" .. cell.dateKey,
        width = 16,
        height = 16,
        radius = 3,
        fill = heatmapFill(cell.level, cell.isFuture, cell.frozen),
      }
      if isSel then
        props.border = "on_surface"
        props.borderWidth = 1
      elseif cell.isToday then
        props.border = "primary"
        props.borderWidth = 1
      end
      if not cell.isFuture then
        props.tooltip = string.format(
          "%s · %s study · %s break · %d sessions",
          Pomo.formatShortDate(cell.dateKey),
          Pomo.formatDuration(cell.focusSec),
          Pomo.formatDuration(cell.breakSec),
          cell.sessions
        )
        props.onClick = function()
          inspectedCell = cell
          selectStatsDay(cell.year, cell.month, cell.dateKey)
          render()
        end
      end
      table.insert(cellNodes, ui.box(props))
    end
    table.insert(hmCols, ui.column({ key = "hm-col-" .. tostring(wIdx), gap = 3 }, cellNodes))
  end

  local hmFooter = "Hover or click a square to inspect day"
  if inspectedCell then
    hmFooter = string.format(
      "%s · %s study · %s break · %d sessions",
      Pomo.formatShortDate(inspectedCell.dateKey),
      Pomo.formatDuration(inspectedCell.focusSec),
      Pomo.formatDuration(inspectedCell.breakSec),
      inspectedCell.sessions
    )
  end

  -- 4. Monthly breakdown rows
  local monthDayNodes = {}
  if #monthSummary.days == 0 then
    table.insert(monthDayNodes, ui.row({ paddingV = 6 }, {
      ui.label({
        text = "No study or break time recorded this month",
        fontSize = 12,
        color = "on_surface_variant",
      }),
    }))
  else
    for _, dItem in ipairs(monthSummary.days) do
      local isSel = (dItem.dateKey == selectedDayKey)
      local isExp = (dItem.dateKey == expandedDayKey)
      local doneTasks = Pomo.dayTaskSummary(s.tasks, dItem.dateKey).done
      local dayChildren = {
        ui.row({ align = "center", justify = "space_between" }, {
          ui.label({ text = Pomo.formatShortDate(dItem.dateKey), fontSize = 12, fontWeight = "bold" }),
          ui.label({
            text = string.format("%s · %s brk", Pomo.formatDuration(dItem.focusSec), Pomo.formatDuration(dItem.breakSec)),
            fontSize = 12,
            color = "on_surface_variant",
          }),
        }),
        ui.progress({
          height = 4,
          radius = 2,
          progress = math.min(1, dItem.focusSec / monthSummary.maxFocusSec),
          fill = "primary",
          track = "on_surface/0.10",
        }),
      }
      if isExp then
        table.insert(dayChildren, ui.row({ align = "center", justify = "space_between" }, {
          ui.label({ text = string.format("%d sessions · %d tasks done", dItem.sessions, doneTasks), fontSize = 11, color = "on_surface_variant" }),
          ui.button({
            key = "stats-open-tasks-" .. dItem.dateKey,
            text = "Tasks →",
            variant = "outline",
            controlSize = "sm",
            onClick = function()
              selectedDateKey = dItem.dateKey
              activeTab = "tasks"
              render()
            end,
          }),
        }))
      end

      table.insert(monthDayNodes, ui.column({
        key = "mday-" .. dItem.dateKey,
        padding = 8,
        gap = 4,
        radius = 8,
        fill = isSel and "primary/0.12" or "on_surface/0.04",
        border = isSel and "primary/0.5" or "outline_variant/0.2",
        borderWidth = 1,
        onClick = function()
          selectedDayKey = dItem.dateKey
          expandedDayKey = (expandedDayKey == dItem.dateKey) and "" or dItem.dateKey
          render()
        end,
      }, dayChildren))
    end
  end

  return ui.column({ gap = 8 }, {
    -- Week strip
    ui.column({
      padding = 10,
      gap = 6,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ justify = "space_between", align = "center" }, {
        ui.label({ text = "THIS WEEK", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
        ui.label({
          text = string.format("%d/7 days · %s", streakStats.weekStudyDays, Pomo.formatDuration(streakStats.weekFocusSec)),
          fontSize = 12,
          color = "on_surface_variant",
        }),
      }),
      ui.row({ gap = 5 }, weekNodes),
    }),

    -- Streak Hero
    ui.column({
      padding = 10,
      gap = 6,
      radius = 12,
      fill = streakStats.currentStreak > 0 and "primary/0.08" or "surface_container/0.55",
      border = streakStats.currentStreak > 0 and tierColor or "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ align = "center", justify = "space_between" }, {
        ui.row({ gap = 8, align = "center" }, {
          ui.glyph({ name = "flame", size = 20, color = streakStats.currentStreak > 0 and tierColor or "on_surface_variant" }),
          ui.column({ gap = 1 }, {
            ui.label({
              text = string.format("%d %s", streakStats.currentStreak, streakStats.currentStreak == 1 and "day" or "days"),
              fontSize = 16,
              fontWeight = "bold",
            }),
            ui.label({ text = streakSub, fontSize = 11, color = "on_surface_variant" }),
          }),
        }),
        ui.column({ align = "end", gap = 1 }, {
          ui.label({
            text = string.format("%d/%d freezes", streakStats.freezes, streakStats.maxFreezes),
            fontSize = 12,
            fontWeight = "bold",
            color = freezeColor,
          }),
          ui.label({ text = freezeSub, fontSize = 11, color = "on_surface_variant" }),
        }),
      }),
      ui.progress({
        height = 5,
        radius = 3,
        progress = streakStats.tier.progress,
        fill = tierColor,
        track = "on_surface/0.10",
      }),
    }),

    -- 16-week Heatmap
    ui.column({
      padding = 10,
      gap = 6,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ justify = "space_between", align = "center" }, {
        ui.label({ text = "STUDY HOURS (LAST 16 WEEKS)", fontSize = 11, fontWeight = "bold", color = "on_surface_variant" }),
        ui.row({ gap = 3, align = "center" }, {
          ui.label({ text = "Less", fontSize = 10, color = "on_surface_variant" }),
          ui.box({ width = 10, height = 10, radius = 2, fill = heatmapFill(0, false, false) }),
          ui.box({ width = 10, height = 10, radius = 2, fill = heatmapFill(1, false, false) }),
          ui.box({ width = 10, height = 10, radius = 2, fill = heatmapFill(2, false, false) }),
          ui.box({ width = 10, height = 10, radius = 2, fill = heatmapFill(3, false, false) }),
          ui.box({ width = 10, height = 10, radius = 2, fill = heatmapFill(4, false, false) }),
          ui.label({ text = "More", fontSize = 10, color = "on_surface_variant" }),
        }),
      }),
      ui.row({ gap = 3, justify = "center" }, hmCols),
      ui.label({ text = hmFooter, fontSize = 11, color = "on_surface_variant" }),
    }),

    -- Monthly Breakdown
    ui.column({
      padding = 10,
      gap = 6,
      radius = 12,
      fill = "surface_container/0.55",
      border = "outline_variant/0.3",
      borderWidth = 1,
    }, {
      ui.row({ align = "center", justify = "space_between" }, {
        ui.row({ gap = 6, align = "center" }, {
          ui.button({
            key = "m-prev",
            glyph = "chevron-left",
            variant = "outline",
            controlSize = "sm",
            onClick = function() stepStatsMonth(-1); render() end,
          }),
          ui.label({ text = Pomo.formatMonthLabel(viewYear, viewMonth), fontSize = 13, fontWeight = "bold" }),
          ui.button({
            key = "m-next",
            glyph = "chevron-right",
            variant = "outline",
            controlSize = "sm",
            onClick = function() stepStatsMonth(1); render() end,
          }),
        }),
        ui.label({
          text = string.format("%s · %s brk", Pomo.formatDuration(monthSummary.focusSec), Pomo.formatDuration(monthSummary.breakSec)),
          fontSize = 12,
          fontWeight = "bold",
          color = "primary",
        }),
      }),
      ui.column({ gap = 4 }, monthDayNodes),
    }),
  })
end

function render()
  local s = snap
  if not s then
    panel.render(ui.column({ padding = 20, align = "center", justify = "center" }, {
      ui.label({ text = "Loading Pomodoro…", fontSize = 14, color = "on_surface_variant" }),
    }))
    return
  end

  local stageTitle = "Timed Study"
  local stageBody
  if activeTab == "free" then
    stageTitle = "Freedom Study"
    stageBody = buildFreeStage(s)
  elseif activeTab == "tasks" then
    stageTitle = "Daily Taskpad"
    stageBody = buildTasksStage(s)
  elseif activeTab == "stats" then
    stageTitle = "Streaks & Stats"
    stageBody = buildStatsStage(s)
  else
    stageBody = buildTimedStage(s)
  end

  local todayStats = s.todayStats or { f = 0, b = 0, s = 0 }
  local taskSum = s.todayTaskSummary or { done = 0, total = 0 }
  local footerLeft = string.format("Today: %s study · %s brk", Pomo.formatDuration(todayStats.f), Pomo.formatDuration(todayStats.b))
  if s.active then
    footerLeft = string.format("Active: %s · %s", tostring(s.phaseLabel), tostring(s.clock))
  end

  local stageColChildren = {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({ text = stageTitle, fontSize = 16, fontWeight = "bold" }),
      ui.row({ gap = 6, align = "center" }, {
        s.chimeActive and ui.button({
          key = "hdr-silence",
          text = "Silence",
          glyph = "volume-off",
          variant = "secondary",
          controlSize = "sm",
          onClick = function() sendCmd("stop_chime") end,
        }) or ui.label({
          text = s.dndApplied and "DND On" or "",
          fontSize = 11,
          color = "primary",
        }),
        ui.button({
          key = "hdr-bar-move-left",
          glyph = "chevron-left",
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Move icon left on bar",
          onClick = function()
            noctalia.runAsync({ "sh", "-c", "python3 \"$HOME/.config/noctalia/scripts/move-bar-widget.py\" default sphyr/pomodoro:widget left" })
          end,
        }),
        ui.button({
          key = "hdr-bar-move-right",
          glyph = "chevron-right",
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Move icon right on bar",
          onClick = function()
            noctalia.runAsync({ "sh", "-c", "python3 \"$HOME/.config/noctalia/scripts/move-bar-widget.py\" default sphyr/pomodoro:widget right" })
          end,
        }),
        ui.button({
          key = "hdr-bar-settings",
          glyph = "settings",
          variant = "ghost",
          controlSize = "sm",
          tooltip = "Bar widget settings",
          onClick = function()
            panel.close()
            noctalia.runAsync({ "noctalia", "msg", "settings-open-widget", "default", "sphyr/pomodoro:widget" })
          end,
        }),
      }),
    }),
  }

  if type(s.saveError) == "string" and s.saveError ~= "" then
    table.insert(stageColChildren, ui.label({
      text = s.saveError,
      fontSize = 11,
      color = "error",
      maxLines = 2,
    }))
  end

  table.insert(stageColChildren, ui.scroll({ flexGrow = 1 }, { stageBody }))

  panel.render(ui.column({ padding = 14, gap = 10 }, {
    ui.row({ gap = 12, flexGrow = 1 }, {
      buildRail(s),
      ui.column({ gap = 8, flexGrow = 1 }, stageColChildren),
    }),
    ui.separator({}),
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({ text = footerLeft, fontSize = 12, color = "on_surface_variant" }),
      ui.row({ gap = 6 }, {
        ui.button({
          key = "ftr-tasks",
          text = string.format("Tasks %d/%d", taskSum.done, taskSum.total),
          variant = "ghost",
          controlSize = "sm",
          onClick = function() activeTab = "tasks"; render() end,
        }),
        ui.button({
          key = "ftr-stats",
          text = "Stats →",
          variant = "ghost",
          controlSize = "sm",
          onClick = function() activeTab = "stats"; render() end,
        }),
      }),
    }),
  }))
end

function onOpen(_context)
  snap = noctalia.state.get(STATE_KEY)
  local reqTab = noctalia.state.get(TAB_KEY)
  if reqTab == "timed" or reqTab == "free" or reqTab == "tasks" or reqTab == "stats" then
    activeTab = reqTab
    noctalia.state.set(TAB_KEY, nil)
  end
  if snap and snap.chimeActive then
    sendCmd("stop_chime")
  end
  render()
end

noctalia.state.watch(STATE_KEY, function(val)
  snap = val
  render()
end)

render()
