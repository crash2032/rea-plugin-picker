-- @noindex
-- Plugin Picker: load every plugin once, take its picture
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local G, r, cfg = C.G, reaper, C.cfg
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
  elseif p.mem.hidden ~= 1 and p.mem.status ~= "crashed" and (all or rest and rest[p.uid] or (not p.has and p.mem.status ~= "failed")) then queue[#queue+1] = p end
end

local S, state, pos = 1, "ready", 0
local proj, home, track, step, cur, fx, t0, timer
local ok_n, fail, lastimg = 0, {}, nil
local started, want_shot, shown
local mouse_was = false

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
    if step == "shot" then note, step = "Capture failed. Make sure the plugin window is open and try again.", "settle"
    else drop_fx(); finish_project(); state = "loadfail" end
    return
  end
  fail[#fail+1] = { p = cur, why = why }
  cur.mem.status = "failed"
  C.save_db()
  drop_fx()
  step = "next"
end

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
    t0, step = r.time_precise(), "window"
  elseif step == "window" then
    if r.TrackFX_GetFloatingWindow(track, fx) then timer, step = now + cfg.delay / 10, "settle"
    elseif now - t0 > 10 then failed("no window") end
  elseif step == "settle" then
    if manual then
      if want_shot then
        want_shot = false
        if r.TrackFX_GetFloatingWindow(track, fx) then note = "Capturing..."; C.capture_start(cur, r.TrackFX_GetFloatingWindow(track, fx)); step = "shot"
        else r.TrackFX_Show(track, fx, 3); note = "The plugin window was closed. It is open again: press Capture when ready." end
      end
    elseif now >= timer then C.capture_start(cur, r.TrackFX_GetFloatingWindow(track, fx)); step = "shot" end
  elseif step == "shot" then
    local s = C.capture_poll()
    if s == "ok" and manual then
      cur.mem.status = nil; C.save_db()
      lastimg, shown, step = cur, nil, "settle"
      note = "Preview updated. Capture again or press Done."
    elseif s == "ok" then ok_n = ok_n + 1; cur.mem.status = nil; lastimg = cur; drop_fx(); step = "next"
    elseif s == "noperm" then drop_fx(); finish_project(); state = "noperm"
    elseif s == "blank" and not manual and now - t0 < 10 then timer, step = now + .5, "settle"       -- slow to load: look again
    elseif s then failed("capture failed") end
  end
end

---------------------------------------------------------------- window
local function btn(label, x, y, w, h, strong)
  local on = gfx.mouse_x >= x and gfx.mouse_x < x + w and gfx.mouse_y >= y and gfx.mouse_y < y + h
  G.gray(strong and (on and .46 or .38) or (on and .3 or .22)); G.rrect(x, y, w, h, 5*S)
  G.gray(1); G.text(2, label, x + 6*S, y, w - 12*S, h, 5)
  return on and mouse_was and gfx.mouse_cap & 1 == 0
end
local function lines(t, y)
  for _, s in ipairs(t) do G.text(1, s, 20*S, y, gfx.w - 40*S, 19*S, 0); y = y + 19*S end
  return y
end
local function draw()
  local W, H = gfx.w, gfx.h
  G.gray(C.BG); gfx.rect(0, 0, W, H, 1)
  local by, bh = H - 48*S, 32*S
  G.gray(1)
  if state == "ready" then
    G.text(5, #queue == 0 and "All previews are captured" or "Plugins without a preview: " .. #queue, 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.75)
    if crashed then
      gfx.set(.95, .55, .28, 1, 0)
      G.text(1, "REAPER closed last time while loading " .. crashed .. ". It is skipped now.", 20*S, 204*S, W - 40*S, 20*S, 4)
      G.text(1, "Right-click it in the picker and choose Update Preview to try it again.", 20*S, 223*S, W - 40*S, 20*S, 4)
      G.gray(.75)
    end
    if #queue > 0 then
      lines({ "Each plugin opens in turn in a separate temporary project tab.",
        "Its window is captured, then it closes.",
        "About " .. math.max(1, math.ceil(#queue * (cfg.delay/10 + 3) / 60)) .. " min. Your project is not changed, but save it first.",
        "",
        "If a plugin asks for activation, dismiss it and the scan continues.",
        "You can stop any time. The next scan resumes where this one ended." }, 56*S)
      if btn("Start", W - 150*S, by, 130*S, bh, true) then begin() end
    end
    if btn("Close", 20*S, by, 110*S, bh) then return false end
  elseif state == "run" and manual then
    local q = queue[1]
    G.text(5, q.disp, 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.75); G.text(1, step == "settle" and note or step == "shot" and "Capturing..." or "Loading...", 20*S, 46*S, W - 40*S, 20*S, 4)
    if not lastimg and q.has then lastimg = q end
    if lastimg then
      if shown ~= lastimg then gfx.loadimg(1, lastimg.big); shown = lastimg end
      local iw, ih = gfx.getimgdim(1)
      if iw > 0 then
        local k = math.min((W - 40*S) / iw, (by - 90*S) / ih)
        gfx.set(1, 1, 1, 1, 0); gfx.blit(1, 1, 0, 0, 0, iw, ih, (W - iw*k) / 2, 78*S, iw*k, ih*k)
      end
    end
    if step == "settle" and btn("Capture", W - 150*S, by, 130*S, bh, true) then want_shot = true end
    if btn("Done", 20*S, by, 110*S, bh) then
      drop_fx(); finish_project(); state = "stopped"
      C.run("PluginPicker.lua")
      return false
    end
  elseif state == "loadfail" then
    G.text(5, "Could not open " .. queue[1].disp, 20*S, 16*S, W - 40*S, 30*S, 4)
    if btn("Close", 20*S, by, 110*S, bh) then return false end
  elseif state == "run" then
    local n = math.min(math.max(pos, 1), #queue)
    G.text(5, cur and cur.disp or "Preparing…", 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.65)
    local left = ""
    if pos > 3 then left = "   ·   about " .. math.max(1, math.ceil((r.time_precise() - started) / (pos - 1) * (#queue - pos + 1) / 60)) .. " min left" end
    G.text(1, n .. " of " .. #queue .. left .. (#fail > 0 and "   ·   skipped: " .. #fail or ""), 20*S, 46*S, W - 40*S, 20*S, 4)
    G.gray(.2); gfx.rect(20*S, 74*S, W - 40*S, 6*S, 1)
    gfx.set(.95, .48, .2, 1, 0); gfx.rect(20*S, 74*S, (W - 40*S) * (pos - 1) / #queue, 6*S, 1)
    if lastimg then
      if shown ~= lastimg then gfx.loadimg(1, lastimg.small); shown = lastimg end
      local iw, ih = gfx.getimgdim(1)
      if iw > 0 then
        local k = math.min((W - 40*S) / iw, (by - 100*S) / ih)
        gfx.set(1, 1, 1, 1, 0); gfx.blit(1, 1, 0, 0, 0, iw, ih, (W - iw*k) / 2, 90*S, iw*k, ih*k)
      end
    end
    if btn("Stop", W - 150*S, by, 130*S, bh) then drop_fx(); finish_project(); state = "stopped" end
  elseif state == "scripterror" then
    G.text(5, "The scan stopped because of an error", 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.75)
    lines({ "Previews captured: " .. ok_n, "", "The details are in the REAPER console. Please report them:", "github.com/crash2032/rea-plugin-picker/issues" }, 56*S)
    if btn("Close", 20*S, by, 110*S, bh) then return false end
  elseif state == "noperm" then
    G.text(5, "macOS is blocking window capture", 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.75)
    lines({ "Open System Settings → Privacy & Security → Screen Recording,", "turn on REAPER, restart REAPER, then run the scan again.",
      "", "Without it the picker still works, with plain cards for previews." }, 56*S)
    if btn("Open System Settings", W - 220*S, by, 200*S, bh, true) then
      r.ExecProcess("/usr/bin/open 'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'", -1)
    end
    if btn("Close", 20*S, by, 110*S, bh) then return false end
  else
    G.text(5, state == "done" and "Done" or state == "error" and "Could not open a temporary tab" or "Stopped", 20*S, 16*S, W - 40*S, 30*S, 4)
    G.gray(.75)
    local t = { "Previews captured: " .. ok_n }
    if #fail > 0 then
      t[#t+1] = "Skipped: " .. #fail .. ". You can retry them from Settings."
      for i = 1, math.min(#fail, 8) do t[#t+1] = "   " .. fail[i].p.disp .. ": " .. fail[i].why end
    end
    lines(t, 56*S)
    if btn("Open picker", W - 190*S, by, 170*S, bh, true) then C.run("PluginPicker.lua"); return false end
    if btn("Close", 20*S, by, 110*S, bh) then return false end
  end
  return true
end

local lw
local function loop()
  local ch = gfx.getchar()
  if ch == -1 or (ch == 27 and state ~= "run") then return end
  if gfx.w ~= lw then lw = gfx.w; G.setup(); S = G.S end
  if not draw() then return end
  gfx.update()
  mouse_was = gfx.mouse_cap & 1 == 1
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
G.open(manual and "Plugin Picker: Update preview" or "Plugin Picker: Scan", 520, 420)
if manual then
  if not queue[1] then gfx.quit() return end
  -- keep to a corner, clear of the plugin window
  local vx, vy, vw, vh = G.viewport()
  G.move(vx + 10, vy + 40)
  begin()
end
loop()
