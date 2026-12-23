-- @noindex
-- Plugin Picker: dims the editor and lays every plugin out over it (instruments left, effects right)
-- What is seen and touched lives in the extension (picker_view.mm). This script supplies the list and carries out the actions.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local r, cfg = reaper, C.cfg
local FILE = C.data .. "/view.tsv"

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
  if #t == 0 then return cfg.notrack == 1 and "Add to: new track" or "" end
  if #t == 1 then return "Add to: " .. C.track_label(t[1]) end
  return "Add to tracks: " .. #t
end

---------------------------------------------------------------- list for the overlay
local function write_view(state)
  local out = {}
  local function clean(s) return (tostring(s):gsub("[\t\r\n]", " ")) end
  local function opt(k, v) out[#out+1] = "O\t" .. k .. "\t" .. clean(v) end
  local function by(a, b) local x, y = C.rank[a] or 99, C.rank[b] or 99; if x ~= y then return x < y end; return a < b end
  local seen, inst, fx, missing = {}, {}, {}, 0
  for _, p in ipairs(list) do
    if p.mem.hidden ~= 1 then
      for _, c in ipairs(p.cats) do
        if not seen[c] then seen[c] = true; table.insert(C.instcat[c] and inst or fx, c) end
      end
      if not p.has and p.mem.status ~= "failed" and p.mem.status ~= "crashed" then missing = missing + 1 end
    end
  end
  table.sort(inst, by); table.sort(fx, by)
  local ai, af = {}, {}
  for _, c in ipairs(C.order) do table.insert(C.instcat[c] and ai or af, c) end
  for _, k in ipairs({ "thumb", "crop", "dim", "names", "blur" }) do opt(k, cfg[k]) end
  opt("missing", missing)
  opt("target", target_text())
  for k, v in pairs(state or {}) do opt(k, v) end
  out[#out+1] = "C\tinst\t" .. clean(table.concat(inst, "|"))
  out[#out+1] = "C\tfx\t" .. clean(table.concat(fx, "|"))
  out[#out+1] = "C\tallinst\t" .. table.concat(ai, "|")
  out[#out+1] = "C\tallfx\t" .. table.concat(af, "|")
  local order = {}
  for i, p in ipairs(list) do order[i] = p end
  table.sort(order, function(a, b)
    local x, y = C.rank[a.cats[1]] or 99, C.rank[b.cats[1]] or 99
    if x ~= y then return x < y end
    if a.cats[1] ~= b.cats[1] then return a.cats[1] < b.cats[1] end
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.uid < b.uid
  end)
  for _, p in ipairs(order) do
    local m = p.mem
    out[#out+1] = table.concat({ "P", p.uid, clean(p.disp), clean(p.vendor), clean(table.concat(p.cats, "|")), p.inst and 1 or 0, p.has and 1 or 0,
      m.w or 0, m.h or 0, m.ver or 0, m.fav or 0, m.hidden or 0, m.uses or 0, m.last or 0, p.small, p.big, clean(p.kind) }, "\t")
  end
  C.write(FILE, table.concat(out, "\n") .. "\n")
end

---------------------------------------------------------------- actions
local mode, job, wait = "ui", nil, nil     -- ui | drag | insert | capture | done
local function finish() mode = "done" end
local function close(animated) r.PluginPicker_ViewClose(animated and true or false) end
local function refresh() load_list(); write_view(); r.PluginPicker_ViewRefresh(FILE) end

local function insert_chain(p, keep)
  local fx, err = C.insert_chain(p, dest)
  if not fx then
    if mode == "ui" then r.PluginPicker_ViewSay(err) else r.MB(err, "Plugin Picker", 0); finish() end
    return
  end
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
  if dest and not tracks and not newtrack then return insert_chain(p, keep) end
  local tr, fx = C.insert(p, tracks or C.targets(), newtrack)
  if not tr then
    if not fx then if mode ~= "ui" then finish() end return end      -- nowhere to add it
    if mode == "ui" then r.PluginPicker_ViewSay(fx) else r.MB(fx, "Plugin Picker", 0); finish() end
    return
  end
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
    if cfg.notrack ~= 1 then return end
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
function on.cat(p, c) p.mem.ucat = c; C.save_db(); refresh() end
function on.auto(p) p.mem.ucat = nil; C.save_db(); refresh() end
function on.delprev(p) os.remove(p.big); os.remove(p.small); refresh() end
function on.custom(p, filter, offset, query)
  close(false)                             -- the question would open behind the overlay
  local ok, s = r.GetUserInputs("Category: " .. p.disp, 1, "Separate several with ;,extrawidth=160", table.concat(p.cats, "; "))
  if ok then
    local t = {}
    for c in s:gmatch("[^,;|]+") do c = c:gsub("^%s+", ""):gsub("%s+$", ""); if c ~= "" then t[#t+1] = c end end
    if #t > 0 then p.mem.ucat = table.concat(t, "|"); C.save_db(); load_list() end
  end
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
    elseif on[f[1]] and byuid[f[2]] then on[f[1]](byuid[f[2]], table.unpack(f, 3)) end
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
    if fx < 0 or not r.TrackFX_GetFloatingWindow(job.tr, fx) then return true end
    C.analyse(job.p, job.tr, fx)
    C.capture_start(job.p, r.TrackFX_GetFloatingWindow(job.tr, fx))
    job.started = true
    return false
  end
  return C.capture_poll() ~= nil
end

local function loop()
  if mode == "ui" then
    events()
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
load_list()
if r.GetExtState("PluginPicker", "preload") == "1" then     -- REAPER has just started: only read the pictures
  r.DeleteExtState("PluginPicker", "preload", false)
  write_view()
  r.PluginPicker_ViewPreload(FILE)
  return
end
dest = C.chain(r.GetExtState("PluginPicker", "chain"))
r.DeleteExtState("PluginPicker", "chain", false)
options(1 | 4)
r.atexit(function() options(8); if mode ~= "insert" then close(true) end end)
local f, a, q = r.GetExtState("PluginPicker", "view"):match("^(.-)\n(%d+)\n(.*)$")   -- back from "Update Preview"
r.DeleteExtState("PluginPicker", "view", false)
write_view(f and { filter = f, offset = a, query = q })
if r.PluginPicker_ViewOpen(FILE) then loop() end
