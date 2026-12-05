local W, H = 480, 800
local DAY = 86400
local MAXT = 2145916799

local WDAY = { 'Вс', 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб' }
local WDAY_LOW = { 'воскресенье', 'понедельник', 'вторник', 'среда', 'четверг', 'пятница', 'суббота' }
local MON_SHORT = { 'янв', 'фев', 'мар', 'апр', 'май', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек' }
local MON_GEN = { 'января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря' }
local MONTH_NOM = { 'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь', 'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь' }

local function days(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end

local function civil(z)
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

local function month_len(y, m)
  if m == 12 then return 31 end
  return days(y, m + 1, 1) - days(y, m, 1)
end

local function wday(day) return (day + 4) % 7 end

local function clock()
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

local function hm(t)
  local s = t % DAY
  return string.format('%02d:%02d', s // 3600, s % 3600 // 60)
end

local function read(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  return (ok and type(s) == 'string') and s or nil
end

local function font(name)
  if not ctx.fonts then return nil end
  if type(name) == 'number' then
    local ok, f = pcall(function() return ctx.fonts:size(name) end)
    return ok and f or ctx.fonts.large
  end
  return ctx.fonts[name]
end

local function lh(name)
  local ok, h = pcall(function() return font(name).line_height end)
  return (ok and tonumber(h)) or (type(name) == 'number' and name * 5 // 4) or (name == 'large' and 30 or name == 'small' and 20 or 24)
end

local function width(f, s)
  local ok, w = pcall(function() return f:measure(s) end)
  return (ok and type(w) == 'number') and w or #s * 10
end

local function drop_last(s) return (s:gsub('[%z\1-\127\192-\255][\128-\191]*$', '')) end

local function fit(f, s, maxw)
  s = tostring(s or '')
  if width(f, s) <= maxw then return s end
  while #s > 1 and width(f, s .. '…') > maxw do s = drop_last(s) end
  return s .. '…'
end

local function kv(s)
  local t = {}
  for k, v in (s or ''):gmatch('([%w_]+)=([^\n]*)') do t[k] = (v:gsub('%s+$', '')) end
  return t
end

local function hash(s)
  local a, b = 1, 0
  for k = 1, #s do a = (a + s:byte(k)) % 65521; b = (b + a) % 65521 end
  return string.format('%04x%04x', b, a)
end
local function cache_name(url) return 'c' .. hash(url) .. '.txt' end
local function parse_list(text)
  local out = {}
  for ln in (text or ''):gmatch('[^\n]+') do
    local l = ln:gsub('\r', ''):gsub('^[ \t]+', '')
    if l ~= '' and l:sub(1, 1) ~= '#' then
      local parts = {}
      for p in (l .. '|'):gmatch('([^|]*)|') do parts[#parts + 1] = p end
      local name, url, on
      if parts[1]:match('^%a+://') then url, on = parts[1], parts[2] else name, url, on = parts[1], parts[2], parts[3] end
      if url and url:match('^%a+://') then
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

local UNESC = { t = '\t', n = '\n', ['\\'] = '\\' }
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

local function load_cache(text)
  if not text or text:sub(1, 4) ~= '#cal' then return nil end
  local events, updated = {}, 0
  for l in text:gmatch('[^\n]+') do
    local f = fields(l)
    if f[1] == '#cal' then
      updated = tonumber(f[2]) or 0
    elseif #f >= 9 and tonumber(f[1]) then
      local ex = {}
      for t in f[5]:gmatch('[^,]+') do ex[#ex + 1] = tonumber(t) end
      local d = unesc(f[9])
      events[#events + 1] = {
        s = tonumber(f[1]), e = tonumber(f[2]), ad = f[3] == '1',
        rr = f[4] ~= '' and unesc(f[4]) or nil, ex = ex,
        uid = f[6] ~= '' and unesc(f[6]) or nil, sum = unesc(f[7]),
        loc = f[8] ~= '' and unesc(f[8]) or nil, desc = d ~= '' and d or nil
      }
    end
  end
  return events, updated
end

local WD = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }
local function parse_dt(v, off)
  local y, m, d, rest = v:match('^(%d%d%d%d)(%d%d)(%d%d)(.*)$')
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  local H, M, S, z = rest:match('^T(%d%d)(%d%d)(%d%d)(Z?)')
  if not H then return days(y, m, d) * DAY, true end
  local t = days(y, m, d) * DAY + tonumber(H) * 3600 + tonumber(M) * 60 + tonumber(S)
  if z == 'Z' and t < MAXT then t = t + (off or 0) end
  return t, false
end

local function parse_rule(rr, off)
  local r = { freq = 'DAILY', interval = 1 }
  for k, v in rr:gmatch('([^=;]+)=([^;]*)') do
    local key = k:upper()
    if key == 'FREQ' then r.freq = v:upper()
    elseif key == 'INTERVAL' then r.interval = math.max(1, tonumber(v) or 1)
    elseif key == 'COUNT' then r.count = tonumber(v)
    elseif key == 'UNTIL' then
      local t, ad = parse_dt(v, off)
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

local function month_days(r, y, m, d0)
  local len = month_len(y, m)
  local first = days(y, m, 1)
  local out = {}
  if r.bymd then
    for _k, md in ipairs(r.bymd) do
      local d = md > 0 and md or len + md + 1
      if d >= 1 and d <= len then out[#out + 1] = first + d - 1 end
    end
  elseif r.byday then
    for _k, b in ipairs(r.byday) do
      local f = first + (b.wd - wday(first)) % 7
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

local function overlaps(s, e, w0, w1) return s < w1 and (e > w0 or (e == s and s >= w0)) end
local function instance(ev, s, e, cal)
  return { s = s, e = e, ad = ev.ad, sum = ev.sum, loc = ev.loc, desc = ev.desc, uid = ev.uid, cal = cal }
end

local function expand(ev, w0, w1, out, cal, off)
  if not ev.rr then
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
    return
  end
  local r = parse_rule(ev.rr, off)
  local ex = {}
  for _k, t in ipairs(ev.ex or {}) do ex[t] = true end
  local dur = ev.e - ev.s
  local sd, tod = ev.s // DAY, ev.s % DAY
  local y0, m0, d0 = civil(sd)
  local count, done = 0, false
  local wd0 = w0 // DAY

  local function take(day)
    local t = day * DAY + tod
    if t < ev.s then return end
    if (r.till and t > r.till) or t >= w1 or t > MAXT - dur then done = true; return end
    count = count + 1
    if not ex[t] and overlaps(t, t + dur, w0, w1) then out[#out + 1] = instance(ev, t, t + dur, cal) end
    if r.count and count >= r.count then done = true end
  end
  local function month_ok(day)
    if not r.bymonth then return true end
    local _y, m = civil(day)
    return r.bymonth[m] == true
  end
  local function wday_ok(day)
    if not r.byday then return true end
    local w = wday(day)
    for _k, b in ipairs(r.byday) do if b.wd == w then return true end end
    return false
  end

  if r.freq == 'DAILY' then
    local step, p = r.interval, sd
    if not r.count and p < wd0 - 1 then p = p + ((wd0 - 1 - p) // step) * step end
    for _i = 1, 4000 do
      if p * DAY + tod >= w1 then break end
      if month_ok(p) and wday_ok(p) then take(p) end
      if done then break end
      p = p + step
    end
  elseif r.freq == 'WEEKLY' then
    local step = 7 * r.interval
    local ws = sd - (wday(sd) + 6) % 7
    local offs = {}
    if r.byday then
      for _k, b in ipairs(r.byday) do offs[#offs + 1] = (b.wd + 6) % 7 end
      table.sort(offs)
    else
      offs[1] = (wday(sd) + 6) % 7
    end
    if not r.count and ws < wd0 - 7 then ws = ws + ((wd0 - 7 - ws) // step) * step end
    for _i = 1, 1500 do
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
      local wy, wm = civil(wd0)
      local target = wy * 12 + wm - 1 - 12
      if mi < target then mi = mi + ((target - mi) // step) * step end
    end
    for _i = 1, 1500 do
      local y, m = mi // 12, mi % 12 + 1
      if days(y, m, 1) * DAY >= w1 or y > 2037 then break end
      if yearly then
        local months = {}
        if r.bymonth then for k = 1, 12 do if r.bymonth[k] then months[#months + 1] = k end end else months[1] = m0 end
        for _k, mm in ipairs(months) do
          for _j, d in ipairs(month_days(r, y, mm, d0)) do take(d); if done then break end end
          if done then break end
        end
      elseif month_ok(days(y, m, 1)) then
        for _j, d in ipairs(month_days(r, y, m, d0)) do take(d); if done then break end end
      end
      if done then break end
      mi = mi + step
    end
  else
    if overlaps(ev.s, ev.e, w0, w1) then out[#out + 1] = instance(ev, ev.s, ev.e, cal) end
  end
end

local function between(cals, w0, w1, off)
  local out, seen, list = {}, {}, {}
  for _k, cal in ipairs(cals) do
    if cal.on and cal.events then
      for _j, ev in ipairs(cal.events) do expand(ev, w0, w1, list, cal, off) end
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

local function strike(gg, x, y, w)
  gg:line(x, y, x + w, y)
  gg:line(x, y + 1, x + w, y + 1)
end
local LOCK_TOP_Y = 172

local function draw_agenda_lock(gg, today, wall, insts)
  local fs, fm = font('small'), font('medium')
  local ls, lm = lh('small'), lh('medium')
  local y = LOCK_TOP_Y
  local d0, d1, d2 = today * DAY, (today + 1) * DAY, (today + 2) * DAY
  local today_items, tomorrow_items = {}, {}
  for _k, it in ipairs(insts) do
    if it.s < d1 and (it.e > d0 or (it.e == it.s and it.s >= d0)) then
      today_items[#today_items + 1] = it
    elseif it.s < d2 and (it.e > d1 or (it.e == it.s and it.s >= d1)) then
      tomorrow_items[#tomorrow_items + 1] = it
    end
  end

  local function render_item(it, allow_past)
    local is_past = allow_past and (not it.ad) and (it.e > it.s and wall >= it.e or (it.e == it.s and wall > it.s + 1800))
    local is_now = allow_past and (not it.ad) and (not is_past) and (wall >= it.s)
    local t_str = it.ad and 'Весь день' or (hm(it.s) .. (it.e > it.s and ('–' .. hm(it.e)) or ''))
    if is_now then t_str = '! Сейчас: ' .. t_str end

    local sub_parts = {}
    if it.loc and it.loc ~= '' then sub_parts[#sub_parts + 1] = it.loc end
    if it.cal and it.cal.url ~= 'local://my_calendar.ics' and it.cal.name and it.cal.name ~= '' then
      sub_parts[#sub_parts + 1] = it.cal.name
    end
    local sub_str = table.concat(sub_parts, ' · ')

    local row_h = (sub_str ~= '' and (lm * 2 + ls + 16) or (lm * 2 + 12))
    if y + row_h > H - 44 then return false end

    local t_fit = fit(fm, t_str, W - 48)
    local s_fit = fit(fm, it.sum ~= '' and it.sum or '(без названия)', W - 48)
    gg:text(24, y, t_fit, { font = fm })
    gg:text(24, y + lm + 2, s_fit, { font = fm })
    if is_past then
      strike(gg, 24, y + lm // 2 + 2, width(fm, t_fit))
      strike(gg, 24, y + lm + 2 + lm // 2 + 2, width(fm, s_fit))
    end
    if sub_str ~= '' then
      gg:text(24, y + lm * 2 + 5, fit(fs, sub_str, W - 48), { font = fs })
    end
    y = y + row_h
    gg:line(24, y - 5, W - 24, y - 5)
    return true
  end

  if #today_items == 0 then
    local no_ev = 'На сегодня событий нет'
    gg:text((W - width(fm, no_ev)) // 2, y + 6, no_ev, { font = fm })
    y = y + lm + 20
  else
    for _k, it in ipairs(today_items) do
      if not render_item(it, true) then return end
    end
  end

  local next_day, next_items = nil, {}
  if #tomorrow_items > 0 then
    next_day, next_items = today + 1, tomorrow_items
  elseif #today_items == 0 then
    for offset = 2, 6 do
      local dd0, dd1 = (today + offset) * DAY, (today + offset + 1) * DAY
      for _k, it in ipairs(insts) do
        if it.s < dd1 and (it.e > dd0 or (it.e == it.s and it.s >= dd0)) then
          next_items[#next_items + 1] = it
        end
      end
      if #next_items > 0 then next_day = today + offset; break end
    end
  end

  if next_day and #next_items > 0 and y + ls + 24 <= H - 44 then
    y = y + 6
    local _ty, tm, td = civil(next_day)
    local prefix = (next_day == today + 1) and 'ЗАВТРА, ' or 'БЛИЖАЙШЕЕ: '
    local tom_hdr = prefix .. td .. ' ' .. MON_GEN[tm] .. ' (' .. WDAY_LOW[wday(next_day) + 1] .. ')'
    gg:text(24, y, fit(fs, tom_hdr, W - 48), { font = fs })
    y = y + ls + 6
    gg:line(24, y - 3, W - 24, y - 3)
    for _k, it in ipairs(next_items) do
      if not render_item(it, false) then break end
    end
  end
end
local function draw_week_lock(gg, today, ws, insts)
  local start = today - (wday(today) - ws) % 7
  local top = LOCK_TOP_Y
  local rh = (H - top - 44) // 7
  local fs, fm, fl = font('small'), font('medium'), font('large')
  local lm = lh('medium')
  local lw = 74

  local by_day = {}
  for _k, it in ipairs(insts) do
    local a = math.max(start, it.s // DAY)
    local b = math.min(start + 6, (it.e > it.s and (it.e - 1) or it.e) // DAY)
    for d = a, b do
      by_day[d] = by_day[d] or {}
      by_day[d][#by_day[d] + 1] = it
    end
  end

  for k = 0, 6 do
    local d = start + k
    local ry = top + k * rh
    local _y, m, dn = civil(d)
    gg:text(18, ry + 6, WDAY[wday(d) + 1], { font = fs })
    gg:text(18, ry + 26, tostring(dn), { font = fl })
    if dn == 1 or k == 0 then
      gg:text(18 + width(fl, tostring(dn)) + 4, ry + 34, MON_SHORT[m], { font = fs })
    end
    if d == today then
      gg:rect(12, ry + 2, W - 24, rh - 3, { line_width = 3 })
    elseif k > 0 then
      gg:line(12, ry, W - 12, ry)
    end
    local list = by_day[d] or {}
    local maxl = math.max(1, (rh - 8) // lm)
    local ly = ry + 5
    for j, it in ipairs(list) do
      if j > maxl then break end
      local s = (it.ad or it.s < d * DAY) and it.sum or (hm(it.s) .. ' ' .. it.sum)
      if j == maxl and #list > maxl then s = '+' .. (#list - j + 1) .. ' ещё' end
      gg:text(12 + lw + 6, ly, fit(fm, s, W - lw - 32), { font = fm })
      ly = ly + lm
    end
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, err = pcall(function()
    gg:clear(0)
    local e, off = clock()
    local wall = e + off
    local today = wall // DAY
    local t = kv(read('settings.txt'))
    local lmode = (t.lock == 'week' or t.lock == 'month') and 'week' or 'agenda'
    local ws = t.ws == '0' and 0 or 1

    local cals = parse_list(read('calendars.txt'))
    local newest = 0
    for _k, cal in ipairs(cals) do
      local evs, upd = load_cache(read(cache_name(cal.url)))
      cal.events, cal.updated = evs, upd
      if cal.on and upd and upd > newest then newest = upd end
    end

    local y, m, d = civil(today)
    local f_day = font(42) or font('large')
    local f_sub = font('large')
    local f_sm = font('small')
    local cx = W // 2

    local tag = (lmode == 'week') and (MONTH_NOM[m]:upper() .. ' ' .. y) or 'КАЛЕНДАРЬ'
    local tag_w = width(f_sm, tag)
    local tag_x = cx - tag_w // 2
    gg:text(tag_x, 16, tag, { font = f_sm })
    local line_y = 16 + lh('small') // 2
    if tag_x - 36 > 24 then
      gg:line(24, line_y, tag_x - 14, line_y)
      gg:line(tag_x + tag_w + 14, line_y, W - 24, line_y)
    end

    local day_str = tostring(d)
    local day_w = width(f_day, day_str)
    local ok_dh, dh_val = pcall(function() return f_day.line_height end)
    local day_h = (ok_dh and tonumber(dh_val) and tonumber(dh_val) > 20) and tonumber(dh_val) or 46
    gg:text(cx - day_w // 2, 38, day_str, { font = f_day })

    local sub_y = 38 + day_h + 4
    local sub_str = MON_GEN[m] .. '  •  ' .. WDAY_LOW[wday(today) + 1]
    local sub_w = width(f_sub, sub_str)
    gg:text(cx - sub_w // 2, sub_y, sub_str, { font = f_sub })

    local sep_y = sub_y + lh('large') + 10
    LOCK_TOP_Y = sep_y + 16
    gg:line(24, sep_y, W - 24, sep_y)
    gg:line(24, sep_y + 1, W - 24, sep_y + 1)
    gg:line(48, sep_y + 5, W - 48, sep_y + 5)

    if #cals == 0 then
      local empty_s = 'Событий нет. Откройте Календарь.'
      gg:text(cx - width(font('medium'), empty_s) // 2, LOCK_TOP_Y + 20, empty_s, { font = font('medium') })
    else
      local first = (lmode == 'week') and (today - (wday(today) - ws) % 7) or today
      local insts = between(cals, first * DAY, (first + 7) * DAY, off)
      if lmode == 'week' then
        draw_week_lock(gg, today, ws, insts)
      else
        draw_agenda_lock(gg, today, wall, insts)
      end
    end

    local upd_t = newest > 0 and (newest + off) or wall
    local _uy, um, ud = civil(upd_t // DAY)
    local upd_str = string.format('Обновлено: %02d.%02d, %s', ud, um, hm(upd_t))
    gg:text(cx - width(f_sm, upd_str) // 2, H - 34, upd_str, { font = f_sm })
  end)
  if not ok then pcall(function() gg:text(10, 760, 'Ошибка: ' .. tostring(err):sub(1, 38)) end) end
  pcall(function() ctx.lock:done() end)
end

function on_load()
  pcall(function() ctx.lock:set_interval(1800) end)
end
function on_tick() end
function on_input() return false end
