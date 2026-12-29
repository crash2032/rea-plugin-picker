-- @noindex
-- Plugin Picker: which plugins are in which category, for all of REAPER.
-- Left the categories, in the middle the plugins of the selected one, right every plugin. Nothing is written before Save.
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "core.lua")
local U, r = C.ui(), reaper
local T, m = U.T, U.m
if r.set_action_options then r.set_action_options(1) end
local page = r.GetExtState("PluginPicker", "page")
local back = page ~= ""                                       -- opened from Settings: go back there
local only = page == "instruments"                            -- from Settings > Instrument Categories: nothing else is shown or changed
local MAC = C.os == "mac"
local LEFT, MID, RIGHT = 11, 12, 13                           -- the columns, also the numbers of their pictures
local NONE = {}                                               -- stands for "no category"

local all, cats, cur, query, focus, status = nil, nil, nil, "", RIGHT, nil
local empty = {}                                              -- new categories without plugins: REAPER cannot keep them
local ops = {}                                                -- renamed and deleted categories, in order
local off = C.cfg.catmode == 1 and C.hidden_cats() or {}      -- categories the picker does not show
local ioff = C.cfg.instmode == 1 and C.hidden_cats(true) or {}      -- the same for instruments, when they have categories
local function off_sig(l) local t = {}; for c in pairs(l) do t[#t+1] = c end; table.sort(t); return table.concat(t, "|") end
local off_was, ioff_was = off_sig(off), off_sig(ioff)
local shown = { [MID] = {}, [RIGHT] = {} }                    -- the plugins in a column
local sel = { [MID] = {}, [RIGHT] = {} }                      -- selected plugins
local anchor = {}                                             -- where a Shift+click starts
local drag                                                    -- { from=, list= } while plugins are dragged
local lift                                                    -- { name=, at= } while a category is dragged: at is the row it would go before
local ord_was = C.order

---------------------------------------------------------------- the data
local function has(g, c) for _, k in ipairs(g.cats) do if k == c then return true end end return false end
local function sig(g) local t = { table.unpack(g.cats) }; table.sort(t); return table.concat(t, "|") end
local function mine(g) return g.inst or not only end
-- The lists of switched off categories that count for one with inst instruments and fx other plugins. None: the picker always shows it
local function lists(c, inst, fx)
  local t, new = {}, inst + fx == 0
  if fx > 0 or new and not only then t[1] = off end
  if C.cfg.instcats == 1 and (c == NONE or not C.just_inst(c)) and (inst > 0 or new) then t[#t+1] = ioff end
  return t
end
local function in_picker(c, t)
  for _, l in ipairs(t) do if not l[c == NONE and C.OTHER or c] then return true end end
  return #t == 0
end
local function changes()
  local t = {}
  for _, g in ipairs(all) do if sig(g) ~= g.was then t[#t+1] = g end end
  return t
end
local function unsaved() return #changes() > 0 or #ops > 0 or off_sig(off) ~= off_was or off_sig(ioff) ~= ioff_was or C.order ~= ord_was end
local function filter()
  local words = {}
  for w in C.lower(query):gmatch("%S+") do words[#words+1] = w end
  local a, b = {}, {}
  for _, g in ipairs(all) do
    if mine(g) and (cur == NONE and #g.cats == 0 or cur ~= NONE and has(g, cur)) then a[#a+1] = g end
    local ok, s = mine(g), g.search .. " " .. C.lower(table.concat(g.cats, " "))
    for _, w in ipairs(words) do ok = ok and s:find(w, 1, true) ~= nil end
    if ok then b[#b+1] = g end
  end
  shown[MID], shown[RIGHT] = a, b
end
-- The order of the categories is the one they have in the picker. From A to Z and from Z to A instruments come before the effects there, when they have
-- categories. t: the names; first: the ones of instruments
local full, first = {}, {}
local function arrange(t)
  local apart = C.cfg.instcats == 1 and not C.own_order()
  table.sort(t, function(a, b)
    if apart and first[a] ~= first[b] then return first[a] ~= nil end
    return C.before(a, b)
  end)
  return t
end
local function arranged(s, t)                                 -- a copy of t in the order s
  local now = C.order
  C.use_order(s)
  local l = arrange({ table.unpack(t) })
  C.use_order(now)
  return l
end
local function same(a, b) return table.concat(a, "|") == table.concat(b, "|") end
local function names() local t = {}; for _, c in ipairs(cats) do if c.name ~= NONE then t[#t+1] = c.name end end return t end
local function sort_now() local t = names(); return same(t, arranged("", t)) and 1 or same(t, arranged("|desc", t)) and 2 or 3 end
local function reorder(t)                                     -- t: what the column shows, in its new order. The others stay where they are
  local mine, k, l = {}, 0, {}
  for _, c in ipairs(t) do mine[c] = true end
  for i, c in ipairs(full) do if mine[c] then k = k + 1; l[i] = t[k] else l[i] = c end end
  C.use_order(same(l, arranged("", l)) and "" or same(l, arranged("|desc", l)) and "|desc" or table.concat(l, "|"))
end
local function refresh()
  local n, none = {}, { 0, 0 }                                -- instruments, others
  for _, g in ipairs(all) do
    local i = g.inst and 1 or 2
    if mine(g) then
      if #g.cats == 0 then none[i] = none[i] + 1 end
      for _, c in ipairs(g.cats) do n[c] = n[c] or { 0, 0 }; n[c][i] = n[c][i] + 1; empty[c] = nil end
    end
  end
  for c in pairs(empty) do n[c] = { 0, 0 } end
  cats = {}
  local every = {}
  for c in pairs(empty) do every[c] = { 0, 0 } end
  for _, g in ipairs(all) do for _, c in ipairs(g.cats) do local k = every[c] or { 0, 0 }; every[c] = k; local i = g.inst and 1 or 2; k[i] = k[i] + 1 end end
  full, first = {}, {}
  for c, k in pairs(every) do full[#full+1] = c; if k[1] > 0 and k[1] >= k[2] then first[c] = true end end
  for _, c in ipairs(arrange(full)) do
    local k = n[c]
    if k then cats[#cats+1] = { name = c, n = k[1] + k[2], off = lists(c, k[1], k[2]) } end
  end
  table.insert(cats, 1, { name = NONE, n = none[1] + none[2], off = lists(NONE, none[1], none[2]) })
  local still = cur == NONE
  for _, c in ipairs(cats) do if c.name == cur then still = true end end
  if not still then cur = cats[2] and cats[2].name or NONE end
  filter()
end
local function show(c) if c ~= cur then cur = c; sel[MID], anchor[MID] = {}, nil; U.pos[MID] = 0; filter() end end
local function plural(n, w) return n .. " " .. w .. (n == 1 and "" or "s") end

local function add(list, c)
  local n = 0
  for _, g in ipairs(list) do if not has(g, c) then g.cats[#g.cats+1] = c; n = n + 1 end end
  status = n > 0 and ("Added to %s: %s"):format(c, plural(n, "plugin")) or "Already in " .. c
  refresh()
end
local function drop(list, c)                                  -- c: a category, or nil for all of them
  local n = 0
  for _, g in ipairs(list) do
    local t = {}
    for _, k in ipairs(g.cats) do if c and k ~= c then t[#t+1] = k end end
    if #t ~= #g.cats then g.cats = t; n = n + 1 end
  end
  if c and cur == c then empty[c] = true end                  -- the category stays in the list when its last plugin leaves
  status = ("Removed%s: %s"):format(c and " from " .. c or "", plural(n, "plugin"))
  sel[MID] = {}
  refresh()
end
local function move(list, from, to)
  if from == to then return end
  if from ~= NONE then drop(list, from) end
  add(list, to)
  status = ("Moved to %s: %s"):format(to, plural(#list, "plugin"))
end

local function ask(title, text)                               -- a name for a category, or nil
  local ok, s = r.GetUserInputs(title, 1, "Name,extrawidth=160", text)
  if not ok then return end
  s = s:gsub("[|=\r\n\t]", " "):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  if s == "" then return end
  for _, c in ipairs(cats) do if c.name ~= NONE and c.name ~= text and C.lower(c.name) == C.lower(s) then return c.name, true end end
  for _, g in ipairs(all) do for _, c in ipairs(g.cats) do if c ~= text and C.lower(c) == C.lower(s) then return c, false end end end      -- effects have it: the same spelling
  return s, false
end
local function new_cat(list)
  local c, old = ask("New category", "")
  if not c then return end
  if not old then empty[c] = "new" end
  if list then add(list, c) end
  refresh(); show(c)
  if not list then status = old and "There is a category " .. c .. " already" or "Now drag plugins into " .. c end
end
-- Effects are in it too, but only instruments are shown: they keep it, and so does everything that is not installed
local function shared(c)
  if only then for _, g in ipairs(all) do if not g.inst and has(g, c) then return true end end end
  return false
end
local function rename(c)
  local s, old = ask("Rename category", c)
  if not s or s == c then return end
  if old and r.ShowMessageBox(("There is a category %s already. Put the plugins of both into it?"):format(s), "Plugin Picker", 4) ~= 6 then return end
  local both = shared(c)
  for _, g in ipairs(all) do
    if mine(g) and has(g, c) then
      local t, seen = {}, {}
      for _, k in ipairs(g.cats) do if k == c then k = s end; if not seen[k] then seen[k] = true; t[#t+1] = k end end
      g.cats = t
    end
  end
  if empty[c] then local e = empty[c]; empty[c] = nil; if not old then empty[s] = e end end
  for _, l in ipairs(both and { ioff } or { off, ioff }) do if l[c] then l[c] = nil; if not old then l[s] = true end end end
  if not both then ops[#ops+1] = { c, s } end
  if C.own_order() then                                       -- keeps its place
    local t = {}
    for k in C.order:gmatch("[^|]+") do if k ~= s or not old then t[#t+1] = k == c and not old and (both and c .. "|" .. s or s) or k end end
    C.use_order(table.concat(t, "|"))
  end
  if cur == c then cur = s end
  status = c .. " is now " .. s
  refresh()
end
local function delete(c)
  local n, both = 0, shared(c)
  for _, g in ipairs(all) do
    if mine(g) and has(g, c) then
      local t = {}
      for _, k in ipairs(g.cats) do if k ~= c then t[#t+1] = k end end
      g.cats = t; n = n + 1
    end
  end
  empty[c], ioff[c] = nil, nil
  if not both then off[c] = nil; ops[#ops+1] = { c, false } end
  if cur == c then sel[MID] = {} end
  status = ("Deleted %s. %s left it"):format(c, plural(n, "plugin"))
  refresh()
end

local function save()
  local list = changes()
  local lost = {}
  for c, e in pairs(empty) do if e == "new" then lost[#lost+1] = c end end
  if #lost > 0 and r.ShowMessageBox("REAPER keeps only categories that have plugins. These are empty and will not be saved:\n\n" .. table.concat(lost, "\n") .. "\n\nSave the rest?", "Plugin Picker", 4) ~= 6 then return false end
  if #list > 0 or #ops > 0 then
    local ok, err = C.save_tags(list, ops)
    if not ok then r.ShowMessageBox(err, "Plugin Picker", 0) return false end
    -- what the picker and Stream Deck show follows
    if not (r.PluginPicker_ReloadCategories and r.PluginPicker_ReloadCategories()) then
      r.ShowMessageBox("Saved. To see it in REAPER's own FX browser, press F5 there or restart REAPER.", "Plugin Picker", 0)
    end
  end
  if off_sig(off) ~= off_was then
    C.set_hidden_cats(off)
    if next(off) then C.set("catmode", 1) end                 -- the same as "Only selected" in Settings
  end
  if off_sig(ioff) ~= ioff_was then
    C.set_hidden_cats(ioff, true)
    if next(ioff) then C.set("instmode", 1) end
  end
  if unsaved() then
    C.set_order(C.order)
    C.write_view(C.load_list(), "")
  end
  return true
end

---------------------------------------------------------------- selecting
local function picked(col)
  local t = {}
  for _, g in ipairs(shown[col]) do if sel[col][g] then t[#t+1] = g end end
  return t
end
local function click_row(col, i)
  local l, s, g = shown[col], sel[col], shown[col][i]
  if m.shift and anchor[col] then
    local a, b = math.min(anchor[col], i), math.max(anchor[col], i)
    if not m.cmd then s = {}; sel[col] = s end
    for k = a, math.min(b, #l) do s[l[k]] = true end
  elseif m.cmd then s[g] = not s[g] or nil; anchor[col] = i
  else sel[col] = { [g] = true }; anchor[col] = i end
end

---------------------------------------------------------------- menus
local function cat_entries(skip, fn)                          -- entries for a submenu, and what each of them does
  local t, act = {}, {}
  for _, c in ipairs(cats) do
    if c.name ~= NONE and c.name ~= skip then t[#t+1] = c.name; act[#act+1] = function() fn(c.name) end end
  end
  return t, act
end
local function run_menu(t, act) local n = U.menu(t); if act[n] then act[n]() end end
local function menu_cat(c)
  if not c or c == NONE then return run_menu({ "New category…" }, { function() new_cat() end }) end
  run_menu({ "New category…", "", "Rename…", "Delete" }, { function() new_cat() end, function() rename(c) end, function() delete(c) end })
end
local function menu_right()
  local list = picked(RIGHT)
  if #list == 0 then return end
  local t, act = {}, {}
  if cur ~= NONE then t[1] = "Add to " .. cur; act[1] = function() add(list, cur) end end
  local s, a = cat_entries(cur, function(c) add(list, c) end)
  if #s > 0 then t[#t+1] = { "Add to", sub = s }; for _, f in ipairs(a) do act[#act+1] = f end end
  t[#t+1] = "New category with " .. (#list == 1 and "this plugin…" or "these plugins…"); act[#act+1] = function() new_cat(list) end
  t[#t+1] = ""
  t[#t+1] = "Remove from all categories"; act[#act+1] = function() drop(list) end
  run_menu(t, act)
end
local function menu_mid()
  local list = picked(MID)
  if #list == 0 then return end
  local t, act = {}, {}
  if cur ~= NONE then t[1] = "Remove from " .. cur; act[1] = function() drop(list, cur) end end
  local from = cur
  local s, a = cat_entries(cur, function(c) move(list, from, c) end)
  if #s > 0 then t[#t+1] = { cur == NONE and "Add to" or "Move to", sub = s }; for _, f in ipairs(a) do act[#act+1] = f end end
  if cur ~= NONE and #s > 0 then
    s, a = cat_entries(cur, function(c) add(list, c) end)
    t[#t+1] = { "Also add to", sub = s }; for _, f in ipairs(a) do act[#act+1] = f end
  end
  t[#t+1] = "New category with " .. (#list == 1 and "this plugin…" or "these plugins…"); act[#act+1] = function() new_cat(list) end
  run_menu(t, act)
end

local function menu_sort()
  local now = sort_now()
  local t = { { "A to Z", checked = now == 1 }, { "Z to A", checked = now == 2 } }
  if now == 3 then t[3] = ""; t[4] = { "Your own order", checked = true, off = true } end
  local n = U.menu(t)
  if n ~= 1 and n ~= 2 then return end
  reorder(arranged(n == 1 and "" or "|desc", names()))
  status = "Categories from " .. t[n][1]
  refresh()
end

---------------------------------------------------------------- columns
local RH = T.listrow
local function row_back(x, y, w, on, strong, hot)
  if on then U.color(strong and T.accent or T.btnhot); U.rrect(x + 4, y, w - 14, RH, T.pick)
  elseif hot then U.color(T.line); U.rrect(x + 4, y, w - 14, RH, T.pick) end
end
local function frame(x, y, w, h, hot)
  U.color(hot and T.accent or T.card); U.rrect(x, y, w, h, T.radius)
  if hot then U.color(T.card); U.rrect(x + 2, y + 2, w - 4, h - 4, T.radius - 2) end
end

local target                                                  -- where the dragged plugins would go
local function column_left(x, y, w, h)
  frame(x, y, w, h)
  U.start(LEFT, x + 3, y + 7, w - 6, h - 14, T.card)
  for i, c in ipairs(cats) do
    local ry = (i - 1) * RH
    local over = U.over(0, ry, w - 6, RH) or drag and m.x >= x and m.x < x + w - 12 and m.y >= y + 7 and m.y < y + h - 7 and m.y - U.oy >= ry and m.y - U.oy < ry + RH
    local on = c.name == cur
    local aim = drag and over and c.name ~= NONE and not (drag.from == MID and c.name == cur)
    if aim then target = c.name end
    if lift and c.name == lift.name then U.color(T.line); U.rrect(4, ry, w - 20, RH, T.pick) else      -- its place is empty while it is dragged
    row_back(0, ry, w - 6, on or aim, focus == LEFT and not drag or aim, over and not drag and not lift)
    local lit = (on and focus == LEFT and not drag or aim) and T.on
    U.text(U.BODY, c.name == NONE and "No category" or c.name, 13, ry, w - 62, RH, 4, lit or (c.name == NONE or not in_picker(c.name, c.off)) and T.dim or T.text)
    U.text(U.SMALL, tostring(c.n), w - 56, ry, 34, RH, 6, lit or T.dim)
    end
    if U.pressed(0, ry, w - 20, RH) or m.right and U.over(0, ry, w - 20, RH) then
      show(c.name); focus = LEFT
      if m.pressed and c.name ~= NONE then m.from = { col = LEFT, name = c.name } end
    end
    if m.double and U.over(0, ry, w - 20, RH) and c.name ~= NONE then m.edit = c.name end
  end
  if lift then                                                -- a line where it would go
    lift.at = nil
    if m.x >= x - 30 and m.x < x + w + 30 then
      lift.at = math.max(2, math.min(#cats + 1, (m.y - U.oy + RH / 2) // RH + 1))
      U.color(T.accent); U.rrect(6, (lift.at - 1) * RH - 1.5, w - 24, 3, 1.5)
    end
  end
  if drag or lift then                                        -- near the edge the list moves along
    if m.x >= x and m.x < x + w then
      if m.y < y + 26 then U.pos[LEFT] = (U.pos[LEFT] or 0) - 6 elseif m.y > y + h - 26 then U.pos[LEFT] = (U.pos[LEFT] or 0) + 6 end
    end
  end
  U.stop(#cats * RH)
  if m.right and U.over(x, y, w, h) then
    local i = (m.y - y - 7 + (U.pos[LEFT] or 0)) // RH + 1
    m.menu = function() menu_cat(cats[math.floor(i)] and cats[math.floor(i)].name) end
  end
end

local function column(col, x, y, w, h, hot, hint)
  frame(x, y, w, h, hot)
  local l, s = shown[col], sel[col]
  U.start(col, x + 3, y + 7, w - 6, h - 14, T.card)
  local p = U.pos[col] or 0
  local rows_w = w - 20
  for i = math.max(1, math.floor(p / RH)), math.min(#l, math.ceil((p + h) / RH) + 1) do
    local g, ry = l[i], (i - 1) * RH
    local on, over = s[g], U.over(0, ry, rows_w, RH)
    row_back(0, ry, w - 6, on, focus == col, over and not drag)
    local lit = on and focus == col and T.on
    local side = col == MID and g.vendor or table.concat(g.cats, ", ")
    local sw = math.min(U.width(U.SMALL, side) + 4, (w - 40) * .45)
    U.text(U.BODY, g.name, 13, ry, w - 50 - sw, RH, 4, lit or T.text)
    U.text(U.SMALL, side, w - 22 - sw, ry, sw, RH, 6, lit or T.dim)
    if over and (m.pressed or m.right) then
      focus = col
      if m.right then if not on then sel[col] = { [g] = true }; anchor[col] = i end
      elseif on and not m.shift and not m.cmd then m.later = { col, i }      -- may be the start of a drag
      else click_row(col, i) end
      if m.pressed then m.from = { col = col } end
      if m.double and col == RIGHT and cur ~= NONE then add({ g }, cur); m.from = nil end
    end
  end
  U.stop(#l * RH)
  if #l == 0 then U.para(U.SMALL, hint, x + 20, y + h / 2 - 14, w - 40, T.dim) end
  if U.over(x, y, w, h) then
    if m.right and #l > 0 then m.menu = col == MID and menu_mid or menu_right end
    if (m.pressed or m.right) and m.y > y + 7 + #l * RH - (U.pos[col] or 0) then sel[col] = {}; m.menu = nil end      -- empty space
  end
end

---------------------------------------------------------------- keyboard
local function arrow(d)
  if focus == LEFT then
    for i, c in ipairs(cats) do if c.name == cur then
      local n = cats[math.max(1, math.min(#cats, i + d))]
      show(n.name); U.reveal(LEFT, (math.max(1, math.min(#cats, i + d)) - 1) * RH, RH, U.H - 170) return
    end end
  end
  local col = focus == MID and MID or RIGHT
  local l = shown[col]
  if #l == 0 then return end
  local i = math.max(1, math.min(#l, (anchor[col] or (d > 0 and 0 or 2)) + d))
  sel[col] = { [l[i]] = true }; anchor[col] = i; focus = col
  U.reveal(col, (i - 1) * RH, RH, U.H - 170)
end
local function type_query(s) query = s; focus = "search"; sel[RIGHT], anchor[RIGHT] = {}, nil; U.pos[RIGHT] = 0; filter() end
local want                                                    -- "save" | "cancel"
local function key(k)
  k = math.floor(k)
  if k == 27 then if query ~= "" then type_query("") else want = "cancel" end
  elseif k == 19 then want = "save"                           -- Ctrl/Cmd+S
  elseif k == 6 then focus = "search"                         -- Ctrl/Cmd+F
  elseif k == 1 then                                          -- Ctrl/Cmd+A
    local col = focus == MID and MID or RIGHT
    sel[col] = {}
    for _, g in ipairs(shown[col]) do sel[col][g] = true end
    focus = col
  elseif k == 30064 then arrow(-1) elseif k == 1685026670 then arrow(1)
  elseif k == 13 then if cur ~= NONE and #picked(RIGHT) > 0 and focus == RIGHT then add(picked(RIGHT), cur) end
  elseif k == 8 or k == 6579564 then
    if focus == MID and cur ~= NONE then if #picked(MID) > 0 then drop(picked(MID), cur) end
    elseif focus ~= LEFT and k == 8 and query ~= "" then type_query((query:gsub("[%z\1-\127\194-\244][\128-\191]*$", ""))) end
  else
    local cp = k >> 24 == 0x75 and k & 0xffffff or k >= 32 and k < 256 and k ~= 127 and k
    if cp and not m.cmd then type_query(query .. utf8.char(cp)) end
  end
end

---------------------------------------------------------------- window
-- "Show in Picker" for the selected category. Plugins without a category are under Other there.
local function show_box(xr, yc)
  local l = {}
  for _, k in ipairs(cats) do if k.name == cur then l = k.off end end
  local c, on, fixed = cur == NONE and C.OTHER or cur, in_picker(cur, l), #l == 0      -- fixed: instruments that are under one name, always
  local hit, w = U.checkbox("Show in Picker", on, xr, yc, fixed)
  if hit and fixed then status = "Only instruments here. The picker shows them under " .. (C.cfg.instcats == 1 and C.OTHER or C.INST) .. "."
  elseif hit then
    for _, t in ipairs(l) do t[c] = on or nil end
    status = c .. (on and " is hidden in the picker. Its plugins stay under All." or " is shown in the picker.")
  end
  return w
end
local function draw()
  local W, H, pad = U.W, U.H, 14
  local top, bottom = pad + T.btnh + 10, H - T.btnh - 2*pad
  local h = bottom - top
  local w1 = 216
  local w2 = math.floor((W - 2*pad - w1 - 2*12) * .46)
  local x1, x2 = pad, pad + w1 + 12
  local x3 = x2 + w2 + 12
  local w3 = W - pad - x3
  target = nil

  U.text(U.TITLE, "Categories", x1 + 4, pad, w1 - 50 - U.button_w("Sort By"), T.btnh, 4, T.text)
  if U.button("+", x1 + w1 - 34, pad, 34) then m.menu = function() new_cat() end end
  local ow = U.button_w("Sort By")
  if U.button("Sort By", x1 + w1 - 40 - ow, pad, ow) then m.menu = menu_sort end
  local bw = show_box(x2 + w2 - 4, pad + T.btnh / 2)
  U.text(U.TITLE, cur == NONE and "No category" or cur, x2 + 4, pad, w2 - bw - 20, T.btnh, 4, T.text)
  local tw = only and 138 or 108
  U.text(U.TITLE, only and "All instruments" or "All plugins", x3 + 4, pad, tw - 8, T.btnh, 4, T.text)
  local sx = x3 + tw
  local q = U.search(query, sx, pad - 1, w3 - tw, focus == "search", "Search")
  if q ~= query then type_query(q) elseif U.pressed(sx, pad, w3 - tw, T.btnh) then focus = "search" end

  column_left(x1, top, w1, h)
  local in_mid = drag and m.x >= x2 and m.x < x2 + w2 and m.y >= top and m.y < bottom
  local in_right = drag and m.x >= x3 and m.x < x3 + w3 and m.y >= top and m.y < bottom
  if in_mid and drag.from == RIGHT and cur ~= NONE then target = cur end
  if in_right and drag.from == MID and cur ~= NONE then target = NONE end
  column(MID, x2, top, w2, h, in_mid and target == cur and drag.from == RIGHT,
    cur == NONE and "Every plugin has a category." or "Drag plugins here from the right column.")
  column(RIGHT, x3, top, w3, h, in_right and target == NONE, "No plugin matches the search.")

  local cw, sw = U.button_w("Cancel"), U.button_w("Save")
  local by = H - pad - T.btnh
  local first, second = C.os == "win" and sw or cw, C.os == "win" and cw or sw
  local bx2, bx1 = W - pad - second, W - pad - second - 8 - first       -- Windows has Save on the left
  if U.button("Cancel", C.os == "win" and bx2 or bx1, by, cw) then want = "cancel" end
  if U.button("Save", C.os == "win" and bx1 or bx2, by, sw, true) then want = "save" end
  U.text(U.SMALL, status or (MAC and "Drag plugins to a category, or a category to another place. Cmd or Shift selects several, right-click for more." or "Drag plugins to a category, or a category to another place. Ctrl or Shift selects several, right-click for more."),
    pad + 4, by, bx1 - pad - 16, T.btnh, 4, T.dim)

  -- dragging
  if m.from and m.down and not drag and not lift and math.abs(m.x - m.px) + math.abs(m.y - m.py) > 5 then
    if m.from.name then lift = { name = m.from.name }
    else
      drag = { from = m.from.col, list = picked(m.from.col) }
      m.later = nil
      if #drag.list == 0 then drag = nil; m.from = nil end
    end
  end
  if lift then
    local w = math.min(200, U.width(U.BODY, lift.name) + 24)
    U.color(T.accent); U.rrect(m.x + 10, m.y + 6, w, 26, 8)
    U.text(U.BODY, lift.name, m.x + 22, m.y + 6, w - 22, 26, 4, T.on)
  end
  if drag then
    local s = #drag.list == 1 and drag.list[1].name or plural(#drag.list, "plugin")
    local verb = target == NONE and "Remove: " or ""
    local w = math.min(260, U.width(U.BODY, verb .. s) + 24)
    U.color(target and T.accent or T.btnhot); U.rrect(m.x + 10, m.y + 6, w, 26, 8)
    U.text(U.BODY, verb .. s, m.x + 22, m.y + 6, w - 22, 26, 4, target and T.on or T.text)
  end
  if m.released then
    if lift then
      local t, to = {}, lift.at
      for i, c in ipairs(cats) do
        if i == to then t[#t+1] = lift.name end
        if c.name ~= NONE and c.name ~= lift.name then t[#t+1] = c.name end
      end
      if to == #cats + 1 then t[#t+1] = lift.name end
      if to and not same(t, names()) then reorder(t); status = "Moved " .. lift.name; refresh() end
      lift = nil
    elseif drag then
      local d, to = drag, target
      drag = nil
      if to == NONE then drop(d.list, cur)
      elseif to and d.from == MID then move(d.list, cur, to)
      elseif to then add(d.list, to) end
    elseif m.later then click_row(m.later[1], m.later[2]) end
    m.from, m.later = nil, nil
  end
end

local function finish() gfx.quit(); if back then C.run("PluginPicker_Settings.lua") end end
local started
local function loop()
  if not U.frame() then                                       -- closed with the button of the window
    if all and unsaved() and r.ShowMessageBox("Save the changes to your categories?", "Plugin Picker", 4) == 6 then save() end
    r.DeleteExtState("PluginPicker", "page", false)
    return
  end
  if not all then                                             -- one picture first: the plugin list can take a while
    U.text(U.BODY, "Reading the plugin list…", 0, 0, U.W, U.H, 5, T.dim)
    U.done()
    if started then
      all = C.catalogue()
      for _, g in ipairs(all) do g.was = sig(g) end
      cur = NONE; refresh()
      if cats[2] then show(cats[2].name) end
      focus = LEFT
    end
    started = true
    r.defer(loop) return
  end
  if U.key > 0 then key(U.key) end
  draw()
  U.done()
  if m.menu then local f = m.menu; m.menu = nil; m.from = nil; f() end      -- menus and questions hold everything up, so after drawing
  if m.edit then local c = m.edit; m.edit = nil; m.from = nil; rename(c) end
  if want == "cancel" and unsaved() and r.ShowMessageBox("Discard the changes to your categories?", "Plugin Picker", 4) ~= 6 then want = nil end
  if want == "save" and not save() then want = nil end
  if want then finish() return end
  r.defer(loop)
end
U.open(only and "Plugin Picker: Manage Instruments" or "Plugin Picker: Manage Categories", 980, 640)
loop()
