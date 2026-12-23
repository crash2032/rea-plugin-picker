-- @noindex
-- Plugin Picker: shared code (plugin catalogue, automatic categories, previews, settings)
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
C.order = { "Instruments","EQ","Analog EQ","Compressor","Multiband","Limiter","Clipper","Transient Shaper","Gate","De-Esser","Channel Strip","Preamp",
  "Saturation","Tape","Lo-Fi","Distortion","Amp Sim","Enhancer","Spectral","Mastering","Drum Processing","Vocal","Pitch",
  "Delay","Reverb","Modulation","Filter","Stereo","Spatial","Creative FX","Multi-FX","Metering","Utility","Other" }
C.rank = {}
for i, c in ipairs(C.order) do C.rank[c] = i end
C.instcat = { Instruments = true }
-- finer kinds, known to REAPER's own tags and to knowledge.lua: shown as one category, still found by typing "synth" or "drum"
local KIND = { Synth = true, Instrument = true, ["Drum Instrument"] = true }

C.color = {
  ["EQ"]={.35,.62,.95}, ["Analog EQ"]={.28,.50,.80}, ["Compressor"]={.93,.60,.25}, ["Multiband"]={.86,.52,.32}, ["Limiter"]={.90,.42,.30},
  ["Clipper"]={.88,.33,.33}, ["Transient Shaper"]={.92,.70,.35}, ["Gate"]={.70,.58,.42}, ["De-Esser"]={.80,.62,.55}, ["Channel Strip"]={.50,.66,.78},
  ["Preamp"]={.76,.50,.38}, ["Saturation"]={.95,.48,.20}, ["Tape"]={.72,.44,.28}, ["Lo-Fi"]={.62,.52,.44}, ["Distortion"]={.85,.25,.22},
  ["Amp Sim"]={.66,.30,.26}, ["Enhancer"]={.95,.80,.35}, ["Spectral"]={.40,.78,.86}, ["Mastering"]={.84,.74,.48}, ["Drum Processing"]={.80,.45,.50},
  ["Vocal"]={.92,.50,.66}, ["Pitch"]={.80,.45,.82}, ["Delay"]={.45,.75,.55}, ["Reverb"]={.35,.68,.66}, ["Modulation"]={.62,.52,.92},
  ["Filter"]={.55,.72,.35}, ["Stereo"]={.48,.58,.90}, ["Spatial"]={.42,.52,.76}, ["Creative FX"]={.86,.42,.78}, ["Multi-FX"]={.60,.62,.70},
  ["Metering"]={.45,.72,.45}, ["Utility"]={.52,.56,.60}, ["Other"]={.45,.47,.50}, ["Instruments"]={.45,.68,.88},
}

-- Rules on the plugin name, most specific first. Every phrase is matched on word starts.
local NAME_RULES = {
  { "De-Esser", "de ess","deess","sibilan","esser" },
  { "Channel Strip", "channel strip","channelstrip","console strip","strip","omni channel","bx console","console n","console e","console g","british channel","voxbox" },
  { "Multiband", "multiband","multi band","mbcomp","mb comp","linmb" },
  { "Transient Shaper", "transient","attacker" },
  { "Clipper", "clip" },
  { "Limiter", "limit","maximizer","brickwall","l1 ","l2 ","l3 " },
  { "Delay", "delay","echo" },
  { "Compressor", "compressor","comp " },
  { "Preamp", "preamp","pre amp","pre ","610" },
  { "Tape", "tape","reel","atr 102","a800","j37","cassette" },
  { "Lo-Fi", "lo fi","lofi","bitcrush","vinyl","retro radio","crusher","decimat" },
  { "Amp Sim", "amp ","amps","amplifier","cabinet","cab ","neural amp","nam ","guitar rig","amplitube","plexi","marshall","svt","bass amp" },
  { "Saturation", "satur","tube","warm","harmonic","heat","exciter tape" },
  { "Distortion", "distort","overdrive","fuzz","drive","decapitator","trash" },
  { "Analog EQ", "pultec","eqp","massive passive","meq","hlf","veq","1073","tilt eq","passive eq" },
  { "Spectral", "soothe","resonan","spectral" },
  { "Metering", "meter","analyz","analys","scope","lufs","loudness","spectrum","insight","tonal balance" },
  { "Stereo", "imager","stereo","width","wide","widen","mid side","double track" },
  { "EQ", "eq ","equaliz","dynamic eq" },
  { "Mastering", "ozone","mastering","master " },
  { "Compressor", "comp ","compress","1176","la 2a","la2a","la 3a","la3a","opto","vca","fet","leveler","leveling","bus comp","glue","dynamics","fairchild","175 b","176" },
  { "Gate", "gate","expander" },
  { "Reverb", "verb","reverb","plate","hall ","room","chamber","shimmer","spring" },
  { "Pitch", "pitch","tune","harmoni","formant","autotune","octav" },
  { "Vocal", "vocal","vox","voice" },
  { "Modulation", "chorus","flang","phaser","phase ","tremolo","vibrato","rotary","ensemble","modulat","leslie" },
  { "Filter", "filter","wah" },
  { "Spatial", "nx ","spatial","ambison","binaural","surround","atmos","panner","dearvr","sound stage","soundstage" },
  { "Enhancer", "enhanc","excit","inflator","maxx bass","bass boost" },
  { "Drum Processing", "drum","kick","snare" },
  { "Creative FX", "granular","glitch","stutter","freeze","chop" },
  { "Utility", "utility","gain","phase","mute","monitor","test tone","link","trim" },
}
local INST_RULES = {
  { "Drum Instrument", "drum","snare","kick","battery","percussion","beat","808","909","groove agent" },
  { "Synth", "synth","moog","minimoog","serum","massive","vital","diva","surge","ju 60","juno","jupiter","prophet","oberheim","axxess","wavetable","fm","analog lab","pigments","hive","zebra","bazille","opal","polymax","anthem","oscillat" },
}
local function words(s) return " " .. s:lower():gsub("&", " "):gsub("[^%w]+", " ") .. " " end
local function match(rules, w)
  for _, rule in ipairs(rules) do
    for i = 2, #rule do if w:find(" " .. rule[i], 1, true) then return rule[1] end end
  end
end

function C.by_name(name, inst)
  local w = words(name)
  -- split CamelCase names such as "BusCompressor"
  local w2 = words((name:gsub("(%l)(%u)", "%1 %2")))
  if inst then return match(INST_RULES, w) or match(INST_RULES, w2) end
  return match(NAME_RULES, w) or match(NAME_RULES, w2)
end

-- Category from the plugin's own parameter names (collected while its preview is taken).
function C.by_params(list, inst)
  local t = words(table.concat(list, " | "))
  local function n(...) local c = 0; for _, p in ipairs({ ... }) do if t:find(" " .. p, 1, true) then c = c + 1 end end; return c end
  if inst then
    if n("kick","snare","hat","tom","overhead","crash","ride") >= 3 then return "Drum Instrument" end
    if n("osc","lfo","cutoff","waveform","wavetable","env amount","filter env") >= 3 then return "Synth" end
    return nil
  end
  local eqb  = n("band 1","band 2","band 3","band 4","low shelf","high shelf","lf freq","hf freq","lmf","hmf","low gain","high gain","mid freq")
  local dyn  = n("threshold","ratio","attack","release","knee","makeup","make up")
  local drv  = n("drive","saturation","tube","warmth","harmonics","bias","tape")
  local dly  = n("feedback","delay time","delay","ping pong","repeats","sync")
  local rev  = n("decay","pre delay","predelay","room size","diffusion","damping","reverb","early")
  local mod  = n("rate","depth","voices","lfo","phase","spread")
  if dyn >= 2 and eqb >= 3 and n("gate","expander","hpf","filter") >= 1 then return "Channel Strip" end
  if n("ceiling","true peak","out ceiling") >= 1 and n("ratio") == 0 then return "Limiter" end
  if n("clip","clipper") >= 1 and n("ratio") == 0 and eqb < 3 then return "Clipper" end
  if n("crossover","xover") >= 1 and dyn >= 2 then return "Multiband" end
  if dyn >= 3 then return "Compressor" end
  if rev >= 3 then return "Reverb" end
  if t:find(" feedback", 1, true) and t:find(" delay", 1, true) or t:find(" feedback", 1, true) and t:find(" time", 1, true) then return "Delay" end
  if n("bpm","wow","flutter") >= 2 and drv >= 1 then return "Tape" end
  if eqb >= 3 then return "EQ" end
  if n("cab","microphone","mic","amp","presence","treble","bass","gain") >= 5 then return "Amp Sim" end
  if n("pitch","semitone","formant","cents","correction") >= 2 then return "Pitch" end
  if drv >= 1 then return "Saturation" end
  if mod >= 2 then return "Modulation" end
  if n("cutoff","resonance") >= 2 then return "Filter" end
  if n("width","stereo") >= 1 then return "Stereo" end
end

-- Categories that REAPER itself writes for freshly scanned plugins.
local STOCK = { ["Dynamics"]="Compressor", ["Spatial + Panner"]="Spatial", ["Tools"]="Utility", ["Guitar"]="Amp Sim", ["Analyzer"]="Metering",
  ["Pitch Shift"]="Pitch", ["Pitch Correction"]="Pitch", ["Restoration"]="Spectral", ["Drum"]="Drum Instrument", ["Sampler"]="Instrument", ["Surround"]="Spatial",
  ["Generator"]="Utility", ["External"]="Instrument", ["Piano"]="Instrument" }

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
local DBF = { "ucat","pcat","fav","hidden","uses","last","status","w","h","ver" }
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

local known
local function categorize(p, tags)
  local m = C.db[p.uid]
  if m and m.ucat then return split(tostring(m.ucat)), "user" end
  known = known or dofile(C.dir .. "knowledge.lua")
  local base = p.ident:gsub("^.*[/\\]", "")
  local tag = tags[filekey(base)] or tags[filekey((base:gsub("{.*$", "")))]
  local t, ours, precise = tag and split(tag) or {}, {}, false
  for _, c in ipairs(t) do
    if C.rank[c] or KIND[c] then ours[#ours+1] = c; precise = precise or not GENERIC[c] end
  end
  if precise then return ours, "reaper" end        -- "De-Esser" was set by a person, "Dynamics" came with the plugin
  if known[p.base] then return split(known[p.base]), "table" end
  local c = C.by_name(p.disp, p.inst)
  if c then return { c }, "name" end
  if m and m.pcat then return { m.pcat }, "params" end
  for _, c in ipairs(t) do
    c = STOCK[c] or (C.rank[c] or KIND[c]) and c
    if c and c ~= "Other" and (not p.inst or KIND[c]) then return { c }, "reaper" end
  end
  return { p.inst and "Instrument" or "Other" }, "none"
end

function C.load_list()
  C.load_db()
  local tags, devs = read_tags()
  local cfg, byuid, list = C.cfg, {}, {}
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
        p.base, p.width = (p.disp:gsub("^UADx ", "")), 1
        if p.vendor:find("^Waves") then
          local b, w = p.disp:match("^(.*) (Mono/Stereo)$")
          if not b then b, w = p.disp:match("^(.*) (Stereo)$") end
          if not b then b, w = p.disp:match("^(.*) (Mono)$") end
          if b then
            p.width = w == "Stereo" and 3 or w == "Mono" and 1 or 2
            p.base = b
            if cfg.mono == 1 then p.disp = b end
          end
        end
        p.uid = C.san(p.disp) .. "__" .. C.san(p.vendor)
        p.base = C.san(p.base)
        local o = byuid[p.uid]
        if not o then
          list[#list+1] = p; p.pos = #list; byuid[p.uid] = p
        else
          local fr, fo = FMT_RANK[p.fmt], FMT_RANK[o.fmt]
          if fr < fo or (fr == fo and p.width > o.width) then p.pos = o.pos; list[p.pos] = p; byuid[p.uid] = p end
        end
      end
    end
  end
  for _, p in ipairs(list) do
    p.cats, p.src = categorize(p, tags)
    p.kind = table.concat(p.cats, " ")
    if p.inst and p.src ~= "user" then p.cats = { "Instruments" }
    else
      local t, seen = {}, {}
      for _, c in ipairs(p.cats) do
        if KIND[c] then c = "Instruments" end
        if not seen[c] then seen[c] = true; t[#t+1] = c end
      end
      p.cats = t
    end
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
-- nil while running; then "ok", "noperm", "nowindow", "fail" or "timeout"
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

-- Reads the plugin's parameter names and derives a category from them.
function C.analyse(p, tr, fx)
  local n = math.min(r.TrackFX_GetNumParams(tr, fx), 300)
  local t = {}
  for i = 0, n - 1 do
    local _, s = r.TrackFX_GetParamName(tr, fx, i, "")
    t[#t+1] = s or ""
  end
  local c = C.by_params(t, p.inst)
  if c then C.mem(p).pcat = c end
  return c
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
  gfx.init(title, w, h, 0, math.floor(vx + (vw - w)/2), math.floor(vy + (vh - h)/2))
end
C.BG = .115

return C
