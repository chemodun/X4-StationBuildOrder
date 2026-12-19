-- Station Build Order - reorders a station's unbuilt modules in the vanilla build menu.
-- The editor has no move: a module goes to the end of the plan as an engine copy dropped at its own pose, the original
-- removed, so only the order changes. Design and engine facts: claude/mod-station_build_order.md.

---@diagnostic disable-next-line: unresolved-require
local ffi = require("ffi")
local C = ffi.C

ffi.cdef [[
  typedef uint64_t UniverseID;
  void AddCopyToConstructionMap(UniverseID holomapid, size_t cp_idx, bool copysequence);
  bool CanRedoConstructionMapChange(UniverseID holomapid);
  bool CanUndoConstructionMapChange(UniverseID holomapid);
  void ClearBuildMapSelection(UniverseID holomapid);
  bool IsGamePaused(void);
  size_t GetBuildMapConstructionPlan(UniverseID holomapid, UniverseID defensibleid, bool usestoredplan, UIConstructionPlanEntry* result, uint32_t resultlen);
  size_t GetNumBuildMapConstructionPlan(UniverseID holomapid, bool usestoredplan);
  UniverseID GetPlayerID(void);
  void RedoConstructionMapChange(UniverseID holomapid);
  void RemoveFloatingSequenceFromConstructionPlan(UniverseID holomapid);
  void RemoveItemFromConstructionMap2(UniverseID holomapid, size_t itemidx, bool removesequence);
  void SetConstructionMapCollisionDetection(UniverseID holomapid, bool value);
  void SetConstructionMapRenderTransformGizmo(UniverseID holomapid, bool value);
  void UndoConstructionMapChange(UniverseID holomapid);
]]

local MENU_NAME = "StationConfigurationMenu"
local PAGE = 1972092455

-- vanilla's type (ego_detailmonitor loads first), the same on 8.00 and 9.00
local PLAN_ENTRIES = ffi.typeof("UIConstructionPlanEntry[?]")

-- a moved module must land within this of its old pose: metres, rotation matrix components
local POS_TOLERANCE = 0.01
local ROT_TOLERANCE = 0.001

-- vanilla's plan, module and loadout edits, refused in the mode: menu functions (in 8.00 and 9.00), context menu modes
local LOCKED_FUNCTIONS = { "buttonAddModule", "buttonCopyModule", "buttonEditLoadout", "buttonImport", "buttonRemoveModule",
  "buttonResetModuleRotation", "dropdownDefaultLoadout", "dropdownLoad" }
local LOCKED_CONTEXTS = { module = true, slot = true, equipment = true, importCP = true }

---@class StationBuildOrder
---@field menu table|nil
---@field run table|nil
---@field message table|nil
---@field selection table selected order rows { container, count, picked = { plan position = macro }, movable = count }, valid for that station and plan size
---@field shown table|nil
---@field focus integer|nil
---@field pass table|nil
---@field mode table|nil
local sbo = {
  configBlackboard = "$StationBuildOrderConfig",
  debugLevel = "none",
  -- the selected modules move as one set, gaps kept; off: the gaps close up at the ends
  keepGaps = true,
  menu = nil,
  -- the build order mode: { container, paused = the mode paused the game, numbers = { place key = number at entry } }; nil outside it
  mode = nil,
  -- the active run; nil between runs
  run = nil,
  -- the display of the plan under way: { count, canReorder, byPos, plan, shown, focusRow, topRow, status }
  pass = nil,
  -- the plan table holds order rows: { container, count } of the plan they show
  shown = nil,
  -- plan position the cursor goes to at the next display
  focus = nil,
  -- the last run's outcome: { container, text, color }
  message = nil,
  -- the build menu's undo and redo of whole runs: { holomap, undo = { group }, redo = { group }, junk = print }
  history = nil,
}

-- *** logging ***

local function format(fmt, ...)
  if select("#", ...) > 0 then fmt = string.format(fmt, ...) end
  return "StationBuildOrder: " .. fmt
end

function sbo.Error(fmt, ...) UIError(format(fmt, ...)) end
function sbo.Debug(fmt, ...) if sbo.debugLevel ~= "none" then UIDebug(format(fmt, ...)) end end
function sbo.Trace(fmt, ...) if sbo.debugLevel == "trace" then UITrace(format(fmt, ...)) end end

local function pageText(id)
  return tostring(ReadText(PAGE, id))
end

-- *** config ***

function sbo.ReadConfig()
  local playerId = ConvertStringTo64Bit(tostring(C.GetPlayerID()))
  if playerId == 0 then return end
  local cfg = GetNPCBlackboard(playerId, sbo.configBlackboard)
  sbo.debugLevel = (type(cfg) == "table" and cfg.debugLevel) and tostring(cfg.debugLevel) or "none"
  local keep
  if type(cfg) == "table" then keep = cfg.keepGaps end
  sbo.keepGaps = keep ~= 0 and keep ~= false
end

-- *** plan access ***

-- The menu's holomap when the Extra UI API reaches the build editor, or nil. 1.07 drops a module the editor refuses.
local function editor(menu)
  if not (ExtraUI and (tonumber(ExtraUI.version) or 0) >= 107 and menu.holomap and menu.holomap ~= 0) then return nil end
  if not select(6, ExtraUI.Available()) then return nil end
  return menu.holomap
end

-- The plan as the editor holds it now, in plan order: { idx, macro, component, built }.
local function readPlan(menu)
  local plan = {}
  local n = tonumber(C.GetNumBuildMapConstructionPlan(menu.holomap, false))
  if n == 0 then return plan end
  local buf = ffi.new(PLAN_ENTRIES, n)
  n = tonumber(C.GetBuildMapConstructionPlan(menu.holomap, menu.container, false, buf, n))
  for i = 0, n - 1 do
    plan[i + 1] = { idx = tonumber(buf[i].idx), macro = ffi.string(buf[i].macroid), component = tostring(buf[i].componentid), built = buf[i].componentid ~= 0 }
  end
  return plan
end

local function planCount(holomap)
  return tonumber(C.GetNumBuildMapConstructionPlan(holomap, false))
end

local function samePose(a, b)
  if not (a and b) then return false end
  if math.abs(a.x - b.x) > POS_TOLERANCE or math.abs(a.y - b.y) > POS_TOLERANCE or math.abs(a.z - b.z) > POS_TOLERANCE then return false end
  for r = 1, 3 do
    for c = 1, 3 do
      if math.abs(a.rows[r][c] - b.rows[r][c]) > ROT_TOLERANCE then return false end
    end
  end
  return true
end

-- A value as a string that is equal for equal contents, whatever the key order.
local function key(v)
  local t = type(v)
  if t == "table" then
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for i, k in ipairs(keys) do parts[i] = tostring(k) .. "=" .. key(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif t == "number" then
    return string.format("%.6g", v)
  end
  return tostring(v)
end

-- Every plan entry with what a move must keep, from vanilla's own refresh; nil when an entry is out of place or
-- the editor does not answer.
local function snapshot(menu)
  menu.refreshPlan()
  local recs = {}
  for i, e in ipairs(menu.constructionplan) do
    if tonumber(e.idx) ~= i - 1 then
      sbo.Error("plan entry %d has index %s", i, tostring(e.idx))
      return nil
    end
    local pose = ExtraUI.GetConstructionMapEntryPose(menu.holomap, i - 1)
    if not pose then return nil end
    recs[i] = {
      macro = e.macro,
      component = tostring(e.component),
      built = e.component ~= 0,
      pose = pose,
      loadout = key(e.upgradeplan),
      wares = key(e.resources),
    }
  end
  return { recs = recs, wares = key(menu.neededresources) }
end

-- The first difference between vanilla's refreshed plan and the expected records, or nil.
local function difference(menu, expected, wares)
  local plan = menu.constructionplan
  if #plan ~= #expected then return string.format("%d entries instead of %d", #plan, #expected) end
  for i, e in ipairs(plan) do
    local r = expected[i]
    if e.macro ~= r.macro then return string.format("entry %d is %s instead of %s", i, e.macro, r.macro) end
    if tostring(e.component) ~= r.component then return string.format("entry %d (%s) has component %s instead of %s", i, r.macro, tostring(e.component), r.component) end
    if not samePose(ExtraUI.GetConstructionMapEntryPose(menu.holomap, i - 1), r.pose) then return string.format("entry %d (%s) moved", i, r.macro) end
    if key(e.upgradeplan) ~= r.loadout then return string.format("entry %d (%s) has another loadout", i, r.macro) end
    if key(e.resources) ~= r.wares then return string.format("entry %d (%s) needs other wares", i, r.macro) end
  end
  if key(menu.neededresources) ~= wares then return "the plan needs other wares in total" end
  return nil
end

-- The plan is the records again: macros, components and, while the editor answers, poses.
local function matches(menu, recs)
  local plan = readPlan(menu)
  if #plan ~= #recs then return false end
  local holomap = editor(menu)
  for i, e in ipairs(plan) do
    local r = recs[i]
    if e.macro ~= r.macro or e.component ~= r.component then return false end
    if holomap and not samePose(ExtraUI.GetConstructionMapEntryPose(holomap, i - 1), r.pose) then return false end
  end
  return true
end

-- Undoes the run's steps until the plan is the snapshot again; when it never is, the steps are redone.
local function restore(menu, run)
  local recs = run.snap.recs
  if matches(menu, recs) then return true end
  local undone, limit = 0, 3 * run.next + 2
  while undone < limit and C.CanUndoConstructionMapChange(run.holomap) do
    C.UndoConstructionMapChange(run.holomap)
    undone = undone + 1
    if matches(menu, recs) then
      sbo.Debug("plan restored after %d undo steps, %d plan changes made", undone, run.steps)
      return true
    end
  end
  for _ = 1, undone do
    if not C.CanRedoConstructionMapChange(run.holomap) then break end
    C.RedoConstructionMapChange(run.holomap)
  end
  -- a removal whose drop failed: the module comes back
  if planCount(run.holomap) == run.count - 1 and C.CanUndoConstructionMapChange(run.holomap) then C.UndoConstructionMapChange(run.holomap) end
  sbo.Error("plan not restored: %d undo steps did not reach it, %d plan changes made", undone, run.steps)
  return false
end

-- *** checks and history ***

-- A module at its place: the same after any reorder, as the place never changes.
local function placeKey(macro, pose)
  return string.format("%s|%.0f|%.0f|%.0f", macro, pose.x, pose.y, pose.z)
end

-- The plan as one string, entries with their places in plan order; nil when the editor does not answer.
local function planPrint(menu)
  local prints = {}
  for i, e in ipairs(readPlan(menu)) do
    local pose = ExtraUI.GetConstructionMapEntryPose(menu.holomap, i - 1)
    if not pose then return nil end
    prints[i] = e.component .. "|" .. placeKey(e.macro, pose)
  end
  return table.concat(prints, "\n")
end

local function redisplay(refresh)
  local menu = sbo.menu
  menu.topRows.modules = GetTopRow(menu.moduletable)
  menu.selectedRows.modules = Helper.currentTableRow[menu.moduletable]
  menu.selectedCols.modules = Helper.currentTableCol[menu.moduletable]
  menu.storePlanTableState()
  if refresh then menu.refreshPlan() end
  menu.displayMenu()
end

-- Selects the plan positions in picked (position -> macro) at the next display: the cursor goes to the first, and
-- vanilla selects the module under the cursor in the build view when none is.
local function selectPicked(menu, picked)
  local first
  for p in pairs(picked) do first = math.min(first or p, p) end
  -- movable is counted again when the rows are shown
  sbo.selection = { container = menu.container, count = #menu.constructionplan, picked = picked, movable = 0 }
  sbo.focus = first
  menu.selectedModule = nil
  C.ClearBuildMapSelection(menu.holomap)
end

local function history(menu)
  local h = sbo.history
  if not (h and h.holomap == menu.holomap) then
    h = { holomap = menu.holomap, undo = {}, redo = {}, junk = nil }
    sbo.history = h
  end
  return h
end

-- Undoes or redoes n editor steps: all of them, or none.
local function step(holomap, undo)
  if undo then
    if not C.CanUndoConstructionMapChange(holomap) then return false end
    C.UndoConstructionMapChange(holomap)
  else
    if not C.CanRedoConstructionMapChange(holomap) then return false end
    C.RedoConstructionMapChange(holomap)
  end
  return true
end

local function stepAll(holomap, n, undo)
  for i = 1, n do
    if not step(holomap, undo) then
      for _ = 1, i - 1 do step(holomap, not undo) end
      return false
    end
  end
  return true
end

-- reason: a text id filled into the message; name: a module name filled into the reason
local function setMessage(menu, id, color, reason, name)
  local msg = pageText(id)
  if reason then
    local why = pageText(reason)
    if name then why = string.format(why, name) end
    msg = string.format(msg, why)
  elseif name then
    msg = string.format(msg, name)
  end
  sbo.message = { container = menu.container, id = id, text = msg, color = color }
end

-- The editor keeps only its last 100 steps: its own undo would take such a run back in part, leaving a module out.
local function refuseOldUndo(menu, group)
  sbo.Debug("undo refused: the build editor no longer holds the %d steps of that reorder", group.steps)
  setMessage(menu, 1007, Color["text_warning"])
  redisplay(false)
  return true
end

-- The build menu's Undo and Redo: a run goes back or comes again as a whole, and the steps a stopped run took back
-- are not redone. True when handled here.
function sbo.UndoRedo(undo)
  local menu = sbo.menu
  if sbo.run then return true end
  local h = sbo.history
  if not (h and h.holomap == menu.holomap and editor(menu)) then return false end
  local now = planPrint(menu)
  local from, to, group
  if undo then
    group = h.undo[#h.undo]
    if not (group and group.after == now) then return false end
    if group.tooOld then return refuseOldUndo(menu, group) end
    from, to = h.undo, h.redo
  else
    if h.junk and h.junk == now then
      sbo.Debug("redo skipped: it would repeat a step of a stopped run")
      return true
    end
    group = h.redo[#h.redo]
    if not (group and group.before == now) then return false end
    from, to = h.redo, h.undo
  end
  local wanted = undo and group.before or group.after
  local stepped = stepAll(menu.holomap, group.steps, undo)
  if not stepped and undo then
    -- older runs are further down still
    group.tooOld = true
    h.undo = { group }
    return refuseOldUndo(menu, group)
  end
  if not stepped or planPrint(menu) ~= wanted then
    if planPrint(menu) ~= now then stepAll(menu.holomap, group.steps, not undo) end
    sbo.Error("%s of a reorder did not reach the plan it should, %d steps: the menu's own %s takes over", undo and "undo" or "redo", group.steps, undo and "undo" or "redo")
    h.undo, h.redo, h.junk = {}, {}, nil
    return false
  end
  table.remove(from)
  to[#to + 1] = group
  -- PreparePass drops it when nothing is left to confirm
  setMessage(menu, 1001, Color["text_positive"])
  sbo.Debug("%s of a reorder: %d steps", undo and "undo" or "redo", group.steps)
  if sbo.mode then selectPicked(menu, undo and group.pickedBefore or group.pickedAfter) end
  redisplay(true)
  return true
end

-- *** order ***

-- The build order list: entries not built yet, in plan order; one under construction is built first anyway. Pinned:
-- a fixed part of the plan, so it cannot go to the end.
local function orderRows(menu)
  local rows = {}
  for i, e in ipairs(menu.constructionplan) do
    if e.component == 0 then
      local pinned = e.isfixed == true
      rows[#rows + 1] = { pos = i, entry = e, pinned = pinned, movable = not pinned }
    end
  end
  return rows
end

-- The same for the row's module after any move; nil when the editor does not answer.
local function rowPlace(menu, r)
  local pose = ExtraUI.GetConstructionMapEntryPose(menu.holomap, r.pos - 1)
  return pose and placeKey(r.entry.macro, pose) or nil
end

local function noSelection()
  return { container = nil, count = nil, picked = {}, movable = 0 }
end

-- container, count: the plan the rows show; picked: plan position -> macro
local function setSelection(container, count, rows, picked)
  local sel = { container = container, count = count, picked = {}, movable = 0 }
  for _, r in ipairs(rows) do
    if picked[r.pos] == r.entry.macro then
      sel.picked[r.pos] = r.entry.macro
      if r.movable then sel.movable = sel.movable + 1 end
    end
  end
  sbo.selection = sel
end

-- Picks of another station or of a plan that changed size go; so do picks on rows that left the list.
local function syncSelection(menu, rows)
  local sel = sbo.selection
  local same = sel.container == menu.container and sel.count == #menu.constructionplan
  setSelection(menu.container, #menu.constructionplan, rows, same and sel.picked or {})
end

-- The plan table's highlighted order rows; vanilla's rows there do not count.
function sbo.ReadSelection()
  local menu = sbo.menu
  local map = menu.rowDataMap[menu.plantable]
  local selected = GetSelectedRows(menu.plantable)
  if not (map and selected) then return end
  local rows, picked = {}, {}
  for _, row in ipairs(selected) do
    local r = type(map[row]) == "table" and map[row].order
    if r then
      rows[#rows + 1] = r
      picked[r.pos] = r.entry.macro
    end
  end
  setSelection(sbo.shown.container, sbo.shown.count, rows, picked)
end

-- The unbuilt positions now and in the wanted order; nil when the order stays. picks: plan position -> true.
local function wantedOrder(rows, picks, how)
  local now, wanted = {}, {}
  for _, r in ipairs(rows) do now[#now + 1] = r.pos end
  if sbo.keepGaps then
    -- the picked rows shift by k places toward the first one, gaps kept; the others fill the free places in order
    local top, bottom
    for i, p in ipairs(now) do
      if picks[p] then top, bottom = top or i, i end
    end
    if not top then return nil end
    local k = ({ up = 1, down = -1, first = top - 1, last = bottom - #now })[how]
    if k == 0 or top - k < 1 or bottom - k > #now then return nil end
    local slots, j = {}, 1
    for i, p in ipairs(now) do
      if picks[p] then slots[i - k] = p end
    end
    for i = 1, #now do
      if slots[i] then
        wanted[i] = slots[i]
      else
        while picks[now[j]] do j = j + 1 end
        wanted[i], j = now[j], j + 1
      end
    end
  elseif how == "first" or how == "last" then
    local picked, rest = {}, {}
    for _, p in ipairs(now) do
      if picks[p] then picked[#picked + 1] = p else rest[#rest + 1] = p end
    end
    local a, b = picked, rest
    if how == "last" then a, b = rest, picked end
    for _, p in ipairs(a) do wanted[#wanted + 1] = p end
    for _, p in ipairs(b) do wanted[#wanted + 1] = p end
  else
    for i, p in ipairs(now) do wanted[i] = p end
    if how == "up" then
      for i = 2, #wanted do
        if picks[wanted[i]] and not picks[wanted[i - 1]] then wanted[i - 1], wanted[i] = wanted[i], wanted[i - 1] end
      end
    else
      for i = #wanted - 1, 1, -1 do
        if picks[wanted[i]] and not picks[wanted[i + 1]] then wanted[i], wanted[i + 1] = wanted[i + 1], wanted[i] end
      end
    end
  end
  for i = 1, #now do
    if now[i] ~= wanted[i] then return now, wanted end
  end
  return nil
end

-- The positions to move to the end, in turn: all of wanted after its longest head that now already holds in order.
local function movesFor(now, wanted)
  local j, head = 1, 0
  for _, p in ipairs(wanted) do
    while j <= #now and now[j] ~= p do j = j + 1 end
    if j > #now then break end
    head, j = head + 1, j + 1
  end
  local moves = {}
  for i = head + 1, #wanted do moves[#moves + 1] = wanted[i] end
  return moves
end

local function indexOf(list, item)
  for i, v in ipairs(list) do
    if v == item then return i end
  end
  return nil
end

-- *** display ***

local function floating(menu)
  if menu.floatingNewModule or menu.floatingCopyModule then return true end
  local holomap = editor(menu)
  return holomap ~= nil and ExtraUI.GetConstructionMapFloatingPose(holomap) ~= nil
end

-- Station Architect edits the plan too: no mode while its panel is expanded or its run (planning, packing, placing) is on.
local function architectBusy()
  local sa = StationArchitect
  return sa ~= nil and (sa.expanded == true or sa.run ~= nil)
end

local function canStart()
  local menu = sbo.menu
  return sbo.mode ~= nil and sbo.shown ~= nil and sbo.run == nil and sbo.selection.movable > 0 and not menu.loadoutMode and not floating(menu)
end

-- With gaps kept the selection moves as one set: not toward an end one of its movable rows already stands at.
local function canShift(how)
  if not sbo.keepGaps then return true end
  local rows = orderRows(sbo.menu)
  local edge = (how == "up" or how == "first") and rows[1] or rows[#rows]
  return edge ~= nil and not (edge.movable and sbo.selection.picked[edge.pos])
end

-- The game stays paused in the mode, so no module starts building while the order changes.
function sbo.EnterMode()
  local menu = sbo.menu
  if sbo.mode or menu.loadoutMode or architectBusy() or not editor(menu) then return end
  -- a row whose number differs from this one shows it too, until Done
  local numbers = {}
  for i, r in ipairs(orderRows(menu)) do
    local place = rowPlace(menu, r)
    if place then numbers[place] = i end
  end
  sbo.mode = { container = menu.container, numbers = numbers }
  if not C.IsGamePaused() then
    Pause()
    sbo.mode.paused = true
  end
  sbo.selection, sbo.message = noSelection(), nil
  -- no move or rotate handles: the build view takes no edits in the mode (picking is held off in onUpdate)
  C.SetConstructionMapRenderTransformGizmo(menu.holomap, false)
  menu.extendEntry(menu.container, "planned", true)
  sbo.Debug("build order mode on at %s, game %s", tostring(GetComponentData(menu.container, "idcode")), sbo.mode.paused and "paused" or "was paused already")
  redisplay(false)
end

-- No redisplay: also called from the menu's cleanup.
local function leaveMode()
  local mode = sbo.mode
  if not mode then return end
  sbo.mode, sbo.shown = nil, nil
  sbo.selection, sbo.message = noSelection(), nil
  if mode.paused then Unpause() end
  -- vanilla's own rule: no picking while the mouse is over a table
  local menu = sbo.menu
  menu.picking = menu.currentMouseOverTable == nil
  menu.applySettings()
  sbo.Debug("build order mode off")
end

function sbo.LeaveMode()
  if sbo.run then return end
  leaveMode()
  redisplay(false)
end

-- A vanilla edit of the plan, a module or a loadout, refused in the mode.
local function refuse(what)
  sbo.Debug("%s refused in the build order mode", what)
  setMessage(sbo.menu, 1006, Color["text_warning"])
  redisplay(false)
end

-- "Name, Other Name (3)": the modules' names, each once with its count.
local function moduleNames(macros)
  local counts, order = {}, {}
  for _, m in ipairs(macros) do
    if not counts[m] then
      order[#order + 1] = m
      counts[m] = 0
    end
    counts[m] = counts[m] + 1
  end
  local parts = {}
  for i, m in ipairs(order) do
    local name = GetMacroData(m, "name")
    parts[i] = counts[m] > 1 and string.format("%s (%d)", name, counts[m]) or name
  end
  return table.concat(parts, ", ")
end

-- canReorder: a module can move, so the mode can be entered; in the mode, the order rows of this display
-- (plan position -> row record) with the selection checked against them.
function sbo.PreparePass(pass)
  local menu = sbo.menu
  if sbo.mode and sbo.mode.container ~= menu.container then leaveMode() end
  -- "press Confirm to keep it" is past once the changes are confirmed or cancelled
  if sbo.message and sbo.message.id == 1001 and not menu.haschanges then sbo.message = nil end
  local rows = orderRows(menu)
  for _, r in ipairs(rows) do
    if r.movable then
      pass.canReorder = true
      break
    end
  end
  if not sbo.mode or #rows == 0 then return end
  syncSelection(menu, rows)
  pass.byPos = {}
  for _, r in ipairs(rows) do
    r.place = rowPlace(menu, r)
    pass.byPos[r.pos] = r
  end
end

-- A row of vanilla's "Planned and Changed Modules" group that is an order row: numbered in build order, selectable.
function sbo.MarkOrderRow(row, r, pass)
  local menu = sbo.menu
  pass.count = pass.count + 1
  pass.shown = pass.shown or { container = menu.container, count = #menu.constructionplan }
  -- vanilla's own rowdata: a click still selects the module in the build view, right click opens its context menu
  row.rowdata.order = r
  row.properties.multiSelected = sbo.selection.picked[r.pos] ~= nil
  if r.pos == sbo.focus then pass.focusRow = row.index end
  local label = pass.count .. ". "
  local before = r.place and sbo.mode and sbo.mode.numbers[r.place]
  if before and before ~= pass.count then label = string.format("%d. [%d] ", pass.count, before) end
  local text = row[2].properties
  if type(text.text) == "string" then
    text.text = string.gsub(text.text, "^(%s*)", "%1" .. label, 1)
  end
  if r.pinned then
    text.color = Color["text_inactive"]
    text.mouseOverText = pageText(113)
  end
end

-- Right before vanilla's setTopRow and setSelectedRow on the plan table. toprow: vanilla's.
function sbo.FinishPlanTable(ftable, pass, toprow)
  if not pass.shown then return end
  local menu = sbo.menu
  -- click picks one row, Ctrl and Shift several, as in the map's Property Owned list; vanilla's other rows too, unread
  ftable.properties.multiSelect = true
  if pass.focusRow then
    pass.planTop = toprow
    menu.selectedRows.plan = pass.focusRow
  end
end

-- After vanilla's displayPlan: it shrinks the plan table after its setTopRow, so only now its height is final.
function sbo.ScrollToFocus(pass)
  local ftable, focusRow = pass.plan, pass.focusRow
  if not (ftable and focusRow) then return end
  local menu = sbo.menu
  -- vanilla's line count; it can count one row more than shows
  local lines = math.floor((ftable:getVisibleHeight() - menu.titleData.height) / (Helper.scaleY(Helper.standardTextHeight) + Helper.borderSize))
  local top = pass.planTop
  -- the first selected row near the top, so the rest of the selection shows under it
  if not top or focusRow < top or focusRow > top + lines - 3 then
    ftable:setTopRow(math.max(1, focusRow - 2))
  end
end

-- Added on top of vanilla's status table, under the module table: the buttons stay in view while the list scrolls.
function sbo.AddButtonRows(stable, pass)
  local menu = sbo.menu
  local reachable = editor(menu) ~= nil
  local row
  if not sbo.mode then
    if not pass.canReorder then return end
    row = stable:addRow(true, {})
    local mouseOver = StationArchitect and (pageText(112) .. " " .. pageText(116)) or pageText(112)
    row[1]:setColSpan(6):createButton({ active = function() return reachable and not menu.loadoutMode and not floating(menu) and not architectBusy() end, mouseOverText = mouseOver }):setText(pageText(102), { halign = "center" })
    row[1].handlers.onClick = function() return sbo.EnterMode() end
    if not reachable then
      row = stable:addRow(false, {})
      row[1]:setColSpan(6):createText(pageText(1004), { wordwrap = true, color = Color["text_error"] })
    end
    return
  end

  local buttons = {
    { 1, ReadText(1026, 3264), "up" },
    { 4, ReadText(1026, 3265), "down" },
    { 1, pageText(100), "first" },
    { 4, pageText(101), "last" },
  }
  for i, b in ipairs(buttons) do
    if i % 2 == 1 then row = stable:addRow(true, {}) end
    local col, how = b[1], b[3]
    row[col]:setColSpan(3):createButton({ active = function() return reachable and canStart() and canShift(how) end, mouseOverText = pageText(111) }):setText(b[2], { halign = "center" })
    row[col].handlers.onClick = function() return sbo.Start(how) end
  end
  row = stable:addRow(true, {})
  -- unconfirmed changes (vanilla's Cancel active) are confirmed or cancelled first, still paused
  row[1]:setColSpan(6):createButton({ active = function() return sbo.run == nil and not menu.haschanges end, mouseOverText = pageText(114) }):setText(pageText(103), { halign = "center" })
  row[1].handlers.onClick = function() return sbo.LeaveMode() end

  local run = sbo.run
  if run then
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(function()
      return string.format(pageText(1000), math.min(run.next, #run.moves), #run.moves)
    end, { color = Color["text_warning"] })
  elseif not reachable then
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(pageText(1004), { wordwrap = true, color = Color["text_error"] })
  elseif sbo.message and sbo.message.container == menu.container then
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(sbo.message.text, { wordwrap = true, color = sbo.message.color })
  end
end

-- *** run ***

function sbo.Start(how)
  local menu = sbo.menu
  if not canStart() then return end
  sbo.ReadConfig()
  if not editor(menu) then return end
  local snap = snapshot(menu)
  if not snap then
    setMessage(menu, 1002, Color["text_error"], 1014)
    redisplay(false)
    return
  end
  local rows = orderRows(menu)
  syncSelection(menu, rows)
  -- picked rows that cannot move stay where they are
  local picks = {}
  for _, r in ipairs(rows) do
    if r.movable and sbo.selection.picked[r.pos] then picks[r.pos] = true end
  end
  local now, wanted = wantedOrder(rows, picks, how)
  if not now then
    sbo.Debug("%s: the order stays as it is", how)
    redisplay(false)
    return
  end
  local moves = movesFor(now, wanted)
  local blocked = {}
  for _, p in ipairs(moves) do
    if menu.constructionplan[p].isfixed then blocked[#blocked + 1] = snap.recs[p].macro end
  end
  if #blocked > 0 then
    sbo.Debug("%s refused, fixed modules would have to move: %s", how, table.concat(blocked, ", "))
    setMessage(menu, 1005, Color["text_warning"], nil, moduleNames(blocked))
    redisplay(false)
    return
  end
  local before = planPrint(menu)
  if not before then
    setMessage(menu, 1002, Color["text_error"], 1014)
    redisplay(false)
    return
  end
  local run = {
    how = how,
    container = menu.container,
    holomap = menu.holomap,
    snap = snap,
    before = before,
    -- the records in the order the plan should have now
    cur = {},
    moves = {},
    -- the selected records, selected again at their new places
    picked = {},
    pickedBefore = sbo.selection.picked,
    next = 1,
    phase = "copy",
    -- plan changes kept, removals and drops; changed: any change made
    steps = 0,
    changed = false,
    count = #snap.recs,
  }
  for i, r in ipairs(snap.recs) do run.cur[i] = r end
  for i, p in ipairs(moves) do run.moves[i] = snap.recs[p] end
  for p in pairs(sbo.selection.picked) do run.picked[snap.recs[p]] = true end
  sbo.Debug("%s at %s: %d selected to move, %d of %d unbuilt modules to move to the end of the plan (%d entries)", how,
    tostring(GetComponentData(ConvertStringTo64Bit(tostring(menu.container)), "idcode")), sbo.selection.movable, #run.moves, #now, run.count)
  sbo.message = nil
  sbo.run = run
  redisplay(false)
end

local function fail(run, reason)
  sbo.run = nil
  local menu = sbo.menu
  local holomap = editor(menu)
  if (holomap and ExtraUI.GetConstructionMapFloatingPose(holomap)) or (not holomap and run.phase == "drop") then
    C.RemoveFloatingSequenceFromConstructionPlan(run.holomap)
  end
  menu.applySettings()
  sbo.Error("%s stopped at move %d of %d: %s", run.how, run.next, #run.moves, reason)
  local restored = restore(menu, run)
  local h = history(menu)
  if not restored then
    h.undo, h.redo, h.junk = {}, {}, nil
  elseif run.changed then
    -- the editor's redo now holds the steps taken back
    h.redo, h.junk = {}, planPrint(menu)
  end
  local name
  if reason == "placed" then name = GetMacroData(run.moves[run.next].macro, "name") end
  local reasons = { placed = 1010, changed = 1011, building = 1012, differs = 1013, editor = 1014 }
  setMessage(menu, restored and 1002 or 1003, Color["text_error"], reasons[reason] or 1014, name)
  redisplay(true)
end

local function finish(run)
  local menu = sbo.menu
  menu.refreshPlan()
  local diff = difference(menu, run.cur, run.snap.wares)
  if diff then
    sbo.Debug("the plan after the moves differs: %s", diff)
    return fail(run, "differs")
  end
  sbo.run = nil
  local picked = {}
  for i, r in ipairs(run.cur) do
    if run.picked[r] then picked[i] = r.macro end
  end
  local h = history(menu)
  h.undo[#h.undo + 1] = { steps = run.steps, before = run.before, after = planPrint(menu), pickedBefore = run.pickedBefore, pickedAfter = picked }
  h.redo, h.junk = {}, nil
  sbo.Debug("%s done: %d modules moved, macros, poses, loadouts and wares unchanged", run.how, #run.moves)
  setMessage(menu, 1001, Color["text_positive"])
  selectPicked(menu, picked)
  redisplay(false)
end

-- Floats a copy of the next module to move; the editor drops it only in a later frame.
local function copyNext(run, menu)
  local rec = run.moves[run.next]
  local pos = indexOf(run.cur, rec)
  if planCount(run.holomap) ~= run.count then return fail(run, "changed") end
  local e = readPlan(menu)[pos]
  if not e or e.macro ~= rec.macro then return fail(run, "changed") end
  if e.component ~= rec.component then return fail(run, "building") end
  C.AddCopyToConstructionMap(run.holomap, pos - 1, false)
  -- a click in the meantime would drop the copy at the cursor: the count tells
  run.floatCount = planCount(run.holomap)
  run.phase = "drop"
end

-- One move per menu update: the drop of the copy floated in the frame before, then the copy of the next module.
function sbo.Tick()
  local run = sbo.run
  local menu = sbo.menu
  if not (menu.shown and menu.holomap == run.holomap and menu.container == run.container) or menu.loadoutMode then
    sbo.run = nil
    sbo.Debug("%s dropped: the build menu closed or changed", run.how)
    return
  end
  if not editor(menu) then return fail(run, "editor") end
  if run.phase == "copy" then return copyNext(run, menu) end

  local rec = run.moves[run.next]
  local pos = indexOf(run.cur, rec)
  if planCount(run.holomap) ~= run.floatCount or not ExtraUI.GetConstructionMapFloatingPose(run.holomap) then return fail(run, "changed") end
  local pose = ExtraUI.GetConstructionMapEntryPose(run.holomap, pos - 1)
  if not samePose(pose, rec.pose) then return fail(run, "changed") end
  C.RemoveItemFromConstructionMap2(run.holomap, pos - 1, false)
  run.steps = run.steps + 1
  run.changed = true
  table.remove(run.cur, pos)
  -- forced: the editor tests the drop against every entry but its snap partner, which a plan made by a script or
  -- loaded from a file need not pass, while the place is the one the plan held; exact: a module left unlinked (its
  -- neighbour removed) would snap to a free connection in reach and move, so it goes back unlinked
  C.SetConstructionMapCollisionDetection(run.holomap, false)
  local placed = ExtraUI.PlaceConstructionMapFloating(run.holomap, pose, pose.rows, true, true)
  menu.applySettings()
  if not placed then return fail(run, "editor") end
  local n = planCount(run.holomap)
  if n ~= run.count then
    sbo.Debug("%s from %d: the plan has %d entries instead of %d after the drop (snapped %s, valid %s, entry %s via %s<-%s)", rec.macro, pos,
      n, run.count, tostring(placed.snapped), tostring(placed.valid), tostring(placed.entryIdx), tostring(placed.predecessorConnection), tostring(placed.connection))
    return fail(run, n == run.count - 1 and "placed" or "changed")
  end
  run.steps = run.steps + 1
  run.cur[#run.cur + 1] = rec
  sbo.Trace("moved %s from %d to %d, %s%s", rec.macro, pos, run.count,
    placed.snapped and string.format("snapped to entry %s via %s", tostring(placed.entryIdx), tostring(placed.connection))
    or (placed.unsnapped and "unlinked, the snap would have moved it" or "free"),
    (placed.valid or placed.unsnapped) and "" or ", the editor's own test refused it")
  run.next = run.next + 1
  run.phase = "copy"
  if run.next > #run.moves then return finish(run) end
  copyNext(run, menu)
end

-- *** build menu hooks ***

local function hookMenu()
  for _, m in ipairs(Menus) do
    if m.name == MENU_NAME then
      sbo.menu = m
      break
    end
  end
  if not sbo.menu then
    sbo.Error("menu %s not found", MENU_NAME)
    return
  end
  local menu = sbo.menu

  -- vanilla's plan table has tab order 3; it ends with setTopRow, then the status table (4) goes under it
  local displayPlan = menu.displayPlan
  menu.displayPlan = function(frame, ...)
    local own = rawget(frame, "addTable")
    local addTable = frame.addTable
    local pass = { count = 0 }
    if not menu.loadoutMode and menu.planMode == "construction" then
      local ok, err = pcall(sbo.PreparePass, pass)
      if not ok then sbo.Error("build order rows failed: %s", tostring(err)) end
    end
    frame.addTable = function(self, numcolumns, properties, ...)
      local t = addTable(self, numcolumns, properties, ...)
      local order = type(properties) == "table" and properties.tabOrder or nil
      if order == 3 and not pass.plan then
        pass.plan = t
        t.setTopRow = function(ftable, toprow)
          ftable.setTopRow = nil
          local ok, err = pcall(sbo.FinishPlanTable, ftable, pass, toprow)
          if not ok then sbo.Error("build order rows failed: %s", tostring(err)) end
          return ftable:setTopRow(toprow)
        end
      elseif order == 4 and (pass.canReorder or sbo.mode) and not pass.status then
        -- a row fixes the column widths: ours go in with vanilla's first one, after its setColWidth calls
        pass.status = t
        t.addRow = function(stable, ...)
          stable.addRow = nil
          local ok, err = pcall(sbo.AddButtonRows, stable, pass)
          if not ok then sbo.Error("build order buttons failed: %s", tostring(err)) end
          return stable:addRow(...)
        end
      end
      return t
    end
    sbo.pass = pass
    local ok, err = pcall(displayPlan, frame, ...)
    sbo.pass = nil
    frame.addTable = own
    if pass.plan then pass.plan.setTopRow = nil end
    if pass.status then pass.status.addRow = nil end
    if ok then
      local scrolled, serr = pcall(sbo.ScrollToFocus, pass)
      if not scrolled then sbo.Error("build order rows failed: %s", tostring(serr)) end
    end
    sbo.shown, sbo.focus = pass.shown, nil
    if not ok then error(err, 0) end
  end

  -- the rows of vanilla's "Planned and Changed Modules" group: added, not removed, the plan position as index
  local displayModuleRow = menu.displayModuleRow
  menu.displayModuleRow = function(ftable, index, entry, added, removed, ...)
    local row = displayModuleRow(ftable, index, entry, added, removed, ...)
    local pass = sbo.pass
    local r = pass and pass.byPos and added and not removed and ftable == pass.plan and pass.byPos[index]
    if r and r.entry == entry and type(row) == "table" then
      local ok, err = pcall(sbo.MarkOrderRow, row, r, pass)
      if not ok then sbo.Error("build order row failed: %s", tostring(err)) end
    end
    return row
  end

  -- the selection of the order rows is the plan table's own
  local onRowChanged = menu.onRowChanged
  menu.onRowChanged = function(row, rowdata, uitable, ...)
    onRowChanged(row, rowdata, uitable, ...)
    if uitable == menu.plantable and sbo.shown and not sbo.run then
      local ok, err = pcall(sbo.ReadSelection)
      if not ok then sbo.Error("reading the selection failed: %s", tostring(err)) end
    end
  end

  local onUpdate = menu.onUpdate
  menu.onUpdate = function(...)
    -- vanilla applies it at once: no module is picked, dragged or right-clicked in the build view
    if sbo.mode then menu.picking = false end
    onUpdate(...)
    if sbo.run then
      local ok, err = pcall(sbo.Tick)
      if not ok then
        sbo.Error("move step failed: %s", tostring(err))
        if sbo.run then
          local stopped, why = pcall(fail, sbo.run, "editor")
          if not stopped then
            sbo.Error("stop after a failed step failed: %s", tostring(why))
            sbo.run = nil
          end
        end
      end
    end
  end

  local applySettings = menu.applySettings
  menu.applySettings = function(...)
    applySettings(...)
    if sbo.mode and menu.holomap and menu.holomap ~= 0 then C.SetConstructionMapRenderTransformGizmo(menu.holomap, false) end
  end

  -- in the mode the plan changes only through the moves
  for _, name in ipairs(LOCKED_FUNCTIONS) do
    local fn = menu[name]
    if type(fn) == "function" then
      menu[name] = function(...)
        if sbo.mode then return refuse(name) end
        return fn(...)
      end
    else
      sbo.Error("menu function %s not found, it is not locked in the build order mode", name)
    end
  end
  local displayContextFrame = menu.displayContextFrame
  menu.displayContextFrame = function(mode, ...)
    if sbo.mode and LOCKED_CONTEXTS[mode] then return refuse(mode) end
    return displayContextFrame(mode, ...)
  end

  local undoHelper = menu.undoHelper
  menu.undoHelper = function(undo, ...)
    local ok, handled = pcall(sbo.UndoRedo, undo)
    if not ok then sbo.Error("%s failed: %s", undo and "undo" or "redo", tostring(handled)) end
    if ok and handled then return end
    return undoHelper(undo, ...)
  end

  -- any other plan change empties the editor's redo, and Confirm its undo too: the runs recorded there go with them
  local refreshPlan = menu.refreshPlan
  menu.refreshPlan = function(...)
    refreshPlan(...)
    local h = sbo.history
    if h and h.holomap == menu.holomap and menu.holomap and menu.holomap ~= 0 then
      if not C.CanRedoConstructionMapChange(menu.holomap) then h.redo, h.junk = {}, nil end
      if not C.CanUndoConstructionMapChange(menu.holomap) then h.undo = {} end
    end
  end

  -- unconfirmed changes go with the menu, a run's half-done move with them
  local cleanup = menu.cleanup
  menu.cleanup = function(...)
    local ok, err = pcall(leaveMode)
    if not ok then sbo.Error("leaving the build order mode failed: %s", tostring(err)) end
    sbo.mode, sbo.run, sbo.message, sbo.history, sbo.shown, sbo.focus = nil, nil, nil, nil, nil, nil
    sbo.selection = noSelection()
    return cleanup(...)
  end
end

local function init()
  sbo.selection = noSelection()
  RegisterEvent("StationBuildOrder.ConfigChanged", sbo.ReadConfig)
  sbo.ReadConfig()
  hookMenu()
end

---@diagnostic disable-next-line: lowercase-global
StationBuildOrder = sbo

init()
