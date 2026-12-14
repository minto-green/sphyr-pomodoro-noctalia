--!nonstrict
-- Pure logic for sphyr/pomodoro (ported from Omarchy sphyr.pomodoro PomoModel.js).

local M = {}

M.DEFAULTS = {
  focus = 25,
  shortBreak = 5,
  longBreak = 15,
  longEvery = 4,
  dnd = true,
  overlay = true,
  sound = true,
  notify = true,
  autoStartBreak = true,
  autoStartFocus = false,
  presets = { 25, 50, 90, 120, 180 },
  soundFocusEnd = "/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga",
  soundBreakEnd = "/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga",
  staleAfter = 30,
}

M.BREAK_TIPS = {
  "Stand up. Roll your shoulders.",
  "Look at something twenty metres away.",
  "Water. Then more water.",
  "Breathe out longer than you breathe in.",
  "Step away from the keyboard — it will wait.",
  "Stretch the hands that just did the work.",
  "Walk to a window.",
  "Unclench your jaw and drop your shoulders.",
}

M.STREAK_MIN_FOCUS_SEC = 60
M.FREEZE_EARN_EVERY = 3
M.FREEZE_MAX = 3
M.STREAK_TIERS = {
  { min = 300, key = "300", color = "#FACC15" },
  { min = 150, key = "150", color = "#38BDF8" },
  { min = 100, key = "100", color = "#A855F7" },
  { min = 50,  key = "50",  color = "#EC4899" },
  { min = 30,  key = "30",  color = "#EF4444" },
  { min = 10,  key = "10",  color = "#F97316" },
}

M.DEFAULT_TAGS = { "Study", "Code", "Work", "Reading", "Writing", "Admin" }
M.TAG_COLORS = { "#60A5FA", "#34D399", "#F59E0B", "#F472B6", "#A78BFA", "#FB7185", "#2DD4BF", "#FBBF24" }

M.STATE_MAX_BYTES = 256 * 1024
M.TASKS_MAX_BYTES = 200 * 1024

function M.clampNum(value, fallback, minVal, maxVal)
  local n = tonumber(value)
  if n == nil or n ~= n then
    n = fallback
  end
  if minVal ~= nil and n < minVal then
    n = minVal
  end
  if maxVal ~= nil and n > maxVal then
    n = maxVal
  end
  return n
end

function M.clampInt(value, fallback, minVal, maxVal)
  return math.floor(M.clampNum(value, fallback, minVal, maxVal) + 0.5)
end

function M.toBool(value, fallback)
  if value == nil then
    return fallback
  end
  if type(value) == "boolean" then
    return value
  end
  if type(value) == "string" then
    local low = string.lower(value)
    return low ~= "false" and low ~= "0" and low ~= "off" and low ~= ""
  end
  if type(value) == "number" then
    return value ~= 0
  end
  return true
end

function M.formatClock(ms, countUp)
  local raw = math.max(0, tonumber(ms) or 0) / 1000
  local total = countUp and math.floor(raw) or math.ceil(raw)
  local h = math.floor(total / 3600)
  local m = math.floor((total % 3600) / 60)
  local s = total % 60
  if h > 0 then
    return string.format("%d:%02d:%02d", h, m, s)
  end
  return string.format("%02d:%02d", m, s)
end

function M.formatPreset(minutes)
  local m = math.floor((tonumber(minutes) or 0) + 0.5)
  if m >= 60 and m % 60 == 0 then
    return tostring(math.floor(m / 60)) .. "h"
  end
  return tostring(m) .. "m"
end

function M.formatDuration(seconds)
  local sec = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
  if sec == 0 then
    return "0m"
  end
  if sec < 60 then
    return tostring(sec) .. "s"
  end
  local totalMin = math.floor(sec / 60)
  local h = math.floor(totalMin / 60)
  local m = totalMin % 60
  if h == 0 then
    return tostring(m) .. "m"
  end
  if m > 0 then
    return tostring(h) .. "h " .. tostring(m) .. "m"
  end
  return tostring(h) .. "h"
end

function M.isFreedom(phase)
  return phase == "freedom_focus" or phase == "freedom_break"
end

function M.isFocus(phase)
  return phase == "focus" or phase == "freedom_focus"
end

function M.isBreak(phase)
  return phase == "short" or phase == "long" or phase == "freedom_break"
end

function M.phaseLabel(phase, readyNext, mode)
  if phase == "focus" then
    return "Focus"
  elseif phase == "short" then
    return "Short break"
  elseif phase == "long" then
    return "Long break"
  elseif phase == "freedom_focus" then
    return "Freedom study"
  elseif phase == "freedom_break" then
    return "Freedom break"
  elseif phase == "ready" then
    return readyNext == "break" and "Focus complete" or "Break over"
  end
  return mode == "freedom" and "Freedom study" or "Pomodoro"
end

function M.phaseGlyph(phase, running, mode)
  if phase == "focus" then
    return running and "clock" or "player-pause"
  elseif phase == "freedom_focus" then
    return running and "infinity" or "player-pause"
  elseif phase == "short" or phase == "long" or phase == "freedom_break" then
    return running and "coffee" or "player-pause"
  elseif phase == "ready" then
    return "bell-ringing"
  end
  return mode == "freedom" and "infinity" or "clock"
end

function M.nextBreakKind(cyclesDone, longEvery)
  if (tonumber(longEvery) or 0) > 0 and (tonumber(cyclesDone) or 0) > 0 and (cyclesDone % longEvery == 0) then
    return "long"
  end
  return "short"
end

function M.sessionDots(cyclesDone, longEvery, phase, mode)
  local n = tonumber(longEvery) or 0
  if n <= 0 or mode == "freedom" or M.isFreedom(phase) then
    return {}
  end
  local dots = {}
  for i = 0, n - 1 do
    if i < cyclesDone then
      table.insert(dots, "done")
    elseif i == cyclesDone and phase == "focus" then
      table.insert(dots, "current")
    else
      table.insert(dots, "empty")
    end
  end
  return dots
end

function M.tipFor(index)
  local idx = (math.abs(math.floor((tonumber(index) or 0) + 0.5)) % #M.BREAK_TIPS) + 1
  return M.BREAK_TIPS[idx]
end

local SHORT_MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local FULL_MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
local SHORT_WEEKDAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

local function daysInMonth(year, month)
  if month == 2 then
    local leap = (year % 4 == 0 and year % 100 ~= 0) or (year % 400 == 0)
    return leap and 29 or 28
  end
  local tbl = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  return tbl[month] or 30
end

local function daysFromYmd(y, m, d)
  local yr = y - (m <= 2 and 1 or 0)
  local era = math.floor(yr / 400)
  local yoe = yr - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function ymdFromDays(z)
  local zz = z + 719468
  local era = math.floor(zz / 146097)
  local doe = zz - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp + (mp < 10 and 3 or -9)
  y = y + (m <= 2 and 1 or 0)
  return y, m, d
end

local function mondayOffsetForYmd(y, m, d)
  return (daysFromYmd(y, m, d) + 3) % 7
end

function M.todayKey(ts)
  local t = os.date("*t", ts or os.time())
  return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

function M.parseDateParts(key)
  if type(key) ~= "string" then
    return nil
  end
  local y, m, d = string.match(key, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then
    return nil
  end
  local yn, mn, dn = tonumber(y), tonumber(m), tonumber(d)
  if not yn or not mn or not dn or mn < 1 or mn > 12 or dn < 1 or dn > daysInMonth(yn, mn) then
    return nil
  end
  return yn, mn, dn
end

function M.shiftDateKey(dateKey, deltaDays)
  local y, m, d = M.parseDateParts(dateKey)
  if not y then
    local t = os.date("*t")
    y, m, d = t.year, t.month, t.day
  end
  local shiftedDays = daysFromYmd(y, m, d) + math.floor(tonumber(deltaDays) or 0)
  local ny, nm, nd = ymdFromDays(shiftedDays)
  return string.format("%04d-%02d-%02d", ny, nm, nd), { year = ny, month = nm, day = nd }
end

function M.formatShortDate(dateKey)
  local y, m, d = M.parseDateParts(dateKey)
  if not y then
    return tostring(dateKey or "")
  end
  return (SHORT_MONTHS[m] or "") .. " " .. tostring(d)
end

function M.formatDateHeader(dateKey, todayStr)
  local y, m, d = M.parseDateParts(dateKey)
  if not y then
    return tostring(dateKey or "")
  end
  local wd = SHORT_WEEKDAYS[mondayOffsetForYmd(y, m, d) + 1] or ""
  local label = string.format("%s, %s %d", wd, SHORT_MONTHS[m] or "", d)
  if dateKey == todayStr then
    return "Today · " .. label
  end
  return label
end

function M.formatMonthLabel(year, month)
  return (FULL_MONTHS[month] or tostring(month)) .. " " .. tostring(year)
end

-- History & Heatmap
function M.cloneHistory(history)
  local out = {}
  if type(history) ~= "table" then
    return out
  end
  for k, v in pairs(history) do
    if type(k) == "string" and string.match(k, "^%d%d%d%d%-%d%d%-%d%d$") and type(v) == "table" then
      local f = math.max(0, math.floor((tonumber(v.f) or 0) + 0.5))
      local b = math.max(0, math.floor((tonumber(v.b) or 0) + 0.5))
      local s = math.max(0, math.floor((tonumber(v.s) or 0) + 0.5))
      local z = (v.z == true)
      if f > 0 or b > 0 or s > 0 or z then
        local entry = { f = f, b = b, s = s }
        if z then
          entry.z = true
        end
        out[k] = entry
      end
    end
  end
  return out
end

function M.sortedKeys(tbl)
  local keys = {}
  if type(tbl) ~= "table" then
    return keys
  end
  for k, _ in pairs(tbl) do
    table.insert(keys, k)
  end
  table.sort(keys)
  return keys
end

function M.addHistorySeconds(history, dateKey, focusSec, breakSec, sessionsDelta)
  local nextHist = M.cloneHistory(history)
  if type(dateKey) ~= "string" or not string.match(dateKey, "^%d%d%d%d%-%d%d%-%d%d$") then
    return nextHist
  end
  local cur = nextHist[dateKey] or { f = 0, b = 0, s = 0 }
  cur.f = math.max(0, cur.f + math.max(0, math.floor((tonumber(focusSec) or 0) + 0.5)))
  cur.b = math.max(0, cur.b + math.max(0, math.floor((tonumber(breakSec) or 0) + 0.5)))
  cur.s = math.max(0, cur.s + math.max(0, math.floor((tonumber(sessionsDelta) or 0) + 0.5)))
  if cur.f >= M.STREAK_MIN_FOCUS_SEC and cur.z then
    cur.z = nil
  end
  nextHist[dateKey] = cur

  local keys = M.sortedKeys(nextHist)
  if #keys > 730 then
    local drop = #keys - 730
    for i = 1, drop do
      nextHist[keys[i]] = nil
    end
  end
  return nextHist
end

function M.dayEntry(history, dateKey)
  local v = (type(history) == "table" and dateKey) and history[dateKey] or nil
  if type(v) ~= "table" then
    return { f = 0, b = 0, s = 0, z = false }
  end
  return {
    f = math.max(0, math.floor((tonumber(v.f) or 0) + 0.5)),
    b = math.max(0, math.floor((tonumber(v.b) or 0) + 0.5)),
    s = math.max(0, math.floor((tonumber(v.s) or 0) + 0.5)),
    z = (v.z == true),
  }
end

function M.intensityLevel(focusSec)
  local s = math.max(0, tonumber(focusSec) or 0)
  if s <= 0 then
    return 0
  elseif s < 3600 then
    return 1
  elseif s < 7200 then
    return 2
  elseif s < 14400 then
    return 3
  end
  return 4
end

function M.buildHeatmapWeeks(history, todayStr, numWeeks)
  local weeksCount = math.max(1, math.floor((tonumber(numWeeks) or 16) + 0.5))
  local todayKeyStr = todayStr or M.todayKey()
  local ty, tm, td = M.parseDateParts(todayKeyStr)
  if not ty then
    local t = os.date("*t")
    ty, tm, td = t.year, t.month, t.day
    todayKeyStr = string.format("%04d-%02d-%02d", ty, tm, td)
  end
  local monOffset = mondayOffsetForYmd(ty, tm, td)
  local thisMondayKey = M.shiftDateKey(todayKeyStr, -monOffset)
  local startMondayKey = M.shiftDateKey(thisMondayKey, -(weeksCount - 1) * 7)

  local weeks = {}
  for w = 0, weeksCount - 1 do
    local col = {}
    for d = 0, 6 do
      local cellKey, ct = M.shiftDateKey(startMondayKey, w * 7 + d)
      local isFuture = cellKey > todayKeyStr
      local entry = isFuture and { f = 0, b = 0, s = 0, z = false } or M.dayEntry(history, cellKey)
      table.insert(col, {
        dateKey = cellKey,
        year = ct.year,
        month = ct.month,
        day = ct.day,
        focusSec = entry.f,
        breakSec = entry.b,
        sessions = entry.s,
        frozen = (not isFuture) and entry.z and entry.f < M.STREAK_MIN_FOCUS_SEC,
        level = isFuture and 0 or M.intensityLevel(entry.f),
        isFuture = isFuture,
        isToday = (cellKey == todayKeyStr),
      })
    end
    table.insert(weeks, col)
  end
  return weeks
end

-- Streaks & Freezes
function M.streakTier(days)
  local n = math.max(0, math.floor((tonumber(days) or 0) + 0.5))
  for i, t in ipairs(M.STREAK_TIERS) do
    if n >= t.min then
      local nextTarget = (i > 1) and M.STREAK_TIERS[i - 1].min or 0
      local span = nextTarget > 0 and (nextTarget - t.min) or 1
      local progress = nextTarget > 0 and math.min(1, math.max(0, (n - t.min) / span)) or 1
      return {
        level = t.min,
        key = t.key,
        color = t.color,
        active = true,
        nextTarget = nextTarget,
        remaining = nextTarget > 0 and math.max(0, nextTarget - n) or 0,
        progress = progress,
      }
    end
  end
  return {
    level = n > 0 and 1 or 0,
    key = n > 0 and "1" or "0",
    color = n > 0 and "#F59E0B" or "",
    active = n > 0,
    nextTarget = 10,
    remaining = math.max(0, 10 - n),
    progress = n > 0 and math.min(1, n / 10) or 0,
  }
end

function M.reconcileFreezes(history, todayStr)
  local nextHist = M.cloneHistory(history)
  local todayKeyStr = todayStr or M.todayKey()
  local yesterdayKey = M.shiftDateKey(todayKeyStr, -1)

  local keys = M.sortedKeys(nextHist)
  local firstStudyKey = ""
  for _, k in ipairs(keys) do
    if k < todayKeyStr and nextHist[k].f >= M.STREAK_MIN_FOCUS_SEC then
      firstStudyKey = k
      break
    end
  end

  local streak = 0
  local best = 0
  local freezes = 0
  local earnCounter = 0
  local changed = false

  if firstStudyKey ~= "" then
    local curKey = firstStudyKey
    local safety = 0
    while curKey <= yesterdayKey and safety < 2000 do
      safety = safety + 1
      local entry = nextHist[curKey]
      local studied = (entry ~= nil and entry.f >= M.STREAK_MIN_FOCUS_SEC)
      if studied then
        streak = streak + 1
        earnCounter = earnCounter + 1
        if earnCounter >= M.FREEZE_EARN_EVERY then
          if freezes < M.FREEZE_MAX then
            freezes = freezes + 1
          end
          earnCounter = 0
        end
        if streak > best then
          best = streak
        end
        if entry.z then
          entry.z = nil
          changed = true
        end
      elseif streak > 0 then
        if entry and entry.z then
          if freezes > 0 then
            freezes = freezes - 1
          end
        elseif freezes > 0 then
          freezes = freezes - 1
          if entry then
            nextHist[curKey] = { f = entry.f, b = entry.b, s = entry.s, z = true }
          else
            nextHist[curKey] = { f = 0, b = 0, s = 0, z = true }
          end
          changed = true
        else
          streak = 0
          earnCounter = 0
        end
      elseif entry and entry.z then
        entry.z = nil
        if entry.f == 0 and entry.b == 0 and entry.s == 0 then
          nextHist[curKey] = nil
        end
        changed = true
      end
      curKey = M.shiftDateKey(curKey, 1)
    end
  end

  local finalKeys = M.sortedKeys(nextHist)
  if #finalKeys > 730 then
    local drop = #finalKeys - 730
    for i = 1, drop do
      nextHist[finalKeys[i]] = nil
    end
  end

  return {
    history = nextHist,
    changed = changed,
    streakThroughYesterday = streak,
    bestBeforeToday = best,
    freezesBeforeToday = freezes,
    earnBeforeToday = earnCounter,
    firstStudyKey = firstStudyKey,
  }
end

function M.computeStreakStats(history, todayStr)
  local todayKeyStr = todayStr or M.todayKey()
  local rec = M.reconcileFreezes(history, todayKeyStr)
  local hist = rec.history
  local todayItem = M.dayEntry(hist, todayKeyStr)
  local studiedToday = todayItem.f >= M.STREAK_MIN_FOCUS_SEC

  local currentStreak = studiedToday and (rec.streakThroughYesterday + 1) or rec.streakThroughYesterday
  local bestStreak = math.max(rec.bestBeforeToday, currentStreak)
  local freezes = rec.freezesBeforeToday
  local freezeProgress = rec.earnBeforeToday
  if studiedToday then
    freezeProgress = freezeProgress + 1
    if freezeProgress >= M.FREEZE_EARN_EVERY then
      if freezes < M.FREEZE_MAX then
        freezes = freezes + 1
      end
      freezeProgress = 0
    end
  end

  local ty, tm, td = M.parseDateParts(todayKeyStr)
  if not ty then
    local t = os.date("*t")
    ty, tm, td = t.year, t.month, t.day
  end
  local monOffset = mondayOffsetForYmd(ty, tm, td)
  local thisMondayKey = M.shiftDateKey(todayKeyStr, -monOffset)
  local firstActiveKey = (rec.firstStudyKey ~= "") and rec.firstStudyKey or (studiedToday and todayKeyStr or "")

  local weekDays = {}
  local weekFocusSec = 0
  local weekStudyDays = 0

  for d = 0, 6 do
    local key, ct = M.shiftDateKey(thisMondayKey, d)
    local isFuture = key > todayKeyStr
    local isToday = key == todayKeyStr
    local e = isFuture and { f = 0, b = 0, s = 0, z = false } or M.dayEntry(hist, key)
    local status = "empty"
    if isFuture then
      status = "future"
    elseif e.f >= M.STREAK_MIN_FOCUS_SEC then
      status = "studied"
      weekStudyDays = weekStudyDays + 1
    elseif e.z then
      status = "frozen"
    elseif isToday then
      status = "today"
    elseif firstActiveKey ~= "" and key >= firstActiveKey then
      status = "missed"
    end
    if not isFuture then
      weekFocusSec = weekFocusSec + e.f
    end
    table.insert(weekDays, {
      dateKey = key,
      day = ct.day,
      month = ct.month,
      year = ct.year,
      weekdayIndex = d + 1,
      focusSec = e.f,
      status = status,
      isToday = isToday,
      isFuture = isFuture,
    })
  end

  return {
    currentStreak = currentStreak,
    bestStreak = bestStreak,
    studiedToday = studiedToday,
    freezes = freezes,
    maxFreezes = M.FREEZE_MAX,
    freezeProgress = freezeProgress,
    freezeEarnEvery = M.FREEZE_EARN_EVERY,
    daysToNextFreeze = M.FREEZE_EARN_EVERY - freezeProgress,
    tier = M.streakTier(currentStreak),
    weekDays = weekDays,
    weekFocusSec = weekFocusSec,
    weekStudyDays = weekStudyDays,
  }
end

-- Tasks & Tags
function M.normalizeTaskTitle(title)
  local s = tostring(title or "")
  s = string.gsub(s, "%s+", " ")
  s = string.gsub(s, "^%s+", "")
  s = string.gsub(s, "%s+$", "")
  if #s > 140 then
    s = string.sub(s, 1, 140)
  end
  return s
end

function M.normalizeTag(tag)
  local s = tostring(tag or "")
  s = string.gsub(s, "%s+", " ")
  s = string.gsub(s, "^%s+", "")
  s = string.gsub(s, "%s+$", "")
  if #s > 32 then
    s = string.sub(s, 1, 32)
  end
  return s
end

function M.tagColor(tag)
  local norm = M.normalizeTag(tag)
  if norm == "" then
    return M.TAG_COLORS[1]
  end
  local low = string.lower(norm)
  for i, def in ipairs(M.DEFAULT_TAGS) do
    if string.lower(def) == low then
      return M.TAG_COLORS[((i - 1) % #M.TAG_COLORS) + 1]
    end
  end
  local hash = 0
  for i = 1, #low do
    hash = (hash * 31 + string.byte(low, i)) % 2147483647
  end
  return M.TAG_COLORS[(hash % #M.TAG_COLORS) + 1]
end

function M.cloneTagList(list)
  if type(list) ~= "table" then
    return nil
  end
  local out = {}
  local seen = {}
  for _, raw in ipairs(list) do
    if #out >= 32 then
      break
    end
    local norm = M.normalizeTag(raw)
    if norm ~= "" then
      local low = string.lower(norm)
      if not seen[low] then
        seen[low] = true
        table.insert(out, norm)
      end
    end
  end
  return out
end

function M.cloneTasks(tasksMap)
  local out = {}
  if type(tasksMap) ~= "table" then
    return out
  end
  local keys = {}
  for k, _ in pairs(tasksMap) do
    if type(k) == "string" and string.match(k, "^%d%d%d%d%-%d%d%-%d%d$") then
      table.insert(keys, k)
    end
  end
  table.sort(keys)
  if #keys > 365 then
    local trimmed = {}
    for i = #keys - 364, #keys do
      table.insert(trimmed, keys[i])
    end
    keys = trimmed
  end
  for _, k in ipairs(keys) do
    local list = tasksMap[k]
    if type(list) == "table" then
      local cleanList = {}
      for _, item in ipairs(list) do
        if #cleanList >= 100 then
          break
        end
        if type(item) == "table" then
          local id = tostring(item.id or "")
          local title = M.normalizeTaskTitle(item.title)
          if #id >= 1 and #id <= 32 and string.match(id, "^[A-Za-z0-9_%-]+$") and title ~= "" then
            local done = (item.done == true)
            table.insert(cleanList, {
              id = id,
              title = title,
              tag = M.normalizeTag(item.tag),
              done = done,
              createdAt = math.max(0, math.floor((tonumber(item.createdAt) or 0) + 0.5)),
              doneAt = done and math.max(0, math.floor((tonumber(item.doneAt) or 0) + 0.5)) or 0,
            })
          end
        end
      end
      if #cleanList > 0 then
        out[k] = cleanList
      end
    end
  end
  return out
end

function M.recentTaskTags(tasksMap, todayStr, daysWindow, savedTags)
  if type(savedTags) == "table" then
    return M.cloneTagList(savedTags) or {}
  end
  local win = math.max(1, math.floor((tonumber(daysWindow) or 30) + 0.5))
  local todayKeyStr = todayStr or M.todayKey()
  local seen = {}
  local result = {}
  local function pushTag(label)
    local norm = M.normalizeTag(label)
    if norm == "" then
      return
    end
    local low = string.lower(norm)
    if not seen[low] then
      seen[low] = true
      table.insert(result, norm)
    end
  end
  for _, def in ipairs(M.DEFAULT_TAGS) do
    pushTag(def)
  end
  for d = 0, win - 1 do
    local k = M.shiftDateKey(todayKeyStr, -d)
    local list = type(tasksMap) == "table" and tasksMap[k] or nil
    if type(list) == "table" then
      for _, item in ipairs(list) do
        pushTag(item.tag)
      end
    end
  end
  return result
end

function M.addSavedTag(savedTags, tasksMap, tag, todayStr, daysWindow)
  local norm = M.normalizeTag(tag)
  local base = (type(savedTags) == "table") and (M.cloneTagList(savedTags) or {})
    or M.recentTaskTags(tasksMap, todayStr, daysWindow, nil)
  if norm == "" then
    return base
  end
  local low = string.lower(norm)
  for _, existing in ipairs(base) do
    if string.lower(existing) == low then
      return base
    end
  end
  if #base < 32 then
    table.insert(base, norm)
  end
  return base
end

function M.removeSavedTag(savedTags, tasksMap, tag, todayStr, daysWindow)
  local norm = M.normalizeTag(tag)
  local base = (type(savedTags) == "table") and (M.cloneTagList(savedTags) or {})
    or M.recentTaskTags(tasksMap, todayStr, daysWindow, nil)
  if norm == "" then
    return base
  end
  local low = string.lower(norm)
  local out = {}
  for _, existing in ipairs(base) do
    if string.lower(existing) ~= low then
      table.insert(out, existing)
    end
  end
  return out
end

local function makeTaskId(nowMs, existingList)
  local base = string.format("t%x", math.max(1, math.floor((tonumber(nowMs) or os.time() * 1000) + 0.5)))
  local used = {}
  if type(existingList) == "table" then
    for _, item in ipairs(existingList) do
      used[item.id] = true
    end
  end
  local candidate = base
  local suffix = 0
  while used[candidate] do
    suffix = suffix + 1
    candidate = base .. "_" .. tostring(suffix)
  end
  return string.sub(candidate, 1, 32)
end

function M.addTask(tasksMap, dateKey, title, tag, nowMs)
  local cleanTitle = M.normalizeTaskTitle(title)
  local nextTasks = M.cloneTasks(tasksMap)
  if cleanTitle == "" or type(dateKey) ~= "string" or not string.match(dateKey, "^%d%d%d%d%-%d%d%-%d%d$") then
    return nextTasks
  end
  local list = nextTasks[dateKey] or {}
  if #list >= 100 then
    return nextTasks
  end
  local ts = math.max(0, math.floor((tonumber(nowMs) or os.time() * 1000) + 0.5))
  table.insert(list, {
    id = makeTaskId(ts, list),
    title = cleanTitle,
    tag = M.normalizeTag(tag),
    done = false,
    createdAt = ts,
    doneAt = 0,
  })
  nextTasks[dateKey] = list
  return nextTasks
end

function M.toggleTask(tasksMap, dateKey, taskId, nowMs)
  local nextTasks = M.cloneTasks(tasksMap)
  local list = nextTasks[dateKey]
  if type(list) ~= "table" then
    return nextTasks
  end
  local ts = math.max(0, math.floor((tonumber(nowMs) or os.time() * 1000) + 0.5))
  for _, item in ipairs(list) do
    if item.id == taskId then
      item.done = not item.done
      item.doneAt = item.done and ts or 0
      break
    end
  end
  return nextTasks
end

function M.updateTaskTag(tasksMap, dateKey, taskId, tag)
  local nextTasks = M.cloneTasks(tasksMap)
  local list = nextTasks[dateKey]
  if type(list) ~= "table" then
    return nextTasks
  end
  local cleanTag = M.normalizeTag(tag)
  for _, item in ipairs(list) do
    if item.id == taskId then
      item.tag = cleanTag
      break
    end
  end
  return nextTasks
end

function M.deleteTask(tasksMap, dateKey, taskId)
  local nextTasks = M.cloneTasks(tasksMap)
  local list = nextTasks[dateKey]
  if type(list) ~= "table" then
    return nextTasks
  end
  local filtered = {}
  for _, item in ipairs(list) do
    if item.id ~= taskId then
      table.insert(filtered, item)
    end
  end
  if #filtered > 0 then
    nextTasks[dateKey] = filtered
  else
    nextTasks[dateKey] = nil
  end
  return nextTasks
end

function M.carryOverUnfinished(tasksMap, fromDateKey, toDateKey, nowMs)
  local nextTasks = M.cloneTasks(tasksMap)
  local src = nextTasks[fromDateKey]
  if type(src) ~= "table" or type(toDateKey) ~= "string" or not string.match(toDateKey, "^%d%d%d%d%-%d%d%-%d%d$") or fromDateKey == toDateKey then
    return nextTasks
  end
  local dst = nextTasks[toDateKey] or {}
  local existingKeys = {}
  for _, item in ipairs(dst) do
    existingKeys[string.lower(item.title) .. "\0" .. string.lower(item.tag)] = true
  end
  local ts = math.max(0, math.floor((tonumber(nowMs) or os.time() * 1000) + 0.5))
  for idx, item in ipairs(src) do
    if #dst >= 100 then
      break
    end
    if not item.done then
      local sig = string.lower(item.title) .. "\0" .. string.lower(item.tag)
      if not existingKeys[sig] then
        existingKeys[sig] = true
        table.insert(dst, {
          id = makeTaskId(ts + idx, dst),
          title = item.title,
          tag = item.tag,
          done = false,
          createdAt = ts,
          doneAt = 0,
        })
      end
    end
  end
  if #dst > 0 then
    nextTasks[toDateKey] = dst
  end
  return nextTasks
end

function M.dayTaskSummary(tasksMap, dateKey)
  local raw = (type(tasksMap) == "table" and dateKey and type(tasksMap[dateKey]) == "table") and tasksMap[dateKey] or {}
  local pending = {}
  local completed = {}
  for _, item in ipairs(raw) do
    if item.done then
      table.insert(completed, item)
    else
      table.insert(pending, item)
    end
  end
  local ordered = {}
  for _, item in ipairs(pending) do
    table.insert(ordered, item)
  end
  for _, item in ipairs(completed) do
    table.insert(ordered, item)
  end
  return {
    total = #ordered,
    done = #completed,
    pending = #pending,
    items = ordered,
  }
end

function M.monthlyTagPie(tasksMap, todayStr, daysWindow)
  local win = math.max(1, math.floor((tonumber(daysWindow) or 30) + 0.5))
  local todayKeyStr = todayStr or M.todayKey()
  local buckets = {}
  local totalDone = 0

  for d = 0, win - 1 do
    local key = M.shiftDateKey(todayKeyStr, -d)
    local list = type(tasksMap) == "table" and tasksMap[key] or nil
    if type(list) == "table" then
      for _, item in ipairs(list) do
        if type(item) == "table" and item.done then
          local tag = M.normalizeTag(item.tag)
          if tag == "" then
            tag = "Untagged"
          end
          local low = string.lower(tag)
          if not buckets[low] then
            buckets[low] = { tag = tag, count = 0, color = M.tagColor(tag) }
          end
          buckets[low].count = buckets[low].count + 1
          totalDone = totalDone + 1
        end
      end
    end
  end

  local entries = {}
  for _, b in pairs(buckets) do
    table.insert(entries, b)
  end
  table.sort(entries, function(a, b)
    if b.count ~= a.count then
      return b.count > a.count
    end
    return a.tag < b.tag
  end)

  local slices = {}
  local cursor = -math.pi / 2
  for _, e in ipairs(entries) do
    local frac = totalDone > 0 and (e.count / totalDone) or 0
    local sweep = frac * math.pi * 2
    table.insert(slices, {
      tag = e.tag,
      count = e.count,
      pct = math.floor(frac * 100 + 0.5),
      fraction = frac,
      color = e.color,
      startAngle = cursor,
      endAngle = cursor + sweep,
    })
    cursor = cursor + sweep
  end

  return {
    totalDone = totalDone,
    slices = slices,
  }
end

-- Generates a 144x144 donut pie SVG matching the Omarchy Taskpad chart.
function M.buildPieSvg(pieData, activeTag, fgHex, surfaceHex)
  local size = 144
  local cx = 72
  local cy = 72
  local rOuter = 62
  local rInner = 37
  local fg = (type(fgHex) == "string" and fgHex ~= "") and fgHex or "#E5E7EB"
  local holeFill = (type(surfaceHex) == "string" and surfaceHex ~= "") and surfaceHex or "#181B20"

  local parts = {
    string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">', size, size, size, size),
  }

  local slices = (type(pieData) == "table" and type(pieData.slices) == "table") and pieData.slices or {}
  local totalDone = (type(pieData) == "table" and tonumber(pieData.totalDone)) or 0

  if totalDone <= 0 or #slices == 0 then
    table.insert(parts, string.format(
      '<circle cx="%d" cy="%d" r="50" fill="none" stroke="%s" stroke-opacity="0.16" stroke-width="18"/>',
      cx, cy, fg
    ))
  elseif #slices == 1 then
    local s = slices[1]
    local rMid = (rOuter + rInner) / 2
    local strokeW = rOuter - rInner
    table.insert(parts, string.format(
      '<circle cx="%d" cy="%d" r="%.2f" fill="none" stroke="%s" stroke-width="%.2f"/>',
      cx, cy, rMid, s.color, strokeW
    ))
  else
    for _, s in ipairs(slices) do
      local a1 = s.startAngle
      local a2 = s.endAngle
      local sweep = a2 - a1
      if sweep > 0.001 then
        local isDim = (type(activeTag) == "string" and activeTag ~= "" and activeTag ~= s.tag)
        local op = isDim and "0.30" or "1.0"
        local x1o = cx + rOuter * math.cos(a1)
        local y1o = cy + rOuter * math.sin(a1)
        local x2o = cx + rOuter * math.cos(a2)
        local y2o = cy + rOuter * math.sin(a2)
        local x2i = cx + rInner * math.cos(a2)
        local y2i = cy + rInner * math.sin(a2)
        local x1i = cx + rInner * math.cos(a1)
        local y1i = cy + rInner * math.sin(a1)
        local largeArc = (sweep > math.pi) and 1 or 0
        local d = string.format(
          "M %.2f %.2f A %.2f %.2f 0 %d 1 %.2f %.2f L %.2f %.2f A %.2f %.2f 0 %d 0 %.2f %.2f Z",
          x1o, y1o, rOuter, rOuter, largeArc, x2o, y2o, x2i, y2i, rInner, rInner, largeArc, x1i, y1i
        )
        table.insert(parts, string.format(
          '<path d="%s" fill="%s" fill-opacity="%s" stroke="%s" stroke-width="1.5"/>',
          d, s.color, op, holeFill
        ))
      end
    end
  end

  local centerMain = tostring(totalDone)
  local centerSub = (totalDone == 1) and "done" or "done"
  table.insert(parts, string.format(
    '<text x="%d" y="%d" text-anchor="middle" fill="%s" font-family="sans-serif" font-size="20" font-weight="bold">%s</text>',
    cx, cy + 4, fg, centerMain
  ))
  table.insert(parts, string.format(
    '<text x="%d" y="%d" text-anchor="middle" fill="%s" fill-opacity="0.65" font-family="sans-serif" font-size="10">%s</text>',
    cx, cy + 19, fg, centerSub
  ))
  table.insert(parts, "</svg>")
  return table.concat(parts, "\n")
end

function M.monthDaysList(history, year, month, ensureDateKey)
  local totalDays = daysInMonth(year, month)

  local totalFocusSec = 0
  local totalBreakSec = 0
  local totalSessions = 0
  local maxFocusSec = 0
  local days = {}

  for d = totalDays, 1, -1 do
    local key = string.format("%04d-%02d-%02d", year, month, d)
    local entry = M.dayEntry(history, key)
    totalFocusSec = totalFocusSec + entry.f
    totalBreakSec = totalBreakSec + entry.b
    totalSessions = totalSessions + entry.s
    if entry.f > maxFocusSec then
      maxFocusSec = entry.f
    end
    if entry.f > 0 or entry.b > 0 or entry.s > 0 or key == ensureDateKey then
      table.insert(days, {
        dateKey = key,
        year = year,
        month = month,
        day = d,
        focusSec = entry.f,
        breakSec = entry.b,
        sessions = entry.s,
      })
    end
  end

  return {
    focusSec = totalFocusSec,
    breakSec = totalBreakSec,
    sessions = totalSessions,
    maxFocusSec = math.max(1, maxFocusSec),
    days = days,
  }
end

return M
