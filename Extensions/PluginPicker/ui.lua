-- @noindex
-- Plugin Picker: windows that look like the settings of the system they run on.
-- All measures are in points, the scale of the display is applied here.
return function(C)
local r = reaper
local U = { S = 1, ox = 0, oy = 0 }

local function hex(n) return { (n >> 16 & 255) / 255, (n >> 8 & 255) / 255, (n & 255) / 255 } end
local T = ({
  mac = {
    font = "Helvetica Neue", cell = 1.19, body = 13, small = 11, title = 15, big = 20,       -- cell: line height of the font, gfx wants that
    bg = hex(0x1E1E1E), side = hex(0x282828), card = hex(0x252525), line = hex(0x2F2F2F), field = hex(0x2C2C2C),
    text = hex(0xDFDFDF), dim = hex(0x9A9A9A), accent = hex(0x397AF5), on = hex(0xFFFFFF), btn = hex(0x353535), btnhot = hex(0x404040),
    radius = 10, row = 36, pad = 10, gap = 14, rowgap = 0, btnh = 24, btnr = 6, off = hex(0x4A4A4A), listrow = 24, pick = 6,
  },
  win = {
    font = "Segoe UI", cell = 1.33, body = 14, small = 12, title = 14, big = 20,
    bg = hex(0x202020), side = hex(0x202020), card = hex(0x2B2B2B), edge = hex(0x1D1D1D), line = hex(0x353535), field = hex(0x2D2D2D),
    text = hex(0xFFFFFF), dim = hex(0xB4B4B4), accent = hex(0x4CC2FF), on = hex(0x000000), btn = hex(0x373737), btnhot = hex(0x3E3E3E), btnedge = hex(0x454545),
    radius = 4, row = 46, pad = 14, gap = 18, rowgap = 3, btnh = 30, btnr = 4, off = hex(0x9A9A9A), listrow = 28, pick = 4,
  },
  linux = {
    font = "Cantarell", cell = 1.21, body = 14, small = 12, title = 14, big = 19,
    bg = hex(0x222226), side = hex(0x2E2E32), card = hex(0x343438), line = hex(0x2A2A2E), field = hex(0x3A3A3E),
    text = hex(0xFFFFFF), dim = hex(0xA8A8AA), accent = hex(0x3584E4), on = hex(0xFFFFFF), btn = hex(0x47474B), btnhot = hex(0x505055),
    radius = 12, row = 46, pad = 12, gap = 18, rowgap = 0, btnh = 32, btnr = 8, off = hex(0x59595D), listrow = 28, pick = 6,
  },
})[C.os]
U.T = T
local MAC, WIN, LINUX = C.os == "mac", C.os == "win", C.os == "linux"
local BODY, BOLD, SMALL, TITLE, BIG = 1, 2, 3, 4, 5
U.BODY, U.BOLD, U.SMALL, U.TITLE, U.BIG = BODY, BOLD, SMALL, TITLE, BIG

---------------------------------------------------------------- window
function U.viewport()
  local mx, my = r.GetMousePosition()
  local l, t, rr, b = r.my_getViewport(0, 0, 0, 0, mx, my, mx + 1, my + 1, true)
  if t > b then t, b = b, t end
  return l, t, rr - l, b - t
end
function U.open(title, w, h)
  local vx, vy, vw, vh = U.viewport()
  if vw < 200 then vx, vy, vw, vh = 0, 0, 1440, 900 end
  w, h = math.min(w, vw - 20), math.min(h, vh - 60)
  gfx.ext_retina = 1
  U.opened = { w = w, h = h }
  gfx.init(title, w, h, 0, math.floor(vx + (vw - w)/2), math.floor(vy + (vh - h)/2))
end
function U.move(x, y)
  local o = U.opened
  o.x, o.y = x, y
  gfx.init("", o.w, o.h, 0, x, y)
end
local fitc, wrapc = {}, {}
-- The font chosen in Settings. bold: the name of its bold face, where a flag is not enough (macOS)
local usual, bold = { T.font, T.cell }, nil
local lw
function U.use_font(family)
  T.font, T.cell, bold = usual[1], usual[2], nil
  if family ~= "" and r.PluginPicker_Fonts then
    local h, face, heavy = r.PluginPicker_Fonts(family):match("^([%d.]+)\t([^\t]+)\t([^\t]+)$")
    if h then T.font, T.cell, bold = face, math.max(1, math.min(3, tonumber(h))), MAC and heavy or nil end      -- else: it is not there any more
  end
  lw = nil                                         -- set up again with the next picture
end
U.use_font(C.font())
local function setup()
  U.S = (gfx.ext_retina and gfx.ext_retina > 1) and gfx.ext_retina or 1
  -- macOS counts windows in points. Windows and Linux count pixels, so the window has to grow with the display scale
  local o = U.opened
  if o and not MAC then
    local vx, vy, vw, vh = U.viewport()
    U.S = math.max(1, math.min(U.S, (vw - 20) / o.w, (vh - 60) / o.h))
    if not o.done and U.S > 1 then
      local w, h = math.floor(o.w * U.S + .5), math.floor(o.h * U.S + .5)
      gfx.init("", w, h, 0, o.x or math.floor(vx + (vw - w)/2), o.y or math.floor(vy + (vh - h)/2))
    end
    o.done = true
  end
  local function f(i, sz, heavy)
    gfx.setfont(i, heavy and bold or T.font, math.floor(sz * T.cell * U.S + .5), heavy and not bold and string.byte("b") or 0)
  end
  f(BODY, T.body); f(BOLD, T.body, true); f(SMALL, T.small); f(TITLE, T.title, true); f(BIG, T.big, true)
  fitc, wrapc = {}, {}
end

---------------------------------------------------------------- mouse and keyboard
local m = { x = 0, y = 0, px = -1, py = -1 }
U.m = m
local was, rwas, last
-- Call first in every cycle. Returns false when the window is gone.
function U.frame()
  U.key = gfx.getchar()
  if U.key == -1 then return false end
  if gfx.w ~= lw then lw = gfx.w; setup() end
  U.W, U.H = gfx.w / U.S, gfx.h / U.S
  local cap = math.floor(gfx.mouse_cap)
  local ctrl = MAC and cap & 16 ~= 0                 -- Ctrl+click is a right click there
  local down, rdown = cap & 1 == 1 and not ctrl, cap & 2 == 2 or cap & 1 == 1 and ctrl
  m.x, m.y = gfx.mouse_x / U.S, gfx.mouse_y / U.S
  m.pressed, m.released, m.right = down and not was, was and not down, rdown and not rwas
  m.double = false
  if m.pressed then
    local t = r.time_precise()
    m.double = last and t - last < .4 and math.abs(m.x - m.px) + math.abs(m.y - m.py) < 6
    last = not m.double and t or nil
    m.px, m.py, m.grab = m.x, m.y, nil
  end
  m.down, m.cmd, m.shift = down, cap & 4 ~= 0, cap & 8 ~= 0
  m.wheel = gfx.mouse_wheel; gfx.mouse_wheel = 0
  was, rwas = down, rdown
  U.cursor = 32512
  U.ox, U.oy, U.clip = 0, 0, nil
  U.color(T.bg); gfx.rect(0, 0, gfx.w, gfx.h, 1)
  return true
end
local shown_cursor
local tip                                          -- the explanation of the row under the mouse: { s=, t=, on=, seen= }
local function tip_off() if tip and tip.on then r.TrackCtl_SetToolTip("", 0, 0, false) end; tip = nil end
function U.done()
  if tip then if tip.seen then tip.seen = false else tip_off() end end
  if U.cursor ~= shown_cursor then shown_cursor = U.cursor; gfx.setcursor(U.cursor) end
  gfx.update()
end
local function inside(px, py, x, y, w, h)
  local c = U.clip
  if c and not (px >= c.x and px < c.x + c.w and py >= c.y and py < c.y + c.h) then return false end
  px, py = px - U.ox, py - U.oy
  return px >= x and px < x + w and py >= y and py < y + h
end
function U.over(x, y, w, h) return not m.grab and inside(m.x, m.y, x, y, w, h) end
function U.pressed(x, y, w, h) return m.pressed and U.over(x, y, w, h) end
function U.clicked(x, y, w, h) return m.released and U.over(x, y, w, h) and inside(m.px, m.py, x, y, w, h) end

---------------------------------------------------------------- shapes and text
local function px(v) return math.floor(v * U.S + .5) end
function U.color(c, a) gfx.set(c[1], c[2], c[3], a or 1, 0) end
local color = U.color
local function X(x) if U.clip then return px(x + U.ox - U.clip.x) end return px(x + U.ox) end
local function Y(y) if U.clip then return px(y + U.oy - U.clip.y) end return px(y + U.oy) end
function U.rect(x, y, w, h)
  local a, b = X(x), Y(y)
  gfx.rect(a, b, X(x + w) - a, Y(y + h) - b, 1)
end
function U.line(x, y, w) gfx.rect(X(x), Y(y), X(x + w) - X(x), math.max(1, math.floor(U.S)), 1) end
function U.rrect(x, y, w, h, rad)                  -- opaque colours only: the pieces overlap
  local a, b = X(x), Y(y)
  local W, H = X(x + w) - a, Y(y + h) - b
  rad = math.min(px(rad), (W - 1) // 2, (H - 1) // 2)
  if rad < 2 then gfx.rect(a, b, W, H, 1) return end
  gfx.rect(a + rad, b, W - 2*rad, H, 1)
  gfx.rect(a, b + rad, rad, H - 2*rad, 1)
  gfx.rect(a + W - rad, b + rad, rad, H - 2*rad, 1)
  gfx.circle(a + rad, b + rad, rad, 1, 1)
  gfx.circle(a + W - rad - 1, b + rad, rad, 1, 1)
  gfx.circle(a + rad, b + H - rad - 1, rad, 1, 1)
  gfx.circle(a + W - rad - 1, b + H - rad - 1, rad, 1, 1)
end
function U.box(x, y, w, h, rad, fill, edge)         -- with a hairline around it
  if edge then
    color(edge); U.rrect(x, y, w, h, rad)
    local e = math.max(1, math.floor(U.S)) / U.S
    x, y, w, h, rad = x + e, y + e, w - 2*e, h - 2*e, rad - e
  end
  color(fill); U.rrect(x, y, w, h, rad)
end
local function stroke(...)                         -- a line through points, about 1.5 points thick
  local p = { ... }
  for o = 0, math.max(0, math.floor(U.S * 1.4) - 1) do
    for i = 1, #p - 3, 2 do gfx.line(X(p[i]), Y(p[i+1]) + o, X(p[i+2]), Y(p[i+3]) + o, 1) end
  end
end
function U.width(font, s) gfx.setfont(font); return (gfx.measurestr(s)) / U.S end
function U.fit(font, s, w)
  gfx.setfont(font)
  w = math.floor(w * U.S)
  local key = font .. "|" .. w .. "|" .. s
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
function U.text(font, s, x, y, w, h, flags, c)
  s = U.fit(font, s, w)
  if c then color(c) end
  flags = flags or 0
  local top, bottom = Y(y), Y(y + h)
  local over = flags & 4 ~= 0 and math.max(0, (gfx.texth or 0) - (bottom - top)) or 0      -- some fonts are much taller than others: not cut off
  gfx.x, gfx.y = X(x), top - over // 2
  gfx.drawstr(s, flags, X(x + w), bottom + over - over // 2)
end
function U.lines(font, s, w)
  local key = font .. "|" .. math.floor(w * U.S) .. "|" .. s
  if wrapc[key] then return wrapc[key] end
  local t = {}
  gfx.setfont(font)
  for part in (s .. "\n"):gmatch("([^\n]*)\n") do
    local cur = ""
    for word in part:gmatch("%S+") do
      local try = cur == "" and word or cur .. " " .. word
      if cur ~= "" and gfx.measurestr(try) > w * U.S then t[#t+1] = cur; cur = word else cur = try end
    end
    t[#t+1] = cur
  end
  wrapc[key] = t
  return t
end
local function lineheight(font) return (font == SMALL and T.small or font == BIG and T.big or T.body) * 1.32 end
function U.para(font, s, x, y, w, c)                -- wrapped text; returns the y below it
  local h = lineheight(font)
  for _, l in ipairs(U.lines(font, s, w)) do U.text(font, l, x, y, w + 4, h, 4, c); y = y + h end
  return y
end
function U.para_h(font, s, w) return #U.lines(font, s, w) * lineheight(font) end

---------------------------------------------------------------- scrolling areas
-- Between start and stop everything is drawn into a picture, so that rows are cut off at the edge.
local pos, size = {}, {}
U.pos = pos
function U.start(id, x, y, w, h, bg)
  local W, H = px(x + w) - px(x), px(y + h) - px(y)
  if size[id] ~= W .. "x" .. H then gfx.setimgdim(id, W, H); size[id] = W .. "x" .. H end
  gfx.dest = id
  U.clip = { id = id, x = x, y = y, w = w, h = h, W = W, H = H }
  U.ox, U.oy = x, y - (pos[id] or 0)
  color(bg or T.bg); gfx.rect(0, 0, W, H, 1)
end
function U.stop(content)                           -- content: height of everything in the area
  local c, id = U.clip, U.clip.id
  gfx.dest = -1
  U.clip, U.ox, U.oy = nil, 0, 0
  gfx.set(1, 1, 1, 1, 2)
  gfx.blit(id, 1, 0, 0, 0, c.W, c.H, px(c.x), px(c.y), c.W, c.H)
  local most = math.max(0, content - c.h)
  local p = pos[id] or 0
  if m.wheel ~= 0 and U.over(c.x, c.y, c.w, c.h) then p = p - m.wheel * .4 end
  if most > 0 then
    local bh = math.max(28, c.h * c.h / content)
    local by = c.y + 2 + (c.h - 4 - bh) * math.min(1, p / most)
    if m.pressed and U.over(c.x + c.w - 12, c.y, 12, c.h) then
      m.grab = "bar" .. id; m.off = m.y >= by and m.y < by + bh and m.y - by or bh / 2
    end
    if m.grab == "bar" .. id then
      p = (m.y - m.off - c.y - 2) / (c.h - 4 - bh) * most
      if not m.down then m.grab = nil end
    end
    p = math.max(0, math.min(most, p))
    by = c.y + 2 + (c.h - 4 - bh) * p / most
    local hot = m.grab == "bar" .. id or U.over(c.x + c.w - 12, c.y, 12, c.h)
    gfx.set(1, 1, 1, 1, 0); color(hot and hex(0x8A8A8A) or hex(0x5C5C5C)); U.rrect(c.x + c.w - (hot and 9 or 7), by, hot and 6 or 4, bh, 3)
  end
  pos[id] = math.max(0, math.min(most, p))
end
function U.reveal(id, y, h, view)                  -- scrolls just enough to show a row
  local p = pos[id] or 0
  if y < p then pos[id] = y elseif y + h > p + view then pos[id] = y + h - view end
end

---------------------------------------------------------------- controls. xr: right edge, yc: vertical middle
local anim = {}
local function glide(key, to)
  local v = anim[key] or to
  v = math.abs(to - v) < .02 and to or v + (to - v) * .45
  anim[key] = v
  return v
end
local function mix(a, b, t) return { a[1] + (b[1]-a[1])*t, a[2] + (b[2]-a[2])*t, a[3] + (b[3]-a[3])*t } end

function U.switch(key, on, xr, yc)
  local t = glide(key, on and 1 or 0)
  if MAC then
    color(mix(T.off, T.accent, t)); U.rrect(xr - 36, yc - 8, 36, 16, 8)
    color(T.on); U.rrect(xr - 36 + 1.5 + 11 * t, yc - 6.5, 22, 13, 6.5)
    return 36
  elseif WIN then
    if t > .5 then color(T.accent); U.rrect(xr - 40, yc - 10, 40, 20, 10)
    else U.box(xr - 40, yc - 10, 40, 20, 10, T.card, T.off) end
    color(t > .5 and T.on or hex(0xCFCFCF)); U.rrect(xr - 40 + 4 + 20 * t, yc - 6, 12, 12, 6)
    U.text(BODY, on and "On" or "Off", xr - 84, yc - 12, 34, 24, 6, T.text)
    return 84
  end
  color(mix(T.off, T.accent, t)); U.rrect(xr - 46, yc - 13, 46, 26, 13)
  color(T.on); U.rrect(xr - 46 + 3 + 20 * t, yc - 10, 20, 20, 10)
  return 46
end

-- A box with a tick and a label after it, right-aligned. Returns true when pressed, and its width.
function U.checkbox(label, on, xr, yc, off)
  local k = MAC and 14 or 18
  local tw = math.ceil(U.width(BODY, label)) + 2
  local w = k + 7 + tw
  local x, y = xr - w, yc - k/2
  local hot = not off and U.over(x - 4, yc - 13, w + 8, 26)
  if on then U.box(x, y, k, k, MAC and 4 or T.btnr - (LINUX and 3 or 0), off and T.btn or T.accent)
  else U.box(x, y, k, k, MAC and 4 or T.btnr - (LINUX and 3 or 0), hot and T.btn or T.field, T.off) end
  if on then
    color(off and T.dim or T.on)
    stroke(x + k*.24, y + k*.48, x + k*.43, y + k*.67, x + k*.77, y + k*.27)
  end
  U.text(BODY, label, x + k + 7, yc - 13, tw + 2, 26, 4, off and T.dim or T.text)
  return U.clicked(x - 4, yc - 13, w + 8, 26), w
end

function U.button(label, x, y, w, primary, off)    -- true when pressed
  local h = T.btnh
  local hot = not off and U.over(x, y, w, h)
  local fill = primary and T.accent or hot and T.btnhot or T.btn
  if primary and hot then fill = mix(T.accent, { 1, 1, 1 }, .12) end
  if off then fill = mix(T.btn, T.bg, .5) end
  U.box(x, y, w, h, T.btnr, fill, not primary and not off and T.btnedge or nil)
  U.text(BODY, label, x + 6, y, w - 12, h, 5, off and mix(T.dim, T.bg, .4) or primary and T.on or T.text)
  return not off and U.clicked(x, y, w, h)
end
function U.button_w(label) return math.max(MAC and 60 or 80, math.ceil(U.width(BODY, label)) + (MAC and 24 or 32)) end

local function menutext(s) return (s:gsub("|", "/"):gsub("&", "&&"):gsub("^[#!<>]", " %0")) end
U.menutext = menutext
function U.menu(t)                                 -- { "text" or { text, off=, checked=, sub={...} } or "" }; returns the number of the entry
  local out = {}
  local function add(l)
    for i, e in ipairs(l) do
      if type(e) == "string" then e = { e } end
      local last = l ~= t and i == #l
      if e.sub then
        out[#out+1] = (last and "<" or "") .. ">" .. menutext(e[1]); add(e.sub)
      else out[#out+1] = (last and "<" or "") .. (e.off and "#" or "") .. (e.checked and "!" or "") .. (e[1] == "" and "" or menutext(e[1])) end
    end
  end
  add(t)
  gfx.x, gfx.y = gfx.mouse_x, gfx.mouse_y
  local n = gfx.showmenu(table.concat(out, "|"))
  was, rwas, m.pressed, m.released, m.right = false, false, false, false, false
  return math.floor(n)
end

-- One of several values. Opens the menu of the system. Returns the new number.
function U.choice(names, now, xr, yc)
  local label = names[now] or ""
  local tw = math.ceil(U.width(BODY, label)) + 2
  local w = tw + (MAC and 26 or 42)
  local hot = U.over(xr - w, yc - 14, w, 28)
  if WIN then U.box(xr - w, yc - 15, w, 30, 4, hot and T.btnhot or T.btn, T.btnedge)
  elseif MAC and hot then color(T.btn); U.rrect(xr - w, yc - 12, w, 24, 6) end
  if MAC then
    U.text(BODY, label, xr - w + 6, yc - 12, tw, 24, 4, T.text)
    color(T.btnhot); U.rrect(xr - 17, yc - 8, 14, 16, 4)
    color(T.text); stroke(xr - 13, yc - 2.5, xr - 10, yc - 5.5, xr - 7, yc - 2.5); stroke(xr - 13, yc + 2, xr - 10, yc + 5, xr - 7, yc + 2)
  else
    U.text(BODY, label, xr - w + 12, yc - 14, tw, 28, 4, T.text)
    color(T.dim); stroke(xr - 20, yc - 2, xr - 16, yc + 2, xr - 12, yc - 2)
  end
  if U.clicked(xr - w, yc - 15, w, 30) then
    local t = {}
    for i, n in ipairs(names) do t[i] = { n, checked = i == now } end
    local n = U.menu(t)
    if n > 0 and n ~= now then return n end
  end
end

-- Returns the value while it is dragged, and true as the second result when it is let go.
function U.slider(key, v, lo, hi, x, yc, w)
  local t = (v - lo) / (hi - lo)
  local th = LINUX and 8 or 4
  color(WIN and T.off or T.off); U.rrect(x, yc - th/2, w, th, th/2)
  color(T.accent); U.rrect(x, yc - th/2, math.max(th, w * t), th, th/2)
  local k = MAC and 20 or 20
  local kx = x + (w - k) * t
  if MAC then color(hex(0xF2F2F2)); U.rrect(kx, yc - 7, k, 14, 7)
  elseif WIN then
    color(hex(0x454545)); U.rrect(kx, yc - 10, 20, 20, 10)
    local s = m.grab == key and 5 or 6
    color(T.accent); U.rrect(kx + 10 - s, yc - s, 2*s, 2*s, s)
  else color(T.on); U.rrect(kx, yc - 10, 20, 20, 10) end
  if U.pressed(x - 4, yc - 12, w + 8, 24) then m.grab = key end
  if m.grab == key then
    if m.down then
      return math.floor(lo + math.max(0, math.min(1, (m.x - U.ox - x - k/2) / (w - k))) * (hi - lo) + .5)
    end
    m.grab = nil
    return v, true
  end
end

-- Text field with a loupe. Returns the text; the caller decides when it has the keyboard.
function U.search(s, x, y, w, focus, hint)
  local h = MAC and 26 or 32
  U.box(x, y, w, h, MAC and 7 or T.btnr, T.field, focus and T.accent or T.btnedge or T.line)
  color(T.dim)
  local lx, ly = x + 15, y + h/2 - 1
  gfx.circle(X(lx), Y(ly), px(4), 0, 1); if U.S > 1.4 then gfx.circle(X(lx), Y(ly), px(4) - 1, 0, 1) end
  stroke(lx + 3, ly + 3, lx + 6, ly + 6)
  if s == "" then U.text(BODY, hint, x + 28, y, w - 36, h, 4, T.dim)
  else U.text(BODY, s, x + 28, y, w - 56, h, 4, T.text) end
  if focus and math.floor(r.time_precise() * 1.8) % 2 == 0 then
    color(T.text); U.rect(x + 28 + (s == "" and 0 or math.min(w - 56, U.width(BODY, s) + 1)), y + 6, 1, h - 12)
  end
  if s ~= "" then
    local cx, cy = x + w - 15, y + h/2
    color(U.over(cx - 9, cy - 9, 18, 18) and T.text or T.dim); U.rrect(cx - 7, cy - 7, 14, 14, 7)
    color(T.field); stroke(cx - 3, cy - 3, cx + 3, cy + 3); stroke(cx - 3, cy + 3, cx + 3, cy - 3)
    if U.clicked(cx - 9, cy - 9, 18, 18) then s = "" end
  end
  return s, h
end

-- A line of text in a font of its own, kept as a picture. bg: the colour behind it
local samples, SAMPLE, KEEP = {}, 100, 64
function U.sample(i, family, s, x, y, w, h, bg)
  local id = SAMPLE + i % KEEP
  local W, H = px(w), px(h)
  local key = family .. "|" .. W .. "|" .. H
  if samples[id] ~= key then
    samples[id] = key
    local dest = gfx.dest
    gfx.setimgdim(id, 0, 0); gfx.setimgdim(id, W, H)
    gfx.dest = id
    color(bg); gfx.rect(0, 0, W, H, 1)
    color(T.text)
    gfx.setfont(6, family, math.floor(T.body * 1.3 * U.S + .5))
    gfx.x, gfx.y = 0, 0
    gfx.drawstr(s, 6, W, H)
    gfx.dest = dest
  end
  gfx.set(1, 1, 1, 1, 2)
  gfx.blit(id, 1, 0, 0, 0, W, H, X(x), Y(y), W, H)
end

-- An explanation, after the mouse has rested on a row for a moment. The tooltip is REAPER's own.
function U.tip(s, x, y, w, h)
  if not U.over(x, y, w, h) then return end
  if m.down or not tip or tip.s ~= s then tip_off(); tip = { s = s, t = r.time_precise() } end
  if not tip.on and r.time_precise() - tip.t > .6 then
    local px, py = r.GetMousePosition()
    r.TrackCtl_SetToolTip(s, px + 12, py + (MAC and 14 or 18), true)      -- on macOS y grows upwards, and REAPER puts it 32 lower
    tip.on = true
  end
  tip.seen = true
end
r.atexit(tip_off)

---------------------------------------------------------------- groups of settings
-- Rows: { label=, sub=, and one of toggle=, choice=+names=, slider=+lo/hi/fmt, button=+fn=, value=, or draw=function(x, y, w, h)+h= }
-- toggle, choice and slider are names of settings, or a table { get=, set= }.
local function value(k) if type(k) == "table" then return k.get() end return C.cfg[k] end
local function store(k, v) if type(k) == "table" then k.set(v) else C.set(k, v) end end
local SLIDER = 170
local function row_h(e, w)
  if e.h then return e.h end
  local right = e.slider and SLIDER + 70 or e.toggle and 60 or e.choice and math.max(190, U.width(BODY, e.names[value(e.choice) + 1] or "") + 60) or e.button and U.button_w(e.button) + 12 or 20
  e.tw = w - 2*T.pad - right
  if not e.sub then return T.row end
  return math.max(T.row, T.body * 1.32 + U.para_h(SMALL, e.sub, e.tw) + (MAC and 14 or 20))
end
function U.group(x, y, w, title, rows, foot)
  if title then
    U.text(MAC and TITLE or BOLD, title, x + (MAC and 0 or 1), y, w, 20, 4, T.text); y = y + (MAC and 26 or 28)
  end
  local hs, all = {}, 0
  for i, e in ipairs(rows) do hs[i] = row_h(e, w); all = all + hs[i] end
  local each = T.rowgap > 0                         -- Windows gives every row a card of its own
  if not each then color(T.card); U.rrect(x, y, w, all, T.radius) end
  for i, e in ipairs(rows) do
    local h, xr = hs[i], x + w - T.pad
    if each then U.box(x, y, w, h, T.radius, T.card, T.edge)
    elseif i > 1 then color(T.line); U.line(LINUX and x or x + T.pad, y, LINUX and w or w - 2*T.pad) end
    local yc = y + h/2
    if e.draw then e.draw(x, y, w, h)
    else
      if e.sub then
        local ph = U.para_h(SMALL, e.sub, e.tw)
        local ty = y + (h - T.body * 1.32 - ph) / 2
        U.text(BODY, e.label, x + T.pad, ty, e.tw, T.body * 1.32, 4, T.text)
        U.para(SMALL, e.sub, x + T.pad, ty + T.body * 1.32, e.tw, T.dim)
      else U.text(BODY, e.label, x + T.pad, y, e.tw, h, 4, e.dim and T.dim or T.text) end
      if e.tip then U.tip(e.tip, x, y, w, h) end
      if e.toggle then
        local on = value(e.toggle) == 1
        U.switch(type(e.toggle) == "string" and e.toggle or e.label, on, xr, yc)
        if U.clicked(x, y, w, h) then store(e.toggle, on and 0 or 1); if e.after then e.after() end end
      elseif e.choice then
        local n = U.choice(e.names, value(e.choice) + 1, xr, yc)
        if n then store(e.choice, n - 1); if e.after then e.after() end end
      elseif e.slider then
        local v = value(e.slider)
        U.text(BODY, e.fmt(v), xr - SLIDER - 66, y, 56, h, 6, T.dim)
        local new, let = U.slider(e.slider, v, e.lo, e.hi, xr - SLIDER, yc, SLIDER)
        if let then C.set(e.slider, C.cfg[e.slider]) elseif new then C.cfg[e.slider] = new end
      elseif e.button then
        local bw = U.button_w(e.button)
        if U.button(e.button, xr - bw, yc - T.btnh/2, bw, e.primary, e.off) then e.fn() end
        if e.before then
          local b2 = U.button_w(e.before)
          if U.button(e.before, xr - bw - 8 - b2, yc - T.btnh/2, b2) then e.before_fn() end
        end
      elseif e.value then U.text(BODY, e.value, x + w/2, y, w/2 - T.pad, h, 6, T.dim) end
    end
    y = y + h + T.rowgap
  end
  if foot then y = U.para(SMALL, foot, x + (MAC and T.pad or 1), y + 6, w - 2*T.pad, T.dim) end
  return y + T.gap
end

---------------------------------------------------------------- pages at the left, as in the settings of the system
local TINT = { hex(0x3478F6), hex(0x8E8E93), hex(0xF09A37), hex(0x34A853), hex(0x8944E0), hex(0xE0447C) }
function U.sidebar(pages, now, w, icons)
  if MAC then color(T.side); U.rrect(8, 8, w - 8, U.H - 16, 12)
  elseif LINUX then color(T.side); U.rect(0, 0, w, U.H) end
  local x, y, ww, h = MAC and 16 or 8, MAC and 18 or 14, w - (MAC and 24 or 16), MAC and 30 or 38
  for i, p in ipairs(pages) do
    local sel, hot = p.id == now, U.over(x, y, ww, h)
    if MAC then if sel then color(T.accent); U.rrect(x, y, ww, h, 8) end
    elseif sel or hot then color(WIN and hex(sel and 0x2D2D2D or 0x292929) or hex(sel and 0x47474B or 0x39393D)); U.rrect(x, y, ww, h - 2, WIN and 4 or 8) end
    if WIN and sel then color(T.accent); U.rrect(x, y + 10, 3, 16, 1.5) end
    local ix, iy, is = x + (MAC and 7 or 12), y + (MAC and 5 or 9), MAC and 20 or 18
    if MAC then color(TINT[p.icon]); U.rrect(ix, iy, is, is, 5); ix, iy, is = ix + 2, iy + 2, is - 4 end
    gfx.set(1, 1, 1, 1, 0)
    gfx.blit(icons, 1, 0, (p.icon - 1) * 48, 0, 48, 48, X(ix), Y(iy), px(is), px(is))
    U.text(BODY, p.name, x + (MAC and 34 or 40), y, ww - (MAC and 38 or 44), MAC and h or h - 2, 4, sel and MAC and T.on or T.text)
    if U.clicked(x, y, ww, h) then now = p.id end
    y = y + h + (MAC and 2 or 0)
  end
  return now
end
return U
end
