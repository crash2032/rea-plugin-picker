-- @noindex
-- Plugin Picker: settings
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local G, r, cfg = C.G, reaper, C.cfg
if r.set_action_options then r.set_action_options(1) end
local S, was, mdown, clicked, lw = 1, false, false, false, nil
local sample, list, info

local function reload()
  list = C.load_list()
  local n, f = 0, 0
  sample = nil
  for _, p in ipairs(list) do
    if p.has then n = n + 1; if not sample and p.mem.w then sample = p end end
    if p.mem.status == "failed" or p.mem.status == "crashed" then f = f + 1 end
  end
  info = { all = #list, has = n, failed = f }
  if sample then gfx.loadimg(1, sample.big) end
end

local function box(x, y, w, h) return gfx.mouse_x >= x and gfx.mouse_x < x + w and gfx.mouse_y >= y and gfx.mouse_y < y + h end
local function head(s, x, y) gfx.set(.95, .55, .28, 1, 0); G.text(2, s, x, y, 330*S, 22*S, 4); return y + 25*S end
local function check(label, k, x, y, w, after)
  local on = cfg[k] == 1
  local hot = box(x, y, w, 23*S)
  if on then gfx.set(.95, .48, .2, 1, 0) else G.gray(hot and .34 or .26) end
  G.rrect(x, y + 4*S, 15*S, 15*S, 3*S)
  if on then gfx.set(1, 1, 1, 1, 0)
    for o = 0, S do gfx.line(x + 3*S, y + 11*S + o, x + 6*S, y + 14*S + o, 1); gfx.line(x + 6*S, y + 14*S + o, x + 12*S, y + 8*S + o, 1) end
  end
  G.gray(hot and 1 or .85); G.text(1, label, x + 24*S, y, w - 24*S, 23*S, 4)
  if clicked and hot then C.set(k, on and 0 or 1); if after then after() end end
  return y + 24*S
end
local grab, was_hot
local function slider(label, k, lo, hi, x, y, w, fmt)
  G.gray(.85); G.text(1, label, x, y, w - 60*S, 20*S, 4)
  G.gray(.6); G.text(1, fmt(cfg[k]), x + w - 80*S, y, 80*S, 20*S, 6)
  local ty = y + 27*S
  G.gray(.26); gfx.rect(x, ty, w, 4*S, 1)
  local t = (cfg[k] - lo) / (hi - lo)
  gfx.set(.95, .48, .2, 1, 0); gfx.rect(x, ty, w * t, 4*S, 1); gfx.circle(x + w * t, ty + 2*S, 7*S, 1, 1)
  if mdown and not was and box(x - 8*S, ty - 9*S, w + 16*S, 22*S) then grab = k end
  if grab == k then
    if mdown then
      local v = math.floor(lo + math.max(0, math.min(1, (gfx.mouse_x - x) / w)) * (hi - lo) + .5)
      if v ~= cfg[k] then cfg[k] = v end
    else C.set(k, cfg[k]); grab = nil end
  end
  return y + 44*S
end
local function button(label, x, y, w, fn, strong)
  local on = box(x, y, w, 30*S)
  G.gray(strong and (on and .46 or .38) or (on and .3 or .22)); G.rrect(x, y, w, 30*S, 5*S)
  G.gray(1); G.text(1, label, x + 6*S, y, w - 12*S, 30*S, 5)
  if clicked and on then fn() end
end

-- studio logo, copyright and link, bottom left
local function credit(x, y)
  local iw, ih = gfx.getimgdim(2)
  local h = 64*S
  local lw = ih > 0 and h * iw / ih or 0
  local tx = x + (lw > 0 and lw + 14*S or 0)
  local hot = box(x, y, tx - x + 170*S, h)
  if lw > 0 then gfx.set(1, 1, 1, hot and 1 or .85, 0); gfx.blit(2, 1, 0, 0, 0, iw, ih, x, y, lw, h) end
  G.gray(hot and .8 or .55); G.text(3, "© 2026 Abyss Sound Studio", tx, y + 14*S, 190*S, 18*S, 4)
  G.gray(hot and 1 or .8); G.text(3, "abyss-prod.com", tx, y + 33*S, 190*S, 18*S, 4)
  if hot ~= was_hot then was_hot = hot; gfx.setcursor(hot and 32649 or 32512) end
  if clicked and hot then C.open_url("https://abyss-prod.com/") end
end

local function choice(label, k, names, x, y, widths)
  G.gray(.85); G.text(1, label, x, y, 330*S, 22*S, 4)
  y = y + 24*S
  local cx = x
  for i, n in ipairs(names) do
    local cw, on = widths[i] * S, cfg[k] == i - 1
    local hot = box(cx, y, cw, 25*S)
    if on then gfx.set(.95, .48, .2, 1, 0) else G.gray(hot and .34 or .26) end
    G.rrect(cx, y, cw, 25*S, 4*S)
    G.gray((on or hot) and 1 or .85); G.text(1, n, cx, y, cw, 25*S, 5)
    if clicked and hot then C.set(k, i - 1) end
    cx = cx + cw + 4*S
  end
  return y + 25*S
end

local quit, deck_t, deck_label
local function draw()
  local W, H = gfx.w, gfx.h
  G.gray(C.BG); gfx.rect(0, 0, W, H, 1)
  local x, w = 22*S, 330*S
  local y = head("Plugins to show", x, 16*S)
  y = check("VST3", "vst3", x, y, w, reload)
  y = check("CLAP", "clap", x, y, w, reload)
  if C.os == "mac" then y = check("AU", "au", x, y, w, reload) end
  y = check("VST2", "vst2", x, y, w, reload)
  y = check("JS", "js", x, y, w, reload)
  y = check("Built-in plugins (system and REAPER)", "stock", x, y, w, reload)
  y = check("Hide mono versions", "mono", x, y, w, reload)
  y = head("Behavior", x, y + 10*S)
  y = check("Close the picker after adding", "closeadd", x, y, w)
  y = check("Open the plugin window after adding", "openfx", x, y, w)
  y = check("Close when clicking outside the picker", "blur", x, y, w)
  y = check("Show plugin names under the thumbnails", "names", x, y, w)
  y = check("Capture missing previews when a plugin is added", "autocap", x, y, w)
  y = check("Load previews when REAPER starts", "resident", x, y, w)
  y = choice("Clicking a plugin when no track is selected", "notrack", { "Do nothing", "Add a new track" }, x, y + 4*S, { 125, 125 })
  y = choice("Plugin Picker in FX windows", "fxbutton", { "Off", "Add Picker Button", "Replace Add" }, x, y + 8*S, { 60, 136, 110 })
  G.gray(.5)
  if cfg.fxbutton == 2 then G.text(3, (C.os == "mac" and "Option" or C.os == "win" and "Alt" or "Ctrl") .. "+click Add for REAPER's own browser", x, y + 4*S, w, 18*S, 4); y = y + 14*S end
  G.text(3, "Shortcut: Actions → search \"Plugin Picker\" → Add", x, y + 12*S, w, 18*S, 4)
  credit(x, math.max(y + 40*S, H - 84*S))

  local x2 = 386*S
  local w2 = W - x2 - 22*S
  y = head("Previews", x2, 16*S)
  y = slider("Thumbnail size", "thumb", 60, 220, x2, y, w2, function(v) return v .. " px" end)
  y = slider("Editor dimming", "dim", 30, 95, x2, y, w2, function(v) return v .. "%" end)
  y = slider("Delay before capture", "delay", 5, 60, x2, y, w2, function(v) return ("%.1f s"):format(v / 10) end)
  y = slider("Crop from top (REAPER frame)", "crop", 0, 120, x2, y, w2, function(v) return v .. " px" end)
  local deck = C.os ~= "linux"
  local ph = H - y - (deck and 202 or 164)*S
  G.gray(.07); gfx.rect(x2, y, w2, ph, 1)
  if sample then
    local iw, ih = gfx.getimgdim(1)
    if iw > 0 then
      local cut = math.min(cfg.crop * iw / sample.mem.w, ih * .5)
      local k = math.min(w2 / iw, ph / (ih - cut))
      gfx.set(1, 1, 1, 1, 0)
      gfx.blit(1, 1, 0, 0, cut, iw, ih - cut, x2 + (w2 - iw*k)/2, y + (ph - (ih - cut)*k)/2, iw*k, (ih - cut)*k)
    end
  else G.gray(.45); G.text(1, "A sample appears here after the first capture", x2, y, w2, ph, 5) end
  y = y + ph + 8*S
  G.gray(.65)
  G.text(1, ("Plugins: %d   ·   with preview: %d%s"):format(info.all, info.has, info.failed > 0 and "   ·   skipped: " .. info.failed or ""), x2, y, w2, 20*S, 4)
  y = y + 26*S
  local half = (w2 - 8*S) / 2
  button("Capture new", x2, y, half, function() quit = true; C.run("PluginPicker_Scan.lua") end, true)
  button("Recapture all", x2 + half + 8*S, y, half, function() r.SetExtState("PluginPicker", "scan_all", "1", false); quit = true; C.run("PluginPicker_Scan.lua") end)
  y = y + 38*S
  button("Retry skipped", x2, y, half, function()
    for _, e in pairs(C.db) do if e.status == "failed" or e.status == "crashed" then e.status = nil end end
    C.save_db(); quit = true; C.run("PluginPicker_Scan.lua")
  end)
  button("Clear previews", x2 + half + 8*S, y, half, function()
    local files, bytes = C.previews()
    if #files == 0 then r.ShowMessageBox("There are no previews to delete.", "Plugin Picker", 0) return end
    if r.ShowMessageBox(("Delete all previews? %d files, %.0f MB.\n\nFavorites, categories and hidden plugins stay. Capture new takes the pictures again."):format(#files, bytes / 1048576), "Plugin Picker", 4) ~= 6 then return end
    C.clear_previews(); reload(); C.write_view(list, "")
  end)
  y = y + 38*S
  button("Open picker", x2, y, w2, function() quit = true; C.run("PluginPicker.lua") end)
  if deck then
    if not deck_t or r.time_precise() > deck_t then
      local has, new = C.deck_versions()
      deck_t = r.time_precise() + 2
      deck_label = not has and "Install the Stream Deck plugin" or has == new and "Stream Deck plugin installed. Install again" or "Update the Stream Deck plugin"
    end
    button(deck_label, x2, y + 38*S, w2, C.deck_install)
  end
end

local function loop()
  local ch = gfx.getchar()
  if ch == -1 or ch == 27 then return end
  if gfx.w ~= lw then lw = gfx.w; G.setup(); S = G.S end
  mdown = gfx.mouse_cap & 1 == 1
  clicked = was and not mdown and not grab
  draw()
  was = mdown
  gfx.update()
  if quit then gfx.quit() return end
  r.defer(loop)
end
G.open("Plugin Picker: Settings", 760, 664)
gfx.loadimg(2, dir .. "logo.png")
reload()
loop()
