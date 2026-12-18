-- tests/test_overlay_gestures.lua — Transform overlay drag behaviour: grabs that don't jump, vertical
-- steps that keep their direction, saved HUD settings, Shift + centre handle = rigid vertical move,
-- small handles, no rewrite while the mouse holds still, and Begin/End pairing.
--
-- Stub geometry: time t -> x = 80*t (0..10 s over 800 px); value v -> y = 170 - 40*v (Pan lane -1..1
-- drawn at y 130..210). The default fixture points (0,-0.5) (2,0.6) (4,-0.2) give the box x 0..320,
-- y 146..190: Stretch R at (320,168), Tilt R at (320,146), Scale T at (160,146), centre at (160,168).
package.path = package.path .. ";./Contour/?.lua;./?.lua;./tests/?.lua"

local stub = require("reaper_stub")
stub.install()

local h = require("harness")
local overlay = require("ui.overlay")

local CTX = "CTX"
local function detEnv()
  return { target = "envelope", label = "Pan", hasTimeSel = true, t0 = 0, t1 = 4, details = { env = {} } }
end

-- Scripted mouse and modifiers. The stub's enum getters return 0, so Shift gets a real bit here.
local Mx, My, Down, Mods = 0, 0, false, 0
local SHIFT = 4096
reaper.ImGui_GetMousePos = function() return Mx, My end
reaper.ImGui_IsMouseDown = function() return Down end
reaper.ImGui_Mod_Shift   = function() return SHIFT end
reaper.ImGui_GetKeyMods  = function() return Mods end

local function defaults() return { knob = 0, shape = "power", symmetrical = false, flipMode = "absolute" } end

local function launch(points, ext, det)
  stub.reset()
  if points then stub.envPoints = points end
  for k, v in pairs(ext or {}) do stub.rec.extState[k] = v end
  overlay.params = defaults()
  Mx, My, Down, Mods = 400, 300, false, 0
  local ok, err = overlay.start(CTX, det or detEnv())
  h.truthy(ok, "start: " .. tostring(err))
end

-- One frame. Returns the points it inserted, and whether it wrote at all (one range delete per write).
local function frame()
  stub.rec.ins = {}
  local before = #stub.rec.delRange
  overlay.frame(CTX)
  return stub.rec.ins, #stub.rec.delRange > before
end

local function flatPoints()
  return { { time = 0, value = 0, shape = 0, tension = 0, sel = true },
           { time = 2, value = 0, shape = 0, tension = 0, sel = true },
           { time = 4, value = 0, shape = 0, tension = 0, sel = true } }
end

---------------------------------------------------------------------------------------------------
-- Grab without a jump: Stretch, Scale and Tilt follow the mouse MOVEMENT since the grab, not the
-- absolute mouse position against the box edge (a grab is allowed up to 10 px off the handle centre).
---------------------------------------------------------------------------------------------------
h.test("stretch: a grab off the handle centre does not move the points", function()
  launch()
  Mx, My, Down = 316, 168, true; frame()   -- 4 px left of the right Stretch handle
  Down = false; frame()
  h.almost(overlay._boundsNow().tmax, 4, 1e-9, "right edge stays at 4 s")
  overlay.finish()
end)

h.test("stretch: the edge follows the mouse movement since the grab", function()
  launch()
  Mx, My, Down = 316, 168, true; frame()
  Mx = 356; frame()                        -- +40 px = +0.5 s
  Down = false; frame()
  h.almost(overlay._boundsNow().tmax, 4.5, 1e-9, "right edge moved by 0.5 s")
  overlay.finish()
end)

h.test("scale: a grab off the handle centre does not move the points", function()
  launch()
  Mx, My, Down = 160, 150, true; frame()   -- 4 px below the top Scale handle
  Down = false; frame()
  h.almost(overlay._boundsNow().vmax, 0.6, 1e-9, "top stays at 0.6")
  overlay.finish()
end)

h.test("tilt: a grab off the handle centre does not move the points", function()
  launch()
  Mx, My, Down = 316, 150, true; frame()   -- 4 px off the right Tilt handle
  Down = false; frame()
  local b = overlay._boundsNow()
  h.almost(b.vmax, 0.6, 1e-9, "top stays at 0.6"); h.almost(b.vmin, -0.5, 1e-9, "bottom stays at -0.5")
  overlay.finish()
end)

h.test("flat shape: grabbing the widened box's Scale handle does not move the points", function()
  -- All values 0: the box is widened to 44 px for display, so the top Scale handle sits 22 px above
  -- the points. Grabbing it must not pull the points up to the mouse.
  launch(flatPoints())
  Mx, My, Down = 160, 148, true; frame()
  Down = false; frame()
  local b = overlay._boundsNow()
  h.almost(b.vmax, 0.01, 1e-9, "values stay at 0 (bounds pad a flat line by +/-0.01)")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Vertical steps: two points at one time. Their order decides the step's direction.
---------------------------------------------------------------------------------------------------
-- 12 steps from -0.4 up to 0.4, at t = 0.25, 0.5, ... 3.0. tension carries each point's list position.
local function stepPoints()
  local pts = {}
  for i = 1, 24 do
    pts[i] = { time = ((i + 1) // 2) * 0.25, value = (i % 2 == 0) and 0.4 or -0.4,
               shape = 0, tension = i / 100, sel = true }
  end
  return pts
end

-- true when every same-time pair in `ins` is written in its original order, and all 12 pairs are there
local function stepsIntact(ins, reversed)
  local pairs = 0
  for i = 2, #ins do
    if ins[i].t == ins[i - 1].t then
      pairs = pairs + 1
      local up = ins[i].tension > ins[i - 1].tension
      if up == (reversed or false) then return false, "pair at t=" .. ins[i].t .. " in the wrong order" end
    end
  end
  return pairs == 12, "found " .. pairs .. " same-time pairs, expected 12"
end

h.test("vertical steps keep their direction across repeated drags", function()
  launch(stepPoints())                     -- box x 20..240, widened to y 148..192; Scale T at (130,148)
  Mx, My, Down = 130, 148, true; frame()
  My = 144; frame()                        -- first drag: scale up a little
  Down = false; frame()                    -- release: the result becomes the new baseline
  Mx, My, Down = 130, 146, true; frame()   -- second drag on the moved handle
  My = 140; local ins = frame()
  Down = false; frame()
  h.truthy(stepsIntact(ins))
  overlay.finish()
end)

h.test("reverse mirrors each step: its two points swap order", function()
  launch(stepPoints())
  overlay._pendingOneShot = "reverse"
  local ins = frame()
  h.truthy(stepsIntact(ins, true))
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Holding still: no rewrite while the mouse and the settings do not change.
---------------------------------------------------------------------------------------------------
h.test("holding a handle still does not rewrite the points", function()
  launch()
  Mx, My, Down = 320, 168, true; frame()
  Mx = 360
  local _, wrote = frame(); h.truthy(wrote, "a move writes")
  _, wrote = frame();       h.truthy(not wrote, "the same position must not write again")
  overlay.params.symmetrical = true
  _, wrote = frame();       h.truthy(wrote, "a setting change writes")
  Down = false; frame()
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- ImGui pairing: End only after a Begin that returned true (ReaImGui's rule; contour.lua follows it).
---------------------------------------------------------------------------------------------------
h.test("no ImGui_End when ImGui_Begin returns false", function()
  launch()
  local ends = 0
  local oldBegin = reaper.ImGui_Begin
  reaper.ImGui_Begin = function() return false end
  reaper.ImGui_End = function() ends = ends + 1 end
  frame()
  reaper.ImGui_Begin, reaper.ImGui_End = oldBegin, nil
  h.eq(ends, 0, "End calls")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Saved settings: Symmetrical, Power/Sine, Flip mode and Small handles survive a relaunch. Curve does
-- not: a forgotten curve would change the next result without a warning.
---------------------------------------------------------------------------------------------------
h.test("saved settings load at launch", function()
  stub.reset()
  stub.rec.extState["tr_sym"] = "1"
  stub.rec.extState["tr_shape"] = "sine"
  stub.rec.extState["tr_flipmode"] = "relative"
  stub.rec.extState["tr_handles"] = "small"
  overlay.params = defaults()
  h.truthy(overlay.start(CTX, detEnv()), "start")
  h.eq(overlay.params.symmetrical, true, "Symmetrical")
  h.eq(overlay.params.shape, "sine", "Power/Sine")
  h.eq(overlay.params.flipMode, "relative", "Flip mode")
  h.eq(overlay.params.smallHandles, true, "Small handles")
  overlay.finish()
end)

h.test("a changed setting is saved; Curve is not", function()
  launch()
  local p = overlay.params
  p.symmetrical, p.shape, p.flipMode, p.smallHandles, p.knob = true, "sine", "relative", true, 40
  frame()
  h.eq(stub.rec.extState["tr_sym"], "1", "Symmetrical")
  h.eq(stub.rec.extState["tr_shape"], "sine", "Power/Sine")
  h.eq(stub.rec.extState["tr_flipmode"], "relative", "Flip mode")
  h.eq(stub.rec.extState["tr_handles"], "small", "Small handles")
  for key in pairs(stub.rec.extState) do h.truthy(not key:find("knob") and not key:find("curve"), "saved " .. key) end
  overlay.finish()
end)

h.test("right-click toggles Symmetrical and the new state is saved", function()
  launch()
  reaper.ImGui_IsMouseClicked = function(_c, btn) return btn == 1 end
  frame()
  reaper.ImGui_IsMouseClicked = nil
  h.eq(stub.rec.extState["tr_sym"], "1")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Shift + centre handle: every point moves up or down by the same amount; times stay.
---------------------------------------------------------------------------------------------------
h.test("Shift + centre handle moves every point by the same amount; times stay", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  My = 160; local ins = frame()            -- 8 px up = +0.2
  Down = false; Mods = 0; frame()
  h.eq(#ins, 3, "points written")
  h.almost(ins[1].t, 0, 1e-9); h.almost(ins[1].v, -0.3, 1e-9)
  h.almost(ins[2].t, 2, 1e-9); h.almost(ins[2].v, 0.8, 1e-9)
  h.almost(ins[3].t, 4, 1e-9); h.almost(ins[3].v, 0.0, 1e-9)
  h.eq(overlay._statusNow(), "Move +10%", "status: 0.2 of the 2.0 lane range")
  overlay.finish()
end)

h.test("Shift-move: a point that reaches the lane top stops there; the others keep moving", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  My = 148; local ins = frame()            -- 20 px up = +0.5; 0.6 would go to 1.1
  Down = false; Mods = 0; frame()
  h.almost(ins[1].v, 0.0, 1e-9); h.almost(ins[2].v, 1.0, 1e-9); h.almost(ins[3].v, 0.3, 1e-9)
  overlay.finish()
end)

h.test("releasing Shift during the drag returns to the normal warp", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  My = 160; frame()
  Mods = 0; local ins = frame()            -- same mouse position, Shift released
  Down = false; frame()
  h.almost(ins[1].v, -0.5, 1e-9, "warp pins the left edge")
  h.almost(ins[3].v, -0.2, 1e-9, "warp pins the right edge")
  h.truthy(ins[2].v > 0.6, "warp lifts the point under the cursor")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Shift + centre handle, axis lock: the first movement past 4 px picks the axis for the whole drag —
-- mostly vertical = values, mostly horizontal = times.
---------------------------------------------------------------------------------------------------
h.test("Shift + centre: a mostly horizontal start moves every point in time; values stay", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  Mx, My = 200, 170; local ins = frame()   -- 40 px right (+0.5 s), 2 px down
  Down = false; Mods = 0; frame()
  h.eq(#ins, 3, "points written")
  h.almost(ins[1].t, 0.5, 1e-9); h.almost(ins[1].v, -0.5, 1e-9)
  h.almost(ins[2].t, 2.5, 1e-9); h.almost(ins[2].v, 0.6, 1e-9)
  h.almost(ins[3].t, 4.5, 1e-9); h.almost(ins[3].v, -0.2, 1e-9)
  h.eq(overlay._statusNow(), "Move +500 ms")
  overlay.finish()
end)

h.test("Shift + centre: after a horizontal lock, vertical movement does not change the values", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  Mx, My = 200, 170; frame()               -- locks to time
  My = 120; local ins = frame()            -- then far up
  Down = false; Mods = 0; frame()
  h.almost(ins[1].v, -0.5, 1e-9); h.almost(ins[2].v, 0.6, 1e-9); h.almost(ins[3].v, -0.2, 1e-9)
  h.almost(ins[1].t, 0.5, 1e-9)
  overlay.finish()
end)

h.test("Shift + centre: after a vertical lock, sideways movement does not change the times", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  Mx, My = 162, 160; frame()               -- 8 px up, 2 px right: locks to values
  Mx = 240; local ins = frame()            -- then far right
  Down = false; Mods = 0; frame()
  h.almost(ins[1].t, 0, 1e-9); h.almost(ins[2].t, 2, 1e-9); h.almost(ins[3].t, 4, 1e-9)
  h.almost(ins[2].v, 0.8, 1e-9, "the vertical move still follows the mouse")
  overlay.finish()
end)

h.test("Shift + centre: under 4 px of movement nothing moves", function()
  launch()
  Mods = SHIFT
  Mx, My, Down = 160, 168, true; frame()
  Mx, My = 162, 166; frame()
  Down = false; Mods = 0; frame()
  local b = overlay._boundsNow()
  h.almost(b.tmin, 0, 1e-9); h.almost(b.tmax, 4, 1e-9); h.almost(b.vmax, 0.6, 1e-9)
  overlay.finish()
end)

h.test("Shift + centre: a time move stops as a block at the automation item's end", function()
  -- AI fixture: points (1, 0.3) and (3, -0.3) in an item from 0 to 10 s. The box is widened to
  -- y 148..192, so the centre handle sits at (160, 170).
  launch(nil, nil, { target = "ai", label = "AI", hasTimeSel = true, t0 = 0, t1 = 4,
                     details = { env = {}, aiIndex = 0 } })
  Mods = SHIFT
  Mx, My, Down = 160, 170, true; frame()
  Mx = 800; frame()                        -- +8 s would put the last point at 11 s
  Down = false; Mods = 0; frame()
  local b = overlay._boundsNow()
  h.almost(b.tmin, 8, 1e-9, "first point keeps its distance"); h.almost(b.tmax, 10, 1e-9, "last point at the end")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Small handles: coloured dots, no arrows, a smaller grab area and a smaller minimum box.
---------------------------------------------------------------------------------------------------
local function countTriangles(fn)
  local n = 0
  reaper.ImGui_DrawList_AddTriangleFilled = function() n = n + 1 end
  fn()
  reaper.ImGui_DrawList_AddTriangleFilled = nil
  return n
end

h.test("full handles draw arrows; small handles draw none", function()
  launch(nil, { tr_hudcollapsed = "1" })   -- collapsed HUD: its Curve fader notches are triangles too
  h.truthy(countTriangles(frame) > 0, "full handles have arrow heads")
  overlay.params.smallHandles = true
  h.eq(countTriangles(frame), 0, "small handles have no arrow heads")
  overlay.finish()
end)

h.test("small handles: a press 8 px off a handle does not grab it", function()
  launch()
  overlay.params.smallHandles = true
  Mx, My, Down = 312, 168, true; frame()   -- inside the full grab area (10 px), outside the small one
  Mx = 352; frame()
  Down = false; frame()
  h.almost(overlay._boundsNow().tmax, 4, 1e-9, "no grab, so no stretch")
  overlay.finish()
end)

h.test("small handles: a flat shape gets a smaller minimum box", function()
  launch(flatPoints())
  overlay.params.smallHandles = true
  frame()
  local r = overlay._boxPxNow()
  h.almost(r.y1 - r.y0, 28, 1e-6, "minimum box height with small handles")
  overlay.finish()
end)

h.test("the HUD checkbox turns small handles on", function()
  launch()
  reaper.ImGui_Checkbox = function(_c, label, v)
    if label:find("hud_small", 1, true) then return true, true end
    return false, v
  end
  frame()
  reaper.ImGui_Checkbox = function(_c, _l, v) return false, v end
  h.eq(overlay.params.smallHandles, true, "param set")
  frame()
  h.eq(stub.rec.extState["tr_handles"], "small", "saved")
  overlay.finish()
end)

---------------------------------------------------------------------------------------------------
-- Selected points only (the panel's Scope handoff "selonly"): only the selected points move, and only
-- their values. Fixture: the span runs from the first selected point (t = 1) to the last (t = 3), with
-- unselected points inside it and vertical steps of one selected and one unselected point at both edges
-- and inside. tension = list position / 100, so the write order is checkable. Box: x 80..240, values
-- 0.2..0.5 = y 150..162, widened to y 134..178 around 156: centre (160,156), Tilt R (240,134).
---------------------------------------------------------------------------------------------------
local function mixedPoints()
  local spec = {
    { 0,    0.0, false },   -- 1 outside the span (left)
    { 1,   -0.2, false },   -- 2 left edge step: unselected first ...
    { 1,    0.2, true  },   -- 3 ... then selected
    { 2,   -0.5, false },   -- 4 unselected, inside the span
    { 2.5,  0.5, true  },   -- 5 step: selected first ...
    { 2.5, -0.3, false },   -- 6 ... then unselected
    { 3,    0.4, true  },   -- 7 right edge step: selected first ...
    { 3,    0.0, false },   -- 8 ... then unselected
    { 4,    0.0, false },   -- 9 outside the span (right)
  }
  local pts = {}
  for i, s in ipairs(spec) do pts[i] = { time = s[1], value = s[2], shape = 0, tension = i / 100, sel = s[3] } end
  return pts
end

local function posOf(p) return math.floor(p.tension * 100 + 0.5) end

-- One write of the span: list points 2..8 in list order, every time unchanged (eps: an automation item
-- insets its edge points by 1 ns), every unselected point unchanged, every selection flag kept. Returns
-- the written points by list position.
local function checkSpanWrite(ins, eps)
  eps = eps or 1e-12
  h.eq(#ins, 7, "the write holds the 7 points of the span (1..3 s), not the 2 outside it")
  local fx, byPos = mixedPoints(), {}
  for i, p in ipairs(ins) do
    local pos = posOf(p)
    h.eq(pos, i + 1, "write position " .. i .. " holds list point " .. (i + 1))
    local s = fx[pos]
    h.almost(p.t, s.time, eps, "time of point " .. pos .. " unchanged")
    h.eq(p.sel, s.sel, "selection of point " .. pos .. " kept")
    if not s.sel then h.almost(p.v, s.value, 1e-12, "unselected point " .. pos .. " unchanged") end
    byPos[pos] = p
  end
  return byPos
end

local function launchSelOnly(det) launch(mixedPoints(), { tr_scope = "selonly" }, det) end

h.test("selected points only: Shift + centre moves only the selected values, in list order, drag after drag", function()
  launchSelOnly()
  h.eq(overlay._statusNow(), "Selected points only: values")
  Mods = SHIFT
  Mx, My, Down = 160, 156, true; frame()
  My = 146                                   -- 10 px up = +0.25, locks the value axis
  local w = checkSpanWrite((frame()))
  h.almost(w[3].v, 0.45, 1e-9); h.almost(w[5].v, 0.75, 1e-9); h.almost(w[7].v, 0.65, 1e-9)
  Down = false; frame()
  -- a second drag chains off the moved points (values 0.45..0.75, centre y 146); the order still holds
  Mx, My, Down = 160, 146, true; frame()
  My = 150                                   -- 4 px down = -0.1
  w = checkSpanWrite((frame()))
  h.almost(w[3].v, 0.35, 1e-9); h.almost(w[5].v, 0.65, 1e-9); h.almost(w[7].v, 0.55, 1e-9)
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.test("selected points only: a sideways Shift drag changes no time and no value", function()
  launchSelOnly()
  Mods = SHIFT
  Mx, My, Down = 160, 156, true; frame()
  Mx = 220                                   -- 60 px right: the span scope would move every time by 0.75 s
  local w = checkSpanWrite((frame()))
  h.almost(w[3].v, 0.2, 1e-12); h.almost(w[5].v, 0.5, 1e-12); h.almost(w[7].v, 0.4, 1e-12)
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.test("selected points only: there is no Stretch handle to grab", function()
  launchSelOnly()
  Mx, My, Down = 240, 156, true              -- the right Stretch handle's place in every other scope
  local _, wrote = frame()
  h.eq(wrote, false, "nothing grabbed, nothing written")
  Down = false; frame()
  local b = overlay._boundsNow()
  h.almost(b.tmin, 1, 1e-12); h.almost(b.tmax, 3, 1e-12)
  overlay.finish()
end)

h.test("selected points only: the centre Warp bends values and keeps every time", function()
  launchSelOnly()
  Mx, My, Down = 160, 156, true; frame()     -- grab at t = 2: the bend peaks there
  Mx, My = 200, 140                          -- 0.5 s right and +0.4 up
  local w = checkSpanWrite((frame()))
  -- tent over the box 1..3 s peaking at 2 s: weight 0 at both edges, 0.5 at 2.5 s
  h.almost(w[3].v, 0.2, 1e-9, "left edge pinned"); h.almost(w[7].v, 0.4, 1e-9, "right edge pinned")
  h.almost(w[5].v, 0.7, 1e-9, "the point at 2.5 s bends up by half the drag")
  h.eq(overlay._statusNow(), "Warp (values)")
  Down = false; frame()
  overlay.finish()
end)

h.test("selected points only: Reverse swaps the values and keeps the times; Reset restores them", function()
  launchSelOnly()
  overlay._pendingOneShot = "reverse"
  local w = checkSpanWrite((frame()))
  h.almost(w[3].v, 0.4, 1e-12); h.almost(w[5].v, 0.5, 1e-12); h.almost(w[7].v, 0.2, 1e-12)
  h.eq(overlay._statusNow(), "Reversed (values)")
  overlay._pendingOneShot = "reset"
  w = checkSpanWrite((frame()))
  h.almost(w[3].v, 0.2, 1e-12); h.almost(w[5].v, 0.5, 1e-12); h.almost(w[7].v, 0.4, 1e-12)
  overlay.finish()
end)

h.test("selected points only: with no point selected it refuses instead of taking the time selection", function()
  stub.reset()
  local pts = mixedPoints()
  for _, p in ipairs(pts) do p.sel = false end
  stub.envPoints = pts
  stub.rec.extState.tr_scope = "selonly"
  overlay.params = defaults()
  local ok, msg = overlay.start(CTX, detEnv())
  h.eq(ok, false, "no fallback to the time selection 0..4 s")
  h.eq(msg, "No points selected — select some, or pick another scope")
  h.eq(stub.rec.extState.tr_scope, nil, "the handoff is consumed")
end)

h.test("selected points only: after an in-tool undo the scope still moves only the selected values", function()
  launchSelOnly()
  local fire = true
  local origChord = reaper.ImGui_IsKeyChordPressed
  reaper.ImGui_IsKeyChordPressed = function() local f = fire; fire = false; return f end
  frame()                                    -- the chord fires: REAPER undo/redo, then recapture
  reaper.ImGui_IsKeyChordPressed = origChord
  h.truthy(overlay._boundsNow(), "the tool is still running after the recapture")
  Mods = SHIFT
  Mx, My, Down = 160, 156, true; frame()
  My = 146
  local w = checkSpanWrite((frame()))
  h.almost(w[5].v, 0.75, 1e-9)
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.test("selected points only: an automation item writes the same order, times and values", function()
  stub.reset()
  stub.aiPoints = mixedPoints()
  for k, v in pairs({ tr_scope = "selonly" }) do stub.rec.extState[k] = v end
  overlay.params = defaults()
  Mx, My, Down, Mods = 400, 300, false, 0
  local det = { target = "ai", label = "AI", hasTimeSel = true, t0 = 0, t1 = 4, details = { env = {}, aiIndex = 0 } }
  local ok, err = overlay.start(CTX, det)
  h.truthy(ok, "start: " .. tostring(err))
  Mods = SHIFT
  Mx, My, Down = 160, 156, true; frame()
  My = 146
  stub.rec.insEx = {}
  frame()
  local w = checkSpanWrite(stub.rec.insEx, 1e-8)
  h.almost(w[3].v, 0.45, 1e-9); h.almost(w[5].v, 0.75, 1e-9); h.almost(w[7].v, 0.65, 1e-9)
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.test("selected points only: a MIDI CC lane writes the span in order with the selection kept", function()
  -- CC events inside the stub's MIDI item (3..8 s; ppq = 100 per second) at 3, 4, 5, 5.5, 6 and 7 s;
  -- 4, 5.5 and 6 s selected, so the span is 4..6 s. Reverse needs no mouse.
  stub.reset()
  local L = stub.CC_LANE
  stub.ccList = {
    { ppq = 300, chan = 0, lane = L, val = 10, shape = 0, tension = 0, sel = false },
    { ppq = 400, chan = 0, lane = L, val = 50, shape = 0, tension = 0, sel = true },
    { ppq = 500, chan = 0, lane = L, val = 20, shape = 0, tension = 0, sel = false },
    { ppq = 550, chan = 0, lane = L, val = 90, shape = 0, tension = 0, sel = true },
    { ppq = 600, chan = 0, lane = L, val = 70, shape = 0, tension = 0, sel = true },
    { ppq = 700, chan = 0, lane = L, val = 30, shape = 0, tension = 0, sel = false },
  }
  stub.rec.extState.tr_scope = "selonly"
  overlay.params = defaults()
  Mx, My, Down, Mods = 400, 300, false, 0
  local det = { target = "cc", label = "CC1", hasTimeSel = true, t0 = 0, t1 = 4, details = { take = "TAKE", midiEditor = "ME" } }
  local target = require("core.target")
  local CC = getmetatable(target.fromContext(det))
  local origWrite, written = CC.writeBulk, nil
  CC.writeBulk = function(self, snap, pts, a, b, opts) written = pts; return origWrite(self, snap, pts, a, b, opts) end
  local ok, err = overlay.start(CTX, det)
  h.truthy(ok, "start: " .. tostring(err))
  overlay._pendingOneShot = "reverse"
  frame()
  CC.writeBulk = origWrite
  h.truthy(written, "the CC write ran")
  local want = { { 4, 70, true }, { 5, 20, false }, { 5.5, 90, true }, { 6, 50, true } }
  h.eq(#written, #want, "the 4 events of the span (4..6 s)")
  for i, e in ipairs(want) do
    h.almost(written[i].time, e[1], 1e-9, "time " .. i); h.eq(written[i].value, e[2], "value " .. i)
    h.eq(written[i].sel, e[3], "selection " .. i)
  end
  overlay.finish()
end)

h.test("selected points only: Tilt ramps the selected top row and leaves the bottom row and every step alone", function()
  -- The forum case: a staircase of 6 rises at t = 0.5 .. 3.0 s, each an unselected bottom point (-0.4)
  -- then a selected top point (0.4) at the same time. Box: x 40..240, flat 0.4 widened to y 132..176.
  local stairs = {}
  for i = 1, 12 do
    stairs[i] = { time = ((i + 1) // 2) * 0.5, value = (i % 2 == 0) and 0.4 or -0.4,
                  shape = 0, tension = i / 100, sel = (i % 2 == 0) }
  end
  launch(stairs, { tr_scope = "selonly" })
  Mx, My, Down = 240, 132, true; frame()    -- the right Tilt handle
  My = 122                                   -- 10 px up = +0.25 at the right end, 0 at the left end
  local ins = frame()
  h.eq(#ins, 12, "every point of the span is written")
  for i, p in ipairs(ins) do
    h.eq(posOf(p), i, "write position " .. i .. " holds list point " .. i .. " (each rise stays a rise)")
    local s = stairs[i]
    h.almost(p.t, s.time, 1e-12, "time " .. i .. " unchanged")
    if s.sel then
      h.almost(p.v, 0.4 + 0.25 * (s.time - 0.5) / 2.5, 1e-9, "top point " .. i .. " on the ramp")
    else
      h.almost(p.v, -0.4, 1e-12, "bottom point " .. i .. " unchanged")
    end
  end
  Down = false; frame()
  overlay.finish()
end)

h.test("selected points only: a kept point inside the padded write range is written back", function()
  -- One selected point: bounds() pads its time span to 1e-6 s, so the cleared range also holds the
  -- unselected point 1 ns later, which the layout (points at exactly 2 s) does not list.
  local pts = {
    { time = 0,        value = 0.0,  shape = 0, tension = 0.01, sel = false },
    { time = 2,        value = 0.3,  shape = 0, tension = 0.02, sel = true  },
    { time = 2 + 1e-9, value = -0.4, shape = 0, tension = 0.03, sel = false },
    { time = 4,        value = 0.0,  shape = 0, tension = 0.04, sel = false },
  }
  launch(pts, { tr_scope = "selonly" })
  -- box: one point at (160, 158), widened to 44 x 44 around it; centre (160, 158)
  Mods = SHIFT
  Mx, My, Down = 160, 158, true; frame()
  My = 148                                   -- 10 px up = +0.25
  local ins = frame()
  h.eq(#ins, 2, "the selected point and the kept point 1 ns later")
  table.sort(ins, function(a, b) return a.t < b.t end)
  h.almost(ins[1].v, 0.55, 1e-9, "the selected point moves")
  h.almost(ins[2].t, 2 + 1e-9, 1e-15); h.almost(ins[2].v, -0.4, 1e-12, "the kept point is back, unchanged")
  h.eq(ins[2].sel, false)
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.test("selected points only: a take envelope writes the span in order with the selection kept", function()
  -- Take envelope "TENV": item at 3 s, playrate 2, so take time 0..10 = project 3..8 s. Selected points at
  -- take 2, 5 and 6 = project 4, 5.5 and 6 s; the unselected one at take 4 = project 5 s.
  stub.reset()
  stub.takeEnvPoints = {
    { time = 0, value = 0.1,  shape = 0, tension = 0, sel = false },
    { time = 2, value = 0.2,  shape = 0, tension = 0, sel = true  },
    { time = 4, value = -0.5, shape = 0, tension = 0, sel = false },
    { time = 5, value = 0.5,  shape = 0, tension = 0, sel = true  },
    { time = 6, value = 0.4,  shape = 0, tension = 0, sel = true  },
    { time = 8, value = 0.0,  shape = 0, tension = 0, sel = false },
  }
  stub.rec.extState.tr_scope = "selonly"
  overlay.params = defaults()
  Mx, My, Down, Mods = 400, 300, false, 0
  local det = { target = "envelope", label = "Volume", hasTimeSel = true, t0 = 3, t1 = 8,
                details = { env = "TENV", take = "TAKE" } }
  local target = require("core.target")
  local TENV = getmetatable(target.fromContext(det))
  local origWrite, written = TENV.writeBulk, nil
  TENV.writeBulk = function(self, snap, p, a, b, opts) written = p; return origWrite(self, snap, p, a, b, opts) end
  local ok, err = overlay.start(CTX, det)
  h.truthy(ok, "start: " .. tostring(err))
  overlay._pendingOneShot = "reverse"
  frame()
  TENV.writeBulk = origWrite
  h.truthy(written, "the take envelope write ran")
  local want = { { 4, 0.4, true }, { 5, -0.5, false }, { 5.5, 0.5, true }, { 6, 0.2, true } }
  h.eq(#written, #want, "the 4 points of the span (project 4..6 s)")
  for i, e in ipairs(want) do
    h.almost(written[i].time, e[1], 1e-9, "time " .. i); h.almost(written[i].value, e[2], 1e-12, "value " .. i)
    h.eq(written[i].sel, e[3], "selection " .. i)
  end
  overlay.finish()
end)

h.test("a direct run with a mixed selection still moves the whole Selected span", function()
  launch(mixedPoints())                      -- no handoff: precedence picks the selected points' span
  -- the box spans every point of 1..3 s: values -0.5..0.5 = y 150..190, centre (160,170)
  Mods = SHIFT
  Mx, My, Down = 160, 170, true; frame()
  My = 160                                   -- 10 px up = +0.25
  local ins = frame()
  h.eq(#ins, 7)
  local fx = mixedPoints()
  for _, p in ipairs(ins) do
    h.almost(p.v, fx[posOf(p)].value + 0.25, 1e-9, "point " .. posOf(p) .. " moves, selected or not")
  end
  Down = false; Mods = 0; frame()
  overlay.finish()
end)

h.run()
