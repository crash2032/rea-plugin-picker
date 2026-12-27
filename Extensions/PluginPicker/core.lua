-- @noindex
-- Plugin Picker: shared code (plugin catalogue, categories, previews, settings)
local C = { VERSION = "1.0" }
local r = reaper
C.os = (r.GetOS():match("^Win") and "win") or ((r.GetOS():match("^OSX") or r.GetOS():match("^macOS")) and "mac") or "linux"

C.dir  = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
C.res  = r.GetResourcePath()
C.data = C.res .. "/Data/PluginPicker"
C.thumbs = C.data .. "/thumbs"
r.RecursiveCreateDirectory(C.thumbs, 0)

---------------------------------------------------------------- settings
C.defaults = {
  vst3 = 1, clap = 0, au = 0, vst2 = 0, js = 0, stock = 0,
  mono = 1,          -- hide mono twins when a stereo version exists
  thumb = 120,       -- thumbnail width, points
  resident = 1,      -- read the previews into memory when REAPER starts
  dim = 72,          -- how dark the editor gets, percent
  names = 0,         -- plugin names under the thumbnails
  crop = C.os == "mac" and 54 or 27,        -- points cut from the top of a captured window (on macOS it includes the title bar)
  notrack = 0,                              -- click with no track selected: 0 does nothing, 1 adds a new track
  fxbutton = 1,                             -- FX windows: 0 no button, 1 a Picker button after Remove, 2 the Add button opens the picker
  closeadd = 1, openfx = 1, blur = 1, autocap = 1,
  delay = 15,        -- tenths of a second before a preview is taken
}
C.cfg = {}
function C.load_cfg()
  for k, d in pairs(C.defaults) do C.cfg[k] = tonumber(r.GetExtState("PluginPicker", k)) or d end
end
function C.set(k, v)
  C.cfg[k] = v
  r.SetExtState("PluginPicker", k, tostring(v), true)
end
C.load_cfg()

---------------------------------------------------------------- helpers
local CYR = { "а","б","в","г","д","е","ж","з","и","й","к","л","м","н","о","п","р","с","т","у","ф","х","ц","ч","ш","щ","ь","ю","я","є","і","ї","ґ","э","ы","ъ","ё" }
local CYRU = { "А","Б","В","Г","Д","Е","Ж","З","И","Й","К","Л","М","Н","О","П","Р","С","Т","У","Ф","Х","Ц","Ч","Ш","Щ","Ь","Ю","Я","Є","І","Ї","Ґ","Э","Ы","Ъ","Ё" }
local low = {}
for i, u in ipairs(CYRU) do low[u] = CYR[i] end
function C.lower(s) return (s:lower():gsub("[\208-\210][\128-\191]", low)) end

function C.san(s) return (s:lower():gsub("[^%w\128-\255]+", "_"):gsub("^_+", ""):gsub("_+$", "")) end
local function filekey(s) return (s:lower():gsub("[^%w]", "_")) end

function C.read(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end
function C.write(path, s)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "wb"); if not f then return false end
  f:write(s); f:close()
  os.remove(path)
  return os.rename(tmp, path)
end
function C.exists(p) return r.file_exists(p) end

---------------------------------------------------------------- categories
-- "Instruments" is fixed. Every other category is the one REAPER has for the plugin, under REAPER's own name.
C.INST, C.OTHER = "Instruments", "Other"
function C.before(a, b)                            -- alphabetical, "Other" last
  if (a == C.OTHER) ~= (b == C.OTHER) then return b == C.OTHER end
  local x, y = C.lower(a), C.lower(b)
  if x ~= y then return x < y end
  return a < b
end
local function split(s)
  local t, seen = {}, {}
  for c in s:gmatch("[^|]+") do
    c = c:gsub("^%s+", ""):gsub("%s+$", "")
    if c ~= "" and not seen[c] then seen[c] = true; t[#t+1] = c end
  end
  return t
end

local function read_tags()
  local cat, dev, cur = {}, {}, nil
  for line in (C.read(C.res .. "/reaper-fxtags.ini") or ""):gmatch("[^\r\n]+") do
    local s = line:match("^%[(.-)%]")
    if s then cur = s == "category" and cat or s == "developer" and dev or nil
    elseif cur then
      local k, v = line:match("^(.*)=(.-)$")
      if k and v ~= "" then cur[filekey(k)] = v end
    end
  end
  return cat, dev
end

-- Names a plugin brings along (the VST3 standard ones). REAPER files it under them by itself, so they say little.
local GENERIC = { ["EQ"]=true, ["Distortion"]=true, ["Delay"]=true, ["Reverb"]=true, ["Modulation"]=true, ["Filter"]=true, ["Mastering"]=true,
  ["Channel Strip"]=true, ["Stereo"]=true, ["Spatial"]=true, ["Synth"]=true, ["Instrument"]=true, ["Other"]=true }
local function split(s) local t = {}; for c in s:gmatch("[^|]+") do t[#t+1] = c end; return t end

---------------------------------------------------------------- per-plugin memory
C.db = {}
local DBF = { "ucat","unused","fav","hidden","uses","last","status","w","h","ver" }
function C.load_db()
  C.db = {}
  for line in (C.read(C.data .. "/plugins.tsv") or ""):gmatch("[^\n]+") do
    local f = {}
    for v in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f+1] = v end
    local e = {}
    for i, k in ipairs(DBF) do local v = f[i+1]; if v and v ~= "" then e[k] = tonumber(v) or v end end
    C.db[f[1]] = e
  end
end
function C.save_db()
  local out = {}
  for uid, e in pairs(C.db) do
    if next(e) then
      local f = { uid }
      for i, k in ipairs(DBF) do f[i+1] = e[k] ~= nil and tostring(e[k]):gsub("[\t\n]", " ") or "" end
      out[#out+1] = table.concat(f, "\t")
    end
  end
  table.sort(out)
  return C.write(C.data .. "/plugins.tsv", table.concat(out, "\n") .. "\n")
end
function C.mem(p) local e = C.db[p.uid]; if not e then e = {}; C.db[p.uid] = e end; return e end

---------------------------------------------------------------- catalogue
local FMT = { VST3 = "vst3", CLAP = "clap", AU = "au", VST = "vst2", JS = "js" }
local FMT_RANK = { vst3 = 1, clap = 2, au = 3, vst2 = 4, js = 5 }

function C.parse(name, ident)
  local pre, rest = name:match("^(%w+): (.+)$")
  if not pre then return nil end
  local inst = false
  local fmt = FMT[pre]
  if not fmt and pre:sub(-1) == "i" then fmt = FMT[pre:sub(1, -2)]; inst = true end
  if not fmt then return nil end
  local vendor = ""
  while true do
    local a, par = rest:match("^(.-)%s*(%b())%s*$")
    if not a or a == "" then break end
    par = par:sub(2, -2)
    rest = a
    if not (par:match("^%d+%s*ch$") or par:match("^%d+%s*out$") or par:match("^%d+%->%d+ch$") or par == "mono" or par == "x86_64" or par == "arm64") then
      vendor = par; break
    end
  end
  return { name = name, ident = ident, fmt = fmt, inst = inst, disp = rest, vendor = vendor }
end

-- REAPER keeps listing plugins from its cache after their files are deleted, so the file itself is checked.
-- VST3 and CLAP plugins are folders on macOS; opening one for reading works for files and folders alike.
local function on_disk(p)
  if p.fmt == "au" or p.fmt == "js" then return true end
  local path = p.ident:gsub("[<{][^/\\]*$", "")
  if not (path:match("^/") or path:match("^%a:[/\\]")) then return true end      -- no full path: nothing to check
  local f, _, code = io.open(path, "r")
  if f then f:close(); return true end
  return C.os == "win" and code ~= 2 and code ~= 3 -- Windows refuses to open folders, which is not the same as "not found"
end

local function tag_of(p, tags)
  local base = p.ident:gsub("^.*[/\\]", "")
  return tags[filekey(base)] or tags[filekey((base:gsub("{.*$", "")))]
end
local function categorize(p)
  local m = C.db[p.uid]
  if m and m.ucat then return split(tostring(m.ucat)) end
  if p.inst then return { C.INST } end
  local t = split(p.tag or "")
  return t[1] and t or { C.OTHER }
end

-- "Name Mono", "Name (Stereo)", "Name Mono/Stereo": the name without the ending, and how wide the plugin is
local function channels(name)
  for i, w in ipairs({ "mono/stereo", "stereo", "mono" }) do
    local n = #name - #w
    local tail = name:lower()
    if tail:sub(-1) == ")" then tail = tail:sub(1, -2); n = n - 1 end
    if n > 1 and tail:sub(n + 1) == w and name:sub(n, n):match("[%s_%-%(]") then
      local b = name:sub(1, n):gsub("[%s_%-%(]+$", "")
      if b ~= "" then return b, i == 1 and 2 or i == 2 and 3 or 1 end
    end
  end
end

function C.load_list()
  C.load_db()
  local tags, devs = read_tags()
  local cfg, byuid, list, found, plain = C.cfg, {}, {}, {}, {}
  local i = 0
  while true do
    local ok, name, ident = r.EnumInstalledFX(i)
    if not ok then break end
    i = i + 1
    local p = C.parse(name, ident or "")
    if p and cfg[p.fmt] == 1 then
      if p.vendor == "" then p.vendor = devs[filekey((p.ident:gsub("^.*[/\\]", "")))] or "" end
      local stock = p.vendor == "Cockos" or p.vendor == "Apple" or (p.fmt == "js" and p.vendor == "")
      if (not stock or cfg.stock == 1) and on_disk(p) then
        p.tag = tag_of(p, tags)
        p.key = C.san(p.disp) .. "__" .. C.san(p.vendor)
        found[#found+1] = p; plain[p.key] = true
      end
    end
  end
  for _, p in ipairs(found) do
    p.uid, p.width = p.key, 2
    local b, width
    if cfg.mono == 1 then b, width = channels(p.disp) end
    if b then
      local key = C.san(b) .. "__" .. C.san(p.vendor)
      -- next to a plain "Name", only "Name Mono" is a copy of it
      if not plain[key] or width == 1 then p.uid, p.width, p.disp = key, width, b end
    end
    local o = byuid[p.uid]
    if not o then
      list[#list+1] = p; p.pos = #list; byuid[p.uid] = p
    else
      local mp, mo, fr, fo = p.width == 1, o.width == 1, FMT_RANK[p.fmt], FMT_RANK[o.fmt]
      local better
      if mp ~= mo then better = mo elseif fr ~= fo then better = fr < fo else better = p.width > o.width end
      if better then p.pos = o.pos; list[p.pos] = p; byuid[p.uid] = p; p.tag = p.tag or o.tag else o.tag = o.tag or p.tag end
    end
  end
  for _, p in ipairs(list) do
    p.cats = categorize(p)
    p.kind = p.tag and p.tag:gsub("|", " ") or ""   -- an instrument is still found by typing "synth"
    p.search = C.lower(p.disp .. " " .. p.vendor .. " " .. table.concat(p.cats, " "))
    p.lname = C.lower(p.disp)
    p.mem = C.mem(p)
    p.big = C.thumbs .. "/" .. p.uid .. ".png"
    p.small = C.thumbs .. "/" .. p.uid .. "_s.png"
    p.has = C.exists(p.small)
  end
  table.sort(list, function(a, b) if a.lname ~= b.lname then return a.lname < b.lname end; return a.uid < b.uid end)
  C.list = list
  return list
end

---------------------------------------------------------------- the list as a file, for the overlay and for Stream Deck
C.VIEW = C.data .. "/view.tsv"
function C.write_view(list, target, state)
  local out = {}
  local function clean(s) return (tostring(s):gsub("[\t\r\n]", " ")) end
  local function opt(k, v) out[#out+1] = "O\t" .. k .. "\t" .. clean(v) end
  local seen, inst, fx, all, missing = {}, {}, {}, {}, 0
  for _, p in ipairs(list) do
    for _, c in ipairs(p.cats) do
      if c ~= C.INST and not seen[c] then seen[c] = 1; all[#all+1] = c end
      if p.mem.hidden ~= 1 and seen[c] ~= 2 then seen[c] = 2; table.insert(c == C.INST and inst or fx, c) end
    end
    if p.mem.hidden ~= 1 and not p.has and p.mem.status ~= "failed" and p.mem.status ~= "crashed" then missing = missing + 1 end
  end
  if not seen[C.OTHER] then all[#all+1] = C.OTHER end
  table.sort(fx, C.before); table.sort(all, C.before)
  for _, k in ipairs({ "thumb", "crop", "dim", "names", "blur" }) do opt(k, C.cfg[k]) end
  opt("missing", missing)
  opt("target", target)
  for k, v in pairs(state or {}) do opt(k, v) end
  out[#out+1] = "C\tinst\t" .. clean(table.concat(inst, "|"))
  out[#out+1] = "C\tfx\t" .. clean(table.concat(fx, "|"))
  out[#out+1] = "C\tallinst\t" .. C.INST
  out[#out+1] = "C\tallfx\t" .. clean(table.concat(all, "|"))
  local order = {}
  for i, p in ipairs(list) do order[i] = p end
  table.sort(order, function(a, b)
    local x, y = a.cats[1], b.cats[1]
    if x ~= y then return x == C.INST or y ~= C.INST and C.before(x, y) end
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.uid < b.uid
  end)
  for _, p in ipairs(order) do
    local m = p.mem
    out[#out+1] = table.concat({ "P", p.uid, clean(p.disp), clean(p.vendor), clean(table.concat(p.cats, "|")), p.inst and 1 or 0, p.has and 1 or 0,
      m.w or 0, m.h or 0, m.ver or 0, m.fav or 0, m.hidden or 0, m.uses or 0, m.last or 0, p.small, p.big, clean(p.kind) }, "\t")
  end
  return C.write(C.VIEW, table.concat(out, "\n") .. "\n")
end

---------------------------------------------------------------- Stream Deck
C.DECK = C.dir .. "PluginPicker.streamDeckPlugin"
-- A REAPER in an unusual place (portable) tells the Stream Deck plugin where its files are.
function C.deck_pointer(now)
  if C.os == "linux" or not (now or r.GetExtState("PluginPicker", "deck") == "1") then return end
  local base = C.os == "win" and os.getenv("APPDATA") or C.os == "mac" and os.getenv("HOME") and os.getenv("HOME") .. "/Library/Application Support"
  if not base then return end
  r.RecursiveCreateDirectory(base .. "/PluginPicker", 0)
  if C.read(base .. "/PluginPicker/reaper.txt") ~= C.data then C.write(base .. "/PluginPicker/reaper.txt", C.data) end
end
-- version in the Stream Deck app, version that comes with this script; nil: none
function C.deck_versions()
  local s = C.read(C.DECK)
  return C.read(C.data .. "/deck-version.txt"), s and s:match('"UUID": "com%.abyss%-prod%.plugin%-picker".-"Version": "([%d%.]+)"')
end
function C.deck_install()
  C.deck_pointer(true)
  r.SetExtState("PluginPicker", "deck", "1", true)
  if C.os == "mac" then r.ExecProcess('/usr/bin/open "' .. C.DECK .. '"', -1)
  else r.ExecProcess('cmd.exe /C start "" "' .. C.DECK:gsub("/", "\\") .. '"', -1) end
end

---------------------------------------------------------------- inserting
function C.targets()
  local t = {}
  for i = 0, r.CountSelectedTracks2(0, true) - 1 do t[#t+1] = r.GetSelectedTrack2(0, i, true) end
  return t
end
function C.track_label(tr)
  if tr == r.GetMasterTrack(0) then return "Master" end
  local n = math.floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
  local _, name = r.GetTrackName(tr)
  if name == "" or name:match("^Track %d+$") then return "Track " .. n end
  return n .. " · " .. name
end

local function add_fx(tr, p, pos)
  local idx = r.TrackFX_AddByName(tr, p.name, false, pos)
  if idx < 0 and p.ident ~= "" then idx = r.TrackFX_AddByName(tr, p.ident, false, pos) end
  return idx
end
C.add_fx = add_fx

-- The FX chain a window belongs to, from its title: { tr, rec, take, label }, or nil.
function C.chain(title)
  if not title or title == "" then return end
  local plain = title:gsub('".*"', "")                       -- without the track or item name
  local master = r.GetMasterTrack(0)
  if plain:find("^FX: Monitoring") then return { tr = master, rec = true, label = "Monitoring FX" } end
  if plain:find("^FX: Master") then return { tr = master, label = "Master" } end
  local n = tonumber(plain:match("^FX: Track (%d+)"))
  local tr = n and n >= 1 and n <= r.CountTracks(0) and r.GetTrack(0, n - 1)
  if tr then
    local rec = plain:find("input FX", 1, true) ~= nil
    return { tr = tr, rec = rec, label = C.track_label(tr) .. (rec and " (input FX)" or "") }
  end
  if plain:find("^FX: Item") or plain:find("^FX: Take") then
    local found = {}
    for i = 0, r.CountMediaItems(0) - 1 do
      local item = r.GetMediaItem(0, i)
      for k = 0, r.CountTakes(item) - 1 do
        local take = r.GetTake(item, k)
        if take and r.TakeFX_GetChainVisible(take) ~= -1 then found[#found+1] = take end
      end
    end
    local name, hit = title:match('"(.*)"'), found[1]
    if #found > 1 then
      hit = nil
      for _, t in ipairs(found) do if r.GetTakeName(t) == name then if hit then return end; hit = t end end
    end
    if hit then return { take = hit, label = "item FX" } end
  end
end

-- Adds the plugin to one FX chain. Returns its index there, or nil and a message.
function C.insert_chain(p, d)
  if not r.ValidatePtr2(0, d.take or d.tr, d.take and "MediaItem_Take*" or "MediaTrack*") then return nil, "That FX window no longer exists" end
  local pos = (p.inst and d.tr and not d.rec and r.TrackFX_GetInstrument(d.tr) < 0) and -1000 or -1
  local function add(name)
    if d.take then return r.TakeFX_AddByName(d.take, name, pos) end
    return r.TrackFX_AddByName(d.tr, name, d.rec == true, pos)
  end
  r.Undo_BeginBlock2(0)
  local idx = add(p.name)
  if idx < 0 and p.ident ~= "" then idx = add(p.ident) end
  r.Undo_EndBlock2(0, "Plugin Picker: " .. p.disp, -1)
  if idx < 0 then return nil, "REAPER could not load " .. p.disp end
  C.used(p)
  return d.rec and idx + 0x1000000 or idx
end

function C.used(p)
  local m = C.mem(p)
  m.uses = (m.uses or 0) + 1
  m.last = os.time()
  C.save_db()
end

-- Adds the plugin to the given tracks. Returns track, fx index of the first one, or nil and a message.
function C.insert(p, tracks, newtrack)
  if #tracks == 0 and not newtrack then return end
  r.Undo_BeginBlock2(0)
  r.PreventUIRefresh(1)
  if newtrack then
    local n = r.CountTracks(0)
    r.InsertTrackAtIndex(n, true)
    local tr = r.GetTrack(0, n)
    r.GetSetMediaTrackInfo_String(tr, "P_NAME", p.disp, true)
    r.SetOnlyTrackSelected(tr)
    tracks = { tr }
  end
  local ftr, ffx
  for _, tr in ipairs(tracks) do
    -- an instrument goes in front of the effects, unless the channel already has one
    local pos = (p.inst and r.TrackFX_GetInstrument(tr) < 0) and -1000 or -1
    local idx = add_fx(tr, p, pos)
    if idx >= 0 and not ftr then ftr, ffx = tr, idx end
  end
  r.PreventUIRefresh(-1)
  r.TrackList_AdjustWindows(false)
  r.Undo_EndBlock2(0, "Plugin Picker: " .. p.disp, -1)
  if not ftr then
    return nil, "REAPER could not load " .. p.disp
  end
  C.used(p)
  return ftr, ffx
end

---------------------------------------------------------------- previews
local JOB = C.data .. "/job.txt"
local DONE = C.data .. "/done.txt"

function C.shq(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- Starts a background capture of the plugin window; poll with C.capture_poll().
function C.capture_start(p, hwnd)
  os.remove(DONE)
  if C.os ~= "mac" then                            -- the extension does it at once
    C.write(DONE, r.PluginPicker_Capture and hwnd and r.PluginPicker_Capture(hwnd, p.big, p.small) or "fail")
    C.cap = { p = p, t = r.time_precise() }
    return
  end
  C.write(JOB, table.concat({ p.disp, p.big, p.small, DONE }, "\n") .. "\n")
  r.ExecProcess("/bin/sh " .. C.shq(C.dir .. "capture.sh") .. " " .. C.shq(JOB), -1)
  C.cap = { p = p, t = r.time_precise() }
end
-- nil while running; then "ok", "noperm", "nowindow", "blank" (the plugin has not drawn anything yet), "fail" or "timeout"
function C.capture_poll()
  local cap = C.cap
  if not cap then return "fail" end
  local s = C.read(DONE)
  if s then
    C.cap = nil
    os.remove(DONE)
    local st, w, h = s:match("^(%w+)%s*(%d*)%s*(%d*)")
    if st == "ok" then
      local m = C.mem(cap.p)
      m.w, m.h, m.status = tonumber(w), tonumber(h), nil
      cap.p.has = true
      m.ver = (m.ver or 0) + 1
      C.save_db()
    end
    return st or "fail"
  end
  if r.time_precise() - cap.t > 12 then C.cap = nil; return "timeout" end
end

-- Number and size of all preview files, also those of plugins that are gone.
function C.previews()
  local t, bytes, i = {}, 0, 0
  r.EnumerateFiles(C.thumbs, -1)                   -- forget what was read earlier
  while true do
    local n = r.EnumerateFiles(C.thumbs, i)
    if not n then break end
    if n:lower():match("%.png$") then
      local f = io.open(C.thumbs .. "/" .. n, "rb")
      if f then bytes = bytes + (f:seek("end") or 0); f:close(); t[#t+1] = n end
    end
    i = i + 1
  end
  return t, bytes
end
-- Deletes them. Favorites, categories and everything else about the plugins stays.
function C.clear_previews()
  for _, n in ipairs((C.previews())) do os.remove(C.thumbs .. "/" .. n) end
  for _, m in pairs(C.db) do
    m.w, m.h, m.ver = nil, nil, (m.ver or 0) + 1
    if m.status == "failed" then m.status = nil end      -- a plugin that took REAPER down stays out until "Retry skipped"
  end
  C.save_db()
end

---------------------------------------------------------------- running the other scripts
function C.open_url(url)
  if C.os == "mac" then r.ExecProcess("/usr/bin/open " .. url, -1)
  elseif C.os == "win" then r.ExecProcess('cmd.exe /C start "" "' .. url .. '"', -1)
  else r.ExecProcess("/bin/sh -c 'xdg-open " .. url .. "'", -1) end
end
function C.run(script)
  local cmd = r.AddRemoveReaScript(true, 0, C.dir .. script, true)
  if cmd ~= 0 then r.Main_OnCommand(cmd, 0) end
end

---------------------------------------------------------------- drawing kit
local G = {}
C.G = G
G.S = 1
G.font = C.os == "mac" and "Helvetica Neue" or C.os == "win" and "Segoe UI" or "Arial"
function G.setup()
  G.S = (gfx.ext_retina and gfx.ext_retina > 1) and gfx.ext_retina or 1
  -- macOS counts windows in points. Windows and Linux count pixels, so the window has to grow with the display scale
  local o = G.opened
  if o and C.os ~= "mac" then
    local vx, vy, vw, vh = G.viewport()
    G.S = math.max(1, math.min(G.S, (vw - 20) / o.w, (vh - 60) / o.h))
    if not o.done and G.S > 1 then
      local w, h = math.floor(o.w * G.S + .5), math.floor(o.h * G.S + .5)
      gfx.init("", w, h, 0, o.x or math.floor(vx + (vw - w)/2), o.y or math.floor(vy + (vh - h)/2))
    end
    o.done = true
  end
  local function f(i, sz, fl) gfx.setfont(i, G.font, math.floor(sz * G.S + .5), fl and string.byte(fl) or 0) end
  f(1, 12); f(2, 13, "b"); f(3, 11); f(4, 17); f(5, 20, "b"); f(6, 15, "b"); f(7, 30, "b"); f(8, 16); f(9, 25); f(10, 14)
end
function G.col(c, a, k) k = k or 1; gfx.set(c[1]*k, c[2]*k, c[3]*k, a or 1, 0) end
function G.gray(v, a) gfx.set(v, v, v*1.04, a or 1, 0) end
function G.rrect(x, y, w, h, rad)
  x, y, w, h, rad = math.floor(x), math.floor(y), math.floor(w), math.floor(h), math.floor(rad)
  if rad < 2 or w < 2*rad or h < 2*rad then gfx.rect(x, y, w, h, 1) return end
  -- opaque only: the pieces overlap
  gfx.rect(x + rad, y, w - 2*rad, h, 1)
  gfx.rect(x, y + rad, rad, h - 2*rad, 1)
  gfx.rect(x + w - rad, y + rad, rad, h - 2*rad, 1)
  gfx.circle(x + rad, y + rad, rad, 1, 1)
  gfx.circle(x + w - rad - 1, y + rad, rad, 1, 1)
  gfx.circle(x + rad, y + h - rad - 1, rad, 1, 1)
  gfx.circle(x + w - rad - 1, y + h - rad - 1, rad, 1, 1)
end
local fitc = {}
function G.fit(font, s, w)
  gfx.setfont(font)
  local key = font .. "|" .. math.floor(w) .. "|" .. s
  if fitc[key] then return fitc[key] end
  local out = s
  if gfx.measurestr(s) > w then
    local cut = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do cut[#cut+1] = ch end
    local n = #cut
    while n > 0 do
      n = n - 1
      out = table.concat(cut, "", 1, n):gsub("%s+$", "") .. "…"
      if gfx.measurestr(out) <= w then break end
    end
  end
  fitc[key] = out
  return out
end
-- flags: 1 centre, 2 right, 4 vertical centre
function G.text(font, s, x, y, w, h, flags)
  s = G.fit(font, s, w)
  gfx.x, gfx.y = math.floor(x), math.floor(y)
  gfx.drawstr(s, flags or 0, math.floor(x + w), math.floor(y + h))
end
function G.viewport()
  local mx, my = r.GetMousePosition()
  local l, t, rr, b = r.my_getViewport(0, 0, 0, 0, mx, my, mx + 1, my + 1, true)
  if t > b then t, b = b, t end
  return l, t, rr - l, b - t
end
function G.open(title, w, h)
  local vx, vy, vw, vh = G.viewport()
  if vw < 200 then vx, vy, vw, vh = 0, 0, 1440, 900 end
  w, h = math.min(w, vw - 20), math.min(h, vh - 60)
  gfx.ext_retina = 1
  G.opened = { w = w, h = h }
  gfx.init(title, w, h, 0, math.floor(vx + (vw - w)/2), math.floor(vy + (vh - h)/2))
end
function G.move(x, y)
  local o = G.opened
  o.x, o.y = x, y
  gfx.init("", o.w, o.h, 0, x, y)
end
C.BG = .115

return C
