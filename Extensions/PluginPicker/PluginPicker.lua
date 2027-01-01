-- @noindex
-- Plugin Picker: dims the editor and lays every plugin out over it (instruments left, effects right)
-- What is seen and touched lives in the extension (picker_view.mm). This script supplies the list and carries out the actions.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local r, cfg = reaper, C.cfg
local FILE = C.VIEW

-- 1: running the script again ends this copy, 2: and starts a new one, 4/8: toolbar state on/off
local function options(f) if r.set_action_options then r.set_action_options(f) end end

if not r.PluginPicker_ViewOpen then
  r.MB("The Plugin Picker extension is not loaded.\n\nRestart REAPER. If that does not help, reinstall Plugin Picker in Extensions > ReaPack.", "Plugin Picker", 0)
  return
end

local list, byuid
local dest                                 -- the FX chain the picker was called from, nil: the selected tracks
local function load_list()
  C.load_cfg()
  list, byuid = C.load_list(), {}
  for _, p in ipairs(list) do byuid[p.uid] = p end
end

local function target_text()
  if dest then return "Add to: " .. dest.label end
  local t = C.targets()
  if #t == 0 then
    local fx, inst = cfg.notrack == 1, cfg.notrackinst == 1
    return fx and inst and "Add to: new track" or fx and "Add FX to: new track" or inst and "Add instruments to: new track" or ""
  end
  if #t == 1 then return "Add to: " .. C.track_label(t[1]) end
  return "Add to tracks: " .. #t
end

local function write_view(state) C.write_view(list, target_text(), state) end

---------------------------------------------------------------- actions
local mode, job, wait = "ui", nil, nil     -- cold | ui | drag | insert | capture | done
local changed                              -- something was added or photographed: Stream Deck shows that too
local function finish() mode = "done"; if changed then changed = nil; write_view() end end
local function close(animated) r.PluginPicker_ViewClose(animated and true or false) end
local load                                 -- the list is being read in small parts while the last one is on screen
local function refresh() load = nil; load_list(); write_view(); r.PluginPicker_ViewRefresh(FILE) end
local function read_later()
  load = C.slowly(function()
    load_list()
    if C.update_view(list, target_text()) then r.PluginPicker_ViewRefresh(FILE) end
  end)
end
local function read_on(s)                  -- s: for how long, nil: to the end
  if load and load(s) then load = nil end
end

local function insert_chain(p, keep)
  local fx, err = C.insert_chain(p, dest)
  if not fx then
    if mode == "ui" then r.PluginPicker_ViewSay(err) else r.MB(err, "Plugin Picker", 0); finish() end
    return
  end
  changed = true
  if keep then r.PluginPicker_ViewSay("Added: " .. p.disp); return end
  if dest.take then r.TakeFX_Show(dest.take, fx, 1); finish(); return end
  if cfg.autocap == 1 and not p.has and not dest.rec then          -- once in a window of its own for the picture, then back into the chain
    r.TrackFX_Show(dest.tr, fx, 3)
    mode = "capture"
    options(1 | 2 | 8)
    job = { p = p, tr = dest.tr, guid = r.TrackFX_GetFXGUID(dest.tr, fx), t = r.time_precise() + cfg.delay / 10, back = true }
    return
  end
  r.TrackFX_Show(dest.tr, fx, 1)
  finish()
end

local function insert(p, tracks, newtrack, keep)
  local slot
  if dest and not tracks and not newtrack then
    if not dest.spot or dest.rec or not r.ValidatePtr2(0, dest.tr, "MediaTrack*") then return insert_chain(p, keep) end
    tracks, slot = { dest.tr }, dest.slot                          -- there is no FX window: as usual, only the track is given
  end
  local tr, fx = C.insert(p, tracks or C.targets(), newtrack, slot)
  if not tr then
    if not fx then if mode ~= "ui" then finish() end return end      -- nowhere to add it
    if mode == "ui" then r.PluginPicker_ViewSay(fx) else r.MB(fx, "Plugin Picker", 0); finish() end
    return
  end
  changed = true
  if keep then r.PluginPicker_ViewSay("Added: " .. p.disp); return end
  if cfg.openfx == 1 then r.TrackFX_Show(tr, fx, 3) end
  if cfg.openfx == 1 and cfg.autocap == 1 and not p.has then
    mode = "capture"
    options(1 | 2 | 8)                     -- the shortcut reopens the picker right away
    job = { p = p, tr = tr, guid = r.TrackFX_GetFXGUID(tr, fx), t = r.time_precise() + cfg.delay / 10 }
  else finish() end
end

-- The overlay fades out first; loading a plugin would otherwise freeze it halfway.
local function add(p, newtrack, keep)
  if not dest and not newtrack and #C.targets() == 0 then
    if not C.new_track(p) then return end
    newtrack = true
  end
  if keep or cfg.closeadd == 0 then insert(p, nil, newtrack, true) return end
  close(true)
  mode, wait = "insert", { t = r.time_precise() + .2, p = p, new = newtrack }
end

local on = {}
function on.add(p, shift) add(p, false, shift == "1") end
function on.addnew(p) add(p, true, false) end
function on.fav(p) p.mem.fav = p.mem.fav ~= 1 and 1 or nil; C.save_db(); refresh() end
function on.hide(p) p.mem.hidden = p.mem.hidden ~= 1 and 1 or nil; C.save_db(); refresh() end
function on.cat(p, c)
  C.toggle_cat(p, c); C.save_db(); refresh()
  p = byuid[p.uid]
  if p then r.PluginPicker_ViewSay(p.disp .. ": " .. table.concat(p.cats, ", ")) end
end
function on.auto(p) C.set_cat(p); C.save_db(); refresh() end
function on.delprev(p) os.remove(p.big); os.remove(p.small); p.mem.pic = nil; C.save_db(); refresh() end
function on.custom(p, filter, offset, query)
  close(false)                             -- the question would open behind the overlay
  local own = table.concat(p.own, "; ", cfg.instcats == 1 and p.own[1] == C.INST and p.own[2] and 2 or 1)      -- an instrument is under Instruments anyway
  local ok, s = r.GetUserInputs("Category: " .. p.disp, 1, "Separate several with ;,extrawidth=160", own)
  if ok then
    local t = {}
    for c in s:gmatch("[^,;|]+") do c = c:gsub("^%s+", ""):gsub("%s+$", ""); if c ~= "" then t[#t+1] = c end end
    if #t > 0 then C.set_cat(p, table.concat(t, "|")); C.save_db(); load_list() end
  end
  write_view({ filter = filter, offset = offset, query = query })
  r.PluginPicker_ViewOpen(FILE)
end
function on.picture(p, filter, offset, query)
  close(false)                             -- as above
  C.choose_picture(p)
  write_view({ filter = filter, offset = offset, query = query })
  r.PluginPicker_ViewOpen(FILE)
end
function on.retake(p, filter, offset, query)
  r.SetExtState("PluginPicker", "retake", p.uid, false)
  r.SetExtState("PluginPicker", "view", table.concat({ filter, offset, query }, "\n"), false)
  close(true); finish(); C.run("PluginPicker_Scan.lua")
end
function on.drag(p) mode, job = "drag", { p = p } end
function on.drop(p, x, y)
  local tr = r.GetTrackFromPoint(tonumber(x), tonumber(y))
  close(false)
  mode = "insert"
  if tr then insert(p, { tr }) elseif p.inst then insert(p, {}, true) else finish() end
end

local plain = {
  close = function() close(true); finish() end,
  switch = function() C.switch_source(); refresh() end,
  settings = function() close(true); finish(); C.run("PluginPicker_Settings.lua") end,
  scan = function() close(true); finish(); C.run("PluginPicker_Scan.lua") end,
}

local function events()
  for _ = 1, 50 do
    local s = r.PluginPicker_ViewEvent()
    if s == "" then return end
    local f = {}
    for v in (s .. "\t"):gmatch("([^\t]*)\t") do f[#f+1] = v end
    if plain[f[1]] then plain[f[1]]()
    elseif f[1] == "thumb" then C.set("thumb", tonumber(f[2]))
    elseif on[f[1]] then
      read_on()
      if byuid[f[2]] then on[f[1]](byuid[f[2]], table.unpack(f, 3)) end
    end
    if mode == "done" then return end
  end
end

---------------------------------------------------------------- preview of a plugin that had none
local function capture()
  if not r.ValidatePtr2(0, job.tr, "MediaTrack*") then return true end
  if not job.started then
    if r.time_precise() < job.t then return false end
    local fx = -1
    for i = 0, r.TrackFX_GetCount(job.tr) - 1 do if r.TrackFX_GetFXGUID(job.tr, i) == job.guid then fx = i end end
    if fx < 0 then return true end
    local win = r.TrackFX_GetFloatingWindow(job.tr, fx)
    if not win and not C.can_bridge then return true end
    C.capture_start(job.p, win, not win and "take" or nil)
    job.started = true
    return false
  end
  return C.capture_poll() ~= nil
end

local function loop()
  if mode == "cold" and r.time_precise() > wait then
    mode, wait = "ui", nil
    refresh()
  end
  if mode == "ui" then
    events()
    if mode == "ui" and load and r.time_precise() > wait then read_on(.008) end
    if mode == "ui" then r.PluginPicker_ViewTarget(target_text()) end
  elseif mode == "drag" then
    local tr = r.GetTrackFromPoint(r.GetMousePosition())
    r.PluginPicker_ViewDragLabel(tr and "→ " .. C.track_label(tr) or job.p.inst and "→ new track" or job.p.disp)
    events()
  elseif mode == "insert" then
    if wait and r.time_precise() > wait.t then local w = wait; wait = nil; insert(w.p, nil, w.new) end
  elseif mode == "capture" then
    if capture() then
      C.save_db()
      if job.back and r.ValidatePtr2(0, job.tr, "MediaTrack*") then
        for i = 0, r.TrackFX_GetCount(job.tr) - 1 do
          if r.TrackFX_GetFXGUID(job.tr, i) == job.guid then r.TrackFX_Show(job.tr, i, 2); r.TrackFX_Show(job.tr, i, 1) end
        end
      end
      finish()
    end
  end
  if mode ~= "done" then r.defer(loop) end
end

---------------------------------------------------------------- start
local preload = r.GetExtState("PluginPicker", "preload")
if preload ~= "" then                      -- REAPER has just started. Its plugin list is left alone until the picker is opened
  r.DeleteExtState("PluginPicker", "preload", false)
  C.deck_pointer()
  if preload == "1" and C.exists(FILE) then r.PluginPicker_ViewPreload(FILE) end      -- asked for by the extension up to 1.3
  return
end
dest = C.chain(r.GetExtState("PluginPicker", "chain"))
r.DeleteExtState("PluginPicker", "chain", false)
options(1 | 4)
r.atexit(function() options(8); if mode ~= "insert" then close(true) end end)
local f, a, q = r.GetExtState("PluginPicker", "view"):match("^(.-)\n(%d+)\n(.*)$")   -- back from "Update Preview"
r.DeleteExtState("PluginPicker", "view", false)
local state = f and { filter = f, offset = a, query = q }
local cold = C.cold()                      -- the first look at REAPER's plugin list can take long
local some = (cold or not state) and C.write_old_view(target_text(), state)      -- the last list is on screen at once. Not after "Update Preview": it has the old picture
if some or cold then
  if not r.PluginPicker_ViewOpen(FILE) then return end
  wait = r.time_precise() + .35            -- until it has opened
  if cold then
    r.PluginPicker_ViewSay(some and "Updating the plugin list…" or "Reading the plugin list. The first time can take a while…")
    mode = "cold"
  else read_later() end
else
  load_list()
  write_view(state)
  if not r.PluginPicker_ViewOpen(FILE) then return end
end
loop()
