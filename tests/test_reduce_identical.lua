-- tests/test_reduce_identical.lua — the fast thinCurve keeps EXACTLY the output of the original algorithm
-- (tests/ref_reduce.lua, a test-only copy), and 4,000 noisy points stay inside a time budget. Pure.
package.path = package.path .. ";./Contour/?.lua;./?.lua;./tests/?.lua"
local h = require("harness")
local reduce = require("core.reduce")
local ref = require("ref_reduce")
local cs = require("core.customshape")

local function lcg(seed)                       -- fixed-seed generator, independent of math.random
  local s = seed
  return function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
end

-- kind: noise | smooth | cubic (the review's cases) | eqtime | descend | neardup | backwards (importsel's).
local function gen(kind, n, seed)
  local r, pts, v = lcg(seed), {}, 0.5
  for i = 1, n do
    local t = i * 0.01
    if kind == "noise" then v = math.max(0, math.min(1, v + (r() - 0.5) * 0.08))
    elseif kind == "smooth" then v = 0.5 + 0.4 * math.sin(i / n * 40) + (r() - 0.5) * 0.01
    elseif kind == "cubic" then v = 0.5 + 0.45 * math.sin(i / n * 12) ^ 3
    elseif kind == "eqtime" then v = math.max(0, math.min(1, v + (r() - 0.5) * 0.08)); t = math.floor(i / 2) * 0.01
    elseif kind == "descend" then v = 1 - i / n + (r() - 0.5) * 0.01
    elseif kind == "neardup" then v = 0.5 + 0.4 * math.sin(i / n * 20) + (r() - 0.5) * 0.004; t = math.floor(i / 3) * 0.01 + (i % 3) * 1e-12
    else v = 0.5 + 0.4 * math.sin(i / n * 20) + (r() - 0.5) * 0.004; t = (n - i) * 0.01 end   -- backwards: time runs down
    pts[i] = { time = t, value = v, sel = true }
  end
  return pts
end

local function sameOutput(a, b, label)
  h.eq(#a, #b, label .. " count")
  for i = 1, #b do
    local p, q = a[i], b[i]
    if p.time ~= q.time or p.value ~= q.value or p.shape ~= q.shape or p.tension ~= q.tension then
      error(("%s point %d differs: %s/%s/%s/%s vs %s/%s/%s/%s"):format(label, i, p.time, p.value, p.shape,
        p.tension, q.time, q.value, q.shape, q.tension), 2)
    end
  end
end

local VR = { vmin = 0, vmax = 1 }
local AMOUNTS = { 0.002, 0.01, 0.05 }

h.test("thinCurve output is identical to the original on 18 synthetic cases", function()
  local cases = 0
  for _, n in ipairs({ 1000, 4000 }) do
    for _, kind in ipairs({ "noise", "smooth", "cubic" }) do
      local pts = gen(kind, n, 7)
      for _, amt in ipairs(AMOUNTS) do
        sameOutput(reduce.thinCurve(pts, amt, VR), ref.thinCurve(pts, amt, VR), ("%s %d amt %g"):format(kind, n, amt))
        cases = cases + 1
      end
    end
  end
  h.eq(cases, 18)
end)

h.test("thinCurve output is identical on equal, near-duplicate and backwards times, and on a descent", function()
  for _, kind in ipairs({ "eqtime", "descend", "neardup", "backwards" }) do
    local pts = gen(kind, 1000, 11)
    for _, amt in ipairs(AMOUNTS) do
      sameOutput(reduce.thinCurve(pts, amt, VR), ref.thinCurve(pts, amt, VR), ("%s amt %g"):format(kind, amt))
      sameOutput(reduce.thinCurve(pts, amt, VR, { envConvention = true }),
        ref.thinCurve(pts, amt, VR, { envConvention = true }), ("%s env amt %g"):format(kind, amt))
    end
  end
end)

-- The rescue pre-test relies on this: for every tension the scan tries, REAPER's bezier fraction stays in
-- [0, 1] and never goes down as x grows. The pre-test keeps a 1e-9 relative margin; this asserts 1e-12.
h.test("bezier fraction is monotonic and stays between the end values for the scanned tensions", function()
  local Ts = {}
  for n = 0, 20 do
    local c = -1 + n * 0.1
    Ts[#Ts + 1] = c
    for m = -9, 9 do
      local T = c + m * 0.01
      if T >= -1 and T <= 1 and m ~= 0 then Ts[#Ts + 1] = T end
    end
  end
  local TOL = 1e-12
  for _, T in ipairs(Ts) do
    local prev = cs.bezierFrac(-0.5, T)
    for k = 0, 4000 do
      local x = k / 4000
      local f = cs.bezierFrac(x, T)
      h.truthy(f >= -TOL and f <= 1 + TOL, ("T=%g x=%g f=%.17g out of [0,1]"):format(T, x, f))
      h.truthy(f >= prev - TOL, ("T=%g x=%g goes down"):format(T, x))
      prev = f
    end
    h.truthy(cs.bezierFrac(1.5, T) >= prev - TOL, "T=" .. T .. " past the end")
  end
end)

local function bestOf3(fn)
  local best = math.huge
  for _ = 1, 3 do
    local t = os.clock(); fn(); best = math.min(best, os.clock() - t)
  end
  return best
end

h.test("thinCurve: 4,000 noisy points take under 0.5 s at every amount", function()
  local pts = gen("noise", 4000, 7)
  for _, amt in ipairs(AMOUNTS) do
    local s = bestOf3(function() reduce.thinCurve(pts, amt, VR) end)
    h.truthy(s < 0.5, ("amount %g took %.3f s"):format(amt, s))
  end
end)

h.run()
