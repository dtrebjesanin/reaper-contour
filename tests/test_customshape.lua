package.path = package.path .. ";./Contour/?.lua;./?.lua;./tests/?.lua"
local h = require("harness")
local cs = require("core.customshape")

h.test("defaultPreset is a valid 3-point preset", function()
  local p = cs.defaultPreset()
  h.truthy(p.name and #p.name > 0, "has a name")
  h.eq(#p.points, 3)
  h.eq(p.points[1].x, 0); h.eq(p.points[#p.points].x, 1)
end)

h.test("encode/decode round-trips a multi-preset store (with tricky names)", function()
  local store = {
    { name = "Wub|3 ;,~ test", points = { { x = 0, y = -1, shape = 1, tension = 0 },
      { x = 0.4, y = 0.5, shape = 5, tension = -0.3 }, { x = 1, y = 1, shape = 2, tension = 0 } } },
    { name = "Plain", points = { { x = 0, y = 0, shape = 1, tension = 0 }, { x = 1, y = 0, shape = 1, tension = 0 } } },
  }
  local back = cs.decode(cs.encode(store))
  h.eq(#back, 2)
  h.eq(back[1].name, "Wub|3 ;,~ test")
  h.eq(#back[1].points, 3)
  h.almost(back[1].points[2].x, 0.4); h.almost(back[1].points[2].y, 0.5)
  h.eq(back[1].points[2].shape, 5); h.almost(back[1].points[2].tension, -0.3)
  h.eq(back[2].name, "Plain")
end)

h.test("decode tolerates empty / malformed input", function()
  h.eq(#cs.decode(""), 0)
  h.eq(#cs.decode("garbage~~~|||"), 0)   -- no valid presets -> empty store, no error
end)

h.test("encodePoints/decodePoints round-trip a single point list (reused by genpreset)", function()
  local pts = { { x = 0, y = -1, shape = 1, tension = 0 }, { x = 0.4, y = 0.5, shape = 5, tension = -0.3 },
    { x = 1, y = 1, shape = 2, tension = 0 } }
  local back = cs.decodePoints(cs.encodePoints(pts))
  h.eq(#back, 3)
  h.almost(back[2].x, 0.4); h.almost(back[2].y, 0.5); h.eq(back[2].shape, 5); h.almost(back[2].tension, -0.3)
  h.eq(#cs.decodePoints(""), 0); h.eq(#cs.decodePoints(nil), 0)   -- empty / nil safe
end)

h.test("clampPoints sorts, clamps, and pins endpoints", function()
  local out = cs.clampPoints({ { x = 0.9, y = 5, shape = 9, tension = 3 },
    { x = -0.2, y = -5, shape = 1, tension = 0 }, { x = 0.5, y = 0, shape = 5, tension = -0.4 } })
  h.eq(#out, 3)
  h.eq(out[1].x, 0); h.eq(out[#out].x, 1)                 -- endpoints pinned
  for _, p in ipairs(out) do
    h.truthy(p.y >= -1 and p.y <= 1, "y clamped")
    h.truthy(p.shape >= 0 and p.shape <= 5, "shape clamped")
    h.truthy(p.tension >= -1 and p.tension <= 1, "tension clamped")
  end
  for i = 2, #out do h.truthy(out[i].x >= out[i-1].x, "x ascending") end
end)

-- bezierFrac reproduces REAPER's shape-5 bezier (schwa's tension->control-point model). Locking these
-- anchors guards the draw-pad preview against drifting away from REAPER's rendered curve.
h.test("bezierFrac matches REAPER's bezier (endpoints, neutral, sign, schwa anchors)", function()
  for _, T in ipairs({ -1, -0.5, 0, 0.4, 1 }) do                       -- endpoints exact for any tension
    h.almost(cs.bezierFrac(0, T), 0, 1e-9); h.almost(cs.bezierFrac(1, T), 1, 1e-9)
  end
  for _, t in ipairs({ 0.1, 0.25, 0.5, 0.75, 0.9 }) do                 -- no tension -> linear (T=0 is the chord)
    h.almost(cs.bezierFrac(t, 0), t, 1e-6)
  end
  h.almost(cs.bezierFrac(0.5, -0.6), 0.8748, 5e-3, "T=-0.6 midpoint (schwa-verified)")
  h.almost(cs.bezierFrac(0.5,  0.6), 0.1252, 5e-3, "T=+0.6 midpoint (schwa-verified)")
  h.truthy(cs.bezierFrac(0.5, -0.5) > 0.5, "negative tension reaches the end value early")
  h.truthy(cs.bezierFrac(0.5,  0.5) < 0.5, "positive tension clings to the start value")
  h.almost(cs.bezierFrac(0.5, -0.5) + cs.bezierFrac(0.5, 0.5), 1, 1e-6, "symmetric about T at the midpoint")
end)

h.test("bezierXY parametric form agrees with bezierFrac and has exact endpoints", function()
  for _, T in ipairs({ -0.8, -0.3, 0.3, 0.8 }) do
    for i = 1, 9 do
      local xf, yf = cs.bezierXY(i / 10, T)
      h.almost(cs.bezierFrac(xf, T), yf, 2e-3, "parametric vs x-inverted, T=" .. T)
    end
  end
  local x0f, y0f = cs.bezierXY(0, 0.5); h.almost(x0f, 0, 1e-9); h.almost(y0f, 0, 1e-9)
  local x1f, y1f = cs.bezierXY(1, 0.5); h.almost(x1f, 1, 1e-9); h.almost(y1f, 1, 1e-9)
end)

h.test("bezierFrac is monotonic increasing in t", function()
  for _, T in ipairs({ -0.8, -0.3, 0.3, 0.8 }) do
    local prev = -1
    for i = 0, 20 do
      local f = cs.bezierFrac(i / 20, T)
      h.truthy(f >= prev - 1e-9, "monotone for T=" .. T)
      prev = f
    end
  end
end)

-- generateCustom repeats the preset at the Rate, scales by amplitude/baseline, carries shapes/tensions.
local lfo = require("core.lfo")
local function customPts(extra)
  local p = { shape = "custom", rate = { mode = "free", cycles = 3 }, amplitude = 1, baseline = 0,
    customPoints = { { x = 0, y = -1, shape = 1, tension = 0 }, { x = 0.5, y = 1, shape = 5, tension = 0.5 },
      { x = 1, y = -1, shape = 1, tension = 0 } } }
  for k, v in pairs(extra or {}) do p[k] = v end
  return lfo.generate({ t0 = 0, t1 = 3 }, p)
end

h.test("custom repeats at the rate and covers the span", function()
  local pts = customPts()
  h.truthy(#pts >= 3, "produced points")
  h.almost(pts[1].time, 0, 1e-9); h.almost(pts[#pts].time, 3, 1e-9)
  for i = 2, #pts do h.truthy(pts[i].time > pts[i-1].time, "strictly increasing") end
  -- 3 cycles -> at least 3 peaks (value near +1) somewhere
  local peaks = 0
  for _, p in ipairs(pts) do if math.abs(p.value - 1) < 1e-6 then peaks = peaks + 1 end end
  h.truthy(peaks >= 3, "one peak per cycle (got " .. peaks .. ")")
end)

h.test("custom carries per-point bezier shape + tension", function()
  local bez = false
  for _, p in ipairs(customPts()) do if p.shape == 5 and math.abs((p.tension or 0) - 0.5) < 1e-9 then bez = true end end
  h.truthy(bez, "the mid point's bezier shape+tension is carried through")
end)

h.test("custom amp/freq skew does not densify (count stable)", function()
  local a = customPts()
  local b = customPts({ ampSkew = 0.7, freqSkew = 0.8 })
  h.eq(#a, #b, "skew must not change the custom point count")
end)

h.test("custom degenerate (no points) is a safe flat line", function()
  local pts = lfo.generate({ t0 = 0, t1 = 2 }, { shape = "custom", customPoints = {},
    rate = { mode = "free", cycles = 2 }, amplitude = 1, baseline = 0 })
  h.truthy(#pts >= 2, "still covers the span")
  h.almost(pts[1].time, 0, 1e-9); h.almost(pts[#pts].time, 2, 1e-9)
end)

-- Phase 2: Swing / Steps / Smooth route Custom through the generic sampler (same path as other shapes).
local function customSSS(extra)
  local p = { shape = "custom", rate = { mode = "free", cycles = 2 }, amplitude = 1, baseline = 0,
    customPoints = { { x = 0, y = -1, shape = 1, tension = 0 }, { x = 0.5, y = 1, shape = 1, tension = 0 },
      { x = 1, y = -1, shape = 1, tension = 0 } } }   -- a triangle-ish custom curve
  for k, v in pairs(extra or {}) do p[k] = v end
  return lfo.generate({ t0 = 0, t1 = 2 }, p)
end

h.test("custom with no SSS stays on the sparse emitter", function()
  h.truthy(#customSSS() <= 12, "sparse path (few points)")
end)

h.test("custom + Steps quantizes into discrete levels (generic path)", function()
  local q = customSSS({ quantizeSteps = 4 })
  h.truthy(#q > 12, "dense generic path under Steps")
  local set = {}
  for _, p in ipairs(q) do set[string.format("%.4f", p.value)] = true end
  local distinct = 0; for _ in pairs(set) do distinct = distinct + 1 end
  h.truthy(distinct <= 8, "quantized to few levels (got " .. distinct .. ")")
end)

h.test("custom + Smooth=1 morphs toward the sine (not the drawn triangle)", function()
  local s = customSSS({ smooth = 1 })
  local near
  for _, p in ipairs(s) do if math.abs(p.time - 0.125) < 1e-6 then near = p end end
  h.truthy(near, "has a sample at t=0.125")
  -- at t=0.125 a sine = -cos(pi/4) = -0.707; the triangle would be -0.5. Smooth=1 must read as sine.
  h.truthy(near.value < -0.6, "smoothed value is sine-like (" .. string.format("%.3f", near.value) .. "), not triangle -0.5")
end)

h.test("custom + Swing stays SPARSE (same point count, positions warped)", function()
  local base = customSSS()
  local sw = customSSS({ swing = 0.5 })
  h.eq(#sw, #base, "swing keeps the sparse point count (no dense resampling)")
  h.almost(sw[1].time, 0, 1e-9); h.almost(sw[#sw].time, 2, 1e-9)   -- span covered
  for i = 2, #sw do h.truthy(sw[i].time > sw[i - 1].time, "strictly increasing") end
  -- swing actually MOVED an interior point (the peak at intra-cycle 0.5 shifts)
  local moved = false
  for i = 1, #base do if math.abs(sw[i].time - base[i].time) > 1e-6 then moved = true break end end
  h.truthy(moved, "swing repositions interior points")
end)

h.test("custom discontinuous shape ends on the cycle-END value", function()
  local pts = lfo.generate({ t0 = 0, t1 = 3 }, { shape = "custom",
    rate = { mode = "free", cycles = 3 }, amplitude = 1, baseline = 0,
    customPoints = { { x = 0, y = -1, shape = 1, tension = 0 }, { x = 1, y = 1, shape = 1, tension = 0 } } })
  h.almost(pts[#pts].time, 3, 1e-9)
  h.almost(pts[#pts].value, 1, 1e-6, "a rising-ramp custom must end at +1 (cycle end), not -1")
end)

-- ── valueAt edge cases ────────────────────────────────────────────────────────
h.test("valueAt: n==0 returns 0, n==1 returns that point's y", function()
  h.almost(cs.valueAt({}, 0.5), 0)
  h.almost(cs.valueAt({ { x = 0, y = 0.7, shape = 1, tension = 0 } }, 0.3), 0.7)
end)

h.test("valueAt: 2-point [-1,+1] span — endpoints and each shape at t=0.5", function()
  local function pts2(shape, tension)
    return {
      { x = 0, y = -1, shape = shape, tension = tension or 0 },
      { x = 1, y =  1, shape = 1,     tension = 0 },
    }
  end

  -- endpoints (t=0 wraps, t=1 wraps back to 0 == -1)
  h.almost(cs.valueAt(pts2(1), 0), -1, 1e-9, "t=0 start")
  h.almost(cs.valueAt(pts2(1), 1), -1, 1e-9, "t=1 wraps to 0 -> start value")

  -- linear shape (1): midpoint exactly 0
  h.almost(cs.valueAt(pts2(1), 0.5), 0.0, 1e-9, "linear midpoint")

  -- slow start/end shape (2): e=(1-cos(pi*0.5))/2=0.5 => y=0.0
  h.almost(cs.valueAt(pts2(2), 0.5), 0.0, 1e-9, "slow midpoint")

  -- fast start shape (3): e=sin(pi*0.25)=sqrt(2)/2 => y≈0.4142
  h.almost(cs.valueAt(pts2(3), 0.5), 2 * math.sin(math.pi * 0.25) - 1, 1e-9, "fast-start midpoint")

  -- fast end shape (4): e=1-cos(pi*0.25) => y≈-0.4142
  h.almost(cs.valueAt(pts2(4), 0.5), 2 * (1 - math.cos(math.pi * 0.25)) - 1, 1e-9, "fast-end midpoint")

  -- step shape (0): holds start => y=-1
  h.almost(cs.valueAt(pts2(0), 0.5), -1.0, 1e-9, "step holds start")

  -- bezier shape (5) with tension=0.6: e=bezierFrac(0.5,0.6)≈0.1252 => y≈-0.7496
  local e5 = cs.bezierFrac(0.5, 0.6)
  h.almost(cs.valueAt(pts2(5, 0.6), 0.5), -1 + 2 * e5, 1e-6, "bezier t=0.5 tension 0.6")
end)

h.test("valueAt: fractional wrap (t=1.25 == t=0.25)", function()
  local pts = {
    { x = 0, y = -1, shape = 1, tension = 0 },
    { x = 1, y =  1, shape = 1, tension = 0 },
  }
  h.almost(cs.valueAt(pts, 1.25), cs.valueAt(pts, 0.25), 1e-9, "t=1.25 wraps to 0.25")
end)

-- ── clampPoints shape rounding ────────────────────────────────────────────────
h.test("clampPoints rounds shape fractional values and handles nil shape", function()
  local function onePt(shape)
    return cs.clampPoints({ { x = 0.5, y = 0, shape = shape, tension = 0 } })
  end
  h.eq(onePt(2.6)[1].shape, 3,  "2.6 rounds to 3")
  h.eq(onePt(4.4)[1].shape, 4,  "4.4 rounds to 4")
  h.eq(onePt(nil)[1].shape, 1,  "nil defaults to 1")
end)

-- REGRESSION (vertical steps): table.sort is not stable, so two points at one x (a step drawn with Snap
-- onto an existing x) could swap on every save and load, flipping the step. Equal x keeps input order.
h.test("clampPoints keeps the input order of points at the same x (a vertical step never flips)", function()
  local pts = {}
  for k = 20, 1, -1 do                                   -- descending x, so the sort must move every point
    local x = k / 21
    local up = (k % 2 == 0)
    pts[#pts + 1] = { x = x, y = up and -0.5 or 0.5, shape = 1, tension = 0 }
    pts[#pts + 1] = { x = x, y = up and 0.5 or -0.5, shape = 1, tension = 0 }
  end
  local out = cs.clampPoints(pts)
  h.eq(#out, 40)
  for i = 1, 40, 2 do
    local k = (i + 1) // 2                               -- the output runs in ascending x: step 1 first
    local up = (k % 2 == 0)
    h.eq(out[i].y, up and -0.5 or 0.5, "step " .. k .. ": first point first")
    h.eq(out[i + 1].y, up and 0.5 or -0.5, "step " .. k .. ": second point second")
    h.eq(out[i]._i, nil, "no helper field left on the point")
  end
end)

-- REGRESSION (phase + curve): when phase shifts the LEFT edge into the middle of a CURVED segment,
-- the edge anchor must carry THAT segment's shape + tension so the visible partial curve stays curved.
-- Old code hardcoded cp[1]'s shape, so a curved segment pushed against the edge by phase straightened
-- into a line once an endpoint went out of bounds (the user-reported custom-draw bug).
h.test("custom left-edge anchor keeps the curved segment's shape + tension under phase", function()
  local function gen(phase)
    return lfo.generate({ t0 = 0, t1 = 3 }, { shape = "custom",
      rate = { mode = "free", cycles = 3 }, amplitude = 1, baseline = 0, phase = phase,
      customPoints = {
        { x = 0,   y = 0,  shape = 1, tension = 0 },     -- linear segment 0 -> 0.5
        { x = 0.5, y = 1,  shape = 5, tension = 0.5 },   -- CURVED (bezier) segment 0.5 -> 1
        { x = 1,   y = -1, shape = 1, tension = 0 },
      } })
  end
  -- phase 0: left edge sits on cp[1], inside the first (linear) segment -> shape 1, tension 0
  local p0 = gen(0)
  h.eq(p0[1].shape, 1, "phase 0: edge on the linear first segment")
  h.eq(p0[1].tension or 0, 0, "phase 0: tension 0")
  -- phase 0.3: left edge at shape-phase 0.7, INSIDE the curved segment (0.5..1) -> must stay bezier
  local p1 = gen(0.3)
  h.eq(p1[1].shape, 5, "phase 0.3: edge inside the curved segment stays bezier (5), does not straighten")
  h.almost(p1[1].tension or 0, 0.5, 1e-9, "phase 0.3: edge keeps the curved segment's tension")
end)

-- REGRESSION (phase + curve, BREAKPOINT case): when phase lands the left edge EXACTLY on a drawn point
-- (e.g. a Parametric starter loaded into the pad, whose eases ALTERNATE fast-end/fast-start), the edge's
-- outgoing segment must take the shape of the segment STARTING there, not the one ending there. The old
-- inclusive interval returned the incoming segment, so the curve flipped to the opposite curvature at
-- that one point as two points met at the edge (the user-reported Parametric-in-Custom bug).
h.test("custom edge on a breakpoint takes the OUTGOING segment shape (no direction flip)", function()
  -- Parametric-style points: alternating fast-end (4) / fast-start (3), breakpoints at 0.25/0.5/0.75.
  local cp = {
    { x = 0,    y = -1, shape = 4, tension = 0 },
    { x = 0.25, y = 0,  shape = 3, tension = 0 },
    { x = 0.5,  y = 1,  shape = 4, tension = 0 },   -- peak; OUTGOING segment 0.5->0.75 is shape 4
    { x = 0.75, y = 0,  shape = 3, tension = 0 },
    { x = 1,    y = -1, shape = 4, tension = 0 },
  }
  -- phase 0.5 -> edge at shape-phase 0.5, exactly on the peak. Outgoing = shape 4; incoming (0.25->0.5)
  -- is shape 3. The edge anchor must report 4, not 3.
  local pts = lfo.generate({ t0 = 0, t1 = 2 }, { shape = "custom",
    rate = { mode = "free", cycles = 2 }, amplitude = 1, baseline = 0, phase = 0.5, customPoints = cp })
  h.eq(pts[1].shape, 4, "edge on a breakpoint uses the segment STARTING there (4), not ending there (3)")
end)

-- EQUIVALENCE (the user-reported divergence): a custom shape built from the Parametric STARTER must
-- match the built-in Parametric at the span edge under the SAME phase. The starter's eases reproduce
-- -cos exactly, so with edge values taken from the true curve (not a chord) the two paths emit the same
-- leftmost point. This locks the custom edge to the built-in reference.
h.test("custom Parametric starter matches the built-in Parametric at the edge under phase", function()
  local starters = require("core.starters")
  local cp = starters.points("parametric")
  for _, phase in ipairs({ 0.1, 0.37, 0.61, 0.8 }) do
    local builtin = lfo.generate({ t0 = 0, t1 = 2 },
      { shape = "parametric", rate = { mode = "free", cycles = 2 }, amplitude = 1, baseline = 0, phase = phase })
    local custom = lfo.generate({ t0 = 0, t1 = 2 },
      { shape = "custom", rate = { mode = "free", cycles = 2 }, amplitude = 1, baseline = 0, phase = phase, customPoints = cp })
    h.almost(custom[1].value, builtin[1].value, 1e-9, "edge VALUE matches built-in (phase " .. phase .. ")")
    h.eq(custom[1].shape, builtin[1].shape, "edge SHAPE matches built-in (phase " .. phase .. ")")
  end
end)

h.run()
