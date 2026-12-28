-- @noindex
-- Plugin Picker: load every plugin once, take its picture
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local U, r, cfg = C.ui(), reaper, C.cfg
local T = U.T
if r.set_action_options then r.set_action_options(1) end
os.remove(C.data .. "/scanning.txt")                -- up to 1.0.2 a script error left it behind, which looked like a crash
local JOURNAL = C.data .. "/scan-now.txt"           -- the plugin being loaded right now
local REST = C.data .. "/scan-rest.txt"            -- what a full recapture still has to do

local list = C.load_list()
-- a plugin that brought REAPER down during the last scan is left out of every later scan
local bad = C.read(JOURNAL)
if bad then
  bad = bad:gsub("%s+$", "")
  if bad ~= "" then C.db[bad] = C.db[bad] or {}; C.db[bad].status = "crashed"; C.save_db() end
  os.remove(JOURNAL)
end
local all = r.GetExtState("PluginPicker", "scan_all") == "1"
r.DeleteExtState("PluginPicker", "scan_all", false)
local queue = {}
local crashed                                      -- name of the plugin that ended the last scan
local rest
if bad and bad ~= "" then
  for _, p in ipairs(list) do if p.uid == bad then crashed = p.disp end end
  local s = C.read(REST)                           -- go on where the interrupted recapture was
  if s then rest = {}; for u in s:gmatch("[^\n]+") do rest[u] = u ~= bad or nil end end
end
os.remove(REST)
local retake = r.GetExtState("PluginPicker", "retake")   -- one plugin, picture taken when the user says so
r.DeleteExtState("PluginPicker", "retake", false)
local manual, note = retake ~= "", "Wait until the plugin has fully loaded, then press Capture."
for _, p in ipairs(list) do
  p.mem = C.mem(p)
  if manual then if p.uid == retake then queue[1] = p end
  elseif p.mem.hidden ~= 1 and p.mem.status ~= "crashed" and not (p.mem.pic and p.has) and (all or rest and rest[p.uid] or (not p.has and p.mem.status ~= "failed")) then queue[#queue+1] = p end
end

local state, pos = "ready", 0
local proj, home, track, step, cur, fx, t0, timer
local ok_n, fail, lastimg = 0, {}, nil
local started, want_shot, shown
local look, tries = 0, 0                            -- next look for the window of a bridged plugin; empty pictures in a row
local bridged                                      -- the plugin has its window in another process

local function finish_project()
  if proj and r.ValidatePtr(proj, "ReaProject*") then
    r.SelectProjectInstance(proj)
    if track and r.ValidatePtr2(proj, track, "MediaTrack*") then r.DeleteTrack(track) end
    -- saved to the picker's own folder so that the empty tab closes without a question
    r.Main_SaveProjectEx(proj, C.data .. "/scan-temp.rpp", 8)
    r.Main_OnCommand(40860, 0)                     -- close current project tab
  end
  proj, track = nil, nil
  if home and r.ValidatePtr(home, "ReaProject*") then r.SelectProjectInstance(home) end
  os.remove(JOURNAL)
  os.remove(REST)
  os.remove(C.data .. "/scan-temp.rpp")
end

local function begin()
  home = r.EnumProjects(-1)
  r.Main_OnCommand(41929, 0)                       -- new project tab, default template ignored
  proj = r.EnumProjects(-1)
  if proj == home then proj = nil; state = "error"; return end
  r.InsertTrackAtIndex(0, false)
  track = r.GetTrack(proj, 0)
  state, step, pos, started = "run", "next", 0, r.time_precise()
end

local function drop_fx()
  if fx and fx >= 0 and r.ValidatePtr2(proj, track, "MediaTrack*") then
    r.TrackFX_Show(track, fx, 2)
    r.TrackFX_Delete(track, fx)
  end
  fx = nil
end

local function failed(why)
  if manual then
    if step == "shot" then note, step = "Capture failed. Make sure the plugin window is open and try again.", bridged and "bridged" or "settle"
    else drop_fx(); finish_project(); state = "loadfail" end
    return
  end
  fail[#fail+1] = { p = cur, why = why }
  cur.mem.status = "failed"
  C.save_db()
  drop_fx()
  step = "next"
end

local function done_one() ok_n = ok_n + 1; cur.mem.status = nil; lastimg = cur; drop_fx(); step = "next" end
local function work()
  if not r.ValidatePtr(proj, "ReaProject*") then proj = nil; state = "stopped"; return end
  if r.EnumProjects(-1) ~= proj then r.SelectProjectInstance(proj) end
  local now = r.time_precise()
  if step == "next" then
    pos = pos + 1
    if pos > #queue then finish_project(); state = "done"; return end
    cur = queue[pos]
    C.write(JOURNAL, cur.uid)
    if (all or rest) and not manual then
      local t = {}; for i = pos + 1, #queue do t[#t+1] = queue[i].uid end
      C.write(REST, table.concat(t, "\n") .. "\n")
    end
    step = "load"                                  -- one frame later, so the name is on screen before a slow load
  elseif step == "load" then
    fx = C.add_fx(track, cur, -1)
    if fx < 0 then failed("failed to load"); return end
    r.TrackFX_Show(track, fx, 3)
    t0, step, look, tries, bridged = r.time_precise(), "window", 0, 0, false
  elseif step == "window" then
    if r.TrackFX_GetFloatingWindow(track, fx) then timer, step = now + cfg.delay / 10, "settle"
    elseif C.can_bridge and now - t0 > .7 and now > look then C.capture_start(cur, nil, "look"); step = "look"
    elseif now - t0 > 12 then failed("no window") end
  elseif step == "look" then
    local s = C.capture_poll()
    if s == "found" then bridged = true; timer, step = now + cfg.delay / 10, "bridged"
    elseif s == "noperm" then drop_fx(); finish_project(); state = "noperm"
    elseif s then look, step = now + .4, "window" end
  elseif step == "bridged" then
    if manual and want_shot or not manual and now >= timer then
      want_shot = false
      note = "Capturing..."; C.capture_start(cur, nil, "take"); step = "shot"
    end
  elseif step == "settle" then
    if manual then
      if want_shot then
        want_shot = false
        if r.TrackFX_GetFloatingWindow(track, fx) then tries = 0; note = "Capturing..."; C.capture_start(cur, r.TrackFX_GetFloatingWindow(track, fx)); step = "shot"
        else r.TrackFX_Show(track, fx, 3); note = "The plugin window was closed. It is open again: press Capture when ready." end
      end
    elseif now >= timer then C.capture_start(cur, r.TrackFX_GetFloatingWindow(track, fx)); step = "shot" end
  elseif step == "shot" then
    local s = C.capture_poll()
    if s == "ok" and manual then
      cur.mem.status = nil; C.save_db()
      lastimg, shown, step = cur, nil, bridged and "bridged" or "settle"
      note = "Preview updated. Capture again or press Done."
    elseif s == "ok" then done_one()
    elseif s == "noperm" then drop_fx(); finish_project(); state = "noperm"
    elseif s == "blank" and not manual and now - t0 < 10 then timer, step = now + .5, bridged and "bridged" or "settle"       -- slow to load: look again
    elseif s == "blank" and tries < 6 then tries = tries + 1; C.capture_start(cur, r.TrackFX_GetFloatingWindow(track, fx), bridged and "take" or nil)
    elseif s then failed("capture failed") end
  end
end

---------------------------------------------------------------- window
local PAD = 20
local function title(s) U.text(U.BIG, s, PAD, 16, U.W - 2*PAD, 30, 4, T.text) end
local function lines(t, y)
  for _, s in ipairs(t) do y = s == "" and y + 9 or U.para(U.BODY, s, PAD, y, U.W - 2*PAD, T.dim) end
  return y
end
local function buttons(left, right, plain)         -- returns which one was pressed
  local y = U.H - T.btnh - 16
  local hit
  local lw = U.button_w(left)
  local rw = right and U.button_w(right) or 0
  local lx = U.W - PAD - (right and rw + 8 or 0) - lw
  local rx = U.W - PAD - rw
  if C.os == "win" and right then lx, rx = U.W - PAD - lw, U.W - PAD - lw - 8 - rw end      -- Windows has the main button on the left
  if U.button(left, lx, y, lw) then hit = 1 end
  if right and U.button(right, rx, y, rw, not plain) then hit = 2 end
  return hit
end
-- "Choose Picture…" at the left, for a plugin that cannot be captured
local function choose(p)
  if not r.PluginPicker_SetPicture or not U.button("Choose Picture…", PAD, U.H - T.btnh - 16, U.button_w("Choose Picture…")) then return false end
  if C.choose_picture(p) then lastimg, shown = p, nil; return true end
  return false
end
local function picture(p, file, top)
  if shown ~= p then gfx.loadimg(1, p[file]); shown = p end
  local iw, ih = gfx.getimgdim(1)
  if iw <= 0 then return end
  local w, h = U.W - 2*PAD, U.H - T.btnh - 32 - top
  local k = math.min(w / iw, h / ih)
  gfx.set(1, 1, 1, 1, 0)
  gfx.blit(1, 1, 0, 0, 0, iw, ih, (U.W - iw*k) / 2 * U.S, (top + (h - ih*k) / 2) * U.S, iw*k*U.S, ih*k*U.S)
end
local function draw()
  local W = U.W
  if state == "ready" then
    title(#queue == 0 and "All previews are captured" or "Plugins without a preview: " .. #queue)
    local y = 56
    if #queue > 0 then
      y = lines({ "Each plugin opens in turn in a separate temporary project tab. Its window is captured, then it closes.",
        "", "About " .. math.max(1, math.ceil(#queue * (cfg.delay/10 + 3) / 60)) .. " min. Your project is not changed, but save it first.",
        "", "If a plugin asks for activation, dismiss it and the scan continues. You can stop any time, the next scan resumes where this one ended." }, y)
    end
    if crashed then
      U.para(U.BODY, "REAPER closed last time while loading " .. crashed .. ". It is skipped now. Right-click it in the picker and choose Update Preview to try it again.", PAD, y + 14, W - 2*PAD, T.text)
    end
    local b = buttons("Close", #queue > 0 and "Start" or nil)
    if b == 1 then return false elseif b == 2 then begin() end
  elseif state == "run" and manual then
    local q = queue[1]
    title(q.disp)
    U.text(U.BODY, (step == "settle" or step == "bridged") and note or step == "shot" and "Capturing..." or "Loading...", PAD, 46, W - 2*PAD, 20, 4, T.dim)
    if not lastimg and q.has then lastimg = q end
    if lastimg then picture(lastimg, "big", 76) end
    local b = buttons("Done", (step == "settle" or step == "bridged") and "Capture" or nil)
    if choose(q) then note = "Preview updated." end
    if b == 2 then want_shot = true end
    if b == 1 then
      drop_fx(); finish_project(); state = "stopped"
      C.run("PluginPicker.lua")
      return false
    end
  elseif state == "loadfail" then
    title("Could not open " .. queue[1].disp)
    if lastimg then picture(lastimg, "big", 76)
    else lines({ "REAPER did not open this plugin or its window. Try it from REAPER's FX browser: if it opens there, take a screenshot and choose it here as the preview." }, 56) end
    choose(queue[1])
    if buttons("Close") then
      if lastimg then C.run("PluginPicker.lua") end
      return false
    end
  elseif state == "run" then
    local n = math.min(math.max(pos, 1), #queue)
    title(cur and cur.disp or "Preparing…")
    local left = ""
    if pos > 3 then left = "   ·   about " .. math.max(1, math.ceil((r.time_precise() - started) / (pos - 1) * (#queue - pos + 1) / 60)) .. " min left" end
    U.text(U.BODY, n .. " of " .. #queue .. left .. (#fail > 0 and "   ·   skipped: " .. #fail or ""), PAD, 46, W - 2*PAD, 20, 4, T.dim)
    U.color(T.btn); U.rrect(PAD, 74, W - 2*PAD, 6, 3)
    if pos > 1 then U.color(T.accent); U.rrect(PAD, 74, math.max(6, (W - 2*PAD) * (pos - 1) / #queue), 6, 3) end
    if lastimg then picture(lastimg, "small", 92) end
    if buttons("Stop") then drop_fx(); finish_project(); state = "stopped" end
  elseif state == "scripterror" then
    title("The scan stopped because of an error")
    lines({ "Previews captured: " .. ok_n, "", "The details are in the REAPER console. Please report them:", "github.com/crash2032/rea-plugin-picker/issues" }, 56)
    if buttons("Close") then return false end
  elseif state == "noperm" then
    title("macOS is blocking window capture")
    lines({ "Open System Settings → Privacy & Security → Screen Recording, turn on REAPER, restart REAPER, then run the scan again.",
      "", "Without it the picker still works, with plain cards for previews." }, 56)
    local b = buttons("Close", "Open System Settings")
    if b == 2 then r.ExecProcess("/usr/bin/open 'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'", -1) end
    if b == 1 then return false end
  else
    title(state == "done" and "Done" or state == "error" and "Could not open a temporary tab" or "Stopped")
    local t = { "Previews captured: " .. ok_n }
    if #fail > 0 then
      t[#t+1] = "Skipped: " .. #fail .. ". Retry them from Settings, or right-click one in the picker: Choose Picture."
      for i = 1, math.min(#fail, 8) do t[#t+1] = fail[i].p.disp .. ": " .. fail[i].why end
    end
    lines(t, 56)
    local b = buttons("Close", "Open picker")
    if b == 2 then C.run("PluginPicker.lua") end
    if b then return false end
  end
  return true
end

local function loop()
  if not U.frame() or U.key == 27 and state ~= "run" then return end
  if not draw() then return end
  U.done()
  if state == "run" then
    local ok, err = xpcall(work, debug.traceback)
    if not ok then                                 -- a mistake in this script, not a crash of the plugin
      pcall(drop_fx); pcall(finish_project)
      os.remove(JOURNAL); os.remove(REST)
      state = "scripterror"
      r.ShowConsoleMsg("Plugin Picker scan stopped at " .. (cur and cur.disp or "?") .. "\n" .. tostring(err) .. "\n")
    end
  end
  r.defer(loop)
end
r.atexit(function()
  if state == "run" then drop_fx(); finish_project() end
  C.save_db()
  if ok_n > 0 then C.write_view(list, "") end      -- new pictures for Stream Deck
end)
U.open(manual and "Plugin Picker: Update preview" or "Plugin Picker: Scan", 520, 420)
if manual then
  if not queue[1] then gfx.quit() return end
  -- keep to a corner, clear of the plugin window
  local vx, vy, vw, vh = U.viewport()
  U.move(vx + 10, vy + 40)
  begin()
end
loop()
