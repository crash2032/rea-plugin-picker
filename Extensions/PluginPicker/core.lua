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
  vst3i = 1, vst2i = 0,                     -- instruments of these two formats; until they are set, vst3 and vst2 count
  mono = 1,          -- hide mono twins when a stereo version exists
  thumb = 120,       -- thumbnail width, points
  resident = 1,      -- read the previews into memory when REAPER starts
  dim = 72,          -- how dark the editor gets, percent
  names = 0,         -- plugin names under the thumbnails
  crop = C.os == "mac" and 54 or 27,        -- points cut from the top of a captured window (on macOS it includes the title bar)
  catmode = 0,                              -- categories to show in the picker: 0 all, 1 without the ones switched off
  instcats = 0,                             -- 1: the picker shows the categories of instruments in place of "Instruments"
  instmode = 0,                             -- the same as catmode, for the categories of instruments
  folders = 0,                              -- 1: the folders of REAPER's FX browser are categories too
  dircolor = 0,                             -- the names of folders in the picker: 0 white like the categories, or one of C.COLORS
  showall = 1,                              -- "All" among the categories
  switch = 1,                               -- a button in the picker that switches between folders and categories
  native = 1,                               -- with folders: 0 leaves out REAPER's own categories
  midiin = 1,                               -- an instrument added to a track: 0 leaves its input, 1 all MIDI inputs, 2 also arms it, 3 arms it whenever it is selected
  notrack = 0,                              -- effect, no track selected: 0 does nothing, 1 adds a new track
  notrackinst = 0,                          -- the same for an instrument; until it is set, notrack counts
  fxslots = 0,                              -- 1: FX buttons and empty slots of the track panels and the mixer open the picker
  fxbutton = 1,                             -- FX windows: 0 no button, 1 a Picker button after Remove, 2 the Add button opens the picker
  closeadd = 1, openfx = 1, blur = 1, autocap = 1,
  delay = 15,        -- tenths of a second before a preview is taken
}
C.COLORS = { "82b4ff", "7fdc9c", "ffd766", "ffae5e", "ff8fb6", "c3a5ff" }
C.COLOR_NAMES = { "White", "Blue", "Green", "Yellow", "Orange", "Pink", "Purple" }
C.cfg = {}
function C.load_cfg()
  for k, d in pairs(C.defaults) do C.cfg[k] = tonumber(r.GetExtState("PluginPicker", k)) or d end
  if r.GetExtState("PluginPicker", "notrackinst") == "" then C.cfg.notrackinst = C.cfg.notrack end      -- one setting up to 1.5.3
  for _, k in ipairs({ "vst3", "vst2" }) do      -- the same up to 1.7.0
    if r.GetExtState("PluginPicker", k .. "i") == "" then C.cfg[k .. "i"] = C.cfg[k] end
  end
end
function C.new_track(p) return C.cfg[p.inst and "notrackinst" or "notrack"] == 1 end      -- with no track selected
function C.set(k, v)
  C.cfg[k] = v
  r.SetExtState("PluginPicker", k, tostring(v), true)
end
C.load_cfg()
-- The category the picker opens with: "all", "fav", "recent" or the name of one.
function C.home() local s = r.GetExtState("PluginPicker", "home"); return s ~= "" and s or "all" end
function C.set_home(s) r.SetExtState("PluginPicker", "home", s, true) end
-- The font of the picker and of its windows: a family of the system, "" for the usual one.
function C.font() return r.GetExtState("PluginPicker", "font") end
function C.set_font(s) r.SetExtState("PluginPicker", "font", s, true) end
-- Categories switched off in Settings. Stored this way round, so a new category in REAPER shows up by itself.
-- inst: the ones of instruments, which have a list of their own.
function C.hidden_cats(inst)
  local t = {}
  for c in r.GetExtState("PluginPicker", inst and "insthide" or "cathide"):gmatch("[^|]+") do t[c] = true end
  return t
end
function C.set_hidden_cats(t, inst)
  local l = {}
  for c in pairs(t) do l[#l+1] = c end
  table.sort(l)
  r.SetExtState("PluginPicker", inst and "insthide" or "cathide", table.concat(l, "|"), true)
end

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
-- It is "All Instruments" while the user has a folder called "Instruments" (see C.load_list).
C.INST, C.OTHER = "Instruments", "Other"
-- Long work in small parts, so that the picker on screen keeps moving: step(.008) works for about 8 ms, step() to the end. True: done.
local till
local function breathe() if till and r.time_precise() > till and coroutine.isyieldable() then coroutine.yield() end end
function C.slowly(fn)
  local co = coroutine.create(fn)
  return function(s)
    repeat
      till = s and r.time_precise() + s
      local ok, err = coroutine.resume(co)
      till = nil
      if not ok then error(err, 0) end
    until s or coroutine.status(co) == "dead"
    return coroutine.status(co) == "dead"
  end
end
function C.just_inst(c) c = C.lower(c); return c == "instruments" or c == "instrument" end      -- says no more than "Instruments" does
local function abc(a, b)
  local x, y = C.lower(a), C.lower(b)
  if x ~= y then return x < y end
  return a < b
end
-- The order of the categories, made in Manage: "" from A to Z, "|desc" from Z to A, or their names one after the other.
-- A name that is not among them (a new category) comes after the one before it in the alphabet.
-- Folders come before the categories, in the order they have in REAPER. C.dirs: name -> place.
local names, rank, near
C.dirs = {}
function C.use_order(s)
  C.order, names, rank, near = s, {}, nil, {}
  if s == "" or s == "|desc" then return end
  rank = {}
  for c in s:gmatch("[^|]+") do if not rank[c] then names[#names+1] = c; rank[c] = #names end end
end
function C.load_order() C.use_order(r.GetExtState("PluginPicker", "catorder")) end
function C.set_order(s) r.SetExtState("PluginPicker", "catorder", s, true); C.use_order(s) end
function C.own_order() return rank ~= nil end
C.load_order()
local function place(c)
  if rank[c] then return rank[c], 0 end
  if not near[c] then
    local best
    for _, k in ipairs(names) do if abc(k, c) and (not best or abc(best, k)) then best = k end end
    near[c] = best and rank[best] or 0
  end
  return near[c], 1
end
function C.before(a, b)                            -- "Other" is last, always
  if (a == C.OTHER) ~= (b == C.OTHER) then return b == C.OTHER end
  local f, g = not (rank and rank[a]) and C.dirs[a], not (rank and rank[b]) and C.dirs[b]
  if f or g then return f and (not g or f < g) or false end
  if rank then
    local i, k = place(a)
    local j, l = place(b)
    if i ~= j then return i < j end
    if k ~= l then return k < l end
  elseif C.order == "|desc" then return abc(b, a) end
  return abc(a, b)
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


---------------------------------------------------------------- per-plugin memory
C.db = {}
local DBF = { "ucat","unused","fav","hidden","uses","last","status","w","h","ver","pic","icat" }      -- pic: 1 for a picture chosen by the user, icat: ucat of an instrument while instruments have categories
function C.load_db()
  C.db = {}
  for line in (C.read(C.data .. "/plugins.tsv") or ""):gmatch("[^\n]+") do
    breathe()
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
  local vendor, x86 = "", false
  while true do
    local a, par = rest:match("^(.-)%s*(%b())%s*$")
    if not a or a == "" then break end
    par = par:sub(2, -2)
    rest = a
    if par:lower():match("^x86") and par ~= "x86_64" or par:lower():match("bridged") then x86 = true      -- 32 bit, or in a process of its own
    elseif not (par:match("^%d+%s*ch$") or par:match("^%d+%s*out$") or par:match("^%d+%->%d+ch$") or par == "mono" or par == "x86_64" or par == "arm64") then
      vendor = par; break
    end
  end
  return { name = name, ident = ident, fmt = fmt, inst = inst, disp = rest, title = rest, vendor = vendor, x86 = x86 }
end

-- REAPER keeps listing plugins from its cache after their files are deleted, so the file itself is checked.
-- VST3 and CLAP plugins are folders on macOS; opening one for reading works for files and folders alike.
-- The extension asks the system about the file without opening it: on Windows opening a plugin for the first time
-- makes the virus scanner read all of it, which adds up to minutes with a big collection.
local function on_disk(p)
  if p.fmt == "au" or p.fmt == "js" then return true end
  local path = p.ident:gsub("[<{][^/\\]*$", "")
  if not (path:match("^/") or path:match("^%a:[/\\]")) then return true end      -- no full path: nothing to check
  if r.PluginPicker_Exists then return r.PluginPicker_Exists(path) end
  local f, _, code = io.open(path, "r")
  if f then f:close(); return true end
  return C.os == "win" and code ~= 2 and code ~= 3 -- Windows refuses to open folders, which is not the same as "not found"
end

-- The name under which REAPER files a plugin in reaper-fxtags.ini: the file name, for AU "Maker: Name".
local function tagname(p) return p.fmt == "au" and p.ident or (p.ident:gsub("^.*[/\\]", "")) end
local function tagnames(p)                         -- as listed, and without the id that REAPER adds to some file names
  local n = tagname(p)
  return n, (n:gsub("{.*$", ""))
end
local function tag_of(p, tags)
  local a, b = tagnames(p)
  return tags[filekey(a)] or tags[filekey(b)]
end
local function categorize(p)                       -- without folders and without Other
  local m = C.db[p.uid]
  if p.inst and C.cfg.instcats == 1 then
    local own = m and (m.icat or m.ucat) or not (C.cfg.folders == 1 and C.cfg.native == 0) and p.tag or ""
    local t = { C.INST }
    for _, c in ipairs(split(tostring(own))) do if not C.just_inst(c) then t[#t+1] = c end end
    return t
  end
  if m and m.ucat then
    local t = split(tostring(m.ucat))
    for i, c in ipairs(t) do if p.inst and c == "Instruments" then t[i] = C.INST end end
    return t
  end
  if p.inst then return { C.INST } end
  if C.cfg.folders == 1 and C.cfg.native == 0 then return {} end
  return split(p.tag or "")
end

-- A category chosen in the picker alone. c: "A|B", or nil for the one REAPER has.
function C.set_cat(p, c)
  if c == C.INST then c = "Instruments" end
  if not c then p.mem.ucat, p.mem.icat = nil, nil
  elseif p.inst and C.cfg.instcats == 1 then p.mem.icat = c else p.mem.ucat = c end
end

-- A click on a category in the menu of a plugin: puts it in, or takes it out. The others stay.
function C.toggle_cat(p, c)
  if c == C.INST or c == C.OTHER then C.set_cat(p, c) return end
  local t, had = {}, false
  for _, k in ipairs(p.own) do
    if k == c then had = true elseif k ~= C.INST and k ~= C.OTHER then t[#t+1] = k end
  end
  if not had then t[#t+1] = c end
  C.set_cat(p, #t > 0 and table.concat(t, "|") or p.inst and C.INST or C.OTHER)
end

---------------------------------------------------------------- folders of REAPER's FX browser
-- A smart folder holds a search instead of plugins. The rules are REAPER's (WDL/has_strings.h): words that all have to be
-- there, AND, OR, NOT, ( groups ), "quotes", ^start and end$.
local function tokens(s)
  local t, i = {}, 1
  while true do
    i = s:find("%S", i)
    if not i then return t end
    local q = s:sub(i, i)
    if q == '"' or q == "'" or q == "`" then
      local e = s:find(q, i + 1, true) or #s + 1
      t[#t+1] = { C.lower(s:sub(i + 1, e - 1)), quoted = true }; i = e + 1
    else
      local e = s:find("%s", i) or #s + 1
      local w = s:sub(i, e - 1)
      if w == "AND" or w == "OR" or w == "NOT" or w == "(" or w == ")" then t[#t+1] = { w, op = w } else t[#t+1] = { C.lower(w) } end
      i = e
    end
  end
end
local function apart(c) return c == "" or c:match("^[%z\1-\127]$") and not c:match("%w") end    -- not part of a word
local function contains(name, tok)
  local n, left, right = tok[1], 0, 0              -- 1: only at the start or end of the name, 2: of a word
  if #n > 1 then
    local c = n:sub(1, 1)
    if c == " " then n = n:sub(2); if n:sub(1, 1) ~= " " then left = 2 end elseif c == "^" then n = n:sub(2); left = 1 end
  end
  if #n > 1 then
    local c = n:sub(-1)
    if c == " " then n = n:sub(1, -2); if n:sub(-1) ~= " " then right = 2 end elseif c == "$" then n = n:sub(1, -2); right = 1 end
  end
  if tok.quoted and left == 0 and right == 0 and not n:find("[ \t]") then
    if not apart(n:sub(1, 1)) then left = 2 end
    if not apart(n:sub(-1)) then right = 2 end
  end
  local i = 1
  while true do
    local a, b = name:find(n, i, true)
    if not a then return false end
    if (left == 0 or a == 1 or left == 2 and apart(name:sub(a - 1, a - 1)))
      and (right == 0 or b == #name or right == 2 and apart(name:sub(b + 1, b + 1))) then return true end
    i = a + 1
  end
end
local function smart(toks, name)
  name = C.lower(name)
  local i = 1
  local function group(deep)                        -- terms joined by OR, up to a closing bracket
    local any, all, inv, seen = false, true, false, false
    while i <= #toks do
      local t = toks[i]
      i = i + 1
      if t.op == ")" and deep then break
      elseif t.op == "OR" then any = any or seen and all; all, inv, seen = true, false, false
      elseif t.op == "NOT" then inv = not inv
      elseif t.op ~= "AND" and t[1] ~= "" then
        local ok
        if t.op == "(" then ok = group(true) else ok = contains(name, t) end
        if inv then ok = not ok end
        all, inv, seen = all and ok, false, true
      end
    end
    return any or all
  end
  return group(false)
end
C.smart = function(filter, name) return smart(tokens(filter), name) end

local function slashes(s) return (C.lower(s):gsub("\\", "/")) end
local function base(s) return (slashes(s):gsub("^.*/", ""):gsub("{.*$", "")) end
-- { name=, at={ plugin = true }, file={ file name = true } or find=words }
local function read_folders()
  local sec, cur = {}, nil
  for line in (C.read(C.res .. "/reaper-fxfolders.ini") or ""):gmatch("[^\r\n]+") do
    local h = line:match("^%[(.-)%]$")
    if h then cur = {}; sec[h:lower()] = cur
    elseif cur then
      local k, v = line:match("^([^=]+)=(.*)$")
      if k then cur[k:lower()] = v end
    end
  end
  local out, top = {}, sec.folders or {}
  for i = 0, (tonumber(top.nbfolders) or 0) - 1 do
    local f, name = sec["folder" .. (top["id" .. i] or i)], top["name" .. i]
    name = name and name:gsub("|", "/"):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "") or ""
    if f and name ~= "" then
      local n, e = tonumber(f.nb) or 0, { name = name, at = {}, file = {} }
      if n == 1 and f.type0 == "1048576" then e.find = tokens(f.item0 or "")
      else
        for k = 0, n - 1 do
          local it, ty = f["item" .. k], f["type" .. k]
          if it and ty ~= "1048576" and ty ~= "1000" then      -- 1000: an FX chain
            e.at[slashes(it)] = true
            if ty == "3" then e.file[base(it)] = true end      -- the same plugin in another place, after moving it
          end
        end
      end
      if not e.find or #e.find > 0 then out[#out+1] = e end
    end
  end
  return out
end
-- The button at the bottom right of the picker: what it switches to, or "" when there is nothing to switch
function C.switch_label()
  if C.cfg.switch ~= 1 or #read_folders() == 0 then return "" end
  return C.cfg.folders == 1 and C.cfg.native == 0 and "Show Categories" or "Show Folders"
end
function C.switch_source()
  local folders = C.cfg.folders == 1 and C.cfg.native == 0 and 0 or 1
  C.set("folders", folders); C.set("native", 1 - folders)
end
local function in_folder(f, p)
  if f.find then return smart(f.find, p.name) end
  if not p.path then p.path, p.file = slashes(p.ident), p.fmt:match("^vst") and base(p.ident) end
  return f.at[p.path] or p.file and f.file[p.file]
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

-- Has REAPER built its plugin list since it was started? The first look at it takes REAPER a while.
function C.cold() return r.GetExtState("PluginPicker", "listed") ~= "1" end

-- Every plugin REAPER lists that passes the test, with its category in REAPER and the key of its group:
-- formats of one plugin, and its mono and stereo versions, belong together.
local function collect(wanted)
  local tags, devs = read_tags()
  local found, plain = {}, {}
  local folders, put = C.cfg.folders == 1 and read_folders() or {}, {}      -- put: key of a plugin -> its folders
  local i = 0
  while true do
    local ok, name, ident = r.EnumInstalledFX(i)
    if not ok then break end
    breathe()
    i = i + 1
    local p = C.parse(name, ident or "")
    if p then
      if p.vendor == "" then p.vendor = devs[filekey((tagname(p)))] or "" end
      p.stock = p.vendor == "Cockos" or p.vendor == "Apple" or (p.fmt == "js" and p.vendor == "")
      p.key = C.san(p.disp) .. "__" .. C.san(p.vendor)
      for k, f in ipairs(folders) do                -- in a folder in one format: belongs there in every format
        if in_folder(f, p) then
          put[p.key] = put[p.key] or {}; put[p.key][k] = true
          p.hand = p.hand or not f.find             -- put there by hand: shown even when its format is off
        end
      end
      if (p.hand or wanted(p)) and on_disk(p) then
        p.tag = tag_of(p, tags)
        found[#found+1] = p; plain[p.key] = true
      end
    end
  end
  r.SetExtState("PluginPicker", "listed", "1", false)
  for _, p in ipairs(found) do
    p.uid, p.width, p.put = p.key, 2, put[p.key]
    local b, width
    if C.cfg.mono == 1 then b, width = channels(p.disp) end
    if b then
      local key = C.san(b) .. "__" .. C.san(p.vendor)
      -- next to a plain "Name", only "Name Mono" is a copy of it
      if not plain[key] or width == 1 then p.uid, p.width, p.disp = key, width, b end
    end
  end
  return found, folders
end

function C.load_list()
  C.load_db()
  C.load_order()
  local cfg, byuid, list = C.cfg, {}, {}
  local found, folders = collect(function(p) return (p.inst and cfg[p.fmt .. "i"] or cfg[p.fmt]) == 1 and (not p.stock or cfg.stock == 1) end)
  C.INST, C.dirs = "Instruments", {}
  for _, f in ipairs(folders) do if C.lower(f.name) == "instruments" then C.INST = "All Instruments" end end
  local put = {}                                    -- folders of all versions of a plugin together
  for _, p in ipairs(found) do
    for k in pairs(p.put or {}) do put[p.uid] = put[p.uid] or {}; put[p.uid][k] = true end
    local o = byuid[p.uid]
    if not o then
      list[#list+1] = p; p.pos = #list; byuid[p.uid] = p
    else
      local mp, mo, fr, fo = p.width == 1, o.width == 1, FMT_RANK[p.fmt], FMT_RANK[o.fmt]
      local better
      if mp ~= mo then better = mo elseif fr ~= fo then better = fr < fo elseif p.x86 ~= o.x86 then better = o.x86 else better = p.width > o.width end
      if better then p.pos = o.pos; list[p.pos] = p; byuid[p.uid] = p; p.tag = p.tag or o.tag else o.tag = o.tag or p.tag end
    end
  end
  local spelled = { [C.lower(C.INST)] = C.INST, [C.lower(C.OTHER)] = C.OTHER }
  local sorted = false                             -- instruments have categories, and at least one of them is in one
  for _, p in ipairs(list) do
    p.own = categorize(p)
    if p.inst and cfg.instcats == 1 and p.own[2] then sorted = true end
    for _, c in ipairs(p.own) do spelled[C.lower(c)] = spelled[C.lower(c)] or c end
  end
  for i, f in ipairs(folders) do                    -- a folder and a category of the same name are one
    local k = C.lower(f.name)
    spelled[k] = spelled[k] or f.name; f.name = spelled[k]
    C.dirs[f.name] = C.dirs[f.name] or i
  end
  for _, p in ipairs(list) do
    breathe()
    local t = { table.unpack(p.own) }
    p.dirs = {}
    for k, f in ipairs(folders) do if put[p.uid] and put[p.uid][k] then t[#t+1] = f.name; p.dirs[f.name] = true end end
    p.cats = split(table.concat(t, "|"))
    if sorted and p.inst and not p.cats[2] then p.cats[2] = C.OTHER end
    if #p.cats == 0 then p.cats = { C.OTHER } end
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
-- Whose category c is for this plugin: true, the instruments' (Settings > Instrument Categories), or that of effects and folders (Settings > FX Categories)
function C.of_inst(p, c)
  return p.inst and (c == C.INST or C.cfg.instcats == 1 and not p.dirs[c])
end
-- The categories of the picker: { inst =, fx =: the ones it shows, allinst =, allfx =: what a right-click offers,
-- n =: category -> how many instruments and other plugins show it, missing =: plugins without a picture, off =, ioff = }
function C.shown_cats(list)
  local offer, inst, fx, all, allinst, missing = {}, {}, {}, {}, {}, 0
  local off, ioff = C.cfg.catmode == 1 and C.hidden_cats() or {}, C.cfg.instmode == 1 and C.hidden_cats(true) or {}
  local n = {}                                     -- category -> how many instruments and other plugins show it
  local whole = true                               -- "Instruments" is there: until instruments have categories of their own
  for _, p in ipairs(list) do
    for _, c in ipairs(p.own) do                   -- what a right-click offers: not the folders, REAPER keeps those
      local i = C.cfg.instcats == 1 and p.inst
      local k = (i and "i " or "f ") .. c
      if c ~= C.INST and not offer[k] then offer[k] = true; local l = i and allinst or all; l[#l+1] = c end
    end
    for _, c in ipairs(p.cats) do
      local i = C.of_inst(p, c)
      if i and c ~= C.INST then whole = false end
      if p.mem.hidden ~= 1 and (c == C.INST or not (i and ioff or off)[c]) then
        n[c] = n[c] or { 0, 0 }
        n[c][i and 1 or 2] = n[c][i and 1 or 2] + 1
      end
    end
    if p.mem.hidden ~= 1 and not p.has and p.mem.status ~= "failed" and p.mem.status ~= "crashed" then missing = missing + 1 end
  end
  if not offer["f " .. C.OTHER] then all[#all+1] = C.OTHER end
  if whole then allinst = { C.INST } elseif not offer["i " .. C.OTHER] then allinst[#allinst+1] = C.OTHER end
  for c, k in pairs(n) do if c ~= C.INST then table.insert(k[1] > 0 and k[1] >= k[2] and inst or fx, c) end end      -- a name both have is there once
  if C.own_order() then                            -- instruments are not before the effects then, but where the user put them
    table.move(inst, 1, #inst, #fx + 1, fx)
    inst = {}
  end
  table.sort(inst, C.before); table.sort(fx, C.before); table.sort(all, C.before); table.sort(allinst, C.before)
  if whole and n[C.INST] then table.insert(inst, 1, C.INST) end
  return { inst = inst, fx = fx, allinst = allinst, allfx = all, n = n, missing = missing, off = off, ioff = ioff }
end
-- state: how the picker opens, { filter =, offset =, query = }
local function view_text(list, target, state)
  local out = {}
  local function clean(s) return (tostring(s):gsub("[\t\r\n]", " ")) end
  local function opt(k, v) out[#out+1] = "O\t" .. k .. "\t" .. clean(v) end
  local shown = C.shown_cats(list)
  local n, off, ioff = shown.n, shown.off, shown.ioff
  for _, k in ipairs({ "thumb", "crop", "dim", "names", "blur" }) do opt(k, C.cfg[k]) end
  opt("missing", shown.missing)
  opt("target", target)
  opt("switch", C.switch_label())
  opt("font", C.font())
  opt("home", C.home())
  opt("noall", 1 - C.cfg.showall)
  local dirs = {}
  for _, l in ipairs({ shown.inst, shown.fx }) do for _, c in ipairs(l) do if C.dirs[c] then dirs[#dirs+1] = c end end end
  opt("dirs", table.concat(dirs, "|"))
  opt("dircolor", C.COLORS[C.cfg.dircolor] or "")
  for k, v in pairs(state or {}) do opt(k, v) end
  out[#out+1] = "C\tinst\t" .. clean(table.concat(shown.inst, "|"))
  out[#out+1] = "C\tfx\t" .. clean(table.concat(shown.fx, "|"))
  out[#out+1] = "C\tallinst\t" .. clean(table.concat(shown.allinst, "|"))
  out[#out+1] = "C\tallfx\t" .. clean(table.concat(shown.allfx, "|"))
  local order = {}
  for i, p in ipairs(list) do order[i] = p end
  table.sort(order, function(a, b)
    local x, y = a.cats[1], b.cats[1]
    if x ~= y then return x == C.INST or y ~= C.INST and C.before(x, y) end
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.uid < b.uid
  end)
  for _, p in ipairs(order) do
    breathe()
    local m, cats = p.mem, {}
    for _, c in ipairs(p.cats) do                  -- switched off for instruments only, or for effects only: the other kind still shows it
      if c == C.INST or not n[c] or not (C.of_inst(p, c) and ioff or off)[c] then cats[#cats+1] = c end
    end
    out[#out+1] = table.concat({ "P", p.uid, clean(p.disp), clean(p.vendor), clean(table.concat(cats, "|")), p.inst and 1 or 0, p.has and 1 or 0,
      m.w or 0, m.h or 0, m.ver or 0, m.fav or 0, m.hidden or 0, m.uses or 0, m.last or 0, p.small, p.big, clean(p.kind) }, "\t")
  end
  return table.concat(out, "\n") .. "\n"
end
function C.write_view(list, target, state) return C.write(C.VIEW, view_text(list, target, state)) end
-- Writes the file only when something in it is new, apart from how the picker was opened. True: it was.
function C.update_view(list, target)
  local function plain(s) return (s:gsub("O\t%a+\t[^\n]*\n", function(l) return (l:find("^O\tmissing") or l:find("^O\tswitch") or l:find("^O\tdirs")) and l or "" end)) end
  local new, old = view_text(list, target), C.read(C.VIEW) or ""
  if plain(new) == plain(old) then return false end
  return C.write(C.VIEW, new)
end

-- The last list with today's settings, to have something on screen while the plugins are read.
function C.write_old_view(target, state)
  local old = C.read(C.VIEW) or ""
  local head, rest, some = {}, {}, false
  local function keep(k) return old:match("O\t" .. k .. "\t[^\n]*") or "O\t" .. k .. "\t" end      -- these two come from the list
  local kept = { missing = keep("missing"), dirs = keep("dirs") }
  for l in view_text({}, target, state):gmatch("[^\n]+") do if l:sub(1, 1) == "O" then head[#head+1] = kept[l:match("^O\t(%a+)")] or l end end
  for l in old:gmatch("[^\n]+") do if l:sub(1, 1) ~= "O" then rest[#rest+1] = l; some = some or l:sub(1, 1) == "P" end end
  if not some then C.write_view({}, target, state) return false end
  C.write(C.VIEW, table.concat(head, "\n") .. "\n" .. table.concat(rest, "\n") .. "\n")
  return true
end

---------------------------------------------------------------- REAPER's own categories (reaper-fxtags.ini)
C.TAGS = C.res .. "/reaper-fxtags.ini"
-- Every installed plugin, one entry for all of its formats: { name, vendor, uid, fmts, cats, members }
function C.catalogue()
  C.load_db()
  local by, out = {}, {}
  for _, p in ipairs(collect(function() return true end)) do
    local g = by[p.uid]
    if not g then
      g = { name = p.disp, vendor = p.vendor, uid = p.uid, inst = p.inst, members = {}, rank = 99, wide = 0 }
      by[p.uid] = g; out[#out+1] = g
    end
    g.members[#g.members+1] = p
    local rank = p.tag and FMT_RANK[p.fmt] or 50
    if rank < g.rank or rank == g.rank and p.width > g.wide then g.rank, g.wide, g.tag = rank, p.width, p.tag end
  end
  for _, g in ipairs(out) do
    g.cats = split(g.tag or "")
    g.lname = C.lower(g.name)
    g.search = C.lower(g.name .. " " .. g.vendor)
  end
  table.sort(out, function(a, b) if a.lname ~= b.lname then return a.lname < b.lname end; return a.uid < b.uid end)
  return out
end

-- Names as REAPER wrote them into its plugin caches: it replaces some characters of a file name there.
local function cached_names()
  local t, i = {}, 0
  r.EnumerateFiles(C.res, -1)
  while true do
    local n = r.EnumerateFiles(C.res, i)
    if not n then return t end
    if n:match("^reaper%-vstplugins.*%.ini$") then
      for line in (C.read(C.res .. "/" .. n) or ""):gmatch("[^\r\n]+") do
        local k = line:match("^([^%[=][^=]*)=")
        if k then t[filekey(k)] = k end
      end
    end
    i = i + 1
  end
end

-- Writes categories into REAPER's file. groups: entries of C.catalogue() with new cats.
-- ops: { old, new or false }, renamed and deleted categories, for plugins that are not installed at the moment.
-- Everything else in the file stays as it is. Returns true, or nil and a message.
function C.save_tags(groups, ops)
  local old = C.read(C.TAGS) or ""
  local nl = old:find("\r\n", 1, true) and "\r\n" or "\n"
  if old ~= "" then
    local first = C.data .. "/reaper-fxtags-first.ini"
    if not C.exists(first) then C.write(first, old) end
    if not C.write(C.data .. "/reaper-fxtags-backup.ini", old) then return nil, "Could not write a backup. Nothing was changed." end
  end
  local names, want, order = cached_names(), {}, {}
  for _, g in ipairs(groups) do
    local v = table.concat(g.cats, "|")
    for _, p in ipairs(g.members) do
      local a, b = tagnames(p)
      local w = { a = filekey(a), b = filekey(b), v = v }
      w.key = names[w.a] or names[w.b] or (p.fmt:match("^vst") and (b:gsub("[^%w%._<\128-\255]", "_")) or b)
      order[#order+1] = w; want[w.a] = w; want[w.b] = want[w.b] or w
    end
  end
  local function other(v)
    local t, seen = split(v), {}
    for _, op in ipairs(ops or {}) do
      local n = {}
      for _, c in ipairs(t) do if c ~= op[1] then n[#n+1] = c elseif op[2] then n[#n+1] = op[2] end end
      t = n
    end
    local n = {}
    for _, c in ipairs(t) do if not seen[c] then seen[c] = true; n[#n+1] = c end end
    return table.concat(n, "|")
  end
  local out, sec, at = {}, nil, nil
  for line in (old:gsub("\r\n", "\n") .. (old == "" and "" or "\n")):gmatch("([^\n]*)\n") do
    local s = line:match("^%[(.-)%]")
    if s then sec = s end
    if sec == "category" and not s then
      local k, v = line:match("^(.*)=(.-)$")
      if k then
        local w = want[filekey(k)]
        if w then w.done = true; line = k .. "=" .. w.v
        elseif ops and #ops > 0 then line = k .. "=" .. other(v) end
      end
    end
    out[#out+1] = line
    if sec == "category" and line ~= "" then at = #out end
  end
  while out[#out] == "" do out[#out] = nil end
  if not at then table.insert(out, 1, "[category]"); at = 1 end
  local new, had = {}, {}
  for _, w in ipairs(order) do
    if not w.done and w.v ~= "" and not had[w.key] then had[w.key] = true; new[#new+1] = w.key .. "=" .. w.v end
  end
  table.move(out, at + 1, #out, at + 1 + #new)
  table.move(new, 1, #new, at + 1, out)
  if not C.write(C.TAGS, table.concat(out, nl) .. nl) then return nil, "REAPER's file reaper-fxtags.ini could not be written." end
  for _, g in ipairs(groups) do                    -- a category set in the picker alone would hide the new one
    for _, u in ipairs({ g.uid, g.members[1].key }) do if C.db[u] then C.db[u].ucat, C.db[u].icat = nil, nil end end
    for _, p in ipairs(g.members) do if C.db[p.key] then C.db[p.key].ucat, C.db[p.key].icat = nil, nil end end
  end
  C.save_db()
  return true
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

-- REAPER finds a plugin by its name in the list. Where it does not (renamed, 32-bit and bridged ones), other names are tried.
-- Those are less exact, so what they add is compared with the file that was asked for.
local PREFIX = { vst3 = "VST3:", clap = "CLAP:", vst2 = "VST2:" }
local function same_file(want, got)
  want, got = slashes(want):gsub("^.*/", ""), slashes(got):gsub("^.*/", "")
  local id = want:match("<(%d+)")                  -- one of several plugins in one file
  return want:gsub("[<{].*$", "") == got:gsub("[<{].*$", "") and (not id or got:find("<" .. id, 1, true) ~= nil)
end
local function add_any(p, add, ident, remove)
  local idx = add(p.name)
  if idx < 0 and p.ident ~= "" then idx = add(p.ident) end
  if idx >= 0 or not PREFIX[p.fmt] then return idx end
  for _, n in ipairs({ PREFIX[p.fmt] .. p.title .. (p.vendor ~= "" and " (" .. p.vendor .. ")" or ""), PREFIX[p.fmt] .. p.title, (p.ident:gsub("^.*[/\\]", "")) }) do
    if n ~= "" then
      idx = add(n)
      if idx >= 0 then
        local ok, id = ident(idx)
        if ok and same_file(p.ident, id) then return idx end
        remove(idx)
      end
    end
  end
  return -1
end
local function add_fx(tr, p, pos)
  return add_any(p, function(n) return r.TrackFX_AddByName(tr, n, false, pos) end,
    function(i) return r.TrackFX_GetNamedConfigParm(tr, i, "fx_ident") end, function(i) r.TrackFX_Delete(tr, i) end)
end
C.add_fx = add_fx

-- The FX chain a window belongs to, from its title: { tr, rec, take, label }, or nil.
function C.chain(title)
  if not title or title == "" then return end
  local num, rec, slot = title:match("^spot:(%-?%d+):(%d):(%-?%d+)$")      -- a click on an FX button or an empty slot
  if num then
    local tr = num == "-1" and r.GetMasterTrack(0) or r.GetTrack(0, num - 1)
    return tr and { tr = tr, rec = rec == "1", slot = tonumber(slot), spot = true, label = C.track_label(tr) .. (rec == "1" and " (input FX)" or "") }
  end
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

-- A track that gets its first instrument listens to all MIDI inputs, like REAPER's own "Insert virtual instrument".
-- A MIDI input chosen before stays, and so does a track the user armed: it may be about to record audio.
local function midi_input(tr)
  if C.cfg.midiin == 0 or tr == r.GetMasterTrack(0) then return end
  local function get(k) return r.GetMediaTrackInfo_Value(tr, k) end
  local function set(k, v) r.SetMediaTrackInfo_Value(tr, k, v) end
  local input, armed, auto = math.floor(get("I_RECINPUT")), get("I_RECARM") > 0, get("B_AUTO_RECARM") > 0
  local midi = input >= 0 and input & 4096 ~= 0
  if armed and not auto and not midi then return end
  if not midi then set("I_RECINPUT", 4096 | 63 << 5) end      -- 63: all devices, channel 0: all channels
  if C.cfg.midiin < 2 then return end
  if not armed and (C.cfg.midiin == 2 or r.IsTrackSelected(tr)) then
    -- while "Automatic record-arm when track selected" is on, REAPER answers I_RECARM = 1 by switching it off and leaves the track unarmed
    if auto then set("B_AUTO_RECARM", 0) end
    set("I_RECARM", 1)
  end
  if auto or C.cfg.midiin == 3 then set("B_AUTO_RECARM", 1) end      -- after I_RECARM: it does not arm a track that is selected already
  if not armed or auto and get("I_RECMON") == 0 then set("I_RECMON", 1) end
end
-- Adds the plugin to one FX chain. Returns its index there, or nil and a message.
function C.insert_chain(p, d)
  if not r.ValidatePtr2(0, d.take or d.tr, d.take and "MediaItem_Take*" or "MediaTrack*") then return nil, "That FX window no longer exists" end
  local first = p.inst and d.tr and not d.rec and r.TrackFX_GetInstrument(d.tr) < 0
  local pos = first and -1000 or -1
  local on, at = d.take or d.tr, d.rec and 0x1000000 or 0
  local idx
  r.Undo_BeginBlock2(0)
  if d.take then
    idx = add_any(p, function(n) return r.TakeFX_AddByName(on, n, pos) end, function(i) return r.TakeFX_GetNamedConfigParm(on, i, "fx_ident") end, function(i) r.TakeFX_Delete(on, i) end)
  else
    idx = add_any(p, function(n) return r.TrackFX_AddByName(on, n, d.rec == true, pos) end, function(i) return r.TrackFX_GetNamedConfigParm(on, at + i, "fx_ident") end, function(i) r.TrackFX_Delete(on, at + i) end)
  end
  if first and idx >= 0 then midi_input(d.tr) end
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
-- slot: the one that was clicked. It counts while REAPER allows empty slots between plugins, otherwise a plugin goes to the next free one
function C.insert(p, tracks, newtrack, slot)
  if slot and (slot < 0 or r.GetToggleCommandState(40147) ~= 1) then slot = nil end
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
    local new = p.inst and r.TrackFX_GetInstrument(tr) < 0
    local first = new and not slot
    local at
    if slot and r.TrackFX_GetCount(tr) == 0 then at = 0
    elseif slot then at = (select(2, r.TrackFX_GetNamedConfigParm(tr, slot, "chain_slot_to_index")) or ""):match("^empty:(%d+)") end      -- between which plugins it is
    local idx = add_fx(tr, p, first and -1000 or at and -1000 - at or -1)
    if new and idx >= 0 then midi_input(tr) end
    if at and idx >= 0 then r.TrackFX_SetNamedConfigParm(tr, idx, "slot_hint", tostring(slot)) end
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

-- A new picture is in place. scale: 1000 for pictures without REAPER's strip on top, so that cropping it takes nothing away.
local function pictured(p, w, h, scale)
  local m = C.mem(p)
  m.w, m.h, m.status, m.pic = math.floor(tonumber(w) * scale), math.floor(tonumber(h) * scale), nil, nil
  p.has = true
  m.ver = (m.ver or 0) + 1
end
-- The user picks a picture file. Returns true, false when it could not be read, nil when nothing was chosen.
function C.choose_picture(p)
  local ok, file = r.GetUserFileNameForRead("", "Picture for " .. p.disp .. " (PNG or JPG)", "")
  if not ok or file == "" then return end
  local w, h = (r.PluginPicker_SetPicture and r.PluginPicker_SetPicture(file, p.big, p.small) or "fail"):match("^ok (%d+) (%d+)")
  if not w then r.ShowMessageBox("This file could not be read as a picture. PNG and JPG work.", "Plugin Picker", 0) return false end
  local crashed = C.mem(p).status == "crashed"
  pictured(p, w, h, 1000)
  C.mem(p).pic = 1
  if crashed then C.mem(p).status = "crashed" end      -- still left out of scans
  C.save_db()
  return true
end

-- Starts a background capture of the plugin window; poll with C.capture_poll().
-- A plugin that REAPER bridges (another processor type, or a process of its own) has no window in REAPER, unless "Embed
-- bridged UI" is on for it: its window belongs to reaper_host. bridged: "look" only looks for that window, "take" takes the picture.
C.can_bridge = C.os == "mac" or C.os == "win" and r.PluginPicker_CaptureBridged ~= nil
function C.capture_start(p, hwnd, bridged)
  os.remove(DONE)
  C.cap = { p = p, t = r.time_precise(), bridged = bridged }
  if C.os == "mac" then
    C.write(JOB, table.concat({ bridged and p.title or p.disp, p.big, p.small, DONE, bridged or "" }, "\n") .. "\n")
    r.ExecProcess("/bin/sh " .. C.shq(C.dir .. "capture.sh") .. " " .. C.shq(JOB), -1)
    return
  end
  local s                                          -- the extension does it at once
  if bridged then s = C.can_bridge and r.PluginPicker_CaptureBridged(p.title, 1, bridged == "look" and "" or p.big, p.small) or "nowindow"
  else s = r.PluginPicker_Capture and hwnd and r.PluginPicker_Capture(hwnd, p.big, p.small) or "fail" end
  C.write(DONE, s)
end
-- nil while running; then "ok", "found" (after "look"), "noperm", "nowindow", "blank" (the plugin has not drawn anything yet), "fail" or "timeout"
function C.capture_poll()
  local cap = C.cap
  if not cap then return "fail" end
  local s = C.read(DONE)
  if s then
    C.cap = nil
    os.remove(DONE)
    local st, w, h = s:match("^(%w+)%s*(%d*)%s*(%d*)")
    if st == "ok" then
      pictured(cap.p, w, h, cap.bridged and 1000 or 1)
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
    m.w, m.h, m.pic, m.ver = nil, nil, nil, (m.ver or 0) + 1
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

function C.ui() C.G = C.G or dofile(C.dir .. "ui.lua")(C); return C.G end

return C
