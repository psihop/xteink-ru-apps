local kit = (function()
  local kit = {}
  kit.W, kit.H = 480, 800

  function kit.sync_dims()
    pcall(function()
      if ctx.screen then
        local sw = tonumber(ctx.screen.width or ctx.screen.w)
        local sh = tonumber(ctx.screen.height or ctx.screen.h)
        if sw and sh and sw > 100 and sh > 100 then kit.W, kit.H = sw, sh end
      end
    end)
  end

  local font_cache = {}
  function kit.font(name)
    if font_cache[name] then return font_cache[name] end
    local F = ctx.fonts
    if not F then return nil end
    local f
    if type(name) == 'number' then
      local ok, res = pcall(function() return F:size(name) end)
      f = ok and res or F.medium
    else
      f = F[name]
    end
    if f then font_cache[name] = f end
    return f
  end

  local width_cache, width_cnt = {}, 0
  function kit.width(f, s)
    s = tostring(s or '')
    if s == '' then return 0 end
    local key = tostring(f) .. '\0' .. s
    local hit = width_cache[key]
    if hit then return hit end
    local ok, w = pcall(function() return f:measure(s) end)
    local res = (ok and type(w) == 'number' and w > 0) and w or (#s * 11)
    if width_cnt >= 500 then width_cache, width_cnt = {}, 0 end
    width_cache[key] = res
    width_cnt = width_cnt + 1
    return res
  end

  local lh_cache = {}
  function kit.line_h(name)
    if lh_cache[name] then return lh_cache[name] end
    local ok, h = pcall(function() return kit.font(name).line_height end)
    local res = (ok and tonumber(h) and tonumber(h) > 0) and tonumber(h)
      or (type(name) == 'number' and name * 5 // 4)
      or (name == 'large' and 30 or name == 'small' and 20 or 24)
    lh_cache[name] = res
    return res
  end

  function kit.drop_last(s) return (s:gsub('[%z\1-\127\192-\255][\128-\191]*$', '')) end

  function kit.short(s, n)
    s = tostring(s)
    if utf8.len(s) and utf8.len(s) <= n then return s end
    local res, cnt = '', 0
    for _, c in utf8.codes(s) do
      if cnt >= n then return res .. '...' end
      res = res .. utf8.char(c)
      cnt = cnt + 1
    end
    return res
  end

  function kit.fit_px(s, fname, maxw)
    s = tostring(s or '')
    local f = kit.font(fname)
    if kit.width(f, s) <= maxw then return s end
    while #s > 1 and kit.width(f, s .. '...') > maxw do s = kit.drop_last(s) end
    return s .. '...'
  end

  function kit.wrap(s, fname, maxw)
    local f, out = kit.font(fname), {}
    for para in (tostring(s) .. '\n'):gmatch('([^\n]*)\n') do
      local line = ''
      for word in para:gmatch('[^ \t]+') do
        local cand = line == '' and word or (line .. ' ' .. word)
        if line ~= '' and kit.width(f, cand) > maxw then out[#out + 1] = line; line = word else line = cand end
      end
      out[#out + 1] = line
    end
    return out
  end
  function kit.read(name)
    local ok, s = pcall(function() return ctx.storage:read(name) end)
    return (ok and type(s) == 'string') and s or nil
  end
  function kit.write(name, s) pcall(function() ctx.storage:write(name, s) end) end
  function kit.files_dir(fallback)
    local ok, p = pcall(function() return ctx.files and ctx.files.path end)
    if ok and type(p) == 'string' and p ~= '' then return (p:gsub('^/', '')) end
    return fallback
  end
  function kit.kv(s)
    local t = {}
    for k, v in (s or ''):gmatch('([%w_]+)=([^\n]*)') do t[k] = (v:gsub('%s+$', '')) end
    return t
  end
  function kit.now_ms()
    local ok, t = pcall(function() return ctx.clock:millis() end)
    if ok and tonumber(t) and tonumber(t) > 0 then return tonumber(t) end
    local ok2, d = pcall(function() return ctx.clock:now() end)
    if ok2 and type(d) == 'table' then return ((tonumber(d.epoch_sec) or 0) % 1000000) * 1000 + (tonumber(d.ms) or 0) end
    return nil
  end
  function kit.refresh() pcall(function() ctx:invalidate() end) end

  local KEY_GAP_MS = 250
  local last_key, last_key_ms = nil, nil
  function kit.key_accepted(ev)
    local ph = ev.phase or ev.action or ev.state
    if ph == 'up' or ph == 'release' or ph == 'released' or ev.pressed == false or ev.down == false then return false end
    local t = tonumber(ev.time_ms) or kit.now_ms()
    if t and last_key == ev.key and last_key_ms and t - last_key_ms >= 0 and t - last_key_ms < KEY_GAP_MS then return false end
    last_key, last_key_ms = ev.key, t
    return true
  end

  local BOX_X, ROW_H, GAP = 20, 44, 10
  local BOX_W = kit.W - 40
  local modal = nil
  function kit.show(m) modal = m end
  function kit.close() modal = nil end
  function kit.modal() return modal end

  local function layout(m)
    BOX_W = kit.W - 40
    local lines, is_land = {}, kit.W > kit.H
    if m.title then
      local tlines = kit.wrap(m.title, 'medium', BOX_W - 40)
      local max_tl = m.max_title_lines or (is_land and 2 or 6)
      for idx = 1, math.min(#tlines, max_tl) do
        local txt = tlines[idx]
        if idx == max_tl and #tlines > max_tl then txt = kit.fit_px(txt .. '...', 'medium', BOX_W - 40) end
        lines[#lines + 1] = { txt, 'medium' }
      end
    end
    for _k, s in ipairs(m.lines or {}) do
      for _j, l in ipairs(kit.wrap(s, 'small', BOX_W - 40)) do lines[#lines + 1] = { l, 'small' } end
    end
    local th = 0
    for _k, l in ipairs(lines) do th = th + kit.line_h(l[2]) + 4 end
    local h = 18 + th + 12 + #m.rows * (ROW_H + GAP) + 8
    local y = math.max(24, math.floor((kit.H - h) / 2))
    local btns, by = {}, y + 18 + th + 12
    for _k, row in ipairs(m.rows) do
      local n = #row
      local bw = math.floor((BOX_W - 40 - (n - 1) * GAP) / n)
      for k, btn in ipairs(row) do
        btns[#btns + 1] = { x = BOX_X + 20 + (k - 1) * (bw + GAP), y = by, w = bw, h = ROW_H, b = btn }
      end
      by = by + ROW_H + GAP
    end
    return lines, btns, y, h
  end

  function kit.button(gg, x, y, w, h, label, opts)
    opts = opts or {}
    local fname = opts.font or 'medium'
    local f, s = kit.font(fname), tostring(label)
    if fname == 'medium' and kit.width(f, s) > w - 8 then fname = 'small'; f = kit.font('small') end
    gg:rect(x, y, w, h, { line_width = opts.line_width or 2 })
    while #s > 1 and kit.width(f, s) > w - 8 do s = kit.drop_last(s) end
    gg:text(x + math.floor((w - kit.width(f, s)) / 2), y + math.floor((h - kit.line_h(fname)) / 2), s, { font = f })
  end

  function kit.draw_modal(gg)
    local lines, btns, y, h = layout(modal)
    gg:rect(BOX_X, y, BOX_W, h, { fill = true, color = 0 })
    gg:rect(BOX_X, y, BOX_W, h)
    gg:rect(BOX_X + 3, y + 3, BOX_W - 6, h - 6)
    local ty = y + 18
    for _k, l in ipairs(lines) do gg:text(BOX_X + 20, ty, l[1], { font = kit.font(l[2]) }); ty = ty + kit.line_h(l[2]) + 4 end
    for _k, bt in ipairs(btns) do
      local enabled = bt.b[3] ~= false
      kit.button(gg, bt.x, bt.y, bt.w, bt.h, enabled and bt.b[1] or ('(' .. bt.b[1] .. ')'), { line_width = enabled and 2 or 1 })
    end
  end

  function kit.tap_modal(x, y)
    if not modal then return false end
    local _l, btns, my, mh = layout(modal)
    for _k, bt in ipairs(btns) do
      if x >= bt.x and x < bt.x + bt.w and y >= bt.y and y < bt.y + bt.h then
        if bt.b[3] ~= false then bt.b[2]() end
        return true
      end
    end
    if (y < my or y > my + mh) and modal.cancel then modal.cancel() end
    return true
  end

  return kit
end)()
local DAY = 86400
local C = {}
do

C.MAXT = 2145916799

C.WDAY = { 'Вс', 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб' }
C.WDAY_LONG = { 'Воскресенье', 'Понедельник', 'Вторник', 'Среда', 'Четверг', 'Пятница', 'Суббота' }
C.MON = { 'янв', 'фев', 'мар', 'апр', 'май', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек' }
C.MON_GEN = { 'января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря' }
C.MONTH = { 'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь' }

function C.days(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end
function C.civil(z)
  z = z + 719468
  local era = z // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end
function C.month_len(y, m)
  if m == 12 then return 31 end
  return C.days(y, m + 1, 1) - C.days(y, m, 1)
end
function C.ts(y, m, d, h, mi, s)
  if y > 2037 then return C.MAXT end
  return C.days(y, m, d) * DAY + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end
function C.wday(day) return (day + 4) % 7 end

function C.clock()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' or not tonumber(t.epoch_sec) then return 0, 0 end
  local e = math.floor(tonumber(t.epoch_sec))
  local h = tonumber(t.hour)
  if not h then
    local l = tonumber(t.local_sec)
    if l and math.abs(l - e) <= 14 * 3600 then return e, ((math.floor(l) - e + 450) // 900) * 900 end
    return e, 0
  end
  local off = math.floor(h) * 3600 + math.floor(tonumber(t.minute) or 0) * 60 + math.floor(tonumber(t.second) or 0) - e % DAY
  if off > 14 * 3600 then off = off - DAY elseif off < -12 * 3600 then off = off + DAY end
  return e, ((off + 450) // 900) * 900
end

function C.hm(t)
  local s = t % DAY
  return string.format('%02d:%02d', s // 3600, s % 3600 // 60)
end
function C.date(day, long)
  local y, m, d = C.civil(day)
  if long then return C.WDAY_LONG[C.wday(day) + 1] .. ', ' .. d .. ' ' .. C.MON_GEN[m] .. ' ' .. y end
  return C.WDAY[C.wday(day) + 1] .. ', ' .. d .. ' ' .. C.MON[m]
end
function C.when(it)
  local d0 = it.s // DAY
  if it.ad then
    local last = (it.e - 1) // DAY
    if last <= d0 then return C.date(d0) .. ', весь день' end
    return C.date(d0) .. ' – ' .. C.date(last) .. ', весь день'
  end
  local d1 = it.e // DAY
  if it.e == it.s then return C.date(d0) .. ', ' .. C.hm(it.s) end
  if d1 == d0 or (d1 == d0 + 1 and it.e % DAY == 0) then return C.date(d0) .. ', ' .. C.hm(it.s) .. ' – ' .. C.hm(it.e) end
  return C.date(d0) .. ' ' .. C.hm(it.s) .. ' – ' .. C.date(d1) .. ' ' .. C.hm(it.e)
end

function C.width(f, s) return kit.width(f, s) end
function C.fit(f, s, maxw)
  s = tostring(s or '')
  if C.width(f, s) <= maxw then return s end
  while #s > 1 and C.width(f, s .. '…') > maxw do s = kit.drop_last(s) end
  return s .. '…'
end
function C.wrap(f, s, maxw)
  local out = {}
  for para in (tostring(s or '') .. '\n'):gmatch('([^\n]*)\n') do
    local line = ''
    for word in para:gmatch('[^ \t]+') do
      local cand = line == '' and word or (line .. ' ' .. word)
      if C.width(f, cand) <= maxw then line = cand
      else
        if line ~= '' then out[#out + 1] = line end
        local w = word
        while C.width(f, w) > maxw do
          local cut = w
          while #cut > 1 and C.width(f, cut) > maxw do cut = kit.drop_last(cut) end
          out[#out + 1] = cut
          w = w:sub(#cut + 1)
        end
        line = w
      end
    end
    out[#out + 1] = line
  end
  return out
end
function C.hash(s)
  local a, b = 1, 0
  for k = 1, #s do a = (a + s:byte(k)) % 65521; b = (b + a) % 65521 end
  return string.format('%04x%04x', b, a)
end
function C.cache_name(url) return 'c' .. C.hash(url) .. '.txt' end
local CP1251_MAP = {
  [168] = '\208\129', [184] = '\209\145', [170] = '\208\132', [186] = '\209\148',
  [175] = '\208\135', [191] = '\209\151', [178] = '\208\134', [179] = '\209\150',
  [185] = '\226\132\150', [171] = '\194\171', [187] = '\194\187', [150] = '\226\128\147', [151] = '\226\128\148'
}
for b = 192, 239 do CP1251_MAP[b] = string.char(208, b - 48) end
for b = 240, 255 do CP1251_MAP[b] = string.char(209, b - 112) end
local function ensure_utf8(s)
  if type(s) ~= 'string' or s == '' then return '' end
  if utf8.len(s) then return s end
  return (s:gsub('[\128-\255]', function(c) return CP1251_MAP[c:byte()] or '' end))
end

function C.parse_list(text)
  local out = {}
  for ln in (ensure_utf8(text) .. '\n'):gmatch('[^\n]+') do
    local l = ln:gsub('\r', ''):gsub('^[ \t]+', '')
    if l ~= '' and l:sub(1, 1) ~= '#' then
      local parts = {}
      for p in (l .. '|'):gmatch('([^|]*)|') do parts[#parts + 1] = p end
      local name, url, on = parts[1], parts[2], parts[3]
      if url and url:match('^local://') then
        out[#out + 1] = {
          name = (name and name:match('%S')) and (name:gsub('^[ \t]+', ''):gsub('[ \t]+$', '')) or 'Календарь',
          url = url,
          on = not (on and on:lower():match('^%s*off'))
        }
      end
    end
  end
  return out
end

function C.list_text(list)
  local out = { '# Календари: Имя|local://файл.ics|on (или off)' }
  for _k, c in ipairs(list) do out[#out + 1] = c.name:gsub('|', '/') .. '|' .. c.url .. '|' .. (c.on and 'on' or 'off') end
  return table.concat(out, '\n') .. '\n'
end

function C.parse_dt(v, off)
  local y, m, d, rest = v:match('^(%d%d%d%d)(%d%d)(%d%d)(.*)$')
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  local H, M, S, z = rest:match('^T(%d%d)(%d%d)(%d%d)(Z?)')
  if not H then return C.ts(y, m, d), true end
  local t = C.ts(y, m, d, tonumber(H), tonumber(M), tonumber(S))
  if z == 'Z' and t < C.MAXT then t = t + (off or 0) end
  return t, false
end

function C.parse_dur(v)
  local sign, body = v:match('^([+%-]?)P(.*)$')
  if not body then return nil end
  local dp, tp = body:match('^([^T]*)T?(.*)$')
  local s = 0
  local w = dp:match('(%d+)W'); if w then s = s + tonumber(w) * 7 * DAY end
  local d = dp:match('(%d+)D'); if d then s = s + tonumber(d) * DAY end
  local h = tp:match('(%d+)H'); if h then s = s + tonumber(h) * 3600 end
  local mi = tp:match('(%d+)M'); if mi then s = s + tonumber(mi) * 60 end
  local se = tp:match('(%d+)S'); if se then s = s + tonumber(se) end
  return sign == '-' and -s or s
end

local ENT = { nbsp = ' ', lt = '<', gt = '>', quot = '"', amp = '&', apos = "'", ['#39'] = "'" }
local function text_value(v, max)
  v = v:gsub('\\([nN,;\\])', function(c) if c == 'n' or c == 'N' then return '\n' end return c end)
  if v:find('<', 1, true) then
    v = v:gsub('<[Bb][Rr][^>]*>', '\n'):gsub('</?[Pp][^>]*>', '\n'):gsub('</?[Ll][Ii][^>]*>', '\n'):gsub('<[^>]*>', '')
    v = v:gsub('&(#?%w+);', function(e) return ENT[e] end)
  end
  v = v:gsub('\r', ''):gsub('[ \t]+\n', '\n'):gsub('\n\n\n+', '\n\n'):gsub('^[ \t\n]+', ''):gsub('[ \t\n]+$', '')
  return kit.short(v, max)
end

local function split_prop(l)
  local name, rest = l:match('^([%w%-]+)(.*)$')
  if not name then return nil end
  local c = rest:find(':', 1, true)
  if not c then return nil end
  local q = rest:find('"', 1, true)
  if q and q < c then
    local inq = false
    c = nil
    for k = 1, #rest do
      local ch = rest:byte(k)
      if ch == 34 then inq = not inq elseif ch == 58 and not inq then c = k; break end
    end
    if not c then return nil end
  end
  return name:upper(), rest:sub(1, c - 1), rest:sub(c + 1)
end

local WD = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }
function C.rule(rr, off)
  local r = { freq = 'DAILY', interval = 1 }
  for k, v in rr:gmatch('([^=;]+)=([^;]*)') do
    local key = k:upper()
    if key == 'FREQ' then r.freq = v:upper()
    elseif key == 'INTERVAL' then r.interval = math.max(1, tonumber(v) or 1)
    elseif key == 'COUNT' then r.count = tonumber(v)
    elseif key == 'UNTIL' then
      local t, ad = C.parse_dt(v, off)
      if t then r.till = ad and t + DAY - 1 or t end
    elseif key == 'BYDAY' then
      r.byday = {}
      for part in v:gmatch('[^,]+') do
        local n, wd = part:upper():match('^([+%-]?%d*)(%a%a)$')
        if wd and WD[wd] then r.byday[#r.byday + 1] = { n = tonumber(n), wd = WD[wd] } end
      end
    elseif key == 'BYMONTHDAY' then
      r.bymd = {}
      for part in v:gmatch('[^,]+') do if tonumber(part) then r.bymd[#r.bymd + 1] = tonumber(part) end end
    elseif key == 'BYMONTH' then
      r.bymonth = {}
      for part in v:gmatch('[^,]+') do if tonumber(part) then r.bymonth[tonumber(part)] = true end end
    end
  end
  return r
end
local WANT = { SUMMARY = true, DTSTART = true, DTEND = true, DURATION = true, LOCATION = true, DESCRIPTION = true,
               UID = true, RRULE = true, ['RECURRENCE-ID'] = true, STATUS = true, EXDATE = true }
local TEXT_MAX = { DESCRIPTION = 1600, SUMMARY = 500, LOCATION = 400 }

function C.parse_ics(raw_body, off)
  local body = ensure_utf8(raw_body):gsub('^\239\187\191', '')
  local events, moved = {}, {}
  local cur, depth = nil, 0

  local function finish(ev)
    if not ev.s then return end
    if not ev.e then ev.e = ev.dur and ev.s + ev.dur or (ev.ad and ev.s + DAY or ev.s) end
    if ev.e < ev.s then ev.e = ev.s end
    if ev.rid then
      ev.rr = nil
      if ev.uid then
        local l = moved[ev.uid] or {}
        l[#l + 1] = ev.rid
        moved[ev.uid] = l
      end
    end
    if ev.cancel then return end
    if ev.desc then ev.desc = text_value(ev.desc, 1500) end
    events[#events + 1] = ev
  end

  local function prop(l)
    local name, _params, v = split_prop(l)
    if not name then return end
    if name == 'BEGIN' then
      if v == 'VEVENT' then cur, depth = { ex = {}, sum = '' }, 0 elseif cur then depth = depth + 1 end
    elseif name == 'END' then
      if v == 'VEVENT' then
        if cur then finish(cur) end
        cur = nil
      elseif cur and depth > 0 then depth = depth - 1 end
    elseif cur and depth == 0 then
      if name == 'SUMMARY' then cur.sum = text_value(v, 300)
      elseif name == 'DTSTART' then cur.s, cur.ad = C.parse_dt(v, off)
      elseif name == 'DTEND' then cur.e = C.parse_dt(v, off)
      elseif name == 'DURATION' then cur.dur = C.parse_dur(v)
      elseif name == 'LOCATION' then cur.loc = text_value(v, 300)
      elseif name == 'DESCRIPTION' then cur.desc = v
      elseif name == 'UID' then cur.uid = v:sub(1, 80)
      elseif name == 'RRULE' then cur.rr = v
      elseif name == 'RECURRENCE-ID' then cur.rid = C.parse_dt(v, off)
      elseif name == 'STATUS' then cur.cancel = v:upper() == 'CANCELLED'
      elseif name == 'EXDATE' then
        for part in v:gmatch('[^,]+') do
          local t = C.parse_dt(part, off)
          if t then cur.ex[#cur.ex + 1] = t end
        end
      end
    end
  end

  local pos, n = 1, #body
  local parts, plen, pmax = nil, 0, 0
  while pos <= n do
    local e = body:find('\n', pos, true) or n + 1
    local last = e - 1
    if last >= pos and body:byte(last) == 13 then last = last - 1 end
    local c1 = body:byte(pos)
    if c1 == 32 or c1 == 9 then
      if parts and plen < pmax and last > pos then
        local piece = body:sub(pos + 1, math.min(last, pos + pmax - plen))
        parts[#parts + 1] = piece
        plen = plen + #piece
      end
    else
      if parts then prop(#parts == 1 and parts[1] or table.concat(parts)); parts = nil end
      local name = body:match('^[%w%-]+', pos)
      if name then
        name = name:upper()
        if name == 'BEGIN' or name == 'END' or (cur and depth == 0 and WANT[name]) then
          pmax = TEXT_MAX[name] or 3000
          parts = { body:sub(pos, math.min(last, pos + pmax - 1)) }
          plen = #parts[1]
        end
      end
    end
    pos = e + 1
  end
  if parts then prop(#parts == 1 and parts[1] or table.concat(parts)) end

  for _k, ev in ipairs(events) do
    local m = ev.rr and ev.uid and moved[ev.uid]
    if m then for _j, t in ipairs(m) do ev.ex[#ev.ex + 1] = t end end
  end
  return events
end

local ESC = { ['\\'] = '\\\\', ['\t'] = '\\t', ['\n'] = '\\n' }
local UNESC = { t = '\t', n = '\n', ['\\'] = '\\' }
local function esc(s) return (tostring(s or ''):gsub('[\\\t\n]', ESC)) end
local function unesc(s) return (s:gsub('\\(.)', UNESC)) end
local function fields(l)
  local out, pos = {}, 1
  while true do
    local i = l:find('\t', pos, true)
    if not i then out[#out + 1] = l:sub(pos); return out end
    out[#out + 1] = l:sub(pos, i - 1)
    pos = i + 1
  end
end

function C.cache_text(events, updated, off, bytes)
  local out = { '#cal\t' .. updated .. '\t' .. off .. '\t' .. (bytes or 0) .. '\t0' }
  for _k, ev in ipairs(events) do
    out[#out + 1] = table.concat({ ev.s, ev.e, ev.ad and 1 or 0, esc(ev.rr), table.concat(ev.ex or {}, ','),
                                   esc(ev.uid), esc(ev.sum), esc(ev.loc), esc(ev.desc) }, '\t')
  end
  return table.concat(out, '\n')
end

function C.load_cache(text)
  if not text or text:sub(1, 4) ~= '#cal' then return nil end
  local events, updated, bytes = {}, 0, 0
  for l in text:gmatch('[^\n]+') do
    local f = fields(l)
    if f[1] == '#cal' then
      updated, bytes = tonumber(f[2]) or 0, tonumber(f[4]) or 0
    elseif #f >= 9 and tonumber(f[1]) then
      local ex = {}
      for t in f[5]:gmatch('[^,]+') do ex[#ex + 1] = tonumber(t) end
      local d = unesc(f[9])
      events[#events + 1] = { s = tonumber(f[1]), e = tonumber(f[2]), ad = f[3] == '1', rr = f[4] ~= '' and unesc(f[4]) or nil,
                              ex = ex, uid = f[6] ~= '' and unesc(f[6]) or nil, sum = unesc(f[7]),
                              loc = f[8] ~= '' and unesc(f[8]) or nil, desc = d ~= '' and d or nil }
    end
  end
  return events, updated, bytes
end
function C.local_file(url) return url and url:match('^local://(.+)$') end

local function two(n) return string.format('%02d', n) end
local function ics_date(day)
  local y, m, d = C.civil(day)
  return string.format('%04d', y) .. two(m) .. two(d)
end
local function ics_time(t) return ics_date(t // DAY) .. 'T' .. two(t % DAY // 3600) .. two(t % 3600 // 60) .. two(t % 60) end
local ICS_ESC = { ['\\'] = '\\\\', [';'] = '\\;', [','] = '\\,', ['\n'] = '\\n' }
local function ics_esc(s) return (tostring(s):gsub('[\\;,\n]', ICS_ESC)) end
local function fold(l, out)
  local limit = 75
  while #l > limit do
    local cut_at = limit
    while cut_at > 1 and l:byte(cut_at + 1) and l:byte(cut_at + 1) >= 128 and l:byte(cut_at + 1) < 192 do cut_at = cut_at - 1 end
    out[#out + 1] = l:sub(1, cut_at)
    l = ' ' .. l:sub(cut_at + 1)
  end
  out[#out + 1] = l
end

function C.ics_text(events, utc_now)
  local out = {}
  fold('BEGIN:VCALENDAR', out)
  fold('VERSION:2.0', out)
  fold('PRODID:-//xteink-ru//Calendar//RU', out)
  fold('CALSCALE:GREGORIAN', out)
  local stamp = ics_time(utc_now or 0) .. 'Z'
  local seen = {}
  for k, ev in ipairs(events) do
    local uid = ev.uid or ('ev' .. k .. '-' .. (utc_now or 0) .. '@xteink')
    if seen[uid] then uid = uid .. '-' .. k end
    seen[uid] = true
    fold('BEGIN:VEVENT', out)
    fold('UID:' .. uid, out)
    fold('DTSTAMP:' .. stamp, out)
    if ev.ad then
      fold('DTSTART;VALUE=DATE:' .. ics_date(ev.s // DAY), out)
      fold('DTEND;VALUE=DATE:' .. ics_date(math.max(ev.e, ev.s + DAY) // DAY), out)
    else
      fold('DTSTART:' .. ics_time(ev.s), out)
      if ev.e > ev.s then fold('DTEND:' .. ics_time(ev.e), out) end
    end
    if ev.rr then fold('RRULE:' .. ev.rr, out) end
    if ev.ex and #ev.ex > 0 then
      local t = {}
      for _j, x in ipairs(ev.ex) do t[#t + 1] = ev.ad and ics_date(x // DAY) or ics_time(x) end
      fold('EXDATE' .. (ev.ad and ';VALUE=DATE:' or ':') .. table.concat(t, ','), out)
    end
    fold('SUMMARY:' .. ics_esc(ev.sum or ''), out)
    if ev.loc and ev.loc ~= '' then fold('LOCATION:' .. ics_esc(ev.loc), out) end
    if ev.desc and ev.desc ~= '' then fold('DESCRIPTION:' .. ics_esc(ev.desc), out) end
    fold('END:VEVENT', out)
  end
  fold('END:VCALENDAR', out)
  return table.concat(out, '\r\n') .. '\r\n'
end

local MAX_PERIODS = 3000

local function overlaps(s, e, w0, w1) return s < w1 and (e > w0 or (e == s and s >= w0)) end
local function instance(ev, s, e, cal)
  return { s = s, e = e, ad = ev.ad, sum = ev.sum, loc = ev.loc, desc = ev.desc, uid = ev.uid, cal = cal, ev = ev }
end

local function month_days(r, y, m, d0)
  local len = C.month_len(y, m)
  local first = C.days(y, m, 1)
  local out = {}
  if r.bymd then
    for _k, md in ipairs(r.bymd) do
      local d = md > 0 and md or len + md + 1
      if d >= 1 and d <= len then out[#out + 1] = first + d - 1 end
    end
  elseif r.byday then
    for _k, b in ipairs(r.byday) do
      local f = first + (b.wd - C.wday(first)) % 7
      if b.n and b.n > 0 then
        local d = f + (b.n - 1) * 7
        if d < first + len then out[#out + 1] = d end
      elseif b.n and b.n < 0 then
        local last = f + ((first + len - 1 - f) // 7) * 7
        local d = last + (b.n + 1) * 7
        if d >= first then out[#out + 1] = d end
      else
        local d = f
        while d < first + len do out[#out + 1] = d; d = d + 7 end
      end
    end
  elseif d0 <= len then
    out[1] = first + d0 - 1
  end
  table.sort(out)
  return out
end
function C.expand(ev, w0, w1, out, cal, off)
  if not ev.rr then
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
    return
  end
  local r = ev.rule
  if not r then r = C.rule(ev.rr, off); ev.rule = r end
  local ex = ev.exset
  if not ex then
    ex = {}
    for _k, t in ipairs(ev.ex or {}) do ex[t] = true end
    ev.exset = ex
  end
  local dur = ev.e - ev.s
  local sd, tod = ev.s // DAY, ev.s % DAY
  local y0, m0, d0 = C.civil(sd)
  local count, done = 0, false
  local wd0 = w0 // DAY

  local function take(day)
    local t = day * DAY + tod
    if t < ev.s then return end
    if (r.till and t > r.till) or t >= w1 or t > C.MAXT - dur then done = true; return end
    count = count + 1
    if not ex[t] and overlaps(t, t + dur, w0, w1) then out[#out + 1] = instance(ev, t, t + dur, cal) end
    if r.count and count >= r.count then done = true end
  end
  local function month_ok(day)
    if not r.bymonth then return true end
    local _y, m = C.civil(day)
    return r.bymonth[m] == true
  end
  local function wday_ok(day)
    if not r.byday then return true end
    local w = C.wday(day)
    for _k, b in ipairs(r.byday) do if b.wd == w then return true end end
    return false
  end

  if r.freq == 'DAILY' then
    local step, p = r.interval, sd
    if not r.count and p < wd0 - 1 then p = p + ((wd0 - 1 - p) // step) * step end
    for _i = 1, MAX_PERIODS * 4 do
      if p * DAY + tod >= w1 then break end
      if month_ok(p) and wday_ok(p) then take(p) end
      if done then break end
      p = p + step
    end
  elseif r.freq == 'WEEKLY' then
    local step = 7 * r.interval
    local ws = sd - (C.wday(sd) + 6) % 7
    local offs = {}
    if r.byday then
      for _k, b in ipairs(r.byday) do offs[#offs + 1] = (b.wd + 6) % 7 end
      table.sort(offs)
    else
      offs[1] = (C.wday(sd) + 6) % 7
    end
    if not r.count and ws < wd0 - 7 then ws = ws + ((wd0 - 7 - ws) // step) * step end
    for _i = 1, MAX_PERIODS do
      if ws * DAY >= w1 then break end
      for _k, o in ipairs(offs) do
        if month_ok(ws + o) then take(ws + o) end
        if done then break end
      end
      if done then break end
      ws = ws + step
    end
  elseif r.freq == 'MONTHLY' or r.freq == 'YEARLY' then
    local yearly = r.freq == 'YEARLY'
    local mi = y0 * 12 + (m0 - 1)
    local step = yearly and 12 * r.interval or r.interval
    if not r.count then
      local wy, wm = C.civil(wd0)
      local target = wy * 12 + wm - 1 - 12
      if mi < target then mi = mi + ((target - mi) // step) * step end
    end
    for _i = 1, MAX_PERIODS do
      local y, m = mi // 12, mi % 12 + 1
      if C.days(y, m, 1) * DAY >= w1 or y > 2037 then break end
      if yearly then
        local months = {}
        if r.bymonth then for k = 1, 12 do if r.bymonth[k] then months[#months + 1] = k end end else months[1] = m0 end
        for _k, mm in ipairs(months) do
          for _j, d in ipairs(month_days(r, y, mm, d0)) do take(d); if done then break end end
          if done then break end
        end
      elseif month_ok(C.days(y, m, 1)) then
        for _j, d in ipairs(month_days(r, y, m, d0)) do take(d); if done then break end end
      end
      if done then break end
      mi = mi + step
    end
  else
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
  end
end

function C.between(cals, w0, w1, off)
  local out, seen, list = {}, {}, {}
  for _k, cal in ipairs(cals) do
    if cal.on and cal.events then
      for _j, ev in ipairs(cal.events) do C.expand(ev, w0, w1, list, cal, off) end
    end
  end
  for _k, it in ipairs(list) do
    local key = it.uid and (it.uid .. '@' .. it.s)
    if not key or not seen[key] then
      if key then seen[key] = true end
      out[#out + 1] = it
    end
  end
  table.sort(out, function(a, b)
    local da, db = a.s // DAY, b.s // DAY
    if da ~= db then return da < db end
    if a.ad ~= b.ad then return a.ad == true end
    if a.s ~= b.s then return a.s < b.s end
    return (a.sum or '') < (b.sum or '')
  end)
  return out
end

function C.on_day(it, day)
  local d0, d1 = day * DAY, (day + 1) * DAY
  return it.s < d1 and (it.e > d0 or (it.e == it.s and it.s >= d0))
end
function C.by_day(insts, first, n)
  local t = {}
  for _k, it in ipairs(insts) do
    local a = math.max(first, it.s // DAY)
    local b = math.min(first + n - 1, (it.e > it.s and (it.e - 1) or it.e) // DAY)
    for d = a, b do
      local l = t[d]
      if not l then l = {}; t[d] = l end
      l[#l + 1] = it
    end
  end
  return t
end
end
local V = {}
do

function V.window(mode, day, ws)
  if mode == 'month' then
    local y, m = C.civil(day)
    local first = C.days(y, m, 1)
    local lead = (C.wday(first) - ws) % 7
    return first - lead, 42
  elseif mode == 'week' then
    return day - (C.wday(day) - ws) % 7, 7
  elseif mode == 'agenda' then
    return day, 60
  end
  return day, 1
end

function V.title(mode, day, ws)
  local y, m, d = C.civil(day)
  if mode == 'month' then return C.MONTH[m] .. ' ' .. y end
  if mode == 'week' then
    local a = V.window('week', day, ws)
    local y1, m1, d1 = C.civil(a)
    local y2, m2, d2 = C.civil(a + 6)
    if m1 == m2 then return d1 .. ' – ' .. d2 .. ' ' .. C.MON_GEN[m2] .. ' ' .. y2 end
    return d1 .. ' ' .. C.MON[m1] .. (y1 ~= y2 and (' ' .. y1) or '') .. ' – ' .. d2 .. ' ' .. C.MON[m2] .. ' ' .. y2
  end
  if mode == 'agenda' then return 'С ' .. d .. ' ' .. C.MON_GEN[m] .. ' ' .. y end
  return C.WDAY_LONG[C.wday(day) + 1] .. ', ' .. d .. ' ' .. C.MON_GEN[m] .. ' ' .. y
end

local function text(gg, x, y, s, f) gg:text(x, y, s, { font = f }) end

function V.month(gg, env, day, x, y, w, h)
  local hits = {}
  local yy, mm = C.civil(day)
  local first = C.days(yy, mm, 1)
  local len = C.month_len(yy, mm)
  local g0 = V.window('month', day, env.ws)
  local rows = (first - g0 + len + 6) // 7
  local cw = w // 7
  local fs, fm = env.font('small'), env.font('medium')
  local lh = env.lh('small')
  for k = 0, 6 do
    local s = C.WDAY[(env.ws + k) % 7 + 1]
    text(gg, x + k * cw + (cw - C.width(fs, s)) // 2, y, s, fs)
  end
  local top = y + lh + 4
  local ch = (h - lh - 4) // rows
  for r = 0, rows do gg:line(x, top + r * ch, x + 7 * cw, top + r * ch) end
  for k = 0, 7 do gg:line(x + k * cw, top, x + k * cw, top + rows * ch) end
  local by = C.by_day(env.insts, g0, rows * 7)
  local maxl = (ch - 28) // lh
  for i = 0, rows * 7 - 1 do
    local d = g0 + i
    local cx, cy = x + (i % 7) * cw, top + (i // 7) * ch
    local _y, _m, dn = C.civil(d)
    local inside = d >= first and d < first + len
    text(gg, cx + 5, cy + 3, tostring(dn), inside and fm or fs)
    if d == env.today then
      gg:rect(cx + 2, cy + 2, cw - 3, ch - 3, { line_width = 3 })
    end
    local list = by[d] or {}
    local ly = cy + 28
    for k, it in ipairs(list) do
      if k > maxl then break end
      if k == maxl and #list > maxl then
        text(gg, cx + 4, ly, '+' .. (#list - k + 1), fs)
        break
      end
      text(gg, cx + 4, ly, C.fit(fs, it.sum, cw - 7), fs)
      ly = ly + lh
    end
    hits[#hits + 1] = { x = cx, y = cy, w = cw, h = ch, day = d }
  end
  return hits
end

local function short_line(it, day)
  if it.ad or it.s < day * DAY then return it.sum end
  return C.hm(it.s) .. ' ' .. it.sum
end

function V.week(gg, env, day, x, y, w, h)
  local hits = {}
  local start = V.window('week', day, env.ws)
  local rh = h // 7
  local fs, fm, fl = env.font('small'), env.font('medium'), env.font('large')
  local lm = env.lh('medium')
  local by = C.by_day(env.insts, start, 7)
  local lw = 74
  for k = 0, 6 do
    local d = start + k
    local ry = y + k * rh
    local _y, m, dn = C.civil(d)
    text(gg, x + 6, ry + 6, C.WDAY[C.wday(d) + 1], fs)
    text(gg, x + 6, ry + 28, tostring(dn), fl)
    if dn == 1 or k == 0 then text(gg, x + 6 + C.width(fl, tostring(dn)) + 4, ry + 36, C.MON[m], fs) end
    if d == env.today then
      gg:rect(x + 1, ry + 2, w - 2, rh - 3, { line_width = 3 })
    end
    if k > 0 then gg:line(x, ry, x + w, ry) end
    local list = by[d] or {}
    local maxl = math.max(1, (rh - 8) // lm)
    local ly = ry + 5
    for j, it in ipairs(list) do
      if j > maxl then break end
      local s = short_line(it, d)
      if j == maxl and #list > maxl then s = '+' .. (#list - j + 1) .. ' ещё' end
      text(gg, x + lw + 6, ly, C.fit(fm, s, w - lw - 14), fm)
      ly = ly + lm
    end
    hits[#hits + 1] = { x = x, y = ry, w = w, h = rh, day = d }
  end
  return hits
end
local function hour_line(gg, x1, x2, y, boxes, dash, gap)
  local sx = x1
  while sx < x2 do
    local ex = math.min(sx + dash, x2)
    local cut = false
    for _k, b in ipairs(boxes) do
      if y >= b[2] - 1 and y <= b[2] + b[4] + 1 and ex >= b[1] - 3 and sx <= b[1] + b[3] + 3 then cut = true; break end
    end
    if not cut then gg:line(sx, y, ex, y) end
    sx = ex + gap
  end
end

function V.day(gg, env, day, x, y, w, h)
  local hits = {}
  local fs, fm = env.font('small'), env.font('medium')
  local ls, lm = env.lh('small'), env.lh('medium')
  local base = day * DAY
  local allday, timed = {}, {}
  for _k, it in ipairs(env.insts) do
    local whole = it.ad or (it.s <= base and it.e >= base + DAY)
    if whole then
      if C.on_day(it, day) then allday[#allday + 1] = it end
    elseif C.on_day(it, day) then
      timed[#timed + 1] = it
    end
  end
  local ty = y
  for k, ev in ipairs(allday) do
    if k > 3 then
      text(gg, x + 8, ty, '+' .. (#allday - 3) .. ' ещё на весь день', fs)
      ty = ty + ls + 2
      break
    end
    gg:rect(x + 4, ty, w - 8, lm + 6)
    text(gg, x + 10, ty + 3, C.fit(fm, ev.sum, w - 24), fm)
    hits[#hits + 1] = { x = x + 4, y = ty, w = w - 8, h = lm + 6, it = ev }
    ty = ty + lm + 10
  end
  local top = ty + 4
  local h0, h1 = 7, 21
  for _k, it in ipairs(timed) do
    local a = math.max(0, (it.s - base) // 3600)
    local b = math.min(24, (math.min(it.e, base + DAY) - base + 3599) // 3600)
    if a < h0 then h0 = a end
    if b > h1 then h1 = b end
  end
  local ph = (y + h - top - 4) // (h1 - h0)
  local gx = x + 50
  for hr = h0, h1 - 1 do text(gg, x + 6, top + (hr - h0) * ph + 2, string.format('%02d', hr % 24), fs) end
  local function ypos(t)
    local s = math.max(h0 * 3600, math.min(t - base, h1 * 3600)) - h0 * 3600
    return top + s * ph // 3600
  end
  local boxes = {}
  local i = 1
  while i <= #timed do
    local group, ends, j = {}, timed[i].e, i
    while j <= #timed and (j == i or timed[j].s < ends) do
      group[#group + 1] = timed[j]
      if timed[j].e > ends then ends = timed[j].e end
      j = j + 1
    end
    local colend, col = {}, {}
    for k, it in ipairs(group) do
      local c = 1
      while colend[c] and colend[c] > it.s do c = c + 1 end
      colend[c], col[k] = math.max(it.e, it.s + 1800), c
    end
    local ncol = #colend
    local cw = (x + w - gx - 2) // ncol
    for k, ev in ipairs(group) do
      local by = ypos(ev.s)
      local bh = math.max(ls + 6, ypos(math.max(ev.e, ev.s + 1800)) - by - 2)
      local bx = gx + (col[k] - 1) * cw
      gg:rect(bx, by + 1, cw - 3, bh)
      boxes[#boxes + 1] = { bx, by + 1, cw - 3, bh }
      local inner = cw - 13
      if bh >= ls + lm + 6 then
        text(gg, bx + 5, by + 3, C.hm(ev.s) .. (ev.e > ev.s and (' – ' .. C.hm(ev.e)) or ''), fs)
        local lines = C.wrap(fm, ev.sum, inner)
        local maxl = math.max(1, (bh - ls - 6) // lm)
        for n = 1, math.min(maxl, #lines) do
          local s = lines[n]
          if n == maxl and #lines > maxl then s = C.fit(fm, s .. ' …', inner) end
          text(gg, bx + 5, by + 3 + ls + (n - 1) * lm, s, fm)
        end
      else
        text(gg, bx + 5, by + 3, C.fit(fs, C.hm(ev.s) .. ' ' .. ev.sum, inner), fs)
      end
      hits[#hits + 1] = { x = bx, y = by, w = cw - 3, h = bh, it = ev }
    end
    i = j
  end
  for hr = h0, h1 do
    local ly = top + (hr - h0) * ph
    hour_line(gg, gx - 4, x + w, ly, boxes, 12, 8)
  end
  if day == env.today then
    local ny = ypos(env.now)
    if ny > top and ny < top + (h1 - h0) * ph then
      gg:line(gx - 10, ny, x + w, ny)
      gg:line(gx - 10, ny + 1, x + w, ny + 1)
    end
  end
  if #allday == 0 and #timed == 0 then
    text(gg, gx + 10, top + ph * 2 + 4, 'Событий нет', fm)
  end
  return hits
end

local function day_label(env, d)
  local _y, m, dn = C.civil(d)
  local s = C.WDAY_LONG[C.wday(d) + 1] .. ', ' .. dn .. ' ' .. C.MON_GEN[m]
  if d == env.today then return 'Сегодня, ' .. s end
  if d == env.today + 1 then return 'Завтра, ' .. s end
  return s
end

function V.agenda_rows(env, first, n)
  local rows = {}
  local by = C.by_day(env.insts, first, n)
  for d = first, first + n - 1 do
    local list = by[d]
    if list then
      rows[#rows + 1] = { day = d }
      for _k, it in ipairs(list) do rows[#rows + 1] = { it = it, day = d } end
    end
  end
  return rows
end

local HEAD_H, GAP_H, ROW1_H, ROW2_H = 40, 14, 34, 56
local function row_h(r, is_first)
  if r.it then return (r.it.loc and r.it.loc ~= '') and ROW2_H or ROW1_H end
  return HEAD_H + (is_first and 0 or GAP_H)
end
local function span(it, day)
  if it.ad then return 'весь день' end
  local a = it.s < day * DAY and '...' or C.hm(it.s)
  if it.e == it.s then return a end
  return a .. ' – ' .. (it.e > (day + 1) * DAY and '...' or C.hm(it.e))
end

function V.agenda(gg, env, rows, from, x, y, w, h)
  local hits = {}
  local fs, fm = env.font('small'), env.font('medium')
  local tw = C.width(fs, '00:00 – 00:00') + 16
  local ty, k = y, from
  while k <= #rows do
    local r = rows[k]
    local is_first = (k == from)
    local rh = row_h(r, is_first)
    local need = rh + ((not r.it and rows[k + 1]) and row_h(rows[k + 1], false) or 0)
    if ty + need > y + h then break end
    if gg then
      if r.it then
        local it = r.it
        text(gg, x + 6, ty + 6, C.fit(fs, span(it, r.day), tw - 10), fs)
        text(gg, x + tw, ty + 3, C.fit(fm, it.sum, w - tw - 8), fm)
        if it.loc and it.loc ~= '' then text(gg, x + tw, ty + 30, C.fit(fs, it.loc, w - tw - 8), fs) end
        local nxt = rows[k + 1]
        if nxt and nxt.it and ty + rh + row_h(nxt, false) <= y + h then hour_line(gg, x + 4, x + w, ty + rh - 1, {}, 12, 8) end
      else
        local hy = ty + (is_first and 0 or GAP_H)
        text(gg, x + 4, hy + 8, day_label(env, r.day), fm)
        gg:line(x, hy + HEAD_H - 4, x + w, hy + HEAD_H - 4)
        if r.day == env.today then gg:line(x, hy + HEAD_H - 3, x + w, hy + HEAD_H - 3) end
      end
    end
    if r.it then hits[#hits + 1] = { x = x, y = ty, w = w, h = rh, it = r.it } end
    ty = ty + rh
    k = k + 1
  end
  return hits, k
end
end
------------------------------------------------------------------ приложение и локальные .ics

local W, H = kit.W, kit.H
local TAB_H, TOP, BODY_H = 52, 104, 594
local BTN_Y, BTN_H = 730, 46
local MODES = { 'day', 'week', 'month', 'agenda' }
local MODE_LABEL = { day = 'День', week = 'Неделя', month = 'Месяц', agenda = 'Список' }
local LOCKS = { 'off', 'agenda', 'week' }
local LOCK_LABEL = { off = 'Выкл', agenda = 'Список на день', week = 'Неделя' }


local cfg = { ws = 1, lock = 'agenda', mode = 'agenda', ag_hol = 0 }
local cals = {}
local mode, anchor, back_mode = 'agenda', 0, nil
local ag = { first = 0, starts = { 1 }, page = 1 }
local screen = 'main'
local form = nil
local hits = {}
local status, ERR = nil, nil
local OFF = 0
local data_ver = 0

local function clock()
  local e, off = C.clock()
  OFF = off
  return e, e + off, (e + off) // DAY
end

local function save_cfg()
  kit.write('settings.txt', 'ws=' .. cfg.ws .. '\nlock=' .. cfg.lock .. '\nmode=' .. mode .. '\nag_hol=' .. cfg.ag_hol)
end
local function save_list() kit.write('calendars.txt', C.list_text(cals)) end

local LOCAL_NAME, LOCAL_URL = 'Мой календарь', 'local://my_calendar.ics'
local function local_cal()
  for _k, c in ipairs(cals) do if c.url == LOCAL_URL then return c end end
  return nil
end

local function files_read(name)
  local F = ctx.files
  if not F then return nil end
  local parts, off = {}, 0
  for _k = 1, 16 do
    local ok, piece = pcall(function() return F:read(name, off, 65536) end)
    if not ok or type(piece) ~= 'string' or piece == '' then break end
    parts[#parts + 1] = piece
    off = off + #piece
    if #piece < 65536 then break end
    pcall(function() ctx.budget:extend() end)
  end
  return off > 0 and table.concat(parts) or nil
end

local function load_local_file(c)
  local e = clock()
  local fname = C.local_file(c.url)
  local body = files_read(fname)
  if body then
    c.events = C.parse_ics(body, OFF)
  else
    c.events = c.events or {}
  end
  c.updated, c.bytes = e, body and #body or 0
  kit.write(C.cache_name(c.url), C.cache_text(c.events, e, OFF, c.bytes))
end

local function save_local(c)
  local e = clock()
  local text = C.ics_text(c.events, e)
  local name = C.local_file(c.url)
  local ok, res = pcall(function() return ctx.files:write(name, text) end)
  if not ok or res == false then
    status = 'Ошибка записи в ' .. kit.files_dir('AppFiles/calendar')
  end
  c.updated, c.bytes = e, #text
  kit.write(C.cache_name(c.url), C.cache_text(c.events, e, OFF, #text))
  data_ver = data_ver + 1
end

local function ensure_dates_template()
  local fname = 'Shablon_dat.txt'
  local ex = false
  pcall(function() ex = ctx.files and ctx.files:exists(fname) end)
  if not ex then
    local sample = table.concat({
      '; ПРОСТОЙ СПИСОК ДНЕЙ РОЖДЕНИЯ И ДАТ (AppFiles/calendar/)',
      '; Формат строк (можно создать свой .txt файл с любым именем на латинице):',
      ';   ДД.ММ Название           -> ежегодный повтор (день рождения / годовщина)',
      ';   ДД.ММ.ГГГГ Название      -> разовое событие на весь день',
      ';   ДД.ММ.ГГГГ ЧЧ:ММ Событие -> разовая встреча со временем (на 1 час)',
      '; Примеры (удалите или замените своими):',
      '; 15.04 День рождения мамы',
      '; 20.12.2026 14:30 Стоматолог',
      ''
    }, '\n')
    pcall(function() ctx.files:write(fname, sample) end)
  end
end

local function parse_txt_events(raw_body)
  local body = raw_body:gsub('^\239\187\191', '')
  if not utf8.len(body) then
    local map = { [168] = '\208\129', [184] = '\209\145' }
    for b = 192, 239 do map[b] = string.char(208, b - 48) end
    for b = 240, 255 do map[b] = string.char(209, b - 112) end
    body = body:gsub('[\128-\255]', function(c) return map[c:byte()] or '' end)
  end
  local out, idx = {}, 0
  for raw_ln in (body .. '\n'):gmatch('([^\n]*)\n') do
    local ln = raw_ln:gsub('\r', ''):gsub('^%s+', ''):gsub('%s+$', '')
    if ln ~= '' and ln:sub(1, 1) ~= ';' and ln:sub(1, 1) ~= '#' and ln:sub(1, 2) ~= '//' then
      local d, m, y, h, mi, title = ln:match('^(%d%d?)[%./](%d%d?)[%./](%d%d%d%d)%s+(%d%d?):(%d%d)%s+(.+)$')
      if d then
        d, m, y, h, mi = tonumber(d), tonumber(m), tonumber(y), tonumber(h), tonumber(mi)
        if m >= 1 and m <= 12 and d >= 1 and d <= C.month_len(y, m) and h <= 23 and mi <= 59 then
          idx = idx + 1
          local s = C.ts(y, m, d, h, mi, 0)
          out[#out + 1] = { uid = 'txt-' .. idx .. '-' .. s, s = s, e = s + 3600, ad = false, sum = kit.short(title, 120), ex = {} }
        end
      else
        d, m, y, title = ln:match('^(%d%d?)[%./](%d%d?)[%./](%d%d%d%d)%s+(.+)$')
        if d then
          d, m, y = tonumber(d), tonumber(m), tonumber(y)
          if m >= 1 and m <= 12 and d >= 1 and d <= C.month_len(y, m) then
            idx = idx + 1
            local s = C.ts(y, m, d)
            out[#out + 1] = { uid = 'txt-' .. idx .. '-' .. s, s = s, e = s + DAY, ad = true, sum = kit.short(title, 120), ex = {} }
          end
        else
          d, m, title = ln:match('^(%d%d?)[%./](%d%d?)%s+(.+)$')
          if d then
            d, m = tonumber(d), tonumber(m)
            if m >= 1 and m <= 12 and d >= 1 and d <= 31 then
              idx = idx + 1
              local dm = (m == 2 and d == 29) and 28 or d
              local s = C.ts(2000, m, dm)
              out[#out + 1] = { uid = 'txt-yr-' .. idx .. '-' .. m .. '-' .. d, s = s, e = s + DAY, ad = true, rr = 'FREQ=YEARLY', sum = kit.short(title, 120), ex = {} }
            end
          end
        end
      end
    end
  end
  return out
end

local function load_any_file(c)
  local e = clock()
  local fname = C.local_file(c.url)
  local body = files_read(fname)
  if body then
    if fname:lower():match('%.txt$') then
      c.events = parse_txt_events(body)
    else
      c.events = C.parse_ics(body, OFF)
    end
  else
    c.events = c.events or {}
  end
  c.updated, c.bytes = e, body and #body or 0
  kit.write(C.cache_name(c.url), C.cache_text(c.events, e, OFF, c.bytes))
end

local function scan_and_load_all()
  local t = kit.kv(kit.read('settings.txt'))
  cfg.ws = t.ws == '0' and 0 or 1
  cfg.ag_hol = t.ag_hol == '1' and 1 or 0
  if t.lock == 'month' then t.lock = 'week' end
  for _k, l in ipairs(LOCKS) do if t.lock == l then cfg.lock = l end end
  for _k, m in ipairs(MODES) do if t.mode == m then mode = m end end

  ensure_dates_template()
  cals = C.parse_list(kit.read('calendars.txt'))
  local by_url = {}
  for _k, c in ipairs(cals) do by_url[c.url] = c end

  if not by_url[LOCAL_URL] then
    local mc = { name = LOCAL_NAME, url = LOCAL_URL, on = true }
    table.insert(cals, 1, mc)
    by_url[LOCAL_URL] = mc
  end

  if ctx and ctx.files and ctx.files.list then
    local ok, res = pcall(function() return ctx.files:list() end)
    if ok and type(res) == 'table' then
      for k, v in pairs(res) do
        local raw = type(v) == 'table' and (v.name or v.path or tostring(k)) or tostring(v)
        local fn = raw:gsub('/+$', ''):match('([^/]+)$') or raw
        local low = fn:lower()
        if (low:match('%.ics$') or low:match('%.txt$')) and fn:sub(1, 1) ~= '.' and low ~= 'shablon_dat.txt' then
          local u = 'local://' .. fn
          if not by_url[u] then
            local cname = fn:gsub('%.[iI][cC][sS]$', ''):gsub('%.[tT][xX][tT]$', ''):gsub('_', ' ')
            local nc = { name = cname, url = u, on = true }
            cals[#cals + 1] = nc
            by_url[u] = nc
          end
        end
      end
    end
  end

  for _k, c in ipairs(cals) do
    local cached = C.load_cache(kit.read(C.cache_name(c.url)))
    c.events = cached or {}
    load_any_file(c)
  end
  save_list()
  data_ver = data_ver + 1
end


local edit_event, ask_delete, ask_text
local vkey, vinsts = nil, {}

local function insts(first, n)
  local key = first .. ':' .. n .. ':' .. data_ver .. ':' .. OFF
  if key ~= vkey then
    vkey = key
    vinsts = C.between(cals, first * DAY, (first + n) * DAY, OFF)
  end
  return vinsts
end

local function env_for(first, n)
  local _e, wall, today = clock()
  return { font = kit.font, lh = kit.line_h, today = today, now = wall, ws = cfg.ws, insts = insts(first, n) }
end



local function step(dir)
  if mode == 'day' then anchor = anchor + dir
  elseif mode == 'week' then anchor = anchor + 7 * dir
  elseif mode == 'month' then
    local y, m, d = C.civil(anchor)
    m = m + dir
    if m < 1 then y, m = y - 1, 12 elseif m > 12 then y, m = y + 1, 1 end
    anchor = C.days(y, m, math.min(d, C.month_len(y, m)))
  else
    local env, rows = agenda_env()
    ag.starts = agenda_pages(env, rows)
    if dir > 0 then
      if ag.page < #ag.starts then ag.page = ag.page + 1
      else ag.first, ag.page = ag.first + 60, 1 end
    else
      if ag.page > 1 then ag.page = ag.page - 1
      else
        ag.first = ag.first - 60
        local env2, rows2 = agenda_env()
        ag.starts = agenda_pages(env2, rows2)
        ag.page = #ag.starts
      end
    end
  end
end

local function go_today()
  local _e, _w, today = clock()
  anchor, back_mode = today, nil
  ag.first, ag.page = today, 1
end

local function set_mode(m)
  if m == 'agenda' and mode ~= 'agenda' then ag.first, ag.page = anchor, 1 end
  mode, back_mode = m, nil
  save_cfg()
end

local DURS = { 15, 30, 45, 60, 90, 120, 180, 240, 360, 480 }
local FREQS = {
  { '', 'Никогда' }, { 'DAILY', 'Каждый день' }, { 'WEEKLY', 'Каждую неделю' },
  { 'MONTHLY', 'Каждый месяц' }, { 'YEARLY', 'Каждый год' }
}
local uid_n = 0

local function new_uid()
  local e = clock()
  uid_n = uid_n + 1
  return e .. '-' .. ((kit.now_ms() or 0) % 100000) .. '-' .. uid_n .. '@xteink-ru'
end

local function freq_of(rr) return rr and (rr:upper():match('FREQ=(%u+)') or '') or '' end

edit_event = function(c, ev, day)
  local f = { cal = c, ev = ev, sum = '', day = day, ad = false, min = 9 * 60, dur = 60, days = 1, freq = '', loc = '', desc = '' }
  if ev then
    f.sum, f.loc, f.desc = ev.sum or '', ev.loc or '', ev.desc or ''
    f.day, f.ad = ev.s // DAY, ev.ad == true
    if f.ad then f.days = math.max(1, (ev.e - ev.s + DAY - 1) // DAY)
    else f.min, f.dur = ev.s % DAY // 60, math.max(0, (ev.e - ev.s) // 60) end
    f.freq, f.rr0 = freq_of(ev.rr), ev.rr
    f.freq0 = f.freq
  end
  form, screen, status = f, 'edit', nil
end

local function new_event()
  local _e, _w, today = clock()
  edit_event(nil, nil, mode == 'agenda' and today or anchor)
end

local function ensure_local()
  local c = local_cal()
  if not c then
    c = { name = LOCAL_NAME, url = LOCAL_URL, on = true, events = {} }
    table.insert(cals, 1, c)
  end
  c.on = true
  save_list()
  return c
end

local function save_form()
  local f = form
  if not f.sum:match('%S') then status = 'Введите название события.'; return end
  local c = f.cal or ensure_local()
  local ev = f.ev
  if not ev then
    ev = { uid = new_uid(), ex = {} }
    c.events = c.events or {}
    c.events[#c.events + 1] = ev
  end
  ev.sum = f.sum
  ev.loc = f.loc ~= '' and f.loc or nil
  ev.desc = f.desc ~= '' and f.desc or nil
  ev.ad = f.ad
  ev.s = f.day * DAY + (f.ad and 0 or f.min * 60)
  ev.e = f.ad and ev.s + f.days * DAY or ev.s + f.dur * 60
  if f.freq == '' then ev.rr = nil
  elseif f.freq == f.freq0 and f.rr0 then ev.rr = f.rr0
  else ev.rr = 'FREQ=' .. f.freq end
  ev.rule, ev.exset = nil, nil
  save_local(c)
  anchor, form, screen = f.day, nil, 'main'
  status = status or ('Сохранено в «' .. c.name .. '».')
end

ask_delete = function(it)
  local c, ev = it.cal, it.ev
  local function drop()
    for k, x in ipairs(c.events) do if x == ev then table.remove(c.events, k); break end end
    save_local(c); kit.close(); status = status or 'Удалено.'
  end
  local rows
  if ev.rr then
    rows = {
      { { 'Только это', function()
            ev.ex = ev.ex or {}
            ev.ex[#ev.ex + 1] = it.s
            ev.exset = nil
            save_local(c); kit.close(); status = status or ('Удалено на ' .. C.date(it.s // DAY))
          end },
        { 'Всю серию', drop } },
      { { 'Отмена', kit.close } }
    }
  else
    rows = { { { 'Удалить', drop }, { 'Отмена', kit.close } } }
  end
  kit.show({
    title = 'Удалить «' .. kit.short(ev.sum ~= '' and ev.sum or '(без названия)', 26) .. '»?',
    lines = { ev.rr and 'Событие повторяется: удалить только этот день или всю серию?' or 'Событие будет удалено из файла календаря.' },
    rows = rows,
    cancel = kit.close
  })
end
local function parse_date(s)
  s = (s or ''):gsub('%s', '')
  local y, m, d = s:match('^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$')
  if not y then d, m, y = s:match('^(%d%d?)[./](%d%d?)[./](%d%d%d%d)$') end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if not y or m < 1 or m > 12 or d < 1 or d > C.month_len(y, m) or y < 1971 or y > 2037 then return nil end
  return C.days(y, m, d)
end

local function parse_time(s)
  s = (s or ''):gsub('%s', '')
  if s == '' then return false end
  local h, mi = s:match('^(%d%d?)[:.]?(%d%d)$')
  if not h then h, mi = s:match('^(%d%d?)$'), '0' end
  h, mi = tonumber(h), tonumber(mi)
  if not h or h > 23 or mi > 59 then return nil end
  return h * 60 + mi
end

local function dur_label(f)
  if f.ad then return f.days .. (f.days == 1 and ' день' or (f.days <= 4 and ' дня' or ' дней')) end
  local h, m = f.dur // 60, f.dur % 60
  return (h > 0 and (h .. ' ч') or '') .. (h > 0 and m > 0 and ' ' or '') .. ((m > 0 or h == 0) and (m .. ' мин') or '')
end

local function freq_label(f)
  for _k, q in ipairs(FREQS) do if q[1] == f.freq then return q[2] end end
  return f.freq:lower()
end

local function form_rows(f)
  local hm = string.format('%02d:%02d', f.min // 60, f.min % 60)
  return {
    { 'sum', 'Название', f.sum ~= '' and f.sum or '(нажмите, чтобы ввести)' },
    { 'day', 'Дата', C.date(f.day, true), true },
    { 'time', 'Начало', f.ad and 'Весь день' or hm, true },
    { 'len', 'Длительность', dur_label(f), true },
    { 'rep', 'Повтор', freq_label(f), true },
    { 'loc', 'Место / Категория', f.loc ~= '' and f.loc or '-' },
    { 'desc', 'Заметки', f.desc ~= '' and (f.desc:gsub('\n', ' ')) or '-' },
  }
end
local FORM_Y, FORM_H = 92, 82

local function step_form(key, dir)
  local f = form
  if key == 'day' then f.day = f.day + dir
  elseif key == 'time' then
    if f.ad then f.ad, f.min = false, 9 * 60
    else f.min = (f.min + 30 * dir) % (24 * 60) end
  elseif key == 'len' then
    if f.ad then f.days = math.max(1, math.min(31, f.days + dir))
    else
      local k = 1
      for i, d in ipairs(DURS) do if d <= f.dur then k = i end end
      if DURS[k] ~= f.dur and dir > 0 then k = k - 1 end
      f.dur = DURS[math.max(1, math.min(#DURS, k + dir))]
    end
  elseif key == 'rep' then
    local k = 1
    for i, q in ipairs(FREQS) do if q[1] == f.freq then k = i end end
    f.freq = FREQS[(k - 1 + dir) % #FREQS + 1][1]
  end
end

local function one_line(s) return (s:gsub('[\r\n]+', ' ')) end

local function type_form(key)
  local f = form
  if key == 'sum' then
    ask_text('Название события', f.sum, function(s) if s then f.sum = kit.short(one_line(s), 120) end end)
  elseif key == 'loc' then
    ask_text('Место или категория', f.loc, function(s) if s then f.loc = kit.short(one_line(s), 120) end end)
  elseif key == 'desc' then
    ask_text('Заметки', f.desc, function(s) if s then f.desc = s end end)
  elseif key == 'day' then
    local y, m, d = C.civil(f.day)
    ask_text('Дата (ДД.ММ.ГГГГ или ГГГГ-ММ-ДД)', string.format('%02d.%02d.%04d', d, m, y), function(s)
      local day = s and parse_date(s)
      if day then f.day = day elseif s then status = 'Неверная дата: ' .. kit.short(s, 20) end
    end)
  elseif key == 'time' then
    ask_text('Время (9:30, 14:00; пусто — весь день)', f.ad and '' or string.format('%02d:%02d', f.min // 60, f.min % 60), function(s)
      if not s then return end
      local t = parse_time(s)
      if t == false then f.ad = true
      elseif t then f.ad, f.min = false, t
      else status = 'Неверное время: ' .. kit.short(s, 20) end
    end)
  else
    step_form(key, 1)
  end
end

local function is_holiday_cal(cal)
  if not cal or cal.url == LOCAL_URL then return false end
  local nm = tostring(cal.name or ''):lower()
  local ur = tostring(cal.url or ''):lower()
  if ur:match('%.txt$') then return false end
  if nm:find('праздник', 1, true) or nm:find('holiday', 1, true) or ur:find('holiday', 1, true) or ur:find('prazdnik', 1, true) then
    return true
  end
  return false
end


local function agenda_pages(env, rows)
  local starts, k = { 1 }, 1
  while true do
    local _h, nxt = V.agenda(nil, env, rows, k, 0, TOP, W, BODY_H)
    if nxt > #rows or nxt <= k then break end
    starts[#starts + 1] = nxt
    k = nxt
  end
  return starts
end


local function agenda_env()
  local env = env_for(ag.first, 60)
  if cfg.ag_hol == 0 then
    local filtered = {}
    for _k, it in ipairs(env.insts) do
      if not (it.ad and is_holiday_cal(it.cal)) then
        filtered[#filtered + 1] = it
      end
    end
    env.insts = filtered
  end
  return env, V.agenda_rows(env, ag.first, 60)
end

local function show_event(it)
  local lines = { C.when(it) }
  if it.loc and it.loc ~= '' then lines[#lines + 1] = 'Место: ' .. it.loc end
  if it.cal and #cals > 1 then lines[#lines + 1] = 'Календарь: ' .. it.cal.name end
  if it.desc and it.desc ~= '' then
    local wrapped = kit.wrap(it.desc, 'small', W - 80)
    local keep = {}
    for k = 1, math.min(#wrapped, 14) do keep[#keep + 1] = wrapped[k] end
    if #wrapped > 14 then keep[#keep] = keep[#keep] .. ' …' end
    lines[#lines + 1] = ''
    lines[#lines + 1] = table.concat(keep, '\n')
  end
  local rows = { { { 'Закрыть', kit.close } } }
  if it.cal and it.ev and C.local_file(it.cal.url):lower():match('%.ics$') then
    local r1 = {
      { 'Изменить', function() kit.close(); edit_event(it.cal, it.ev) end },
      { 'Удалить', function() ask_delete(it) end }
    }
    if not it.ev.rr then
      table.insert(r1, 2, { '+1 день', function()
        it.ev.s = it.ev.s + DAY
        it.ev.e = it.ev.e + DAY
        save_local(it.cal)
        kit.close()
        status = 'Перенесено на +1 день.'
      end })
    end
    rows = { r1, rows[1] }
  end
  kit.show({ title = it.sum ~= '' and it.sum or '(без названия)', lines = lines, rows = rows, cancel = kit.close })
end


ask_text = function(title, value, fn)
  ctx.input:text({ title = title, text = value or '', max_bytes = 256 }, function(c, s)
    local ok, e = pcall(fn, s)
    if not ok then ERR = tostring(e) end
    kit.refresh()
  end)
end

local function calendar_box(c)
  local info = { 'Файл: ' .. kit.files_dir('AppFiles/calendar') .. '/' .. C.local_file(c.url) }
  kit.show({
    title = c.name, lines = info, cancel = kit.close,
    rows = {
      { { c.on and 'Скрыть' or 'Показать', function()
            c.on = not c.on; save_list(); data_ver = data_ver + 1; kit.close()
          end },
        { 'Переименовать', function()
            kit.close()
            ask_text('Название календаря', c.name, function(s)
              if s and s:match('%S') then c.name = kit.short(s:gsub('|', '/'), 40); save_list() end
            end)
          end } },
      { { 'Закрыть', kit.close } }
    }
  })
end

local function set_lock(l)
  local L = ctx.lockscreen
  cfg.lock = l
  save_cfg()
  if not L then status = 'Прошивка без экрана блокировки.'; return end
  local okd, isdef = pcall(function() return L:is_default() end)
  if l ~= 'off' then
    if not (okd and isdef == true) then pcall(function() L:set_default() end) end
    status = 'Экран блокировки: ' .. LOCK_LABEL[l]
  else
    if okd and isdef == true then pcall(function() L:clear_default() end) end
    status = 'Экран блокировки: выкл.'
  end
end

local function main_buttons() return { '<', 'Сегодня', '>', 'Ещё' } end
local function settings_buttons() return { 'Назад', 'Обновить файлы' } end
local function edit_buttons() return { 'Отмена', 'Сохранить' } end
local function buttons()
  return screen == 'settings' and settings_buttons() or screen == 'edit' and edit_buttons() or main_buttons()
end

local ARROW_W = 64
local function arrow(b) return b == '<' or b == '>' end
local PLUS_X, PLUS_Y, PLUS_W, PLUS_H = W - 62, 56, 54, 42
local function button_rect(k, bs)
  local n, narrow = #bs, 0
  for _, b in ipairs(bs) do if arrow(b) then narrow = narrow + 1 end end
  local bw = math.floor((W - 24 - (n - 1) * 8 - narrow * ARROW_W) / (n - narrow))
  local x = 12
  for i = 1, k - 1 do x = x + (arrow(bs[i]) and ARROW_W or bw) + 8 end
  return x, BTN_Y, arrow(bs[k]) and ARROW_W or bw, BTN_H
end

local function draw_main(gg)
  local tw = W // 4
  for k, m in ipairs(MODES) do
    kit.button(gg, (k - 1) * tw + 4, 4, tw - 8, TAB_H - 8, MODE_LABEL[m], { line_width = m == mode and 4 or 1 })
  end
  kit.button(gg, PLUS_X, PLUS_Y, PLUS_W, PLUS_H, '+', { font = 'large' })
  local title = V.title(mode, mode == 'agenda' and ag.first or anchor, cfg.ws)
  gg:text(12, 62, kit.fit_px(title, 'large', PLUS_X - 20), { font = kit.font('large') })
  local first, n = V.window(mode, mode == 'agenda' and ag.first or anchor, cfg.ws)
  local env = env_for(first, n)
  if mode == 'month' then hits = V.month(gg, env, anchor, 2, TOP, W - 4, BODY_H)
  elseif mode == 'week' then hits = V.week(gg, env, anchor, 4, TOP, W - 8, BODY_H)
  elseif mode == 'day' then hits = V.day(gg, env, anchor, 4, TOP, W - 8, BODY_H)
  else
    local aenv, rows = agenda_env()
    ag.starts = agenda_pages(aenv, rows)
    if ag.page > #ag.starts then ag.page = #ag.starts end
    hits = V.agenda(gg, aenv, rows, ag.starts[ag.page], 4, TOP, W - 8, BODY_H)
    if #rows == 0 then gg:text(16, TOP + 20, 'Событий на ближайшие 60 дней нет.', { font = kit.font('medium') }) end
    gg:text(PLUS_X - 56, 70, ag.page .. '/' .. #ag.starts, { font = kit.font('small') })
  end
end

local function draw_edit(gg)
  gg:text(16, 12, form.ev and 'Изменить событие' or 'Новое событие', { font = kit.font('large') })
  gg:text(16, 56, (form.cal or local_cal() or { name = LOCAL_NAME }).name, { font = kit.font('small') })
  gg:line(0, FORM_Y - 4, W, FORM_Y - 4)
  for k, r in ipairs(form_rows(form)) do
    local y = FORM_Y + (k - 1) * FORM_H
    gg:text(16, y + 6, r[2], { font = kit.font('small') })
    gg:text(16, y + 34, C.fit(kit.font('medium'), r[3], r[4] and W - 176 or W - 32), { font = kit.font('medium') })
    if r[4] then
      kit.button(gg, W - 152, y + 14, 64, FORM_H - 28, '<', { font = 'medium' })
      kit.button(gg, W - 80, y + 14, 64, FORM_H - 28, '>', { font = 'medium' })
    end
    gg:line(12, y + FORM_H - 2, W - 12, y + FORM_H - 2)
  end
end
local function tap_edit(x, y)
  if y < FORM_Y then return end
  status = nil
  local k = (y - FORM_Y) // FORM_H + 1
  local r = form_rows(form)[k]
  if not r then return end
  local ry = FORM_Y + (k - 1) * FORM_H
  if r[4] and y >= ry + 6 and y < ry + FORM_H - 6 and x >= W - 156 then
    step_form(r[1], x < W - 84 and -1 or 1)
  else
    type_form(r[1])
  end
end

local function setting_rows()
  return {
    { 'Неделя с: ' .. (cfg.ws == 1 and 'Понедельника' or 'Воскресенья'), 'ws' },
    { 'Экран блокировки: ' .. (LOCK_LABEL[cfg.lock] or 'Список на день'), 'lock' },
    { 'Праздники в Списке: ' .. (cfg.ag_hol == 1 and 'ВКЛ' or 'ВЫКЛ'), 'ag_hol' },
  }
end
local CAL_Y, CAL_H, MAX_CALS, OPT_Y, OPT_H = 100, 62, 5, 426, 52

local function draw_settings(gg)
  gg:text(16, 12, 'Настройки', { font = kit.font('large') })
  gg:text(16, 64, 'Календари в AppFiles/calendar/ (тап — скрыть/имя)', { font = kit.font('small') })
  for k, c in ipairs(cals) do
    if k > MAX_CALS then break end
    local y = CAL_Y + (k - 1) * CAL_H
    gg:text(20, y + 6, kit.short(c.name, 30) .. (c.on and '' or '  (скрыт)'), { font = kit.font('medium') })
    local n = #(c.events or {})
    local info = 'Событий: ' .. n .. ' · файл: ' .. C.local_file(c.url)
    gg:text(20, y + 36, kit.short(info, 46), { font = kit.font('small') })
    gg:line(16, y + CAL_H - 2, W - 16, y + CAL_H - 2)
  end
  local _e, wall = clock()
  local zone = string.format('UTC%s%d', OFF < 0 and '-' or '+', math.abs(OFF) // 3600)
  gg:text(16, OPT_Y - 30, 'Часы ридера: ' .. C.date(wall // DAY) .. ' ' .. C.hm(wall) .. ' (' .. zone .. ')', { font = kit.font('small') })
  for k, r in ipairs(setting_rows()) do
    local y = OPT_Y + (k - 1) * OPT_H
    gg:rect(12, y, W - 24, OPT_H - 8)
    gg:text(24, y + 12, r[1], { font = kit.font('medium') })
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    kit.sync_dims()
    W, H = kit.W, kit.H
    BTN_Y = H - 70
    BODY_H = BTN_Y - TOP - 28
    PLUS_X = W - 62
    gg:clear(0)
    if kit.modal() then kit.draw_modal(gg); return end
    if screen == 'settings' then draw_settings(gg) elseif screen == 'edit' then draw_edit(gg) else draw_main(gg) end
    local line = status or ERR
    if line then
      local werr = kit.wrap(line, 'small', W - 24)
      gg:text(12, BTN_Y - 44, werr[1] or '', { font = kit.font('small') })
      if werr[2] then gg:text(12, BTN_Y - 24, werr[2], { font = kit.font('small') }) end
    end
    local bs = buttons()
    for k, b in ipairs(bs) do
      local x, y, bw, bh = button_rect(k, bs)
      kit.button(gg, x, y, bw, bh, b, { font = 'medium' })
    end
  end)
  if not ok then pcall(function() gg:text(8, H - 40, kit.short('Ошибка: ' .. tostring(e), 46)) end) end
end

local function tap_settings(x, y)
  if y >= CAL_Y and y < CAL_Y + MAX_CALS * CAL_H then
    local c = cals[(y - CAL_Y) // CAL_H + 1]
    if c then calendar_box(c) end
    return
  end
  for k, r in ipairs(setting_rows()) do
    local ry = OPT_Y + (k - 1) * OPT_H
    if y >= ry and y < ry + OPT_H - 8 then
      if r[2] == 'ws' then cfg.ws = 1 - cfg.ws; save_cfg()
      elseif r[2] == 'ag_hol' then cfg.ag_hol = 1 - cfg.ag_hol; save_cfg()
      else
        local nxt = LOCKS[1]
        for i, v in ipairs(LOCKS) do if v == cfg.lock then nxt = LOCKS[i % #LOCKS + 1] end end
        set_lock(nxt)
      end
      return
    end
  end
end

local function tap(x, y)
  if kit.tap_modal(x, y) then return end
  local bs = buttons()
  for k, b in ipairs(bs) do
    local bx, by, bw, bh = button_rect(k, bs)
    if x >= bx and x < bx + bw and y >= by and y < by + bh then
      status = nil
      if b == '<' then step(-1)
      elseif b == '>' then step(1)
      elseif b == 'Сегодня' then go_today()
      elseif b == 'Ещё' then screen = 'settings'
      elseif b == 'Назад' then screen = 'main'
      elseif b == 'Обновить файлы' then scan_and_load_all(); status = 'Файлы .ics перечитаны.'
      elseif b == 'Отмена' then form, screen = nil, 'main'
      elseif b == 'Сохранить' then save_form() end
      return
    end
  end
  if screen == 'settings' then tap_settings(x, y); return end
  if screen == 'edit' then tap_edit(x, y); return end
  if x >= PLUS_X and x < PLUS_X + PLUS_W and y >= PLUS_Y and y < PLUS_Y + PLUS_H then new_event(); return end
  if y < TAB_H then
    local m = MODES[x // (W // 4) + 1]
    if m then set_mode(m) end
    return
  end
  for _k, h in ipairs(hits) do
    if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then
      if h.it then show_event(h.it)
      elseif h.day then
        local from = mode
        anchor = h.day
        set_mode('day')
        back_mode = from
      end
      return
    end
  end
end

local function go_back()
  if kit.modal() then
    if kit.modal().cancel then kit.modal().cancel() end
  elseif screen == 'settings' then screen = 'main'
  elseif screen == 'edit' then form, screen = nil, 'main'
  elseif back_mode then
    local m = back_mode
    set_mode(m)
  else
    return false
  end
  return true
end

local ptr_x, ptr_y = 0, 0
function on_input(c, ev)
  ERR = nil
  local handled, redraw = true, false
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      local x, y = ev.x or 0, ev.y or 0
      if ev.phase == 'down' then ptr_x, ptr_y = x, y; return end
      if ev.phase ~= 'up' then return end
      local dx, dy = x - ptr_x, y - ptr_y
      local gest = tostring(ev.gesture or '')
      if not kit.modal() and screen == 'main' and (gest == 'swipe_left' or gest == 'swipe_right' or math.abs(dx) > 50) then
        local is_next = (gest == 'swipe_left' or dx < -50)
        step(is_next and 1 or -1)
        redraw = true
      elseif math.abs(dx) < 30 and math.abs(dy) < 30 then
        tap(x, y)
        redraw = true
      end
    elseif ev.type == 'key' then
      if ev.key == 'back' then
        if ev.phase ~= nil and ev.phase ~= 'up' then return end
        handled = go_back()
        redraw = handled
        return
      end
      if not kit.key_accepted(ev) then return end
      if not kit.modal() and screen == 'main' then
        if ev.key == 'left' or ev.key == 'up' then step(-1); redraw = true
        elseif ev.key == 'right' or ev.key == 'down' then step(1); redraw = true end
      end
    end
  end)
  if not ok then ERR = tostring(e); redraw = true end
  if redraw then kit.refresh() end
  return handled
end

function on_load(c)
  pcall(go_today)
  local ok, e = pcall(scan_and_load_all)
  if not ok then ERR = tostring(e) end
end
function on_tick() end
function on_leave() end
