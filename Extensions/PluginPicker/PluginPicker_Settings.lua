-- @noindex
-- Plugin Picker: settings
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local U, r, cfg = C.ui(), reaper, C.cfg
local T = U.T
if r.set_action_options then r.set_action_options(1) end
local PIC, LOGO, ICONS, PAGE, FONTS = 1, 2, 3, 10, 14
local list, info, sample, cats, icats, stale, shown

local function reload()
  list = C.load_list()
  stale, shown = nil, nil
  info = { all = #list, has = 0, failed = 0, files = #C.previews() > 0 }
  sample = nil
  local n, k = {}, {}                        -- the categories: of effects and folders, of instruments
  for _, p in ipairs(list) do
    if p.has then info.has = info.has + 1; if not sample and p.mem.w then sample = p end end
    if p.mem.status == "failed" or p.mem.status == "crashed" then info.failed = info.failed + 1 end
    if p.mem.hidden ~= 1 then
      for _, c in ipairs(p.cats) do
        local t = C.of_inst(p, c) and k or n
        if c ~= C.INST then t[c] = true end
      end
    end
  end
  local function sorted(n, off)
    local t = {}
    for c in pairs(off) do n[c] = true end
    for c in pairs(n) do t[#t+1] = { name = c } end
    table.sort(t, function(a, b) return C.before(a.name, b.name) end)
    return t
  end
  cats, icats = sorted(n, C.hidden_cats()), sorted(k, C.hidden_cats(true))
  if sample then gfx.loadimg(PIC, sample.big) end
end
local changed
local function sources() reload(); changed() end
function changed() stale, shown = true, nil end           -- the list for Stream Deck and for the next opening follows when the window closes

local quit
local function leave(script) quit = script end

---------------------------------------------------------------- pages
local page, fonts = {}, nil                         -- fonts: the list to choose from is open
function page.plugins(x, y, w)
  local function keep(k) return function() C.set(k, cfg[k]); reload() end end      -- from now on two settings
  local once = "A plugin installed in several formats appears once, in the first one that is on"
  local rows = { { label = "VST3", toggle = "vst3", after = keep("vst3i") }, { label = "VST3i", toggle = "vst3i", after = reload }, { label = "CLAP", toggle = "clap", after = reload } }
  if C.os == "mac" then rows[#rows+1] = { label = "Audio Units", toggle = "au", after = reload } end
  rows[#rows+1] = { label = "VST2", toggle = "vst2", after = keep("vst2i") }
  rows[#rows+1] = { label = "VSTi", toggle = "vst2i", after = reload }
  rows[#rows+1] = { label = "JSFX", toggle = "js", after = reload }
  for _, e in ipairs(rows) do e.tip = once end
  y = U.group(x, y, w, "Formats", rows)
  return U.group(x, y, w, nil, {
    { label = "Built-in plugins", tip = "The ones that come with REAPER and the system", toggle = "stock", after = reload },
    { label = "Hide mono versions", tip = "Only when there is a stereo version of the plugin", toggle = "mono", after = reload },
  })
end

function page.picker(x, y, w)
  -- the category it opens with. One that is gone or switched off gives way to All, or to the first one that is there
  if not shown then
    shown = { keys = { "fav", "recent" }, names = { "Favorites", "Recent" } }
    local c = C.shown_cats(list)
    if cfg.showall == 1 then table.insert(shown.keys, 1, "all"); table.insert(shown.names, 1, "All") end
    shown.first = cfg.showall == 1 and "all" or c.inst[1] or c.fx[1] or "fav"
    for _, l in ipairs({ c.inst, c.fx }) do for _, k in ipairs(l) do shown.keys[#shown.keys+1] = k; shown.names[#shown.names+1] = k end end
  end
  local home, first = nil, 1
  for i, k in ipairs(shown.keys) do if k == C.home() then home = i end; if k == shown.first then first = i end end
  y = U.group(x, y, w, "Opening and closing", {
    { label = "Open with", tip = "Esc goes back to this category", choice = { get = function() return (home or first) - 1 end, set = function(i) C.set_home(shown.keys[i + 1]) end }, names = shown.names, after = changed },
    { label = "Show All", tip = "The category with every plugin. Search finds them all either way", toggle = "showall", after = changed },
    { label = "Close after adding a plugin", toggle = "closeadd" },
    { label = "Close on a click outside", toggle = "blur" },
  })
  y = U.group(x, y, w, "Adding a plugin", {
    { label = "Open the plugin window", toggle = "openfx" },
    { label = "Track input for instruments", tip = "For the first instrument on a track. A MIDI input you chose stays", choice = "midiin", names = { "Leave as it is", "All MIDI inputs", "All MIDI inputs, armed", "All MIDI inputs, armed when selected" } },
    { label = "Picker in FX windows", choice = "fxbutton", names = { "Off", "Add Picker Button", "Replace Add" },
      tip = cfg.fxbutton == 2 and (C.os == "mac" and "Option" or C.os == "win" and "Alt" or "Ctrl") .. "+click Add for REAPER's own browser" or nil },
    { label = "Picker for FX buttons and empty slots", tip = "In the track panels and the mixer, when REAPER would open its FX browser", toggle = "fxslots" },
  })
  local act = { "Do nothing", "Add a new track" }
  y = U.group(x, y, w, "Action if no track selected", {
    { label = "FX", choice = "notrack", names = act, after = function() C.set("notrackinst", cfg.notrackinst) end },      -- from now on two settings
    { label = "Instrument", choice = "notrackinst", names = act },
  })
  local can = r.PluginPicker_Fonts ~= nil
  return U.group(x, y, w, "Appearance", {
    { label = "Font", sub = not can and "Restart REAPER to finish the update" or C.font() == "" and "Default" or C.font(), button = "Choose…", off = not can,
      fn = function() fonts = { query = "" } end },
    { label = "Preview size", slider = "thumb", lo = 60, hi = 220, fmt = function(v) return v .. " px" end },
    { label = "Editor dimming", slider = "dim", lo = 30, hi = 95, fmt = function(v) return v .. "%" end },
    { label = "Names under previews", toggle = "names" },
  })
end

-- One switch for every category in l. inst: they are those of instruments
local function switches(x, y, w, l, inst)
  local off, rows, any, every = C.hidden_cats(inst), {}, false, true
  for _, c in ipairs(l) do
    if off[c.name] then any = true else every = false end
    rows[#rows+1] = { label = c.name, toggle = { get = function() return off[c.name] and 0 or 1 end,
      set = function(v) off[c.name] = v == 0 or nil; C.set_hidden_cats(off, inst); changed() end } }
  end
  table.insert(rows, 1, { h = T.btnh + 14, draw = function(bx, by, bw)
    local a, b = U.button_w("Select all"), U.button_w("Select none")
    if U.button("Select all", bx + T.pad, by + 7, a, false, not any) then C.set_hidden_cats({}, inst); changed() end
    if U.button("Select none", bx + T.pad + a + 8, by + 7, b, false, every) then
      for _, c in ipairs(l) do off[c.name] = true end
      C.set_hidden_cats(off, inst); changed()
    end
  end })
  return U.group(x, y, w, nil, rows)
end

-- The window that changes REAPER's own categories
local function manage(x, y, w, id)
  return U.group(x, y, w, nil, {
    { label = "REAPER's own categories", tip = "Their plugins, and their order in the picker. The plugins change in REAPER's FX browser too", button = "Manage…",
      fn = function() r.SetExtState("PluginPicker", "page", id, false); leave("PluginPicker_Categories.lua") end },
  })
end

function page.categories(x, y, w)
  local rows = {
    { label = "Show", choice = "catmode", names = { "All categories", "Only selected" }, after = changed },
    { label = "Include User Folders", tip = "Your folders in REAPER's FX browser, smart folders too", toggle = "folders", after = sources },
  }
  if cfg.folders == 1 then rows[3] = { label = "Include REAPER Categories", tip = "Without them, plugins outside of your folders are under Other", toggle = "native", after = sources }
    rows[4] = { label = "Folder color", tip = "The names of your folders in the picker", choice = "dircolor", names = C.COLOR_NAMES, after = changed } end
  rows[#rows+1] = { label = "Show Folders button", tip = "At the bottom right of the picker, when you have folders", toggle = "switch", after = changed }
  y = U.group(x, y, w, nil, rows)
  y = manage(x, y, w, "categories")
  if cfg.catmode == 1 then y = switches(x, y, w, cats, false) end
  return y
end

function page.instruments(x, y, w)
  local rows = { { label = "Categories for instruments", tip = "Synths, samplers, drums and so on in place of Instruments", toggle = "instcats", after = sources } }
  if cfg.instcats == 0 then return U.group(x, y, w, nil, rows) end
  rows[2] = { label = "Show", choice = "instmode", names = { "All categories", "Only selected" }, after = changed }
  y = U.group(x, y, w, nil, rows, cfg.folders == 1 and cfg.native == 0 and "Not in the picker now: Include REAPER Categories is off in FX Categories."
    or #icats == 0 and "Your instruments have no categories yet. Make them in Manage." or nil)
  y = manage(x, y, w, "instruments")
  if cfg.instmode == 1 and #icats > 0 then y = switches(x, y, w, icats, true) end
  return y
end

function page.previews(x, y, w)
  local missing = info.all - info.has
  local rows = { { label = "Missing previews", sub = ("%d of %d captured"):format(info.has, info.all), button = "Capture…", primary = missing > info.failed, off = missing <= info.failed,
    fn = function() leave("PluginPicker_Scan.lua") end } }
  if info.failed > 0 then
    rows[#rows+1] = { label = "Skipped plugins", sub = info.failed .. " could not be captured", button = "Retry…", fn = function()
      for _, e in pairs(C.db) do if e.status == "failed" or e.status == "crashed" then e.status = nil end end
      C.save_db(); leave("PluginPicker_Scan.lua")
    end }
  end
  if info.files then
    rows[#rows+1] = { label = "All previews", button = "Delete…", fn = function()
      local files, bytes = C.previews()
      if r.ShowMessageBox(("Delete all previews? %d files, %.0f MB.\n\nFavorites, categories and hidden plugins stay. Capture takes the pictures again."):format(#files, bytes / 1048576), "Plugin Picker", 4) ~= 6 then return end
      C.clear_previews(); reload(); C.write_view(list, "")
    end, before = "Recapture…", before_fn = function() r.SetExtState("PluginPicker", "scan_all", "1", false); leave("PluginPicker_Scan.lua") end }
  end
  y = U.group(x, y, w, nil, rows)
  rows = {
    { label = "Crop from the top", tip = "Hides REAPER's window frame", slider = "crop", lo = 0, hi = 120, fmt = function(v) return v .. " px" end },
    { label = "Delay before capture", slider = "delay", lo = 5, hi = 60, fmt = function(v) return ("%.1f s"):format(v / 10) end },
    { label = "Capture when a plugin is added", tip = "Only if it has no preview yet", toggle = "autocap" },
    { label = "Load previews when REAPER starts", toggle = "resident" },
  }
  if sample then                                    -- shows what the crop leaves
    table.insert(rows, 1, { h = 210, draw = function(px, py, pw, ph)
      local iw, ih = gfx.getimgdim(PIC)
      if iw <= 0 then return end
      local cut = math.min(cfg.crop * iw / sample.mem.w, ih * .5)
      local k = math.min((pw - 24) / iw, (ph - 20) / (ih - cut))
      gfx.set(1, 1, 1, 1, 0)
      local s, c = U.S, U.clip
      gfx.blit(PIC, 1, 0, 0, cut, iw, ih - cut, (px + U.ox - c.x + (pw - iw*k)/2) * s, (py + U.oy - c.y + (ph - (ih - cut)*k)/2) * s, iw*k*s, (ih - cut)*k*s)
    end })
  end
  return U.group(x, y, w, nil, rows)
end

local deck_t, deck
function page.deck(x, y, w)
  if not deck_t or r.time_precise() > deck_t then
    local has, new = C.deck_versions()
    deck_t = r.time_precise() + 2
    deck = { has = has, button = not has and "Install…" or has == new and "Install again…" or "Update…", old = has and has ~= new }
  end
  return U.group(x, y, w, nil, {
    { label = "Stream Deck plugin", sub = not deck.has and "Add plugins from your keys. Needs the Stream Deck app 7.1 or newer" or deck.old and "A new version is ready" or "Installed, version " .. deck.has,
      button = deck.button, primary = not deck.has or deck.old, fn = function() C.write_view(list, ""); C.deck_install() end },
  })
end

-- The fonts of the system, in place of the page Picker
local function use(name)
  if name == C.font() then return end
  C.set_font(name); U.use_font(name)
end
local function font_page(x, y, w, h)
  local f = fonts
  if not f.all then
    f.all = { "" }
    for n in r.PluginPicker_Fonts(""):gmatch("[^\n]+") do f.all[#f.all+1] = n end
  end
  if f.query ~= f.was then
    f.was, f.list = f.query, {}
    for i, n in ipairs(f.all) do
      if C.lower(n == "" and "Default" or n):find(C.lower(f.query), 1, true) then f.list[#f.list+1] = { name = n, i = i } end
    end
    U.pos[FONTS] = 0
    if f.query == "" then f.show = true end        -- begin at the font in use
  end
  local l, now, RH = f.list, C.font(), T.listrow + 4
  local bw = U.button_w("Done")
  local q = U.search(f.query, x, y, w - bw - 10, true, "Search " .. #f.all - 1 .. " fonts")
  if q ~= f.query then f.query = q end
  if U.button("Done", x + w - bw, y + (C.os == "mac" and 1 or 0), bw, true) then fonts = nil end
  local top = y + T.btnh + 14
  local ph = h - top - 18
  U.color(T.card); U.rrect(x, top, w, ph, T.radius)
  if f.show then
    f.show = nil
    for k, e in ipairs(l) do if e.name == now then U.pos[FONTS] = math.max(0, (k - 1) * RH - ph / 2) end end
  end
  U.start(FONTS, x + 3, top + 7, w - 6, ph - 14, T.card)
  local p, half = U.pos[FONTS] or 0, math.floor((w - 30) * .5)
  for k = math.max(1, math.floor(p / RH)), math.min(#l, math.ceil((p + ph) / RH) + 1) do
    local e, ry = l[k], (k - 1) * RH
    local on, over = e.name == now, U.over(0, ry, w - 20, RH)
    if on or over then U.color(on and T.accent or T.line); U.rrect(4, ry, half, RH, T.pick) end
    U.text(U.BODY, e.name == "" and "Default" or e.name, 13, ry, half - 14, RH, 4, on and T.on or T.text)
    if e.name ~= "" then U.sample(e.i, e.name, "Compressor 1176", half + 10, ry, w - half - 40, RH, T.card) end
    if U.pressed(0, ry, w - 20, RH) then f.pick = e.name end
  end
  U.stop(#l * RH)
  if #l == 0 then U.text(U.BODY, "No font matches the search.", x, top, w, ph, 5, T.dim) end
  if f.pick then use(f.pick); f.pick = nil end
end
local function font_key(k)                          -- true: the key was for the list
  local f = fonts
  if k == 27 then if f.query ~= "" then f.query = "" else fonts = nil end return end
  if k == 13 then fonts = nil return end
  if k == 8 then f.query = f.query:gsub("[%z\1-\127\194-\244][\128-\191]*$", "") return end
  if (k == 30064 or k == 1685026670) and f.list and #f.list > 0 then      -- up, down
    local at = k == 30064 and #f.list + 1 or 0
    for i, e in ipairs(f.list) do if e.name == C.font() then at = i end end
    at = math.max(1, math.min(#f.list, at + (k == 30064 and -1 or 1)))
    use(f.list[at].name); U.reveal(FONTS, (at - 1) * (T.listrow + 4), T.listrow + 4, U.H - T.btnh - 64)
    return
  end
  local cp = k >> 24 == 0x75 and k & 0xffffff or k >= 32 and k < 256 and k ~= 127 and k
  if cp and not U.m.cmd then f.query = f.query .. utf8.char(cp) end
end

local pages = { { id = "plugins", name = "Plugins", icon = 1 }, { id = "picker", name = "Picker", icon = 2 }, { id = "categories", name = "FX Categories", icon = 3 }, { id = "instruments", name = "Instrument Categories", icon = 6 }, { id = "previews", name = "Previews", icon = 4 } }
if C.os ~= "linux" then pages[6] = { id = "deck", name = "Stream Deck", icon = 5 } end
local now = r.GetExtState("PluginPicker", "page")
r.DeleteExtState("PluginPicker", "page", false)
if not page[now] or now == "deck" and not pages[6] then now = "plugins" end

-- studio logo, copyright and link, bottom left
local SIDE = C.os == "mac" and 208 or 216
local function credit(x, y)
  local iw, ih = gfx.getimgdim(LOGO)
  local lh = ih > 0 and 44 or 0
  local hot = U.over(x, y, SIDE - x - 8, 84)
  if lh > 0 then gfx.set(1, 1, 1, hot and 1 or .85, 0); gfx.blit(LOGO, 1, 0, 0, 0, iw, ih, math.floor(x * U.S), math.floor(y * U.S), lh * iw / ih * U.S, lh * U.S) end
  U.text(U.SMALL, "© 2026 Abyss Sound Studio", x, y + 48, SIDE - x - 4, 16, 4, T.dim)
  U.text(U.SMALL, "abyss-prod.com", x, y + 64, SIDE - x - 4, 16, 4, hot and T.accent or T.text)
  if hot then U.cursor = 32649 end
  if U.clicked(x, y, SIDE - x - 8, 84) then C.open_url("https://abyss-prod.com/") end
end

local content = 0
local function loop()
  if not U.frame() or U.key == 27 and not fonts then
    if stale then C.write_view(C.load_list(), "") end
    return
  end
  if fonts and U.key > 0 then font_key(math.floor(U.key)) end
  local new = U.sidebar(pages, now, SIDE, ICONS)
  if U.clicked(0, 0, SIDE, U.H - 120) then fonts = nil end      -- a click on Picker goes back to it
  if new ~= now then now = new; U.pos[PAGE] = 0; content = 0 end
  credit(C.os == "mac" and 20 or 14, U.H - (C.os == "mac" and 104 or 96))
  local x, w = SIDE + 2, U.W - SIDE - 4
  local pad = 18
  if fonts then font_page(x + pad, 18, w - 2 * pad, U.H)
  else
    U.start(PAGE, x, 0, w, U.H)
    content = page[now](pad, 18, w - 2 * pad)
    U.stop(content)
  end
  U.done()
  if quit then
    if stale then C.write_view(C.load_list(), "") end
    gfx.quit(); C.run(quit)
    return
  end
  r.defer(loop)
end
U.open("Plugin Picker: Settings", 760, C.os == "mac" and 664 or 640)
gfx.loadimg(LOGO, dir .. "logo.png")
gfx.loadimg(ICONS, dir .. "icons.png")
reload()
loop()
