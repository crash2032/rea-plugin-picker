-- @noindex
-- Plugin Picker: adds the plugin whose Stream Deck key was pressed to the selected tracks. Started by the extension.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local r, cfg = reaper, C.cfg
if r.set_action_options then r.set_action_options(1 | 2) end       -- the next key press does not wait for a picture
local id, uid = r.GetExtState("PluginPicker", "deck_add"):match("^([^\r\n]+)\r?\n([^\r\n]+)")
r.DeleteExtState("PluginPicker", "deck_add", false)
if not id then return end
local function reply(s) C.write(C.data .. "/deck-reply.txt", id .. "\t" .. s .. "\n") end

local list, p = C.load_list(), nil
for _, q in ipairs(list) do if q.uid == uid then p = q end end
if not p then reply("failed"); C.write_view(list, ""); return end
local tracks = C.targets()
if #tracks == 0 and not C.new_track(p) then reply("notrack") return end
local tr, fx = C.insert(p, tracks, #tracks == 0)
if not tr then reply("failed") return end
reply("ok")
C.write_view(list, "")
if cfg.openfx ~= 1 then return end
r.TrackFX_Show(tr, fx, 3)
if cfg.autocap ~= 1 or p.has then return end

-- the first time: take its picture
local guid, t, started = r.TrackFX_GetFXGUID(tr, fx), r.time_precise() + cfg.delay / 10, false
local function capture()
  if not r.ValidatePtr2(0, tr, "MediaTrack*") then return end
  if started then
    if C.capture_poll() then C.write_view(list, "") return end
  elseif r.time_precise() >= t then
    local win
    for i = 0, r.TrackFX_GetCount(tr) - 1 do if r.TrackFX_GetFXGUID(tr, i) == guid then win = r.TrackFX_GetFloatingWindow(tr, i) end end
    if not win and not C.can_bridge then return end
    C.capture_start(p, win, not win and "take" or nil); started = true
  end
  r.defer(capture)
end
capture()
