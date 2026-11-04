-- tests/test_theme_floors.lua — every colour pair Contour draws stays readable, whatever the REAPER theme gives.
-- Auto (ui/theme.lua autoSpec + derive) runs on the 28 real themes in tests/theme_corpus.lua and on random themes;
-- derive runs on random specs and on every fixed palette. Each result must meet the floors below.
package.path = package.path .. ";./Contour/?.lua;./?.lua;./tests/?.lua"

local stub = require("reaper_stub")
stub.install()                          -- MUST precede the ui.* requires (module-level reaper.* reads)

local h      = require("harness")
local theme  = require("ui.theme")
local corpus = require("theme_corpus")

-- WCAG relative luminance / contrast of two 0xRRGGBBAA palette colours (alpha ignored). Written here on purpose,
-- so the check shares no code with ui/theme.
local function lumOf(col)
  local function lin(v) v = v / 255; return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4 end
  local r, g, b = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF
  return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
end
local function contrastOf(a, b)
  local la, lb = lumOf(a), lumOf(b)
  if la < lb then la, lb = lb, la end
  return (la + 0.05) / (lb + 0.05)
end

-- { foreground key, background key, floor }. The body of every panel is a child window (childBg), the header
-- and footer sit on winBg, so text and fields are checked on both.
--   4.5 = WCAG AA for text. 3 = WCAG 1.4.11 for controls that are not text (fader cap, check mark, the
--   accent-filled Generate button) and for the section header and status lines (as before).
--   1.2 = a field (input, button, fader frame) stands apart from the surface it sits on.
local FLOORS = {
  { "text", "winBg", 4.5 }, { "text", "childBg", 4.5 }, { "text", "frame", 4.5 },
  { "textDim", "winBg", 4.5 }, { "textDim", "childBg", 4.5 },
  { "frame", "winBg", 1.2 }, { "frame", "childBg", 1.2 },
  { "accent", "winBg", 3 }, { "onAccent", "accent", 4.5 },
  { "sliderGrab", "frame", 3 }, { "check", "frame", 3 }, { "faderCap", "frame", 3 },
  { "sectionHdr", "winBg", 3 }, { "tabSel", "text", 3 },
  { "hint", "winBg", 3 }, { "ok", "winBg", 3 }, { "err", "winBg", 3 }, { "warn", "winBg", 3 },
}

-- The floors a palette misses, as one string ("" when it meets them all).
local function misses(c)
  local out = {}
  for _, f in ipairs(FLOORS) do
    local r = contrastOf(c[f[1]], c[f[2]])
    if r < f[3] then out[#out + 1] = ("%s/%s %.2f < %g"):format(f[1], f[2], r, f[3]) end
  end
  return table.concat(out, ", ")
end

local function nat(rgb) return ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | (rgb >> 16) end   -- 0xRRGGBB -> native

-- Run fn, then ALWAYS restore the palette and the stub's theme colours.
local function withTheme(fn)
  local id, colors = theme.paletteId(), stub.themeColors
  local ok, err = pcall(fn)
  stub.themeColors = colors
  theme.setPalette(id)
  if not ok then error(err, 0) end
end

h.test("Auto meets every floor on the 28 installed REAPER themes, and keeps each theme's background", function()
  withTheme(function()
    h.eq(#corpus, 28, "corpus size")
    for _, t in ipairs(corpus) do
      stub.themeColors = t.keys
      theme.setPalette("auto")
      local bgNative = t.keys.col_main_bg2 or t.keys.col_main_bg
      local r, g, b = bgNative & 0xFF, (bgNative >> 8) & 0xFF, (bgNative >> 16) & 0xFF
      h.eq(theme.C.winBg, (r << 24) | (g << 16) | (b << 8) | 0xFF, t.name .. ": the theme's own background")
      h.eq(misses(theme.C), "", t.name)
    end
  end)
end)

h.test("derive meets every floor for 3000 random specs, dark and light", function()
  math.randomseed(20261104)
  local function rnd() return math.random(0, 0xFFFFFF) end
  local bad = {}
  for i = 1, 3000 do
    local accent = rnd()
    local spec = { bg = rnd(), text = rnd(), accent = accent, hdr = accent,
                   field = (i % 2 == 0) and rnd() or nil, grab = (i % 3 == 0) and rnd() or accent }
    local m = misses(theme.derive(spec))
    if m ~= "" and #bad < 5 then
      bad[#bad + 1] = ("bg %06X text %06X field %s accent %06X grab %06X: %s"):format(spec.bg, spec.text,
        spec.field and ("%06X"):format(spec.field) or "-", spec.accent, spec.grab, m)
    end
  end
  h.eq(table.concat(bad, "\n"), "")
end)

h.test("Auto meets every floor for 2000 random themes with random missing keys", function()
  math.randomseed(1104)
  local KEYS = { "col_main_bg2", "col_main_bg", "col_main_editbk", "genlist_bg", "genlist_fg", "col_main_text2",
                 "col_main_text", "col_toolbar_text_on", "genlist_selbg" }
  local bad, specs = {}, 0
  for _ = 1, 2000 do
    local t = {}
    for _, k in ipairs(KEYS) do if math.random() < 0.8 then t[k] = math.random(0, 0xFFFFFF) end end
    local spec = theme.autoSpec(function(k) return t[k] end)
    if t.col_main_bg2 or t.col_main_bg then
      specs = specs + 1
      local m = spec and misses(theme.derive(spec)) or "no spec although the theme has a background"
      if m ~= "" and #bad < 5 then bad[#bad + 1] = m end
    else
      h.eq(spec, nil, "no background -> no spec (the Contour palette)")
    end
  end
  h.truthy(specs > 1500, "most random themes have a background: " .. specs)
  h.eq(table.concat(bad, "\n"), "")
end)

h.test("every fixed palette that derive builds meets every floor", function()
  for _, p in ipairs(theme.PALETTES) do
    if p.spec then h.eq(misses(theme.derive(p.spec)), "", p.id) end
  end
end)

h.test("Auto keeps the theme when no accent key reaches 2:1: a coloured key is lifted, not dropped", function()
  withTheme(function()
    -- Default_Commala_5: col_toolbar_text_on #531B1A and genlist_selbg #435363 are both under 2:1 on #282828
    local commala
    for _, t in ipairs(corpus) do if t.name == "Default_Commala_5 (1)" then commala = t end end
    stub.themeColors = commala.keys
    theme.setPalette("auto")
    h.eq(theme.C.winBg, 0x282828FF, "the theme's background, not the Contour palette")
    h.truthy(contrastOf(theme.C.accent, theme.C.winBg) >= 3, "the accent is lifted to 3:1")
  end)
end)

h.test("Auto accent: a coloured key before a grey one, the Contour teal when the theme has none", function()
  local bg = 0x202020
  local function spec(t) t.col_main_bg2 = bg; t.genlist_fg = 0xD0D0D0; return theme.autoSpec(function(k) return t[k] end) end
  -- a grey "on" colour that reads (white) loses to a coloured selection colour
  h.eq(spec({ col_toolbar_text_on = 0xFFFFFF, genlist_selbg = 0x3399FF }).accent, 0x3399FF, "coloured first")
  -- a coloured key under 2:1 still beats a grey key over 2:1, and derive lifts it
  h.eq(spec({ col_toolbar_text_on = 0xFFFFFF, genlist_selbg = 0x40100A }).accent, 0x40100A, "weak coloured key kept")
  -- only grey keys: the first one that reads is used
  h.eq(spec({ col_toolbar_text_on = 0x262626, genlist_selbg = 0xA0A0A0 }).accent, 0xA0A0A0, "grey that reads")
  -- nothing usable, or no accent key at all: the Contour teal on the theme's own colours
  h.eq(spec({ col_toolbar_text_on = 0x222222, genlist_selbg = 0x242424 }).accent, 0x2E8B9B, "grey under 2:1")
  local s = spec({})
  h.eq(s.accent, 0x2E8B9B, "no accent key"); h.eq(s.bg, bg, "theme background kept")
end)

h.test("Auto builds text from the background when the theme has no text key", function()
  local s = theme.autoSpec(function(k) return ({ col_main_bg2 = 0x333333, col_toolbar_text_on = 0x46BAFE })[k] end)
  h.truthy(s ~= nil, "a spec, not the Contour palette")
  h.truthy(contrastOf((s.text << 8) | 0xFF, 0x333333FF) >= 7, "text at 7:1")
  s = theme.autoSpec(function(k) return ({ col_main_bg2 = 0xF0F0F0, col_toolbar_text_on = 0x0066CC })[k] end)
  h.truthy(contrastOf((s.text << 8) | 0xFF, 0xF0F0F0FF) >= 7, "light theme: dark text at 7:1")
end)

h.run()
