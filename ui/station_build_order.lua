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
  void ShowConstructionMap(UniverseID holomapid, UniverseID stationid, const char* constructionplanid, bool restore);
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

-- vanilla's title bar Undo and Redo buttons, the same in 8.00, 9.00 and UIX
local TITLE_BUTTONS = {
  [true] = { col = 7, icon = "menu_undo", text = 7903, action = 278 },
  [false] = { col = 8, icon = "menu_redo", text = 7904, action = 279 },
}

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
  -- the build menu's undo and redo of whole runs: { holomap, undo = { group }, redo = { group }, junk = print };
  -- group: { before = side, after = side, picks = { place key = true }, link = { steps, undo } or nil }, link: the
  -- editor's own steps that cross it (its undo when undo is true)
  history = nil,
  -- an Undo or Redo by moving again, waiting for Yes or No: { container, undo, group, print, moves }
  offer = nil,
  -- "Move to..." waits for the row the selection goes to: { clicked = its order row, false when not
  -- numbered; limit = the last number that fits, after a click further down }
  target = nil,
  -- [true] Undo, [false] Redo has a reorder to cross at this plan
  canCross = {},
  -- vanilla's Undo and Redo cells as shown: { table, [true] = { engine, shown }, [false] = ... }
  titleButtons = nil,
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

-- The plan as a side of a reorder: print, one string equal for plans that build in the same order (built entries
-- apart: a move puts a module behind them); order, the unbuilt modules' place keys in plan order. Nil when the editor
-- does not answer.
local function planSide(menu)
  local built, order = {}, {}
  for i, e in ipairs(readPlan(menu)) do
    local pose = ExtraUI.GetConstructionMapEntryPose(menu.holomap, i - 1)
    if not pose then return nil end
    local place = placeKey(e.macro, pose)
    if e.built then built[#built + 1] = e.component .. "|" .. place else order[#order + 1] = place end
  end
  return { print = table.concat(built, "\n") .. "\n#\n" .. table.concat(order, "\n"), order = order }
end

-- After a plan change: links the editor's stacks no longer back go; a plan on neither side of the reorders next to it
-- was changed otherwise, which ends Redo as any edit does.
local function syncHistory(menu)
  if sbo.run then return end
  sbo.canCross = {}
  local h = sbo.history
  if not (h and h.holomap == menu.holomap and menu.holomap and menu.holomap ~= 0) then return end
  local canUndo, canRedo = C.CanUndoConstructionMapChange(menu.holomap), C.CanRedoConstructionMapChange(menu.holomap)
  if not canRedo then h.junk = nil end
  for _, list in ipairs({ h.undo, h.redo }) do
    for _, g in ipairs(list) do
      if g.link then
        local backed = canRedo
        if g.link.undo then backed = canUndo end
        if not backed then g.link = nil end
      end
    end
  end
  local u, r = h.undo[#h.undo], h.redo[#h.redo]
  local now = (u or r) and editor(menu) and planSide(menu)
  if not now then return end
  local onUndo, onRedo = u ~= nil and u.after.print == now.print, r ~= nil and r.before.print == now.print
  if not (onUndo or onRedo) then h.redo = {} end
  sbo.canCross[true], sbo.canCross[false] = onUndo, onRedo
end

local function redisplay(refresh)
  local menu = sbo.menu
  menu.topRows.modules = GetTopRow(menu.moduletable)
  menu.selectedRows.modules = Helper.currentTableRow[menu.moduletable]
  menu.selectedCols.modules = Helper.currentTableCol[menu.moduletable]
  menu.storePlanTableState()
  -- the refresh syncs the history on its own
  if refresh then menu.refreshPlan() else syncHistory(menu) end
  menu.displayMenu()
end

-- Selects the modules at the places in picks (place key -> true) at the next display: the cursor goes to the first,
-- and vanilla selects the module under the cursor in the build view when none is.
local function selectPicked(menu, picks)
  local plan, picked, first = readPlan(menu), {}, nil
  for i, e in ipairs(plan) do
    local pose = ExtraUI.GetConstructionMapEntryPose(menu.holomap, i - 1)
    if pose and picks[placeKey(e.macro, pose)] then
      picked[i] = e.macro
      first = first or i
    end
  end
  -- movable is counted again when the rows are shown
  sbo.selection = { container = menu.container, count = #plan, picked = picked, movable = 0 }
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

-- The numbers of the picked rows after a click on row number target, number -> position. With gaps to keep the first one
-- takes the clicked number: nil and the last number it can take when the rest does not fit below. Else the group goes
-- right behind the clicked module going down, right in front of it going up.
local function slotsAt(now, picks, target)
  local list, before, slots = {}, 0, {}
  for i, p in ipairs(now) do
    if picks[p] then
      list[#list + 1] = i
      if i < target then before = before + 1 end
    end
  end
  if #list == 0 then return slots end
  local span = list[#list] - list[1]
  if sbo.keepGaps and span >= #list then
    if target > #now - span then return nil, #now - span end
    for _, i in ipairs(list) do slots[target + i - list[1]] = now[i] end
  else
    local place = target - before + (before == #list and 1 or 0)
    for i, at in ipairs(list) do slots[place + i - 1] = now[at] end
  end
  return slots
end

-- The unbuilt positions now and in the wanted order; nil when the order stays, with the last number that fits when target
-- is too far down. picks: plan position -> true; target: the clicked row's number with how "to".
local function wantedOrder(rows, picks, how, target)
  local now, wanted, slots = {}, {}, nil
  for _, r in ipairs(rows) do now[#now + 1] = r.pos end
  if how == "to" then
    local limit
    slots, limit = slotsAt(now, picks, target)
    if not slots then return nil, nil, limit end
  elseif sbo.keepGaps then
    -- the picked rows shift by k places toward the first one, gaps kept; the others fill the free places in order
    local top, bottom
    for i, p in ipairs(now) do
      if picks[p] then top, bottom = top or i, i end
    end
    if not top then return nil end
    local k = ({ up = 1, down = -1, first = top - 1, last = bottom - #now })[how]
    if k == 0 or top - k < 1 or bottom - k > #now then return nil end
    slots = {}
    for i, p in ipairs(now) do
      if picks[p] then slots[i - k] = p end
    end
  end
  if slots then
    local j = 1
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
  return sbo.mode ~= nil and sbo.shown ~= nil and sbo.run == nil and sbo.target == nil and sbo.selection.movable > 0 and not menu.loadoutMode and not floating(menu)
end

-- An Undo or Redo by moving again can start: as a reorder, without a selection.
local function canMoveAgain()
  local menu = sbo.menu
  return sbo.mode ~= nil and sbo.run == nil and not menu.loadoutMode and not floating(menu) and editor(menu) ~= nil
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
  menu.refreshPlan()
  local numbers = {}
  for i, r in ipairs(orderRows(menu)) do
    local place = rowPlace(menu, r)
    if place then numbers[place] = i end
  end
  -- confirmed: the confirmed plan's unbuilt order, known while nothing is unconfirmed
  local side = not menu.haschanges and planSide(menu) or nil
  sbo.mode = { container = menu.container, numbers = numbers, confirmed = side and side.order or nil }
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

-- The unbuilt order is the confirmed plan's again. In the mode only the order changes, so the plan is the confirmed one,
-- yet vanilla's compare counts moved modules as changed: it is loaded again as Cancel does. Its reorders stay, to undo
-- and redo by moving again.
local function settle(menu)
  local confirmed = sbo.mode and sbo.mode.confirmed
  if not confirmed or sbo.run then return end
  menu.refreshPlan()
  if not menu.haschanges then return end
  local side = planSide(menu)
  if not (side and #side.order == #confirmed) then return end
  for i, place in ipairs(confirmed) do
    if side.order[i] ~= place then return end
  end
  C.ShowConstructionMap(menu.holomap, menu.container, "", false)
  menu.applySettings()
  menu.refreshPlan()
  sbo.Debug("the order is the confirmed one again: plan loaded as confirmed, %s", menu.haschanges and "still changed" or "no changes left")
end

-- No redisplay: also called from the menu's cleanup.
local function leaveMode()
  local mode = sbo.mode
  if not mode then return end
  sbo.mode, sbo.shown, sbo.offer, sbo.target = nil, nil, nil, nil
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
  local pending = sbo.message ~= nil and sbo.message.container == menu.container and (sbo.message.id == 1001 or sbo.message.id == 1020)
  if pending and not menu.haschanges then sbo.message, pending = nil, false end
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
  -- every row back at its number from the mode entry: the engine still counts the moved modules as changed
  if pending then
    local numbers, count, back = sbo.mode.numbers, 0, true
    for _ in pairs(numbers) do count = count + 1 end
    if count ~= #rows then back = false end
    for i, r in ipairs(rows) do
      if not back then break end
      back = r.place ~= nil and numbers[r.place] == i
    end
    local id = back and 1020 or 1001
    if sbo.message.id ~= id then setMessage(menu, id, Color["text_positive"]) end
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
    elseif sbo.message and sbo.message.container == menu.container then
      row = stable:addRow(false, {})
      row[1]:setColSpan(6):createText(sbo.message.text, { wordwrap = true, color = sbo.message.color })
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
  if sbo.target then
    row[1]:setColSpan(6):createButton({}):setText(ReadText(1001, 64), { halign = "center" })
    row[1].handlers.onClick = function() return sbo.DropTarget() end
  else
    row[1]:setColSpan(6):createButton({ active = function() return reachable and canStart() end, mouseOverText = pageText(117) }):setText(pageText(104), { halign = "center" })
    row[1].handlers.onClick = function() return sbo.PickTarget() end
  end
  row = stable:addRow(true, {})
  -- unconfirmed changes (vanilla's Cancel active) are confirmed or cancelled first, still paused
  row[1]:setColSpan(6):createButton({ active = function() return sbo.run == nil and sbo.target == nil and not menu.haschanges end, mouseOverText = pageText(114) }):setText(pageText(103), { halign = "center" })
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
  elseif sbo.target then
    local limit = sbo.target.limit
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(limit and string.format(pageText(1022), limit) or pageText(1021), { wordwrap = true, color = limit and Color["text_error"] or Color["text_warning"] })
  elseif sbo.offer and sbo.offer.container == menu.container then
    local offer = sbo.offer
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(string.format(pageText(offer.undo and 1008 or 1009), offer.moves), { wordwrap = true, color = Color["text_warning"] })
    row = stable:addRow(true, {})
    row[1]:setColSpan(3):createButton({ active = function() return canMoveAgain() end }):setText(ReadText(1001, 2617), { halign = "center" })
    row[1].handlers.onClick = function() return sbo.Cross() end
    row[4]:setColSpan(3):createButton({}):setText(ReadText(1001, 2618), { halign = "center" })
    row[4].handlers.onClick = function() return sbo.DropOffer() end
  elseif sbo.message and sbo.message.container == menu.container then
    row = stable:addRow(false, {})
    row[1]:setColSpan(6):createText(sbo.message.text, { wordwrap = true, color = sbo.message.color })
  end
end

-- *** run ***

-- The positions in moves whose entries are fixed parts of the plan, as their macros.
local function fixedIn(menu, moves)
  local fixed = {}
  for _, p in ipairs(moves) do
    local e = menu.constructionplan[p]
    if e.isfixed then fixed[#fixed + 1] = e.macro end
  end
  return fixed
end

-- Starts the moves from order (the unbuilt plan positions now) to wanted. picks: the place keys selected after the
-- run; cross: { group, undo } when the run takes a reorder back or brings it again.
local function launch(menu, snap, how, order, wanted, picks, cross)
  local moves = movesFor(order, wanted)
  local fixed = fixedIn(menu, moves)
  if #fixed > 0 then
    sbo.Debug("%s refused, fixed modules would have to move: %s", how, table.concat(fixed, ", "))
    setMessage(menu, 1005, Color["text_warning"], nil, moduleNames(fixed))
    return redisplay(false)
  end
  local before = planSide(menu)
  if not before then
    setMessage(menu, 1002, Color["text_error"], 1014)
    return redisplay(false)
  end
  if cross then
    -- the moves go on top of the editor's undo and empty its redo: no other reorder can be crossed by its steps
    for _, list in ipairs({ sbo.history.undo, sbo.history.redo }) do
      for _, g in ipairs(list) do g.link = nil end
    end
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
    picks = picks,
    cross = cross,
    next = 1,
    phase = "copy",
    -- plan changes kept, removals and drops; changed: any change made
    steps = 0,
    changed = false,
    count = #snap.recs,
  }
  for i, r in ipairs(snap.recs) do run.cur[i] = r end
  for i, p in ipairs(moves) do run.moves[i] = snap.recs[p] end
  sbo.Debug("%s at %s: %s%d of %d unbuilt modules to move to the end of the plan (%d entries)", how,
    tostring(GetComponentData(ConvertStringTo64Bit(tostring(menu.container)), "idcode")),
    cross and "" or string.format("%d selected to move, ", sbo.selection.movable), #run.moves, #order, run.count)
  sbo.message, sbo.offer = nil, nil
  sbo.run = run
  redisplay(false)
end

-- target: with how "to", the number of the row clicked.
function sbo.Start(how, target)
  local menu = sbo.menu
  if not canStart() then return redisplay(false) end
  sbo.ReadConfig()
  if not editor(menu) then return redisplay(false) end
  sbo.offer = nil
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
  local now, wanted, limit = wantedOrder(rows, picks, how, target)
  if how == "to" then how = string.format("to %d", target) end
  if limit then
    sbo.Debug("%s refused: with its gaps the selection fits up to %d", how, limit)
    -- the wait goes on for another click
    sbo.target = { limit = limit }
    redisplay(false)
    return
  end
  if not now then
    sbo.Debug("%s: the order stays as it is", how)
    redisplay(false)
    return
  end
  local places = {}
  for p in pairs(sbo.selection.picked) do places[placeKey(snap.recs[p].macro, snap.recs[p].pose)] = true end
  launch(menu, snap, how, now, wanted, places)
end

function sbo.PickTarget()
  if not canStart() then return end
  sbo.offer = nil
  sbo.target = {}
  redisplay(false)
end

function sbo.DropTarget()
  sbo.target = nil
  redisplay(false)
end

-- The row clicked for "Move to...". Not a numbered one: the wait goes on.
function sbo.TakeTarget()
  local menu, clicked = sbo.menu, sbo.target.clicked
  sbo.target.clicked = nil
  -- the click moved the highlight: a redisplay marks the selection again
  if not clicked then return redisplay(false) end
  sbo.target = nil
  for i, r in ipairs(orderRows(menu)) do
    if r.pos == clicked.pos then return sbo.Start("to", i) end
  end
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
    -- the editor's redo now holds the steps taken back: no reorder is crossed by its redo, nor that redo repeated
    for _, list in ipairs({ h.undo, h.redo }) do
      for _, g in ipairs(list) do
        if g.link and not g.link.undo then g.link = nil end
      end
    end
    local side = planSide(menu)
    h.junk = side and side.print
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
  local h = history(menu)
  local after = planSide(menu)
  local cross = run.cross
  if cross then
    local from, to = h.redo, h.undo
    if cross.undo then from, to = h.undo, h.redo end
    local target = cross.undo and cross.group.before or cross.group.after
    if from[#from] == cross.group and after and after.print == target.print then
      table.remove(from)
      to[#to + 1] = cross.group
      -- back across: the editor's undo of these moves
      cross.group.link = { steps = run.steps, undo = true }
    else
      sbo.Error("%s by moving again did not reach the plan it should", run.how)
      h.undo, h.redo, h.junk = {}, {}, nil
    end
  elseif after then
    h.undo[#h.undo + 1] = { before = run.before, after = after, picks = run.picks, link = { steps = run.steps, undo = true } }
    h.redo, h.junk = {}, nil
  else
    h.undo, h.redo, h.junk = {}, {}, nil
  end
  sbo.Debug("%s done: %d modules moved, macros, poses, loadouts and wares unchanged", run.how, #run.moves)
  setMessage(menu, 1001, Color["text_positive"])
  settle(menu)
  selectPicked(menu, run.picks)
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

-- *** undo and redo ***

-- The unbuilt plan positions now and in the order of side; nil when the plan does not hold the side's modules.
local function crossOrder(menu, side)
  local order, posOf = {}, {}
  for _, r in ipairs(orderRows(menu)) do
    local place = rowPlace(menu, r)
    if not place then return nil end
    order[#order + 1] = r.pos
    posOf[place] = r.pos
  end
  if #side.order ~= #order then return nil end
  local wanted = {}
  for i, place in ipairs(side.order) do
    wanted[i] = posOf[place]
    if not wanted[i] then return nil end
  end
  return order, wanted
end

-- The reorder is on its other side now: Undo and Redo go on from there, its modules selected again.
local function crossed(menu, h, group, undo)
  local from, to = h.redo, h.undo
  if undo then from, to = h.undo, h.redo end
  table.remove(from)
  to[#to + 1] = group
  -- PreparePass drops it when nothing is left to confirm
  setMessage(menu, 1001, Color["text_positive"])
  settle(menu)
  if sbo.mode then selectPicked(menu, group.picks) end
  redisplay(true)
  return true
end

-- Nothing of a reorder to cross here. In the mode the plan takes no other change; elsewhere the menu's own Undo and
-- Redo go on, unless the editor's next step is one of a reorder's. True when handled here.
local function passOn(h, now, undo)
  local what = undo and "undo" or "redo"
  if sbo.mode then
    sbo.Debug("%s refused: in the build order mode only reorders are undone and redone", what)
    return true
  end
  if not (h and now) then return false end
  if not undo and h.junk == now.print then
    sbo.Debug("redo skipped: it would repeat a step of a stopped run")
    return true
  end
  local u, r = h.undo[#h.undo], h.redo[#h.redo]
  if (u and u.link and u.link.undo == undo and u.after.print == now.print) or (r and r.link and r.link.undo == undo and r.before.print == now.print) then
    sbo.Debug("%s refused: the build editor's next step belongs to a reorder", what)
    return true
  end
  return false
end

-- The build menu's Undo and Redo: a reorder goes back or comes again as a whole, by the editor's own steps while it
-- holds them (its last 100), else by moving its modules again, asked first and only in the mode. True when handled here.
function sbo.UndoRedo(undo)
  local menu = sbo.menu
  if sbo.run or sbo.target then return true end
  sbo.offer = nil
  local h = sbo.history
  if not (h and h.holomap == menu.holomap and editor(menu)) then return passOn(nil, nil, undo) end
  local now = planSide(menu)
  local group = h.redo[#h.redo]
  if undo then group = h.undo[#h.undo] end
  local from = group and (undo and group.after or group.before)
  if not (now and from and from.print == now.print) then return passOn(h, now, undo) end
  local what = undo and "undo" or "redo"
  local to = undo and group.before or group.after
  local link = group.link
  if link then
    local stepped = stepAll(menu.holomap, link.steps, link.undo)
    local side = stepped and planSide(menu)
    if side and side.print == to.print then
      sbo.Debug("%s of a reorder: %d steps", what, link.steps)
      link.undo = not link.undo
      return crossed(menu, h, group, undo)
    end
    if stepped then stepAll(menu.holomap, link.steps, not link.undo) end
    group.link = nil
    local back = planSide(menu)
    if not (back and back.print == now.print) then
      sbo.Error("%s of a reorder did not reach the plan it should, nor went back, %d steps: the menu's own %s takes over", what, link.steps, what)
      sbo.history = nil
      return false
    end
    sbo.Debug("%s by the build editor's steps: it no longer holds the %d steps of that reorder", what, link.steps)
  end
  if not sbo.mode then
    setMessage(menu, 1007, Color["text_warning"])
    redisplay(false)
    return true
  end
  menu.refreshPlan()
  local order, wanted = crossOrder(menu, to)
  if not order then
    sbo.Error("%s by moving again: the plan does not hold the modules of that reorder", what)
    sbo.history = nil
    redisplay(false)
    return true
  end
  local moves = movesFor(order, wanted)
  if #moves == 0 then return crossed(menu, h, group, undo) end
  local fixed = fixedIn(menu, moves)
  if #fixed > 0 then
    sbo.Debug("%s refused, fixed modules would have to move: %s", what, table.concat(fixed, ", "))
    setMessage(menu, 1005, Color["text_warning"], nil, moduleNames(fixed))
    redisplay(false)
    return true
  end
  sbo.offer = { container = menu.container, undo = undo, group = group, print = now.print, moves = #moves }
  sbo.message = nil
  sbo.Debug("%s by moving again offered: %d moves", what, #moves)
  redisplay(false)
  return true
end

-- Yes on the offer: the reorder goes back or comes again by moving its modules.
function sbo.Cross()
  local menu, offer, h = sbo.menu, sbo.offer, sbo.history
  sbo.offer = nil
  if not (offer and offer.container == menu.container and canMoveAgain() and h and h.holomap == menu.holomap) then return redisplay(false) end
  local group = h.redo[#h.redo]
  if offer.undo then group = h.undo[#h.undo] end
  local now = planSide(menu)
  if group ~= offer.group or not (now and now.print == offer.print) then
    sbo.Debug("moving again not started: the plan or its reorders changed since the offer")
    return redisplay(false)
  end
  local snap = snapshot(menu)
  if not snap then
    setMessage(menu, 1002, Color["text_error"], 1014)
    return redisplay(false)
  end
  local order, wanted = crossOrder(menu, offer.undo and group.before or group.after)
  if not order then
    sbo.Error("%s by moving again: the plan does not hold the modules of that reorder", offer.undo and "undo" or "redo")
    sbo.history = nil
    return redisplay(false)
  end
  launch(menu, snap, offer.undo and "undo" or "redo", order, wanted, group.picks, { group = group, undo = offer.undo })
end

function sbo.DropOffer()
  sbo.offer = nil
  redisplay(false)
end

-- Vanilla's Undo and Redo buttons follow the editor's stacks; a reorder to cross makes them active too, and in the
-- mode only that does. Vanilla rewrites a cell when the editor's state changes; a display makes new cells.
local function syncTitleButtons(menu)
  if sbo.run or menu.loadoutMode or not menu.titlebartable or not menu.titleData then return end
  local t = sbo.titleButtons
  if not (t and t.table == menu.titlebartable) then
    t = { table = menu.titlebartable }
    sbo.titleButtons = t
  end
  for undo, b in pairs(TITLE_BUTTONS) do
    local engine = menu.canredo == true
    if undo then engine = menu.canundo == true end
    local s = t[undo]
    if not (s and s.engine == engine) then
      s = { engine = engine, shown = engine }
      t[undo] = s
    end
    local want = not sbo.target and (sbo.canCross[undo] == true or (engine and not sbo.mode))
    if want ~= s.shown then
      local desc = Helper.createButton(nil, Helper.createButtonIcon(b.icon, nil, 255, 255, 255, 100, nil, nil, 0, 0), true, want, 0, 0, 0, menu.titleData.height, nil, nil, nil,
        ReadText(1026, b.text) .. Helper.formatOptionalShortcut(" (%s)", "action", b.action))
      Helper.setCellContent(menu, menu.titlebartable, desc, 1, b.col, nil, "button", nil, function() return menu.undoHelper(undo) end)
      s.shown = want
    end
  end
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
  menu.onRowChanged = function(row, rowdata, uitable, modified, input, ...)
    local target = uitable == menu.plantable and sbo.target
    if target and input == "mouse" then
      -- names the place and selects nothing; taken in onUpdate, as no display may be rebuilt in here
      target.clicked = type(rowdata) == "table" and rowdata.order or false
      return
    end
    onRowChanged(row, rowdata, uitable, modified, input, ...)
    if uitable == menu.plantable and sbo.shown and not sbo.run and not target then
      local ok, err = pcall(sbo.ReadSelection)
      if not ok then sbo.Error("reading the selection failed: %s", tostring(err)) end
    end
  end

  -- Enter or the gamepad's select names the row under the cursor; a click came through onRowChanged
  local onSelectElement = menu.onSelectElement
  menu.onSelectElement = function(uitable, modified, row, isdblclick, input, ...)
    if sbo.target and uitable == menu.plantable then
      if input ~= "mouse" then
        local rowdata = Helper.getCurrentRowData(menu, uitable)
        sbo.target.clicked = type(rowdata) == "table" and rowdata.order or false
      end
      return
    end
    return onSelectElement(uitable, modified, row, isdblclick, input, ...)
  end

  local onUpdate = menu.onUpdate
  menu.onUpdate = function(...)
    -- vanilla applies it at once: no module is picked, dragged or right-clicked in the build view
    if sbo.mode then menu.picking = false end
    onUpdate(...)
    if sbo.target and sbo.target.clicked ~= nil then
      local ok, err = pcall(sbo.TakeTarget)
      if not ok then
        sbo.target = nil
        sbo.Error("moving to the clicked module failed: %s", tostring(err))
      end
    end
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
    if not sbo.titleButtonsFailed then
      local ok, err = pcall(syncTitleButtons, menu)
      if not ok then
        sbo.titleButtonsFailed = true
        sbo.Error("Undo and Redo buttons not kept: %s", tostring(err))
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

  local refreshPlan = menu.refreshPlan
  menu.refreshPlan = function(...)
    refreshPlan(...)
    local ok, err = pcall(syncHistory, menu)
    if not ok then sbo.Error("undo history failed: %s", tostring(err)) end
  end

  -- Confirm ends Undo and Redo, as it does the editor's; Cancel puts the plan back as last confirmed. Either way the
  -- plan is the confirmed one afterwards.
  for _, name in ipairs({ "buttonConfirm", "buttonCancelConfirm" }) do
    local fn = menu[name]
    if type(fn) == "function" then
      menu[name] = function(...)
        sbo.history, sbo.offer, sbo.target, sbo.canCross = nil, nil, nil, {}
        fn(...)
        if sbo.mode then
          local side = editor(menu) and planSide(menu)
          sbo.mode.confirmed = side and side.order or nil
        end
      end
    else
      sbo.Error("menu function %s not found, Undo and Redo of reorders do not end with it", name)
    end
  end

  -- unconfirmed changes go with the menu, a run's half-done move with them
  local cleanup = menu.cleanup
  menu.cleanup = function(...)
    local ok, err = pcall(leaveMode)
    if not ok then sbo.Error("leaving the build order mode failed: %s", tostring(err)) end
    sbo.mode, sbo.run, sbo.message, sbo.history, sbo.shown, sbo.focus = nil, nil, nil, nil, nil, nil
    sbo.offer, sbo.target, sbo.canCross, sbo.titleButtons = nil, nil, {}, nil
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
