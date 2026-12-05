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
  function kit.file_read(name)
    if not ctx.files then return nil end
    local ok, s = pcall(function() return ctx.files:read(name) end)
    return (ok and type(s) == 'string') and s or nil
  end
  function kit.file_write(name, s)
    if not ctx.files then return false end
    local ok, res = pcall(function() return ctx.files:write(name, s) end)
    return ok and res ~= false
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
local W, H = kit.W, kit.H
local TOP, ROW_H, ROWS = 96, 64, 9
local BTN_Y, BTN_H = 730, 46
local INBOX_NAME = 'Вне категории'

local lists, archive, list_times = {}, {}, {}
local screen, cur, top = 'lists', 1, 1
local lock_name, msg, ERR = nil, nil, nil
local dirty, save_timer, action_cnt = false, false, 0
local auto_down = true
local touch_locked = false
local last_tap_ms, last_tap_x, last_tap_y = 0, 0, 0

-- Импорт с ПК
local imp_files, imp_cur_file, imp_items, imp_search, imp_sort_az = {}, '', {}, '', false

-- База всех ранее написанных задач + алфавит
local words_db = {}
local words_set = {}
local words_dirty = false
local db_letter = 'ВСЕ'
local db_checked = {}
local db_target = 'list'

local function current()
  local pool = (screen == 'archive_list') and archive or lists
  return pool[cur] or pool[1] or { name = '', items = {} }
end


local function free_mem()
  pcall(function()
    if ctx and ctx.gc then
      if type(ctx.gc) == 'function' then ctx.gc() elseif type(ctx.gc) == 'table' and ctx.gc.collect then ctx.gc.collect() end
    end
  end)
end

local function now_stamp()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and tonumber(t.hour) then
    return string.format('%02d.%02d %02d:%02d', tonumber(t.day) or 1, tonumber(t.month) or 1, tonumber(t.hour), tonumber(t.minute) or 0)
  end
  return ''
end

local function touch_list(l)
  if not l or not l.name or l.name == '' then return end
  local st = now_stamp()
  if st ~= '' then list_times[l.name] = st end
end

local function norm_str(s) return tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' '):lower() end

local UPPER_RU = {
  ['а']='А',['б']='Б',['в']='В',['г']='Г',['д']='Д',['е']='Е',['ё']='Е',['ж']='Ж',['з']='З',['и']='И',['й']='Й',
  ['к']='К',['л']='Л',['м']='М',['н']='Н',['о']='О',['п']='П',['р']='Р',['с']='С',['т']='Т',['у']='У',['ф']='Ф',
  ['х']='Х',['ц']='Ц',['ч']='Ч',['ш']='Ш',['щ']='Щ',['ъ']='Ъ',['ы']='Ы',['ь']='Ь',['э']='Э',['ю']='Ю',['я']='Я',
  ['А']='А',['Б']='Б',['В']='В',['Г']='Г',['Д']='Д',['Е']='Е',['Ё']='Е',['Ж']='Ж',['З']='З',['И']='И',['Й']='Й',
  ['К']='К',['Л']='Л',['М']='М',['Н']='Н',['О']='О',['П']='П',['Р']='Р',['С']='С',['Т']='Т',['У']='У',['Ф']='Ф',
  ['Х']='Х',['Ц']='Ц',['Ч']='Ч',['Ш']='Ш',['Щ']='Щ',['Ъ']='Ъ',['Ы']='Ы',['Ь']='Ь',['Э']='Э',['Ю']='Ю',['Я']='Я'
}

local function first_letter_group(s)
  local clean = tostring(s or ''):gsub('^%s+', ''):gsub('^!%s*', '')
  if clean == '' then return '0-9' end
  local code = utf8.codepoint(clean, 1)
  if not code then return '0-9' end
  local ch = utf8.char(code)
  if UPPER_RU[ch] then return UPPER_RU[ch] end
  return '0-9'
end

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
local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = (y >= 0 and y or y - 399) // 400
  local yoe = y - era * 400
  local doy = (153 * (m > 2 and m - 3 or m + 9) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end
local function civil(z)
  z = z + 719468
  local era = (z >= 0 and z or z - 146096) // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local m = mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, doy - (153 * mp + 2) // 5 + 1
end
local MONTHS = { 'янв', 'фев', 'мар', 'апр', 'май', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек' }
local WDAYS = { 'Вс', 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб' }
local function date_label(day) local _y, m, d = civil(day); return WDAYS[(day + 4) % 7 + 1] .. ' ' .. d .. ' ' .. MONTHS[m] end
local function local_day()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if not ok or type(t) ~= 'table' or not tonumber(t.epoch_sec) then return days_from_civil(2026, 12, 5) end
  local e = math.floor(tonumber(t.epoch_sec))
  if tonumber(t.hour) then
    local wall = tonumber(t.hour) * 3600 + (tonumber(t.minute) or 0) * 60 + (tonumber(t.second) or 0)
    local off = (wall - e % 86400) % 86400
    if off > 14 * 3600 then off = off - 86400 end
    return (e + math.floor(off / 900 + 0.5) * 900) // 86400
  end
  return e // 86400
end

local UNITS = {
  d = 'day', day = 'day', days = 'day', ['д'] = 'day', ['день'] = 'day', ['дня'] = 'day', ['дней'] = 'day',
  w = 'week', week = 'week', weeks = 'week', ['н'] = 'week', ['неделя'] = 'week', ['недели'] = 'week', ['недель'] = 'week', ['неделю'] = 'week',
  m = 'month', month = 'month', months = 'month', ['м'] = 'month', ['месяц'] = 'month', ['месяца'] = 'month', ['месяцев'] = 'month'
}

local function parse_every(s)
  local clean = tostring(s):gsub('^%s+', ''):gsub('%s+$', '')
  clean = clean:gsub('^[eE][vV][eE][rR][yY]%s*', ''):gsub('^каждый%s*', ''):gsub('^каждую%s*', ''):gsub('^каждые%s*', '')
  local n, u = clean:match('^(%d*)%s*([^%s%d]+)%s*$')
  if not u then return nil end
  u = UNITS[u] or UNITS[u:lower()]
  n = tonumber(n ~= '' and n or 1)
  if not u or not n or n < 1 or n > 999 then return nil end
  return { n = n, unit = u }
end

local function every_storage_label(ev)
  return ev.n == 1 and ('every ' .. ev.unit) or ('every ' .. ev.n .. ' ' .. ev.unit .. 's')
end

local function plural_ru(n, one, few, many)
  local m100, m10 = n % 100, n % 10
  if m100 >= 11 and m100 <= 14 then return many end
  if m10 == 1 then return one end
  if m10 >= 2 and m10 <= 4 then return few end
  return many
end

local function every_ru_label(ev)
  if ev.n == 1 then
    return ev.unit == 'day' and 'каждый день' or (ev.unit == 'week' and 'каждую неделю' or 'каждый месяц')
  end
  if ev.unit == 'day' then return 'каждые ' .. ev.n .. ' ' .. plural_ru(ev.n, 'день', 'дня', 'дней') end
  if ev.unit == 'week' then return 'каждые ' .. ev.n .. ' ' .. plural_ru(ev.n, 'неделю', 'недели', 'недель') end
  return 'каждые ' .. ev.n .. ' ' .. plural_ru(ev.n, 'месяц', 'месяца', 'месяцев')
end

local function due(it)
  if not (it.every and it.last) then return nil end
  local ev = it.every
  if ev.unit == 'day' then return it.last + ev.n end
  if ev.unit == 'week' then return it.last + 7 * ev.n end
  local y, m, d = civil(it.last)
  m = m - 1 + ev.n
  y, m = y + m // 12, m % 12 + 1
  local len = days_from_civil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - days_from_civil(y, m, 1)
  return days_from_civil(y, m, math.min(d, len))
end

local function iso(day)
  local y, m, d = civil(day)
  return string.format('%04d-%02d-%02d', y, m, d)
end
local function parse_safe(raw_text, default_list_name)
  local text = ensure_utf8(raw_text):gsub('^\239\187\191', '')
  local out = {}
  for raw in (text .. '\n'):gmatch('([^\n]*)\n') do
    pcall(function()
      local line = raw:gsub('\r', ''):gsub('^%s+', ''):gsub('%s+$', '')
      if line == '' or line:sub(1, 1) == ';' or line:sub(1, 2) == '//' then return end
      local hname = line:match('^#+%s*(.-)%s*$')
      if hname then
        if hname ~= '' then out[#out + 1] = { name = hname, items = {} } end
        return
      end
      local done, body = false, line
      local mark, rest = line:match('^%[([ xX])%]%s*(.*)$')
      if mark then
        done = (mark ~= ' ')
        body = rest
      elseif line:match('^[%+%-•%*]%s+') then
        done = (line:sub(1, 1) == '+')
        body = line:gsub('^[%+%-•%*]%s+', '')
      end
      body = body:gsub('^%s+', ''):gsub('%s+$', '')
      if body == '' or not utf8.len(body) then return end
      local imp = false
      if body:sub(1, 1) == '!' then
        imp = true
        body = body:sub(2):gsub('^%s+', '')
      end
      if body == '' then return end
      if #out == 0 then out[1] = { name = default_list_name or INBOX_NAME, items = {} } end
      local it = { text = body, done = done, important = imp }
      local clean_t, tail = body:match('^(.-)%s*{([^{}]*)}%s*$')
      if clean_t and clean_t:match('%S') and tail then
        local ev = parse_every(tail:match('^%s*([^,]*)') or '')
        if ev then
          it.text, it.every = clean_t, ev
          local y, m, d = tail:match('done%s+(%d%d%d%d)%-(%d%d?)%-(%d%d?)')
          if y then it.last = days_from_civil(tonumber(y), tonumber(m), tonumber(d)) end
        end
      end
      local items = out[#out].items
      items[#items + 1] = it
    end)
  end
  return out
end

local function serialize_pool(pool)
  local out = {}
  for _k, l in ipairs(pool) do
    out[#out + 1] = '# ' .. l.name
    for _j, it in ipairs(l.items) do
      local tail = ''
      if it.every then tail = ' {' .. every_storage_label(it.every) .. (it.last and ', done ' .. iso(it.last) or '') .. '}' end
      local pref = it.important and '! ' or ''
      out[#out + 1] = (it.done and '[x] ' or '[ ] ') .. pref .. it.text .. tail
    end
    out[#out + 1] = ''
  end
  return table.concat(out, '\n')
end

local function remember_word(text)
  local clean = tostring(text or ''):gsub('^!%s*', ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' ')
  if clean == '' or not utf8.len(clean) then return end
  local key = norm_str(clean)
  if words_set[key] then return end
  words_set[key] = true
  words_db[#words_db + 1] = clean
  words_dirty = true
  table.sort(words_db, function(a, b) return norm_str(a) < norm_str(b) end)
end

local function remove_word_from_db(text)
  local key = norm_str(text)
  if not words_set[key] then return end
  words_set[key] = nil
  for i, w in ipairs(words_db) do
    if norm_str(w) == key then table.remove(words_db, i); words_dirty = true; break end
  end
end

local function load_words_db()
  words_db, words_set = {}, {}
  local raw = kit.read('words_db.txt') or ''
  for line in (raw .. '\n'):gmatch('([^\n]*)\n') do
    local s = line:gsub('\r', ''):gsub('^%s+', ''):gsub('%s+$', '')
    if s ~= '' and utf8.len(s) and not words_set[norm_str(s)] then
      words_set[norm_str(s)] = true
      words_db[#words_db + 1] = s
    end
  end
  for _k, pool in ipairs({ lists, archive }) do
    for _i, l in ipairs(pool) do
      for _j, it in ipairs(l.items) do remember_word(it.text) end
    end
  end
  table.sort(words_db, function(a, b) return norm_str(a) < norm_str(b) end)
  words_dirty = false
end

local function write_lock()
  if not lock_name then return end
  for _k, l in ipairs(lists) do
    if l.name == lock_name then
      local open = {}
      for _j, it in ipairs(l.items) do
        local pref = it.important and '! ' or ''
        if not it.done then open[#open + 1] = pref .. it.text
        elseif due(it) then open[#open + 1] = due(it) .. '\t' .. pref .. it.text end
      end
      kit.write('lock.txt', l.name .. '\n' .. table.concat(open, '\n'))
      return
    end
  end
end

local function ensure_sample_template()
  local fname = 'Шаблон_пример.txt'
  local ex = false
  pcall(function() ex = ctx.files and ctx.files:exists(fname) end)
  if not ex then
    local sample = table.concat({
      '; ИНСТРУКЦИЯ ДЛЯ ЗАПОЛНЕНИЯ НА ПК:',
      '; 1. Назовите файл так, как должен называться список (например: Покупки.txt или В_дорогу.txt).',
      '; 2. Внутри файла название писать НЕ нужно — просто пишите пункты столбиком.',
      '; 3. Если случайно напишете пункты в строчку через запятую или точку — программа сама их разделит.',
      '; 4. Положите файл в папку AppFiles/tasks/ на карте памяти.',
      '; 5. На ридере нажмите: «Новый список» -> «Импорт с ПК» (или «Добавить» -> «Из файлов ПК»).',
      '; Повторный импорт не создаст дублей — добавятся только новые пункты!',
      '',
      'Хлеб',
      'Молоко',
      'Яйца',
      'Сыр',
      ''
    }, '\n')
    kit.file_write(fname, sample)
  end

  local hname = 'Справка_инструкция.txt'
  local hex = false
  pcall(function() hex = ctx.files and ctx.files:exists(hname) end)
  if not hex then
    local guide = table.concat({
      '======================================================',
      '   ЗАДАЧИ (TASKS) — ПРОСТАЯ ИНСТРУКЦИЯ ПО ПРОГРАММЕ',
      '======================================================',
      '',
      '1. ГЛАВНЫЙ ЭКРАН (АКТИВНЫЕ И АРХИВ)',
      '* Короткий тап — открыть список. Удержание (~0.6 сек) — меню списка.',
      '* Двойной тап по экрану — заблокировать/разблокировать сенсор (для кармана).',
      '* Списки, где выполнены ВСЕ задачи, сами опускаются в самый низ.',
      '* «+ Задача» — быстрый ввод дела в верхнюю папку «Вне категории».',
      '* «Архив» — хранит отложенные списки (можно вернуть со снятием галочек).',
      '',
      '2. ВНУТРИ СПИСКА И БАЗА СЛОВ',
      '* Тап по строке — галочка. В меню «Список» можно включить/выключить автоспуск',
      '  выполненных вниз, снять все галочки или сохранить список в файл на карту памяти.',
      '* Долгий тап на задаче — Изменить, Важное (!), Перенести, Копировать, Повтор.',
      '* «Из базы слов» — выбор ранее введённых задач по первой букве (А..Я).',
      ''
    }, '\n')
    kit.file_write(hname, guide)
  end
end

local function save_now()
  if not dirty then return end
  dirty = false
  local body = serialize_pool(lists)
  kit.write('lists.txt', body)
  if #lists > 0 then kit.write('lists_bak.txt', body) end
  kit.write('archive.txt', serialize_pool(archive))
  if words_dirty then
    words_dirty = false
    kit.write('words_db.txt', table.concat(words_db, '\n'))
  end
  local meta = {}
  for k, v in pairs(list_times) do meta[#meta + 1] = k .. '=' .. v end
  kit.write('list_meta.txt', table.concat(meta, '\n'))
  kit.write('settings.txt', 'lock=' .. (lock_name or '') .. '\nopen=' .. cur .. '\nauto_down=' .. (auto_down and '1' or '0'))
  write_lock()
end


local function save()
  dirty = true
  if ctx and ctx.after then
    if save_timer then return end
    save_timer = true
    ctx:after(350, function()
      save_timer = false
      save_now()
    end)
  else
    save_now()
  end
end
local function is_list_completed(l)
  if not l or not l.items or #l.items == 0 then return false end
  for _k, it in ipairs(l.items) do
    if not it.done then return false end
  end
  return true
end

local function sort_items(l, force_all)
  local imp_act, norm_act, finished = {}, {}, {}
  for _k, it in ipairs(l.items) do
    if it.done and (auto_down or force_all) then
      finished[#finished + 1] = it
    elseif it.important then
      imp_act[#imp_act + 1] = it
    else
      norm_act[#norm_act + 1] = it
    end
  end
  local out = {}
  for _k, it in ipairs(imp_act) do out[#out + 1] = it end
  for _k, it in ipairs(norm_act) do out[#out + 1] = it end
  for _k, it in ipairs(finished) do out[#out + 1] = it end
  l.items = out
end

local function sort_lists_priority()
  local cur_l = (screen == 'list') and lists[cur] or nil
  local inbox_active, active_lists, done_lists = {}, {}, {}
  for _k, l in ipairs(lists) do
    local done_all = is_list_completed(l)
    if l.name == INBOX_NAME and not done_all then
      inbox_active[#inbox_active + 1] = l
    elseif done_all then
      done_lists[#done_lists + 1] = l
    else
      active_lists[#active_lists + 1] = l
    end
  end
  local out = {}
  for _k, l in ipairs(inbox_active) do out[#out + 1] = l end
  for _k, l in ipairs(active_lists) do out[#out + 1] = l end
  for _k, l in ipairs(done_lists) do out[#out + 1] = l end
  lists = out
  if cur_l then
    for i, l in ipairs(lists) do if l == cur_l then cur = i; break end end
  end
end

local function load()
  local raw = kit.read('lists.txt')
  lists = parse_safe(raw, INBOX_NAME)
  if #lists == 0 and raw and raw:match('%S') then
    local bak = kit.read('lists_bak.txt')
    if bak and bak:match('%S') then
      lists = parse_safe(bak, INBOX_NAME)
      msg = 'Ошибка в файле — восстановлено из копии'
    end
  end
  archive = parse_safe(kit.read('archive.txt'), INBOX_NAME)
  list_times = kit.kv(kit.read('list_meta.txt'))
  local t = kit.kv(kit.read('settings.txt'))
  lock_name = (t.lock and t.lock ~= '') and t.lock or nil
  auto_down = (t.auto_down ~= '0')
  sort_lists_priority()
  cur = #lists > 0 and math.max(1, math.min(#lists, tonumber(t.open) or 1)) or 1
  load_words_db()
  ensure_sample_template()
end

local function refresh_due()
  local today, changed = local_day(), false
  for _k, l in ipairs(lists) do
    local list_changed = false
    for _j, it in ipairs(l.items) do
      if it.done and due(it) and today >= due(it) then
        it.done = false
        changed, list_changed = true, true
      end
    end
    if list_changed then sort_items(l); touch_list(l) end
  end
  if changed then
    sort_lists_priority()
    save()
  end
end
local function get_or_create_list(name)
  local target_norm = norm_str(name)
  for _k, l in ipairs(lists) do
    if norm_str(l.name) == target_norm then return l, false end
  end
  local nl = { name = name, items = {} }
  lists[#lists + 1] = nl
  sort_lists_priority()
  touch_list(nl)
  return nl, true
end

local function add_unique_item(l, text, is_imp)
  local clean = tostring(text or ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' ')
  if clean == '' then return 'skip' end
  local imp = is_imp == true
  if clean:sub(1, 1) == '!' then
    imp = true
    clean = clean:sub(2):gsub('^%s+', '')
  end
  if clean == '' then return 'skip' end
  remember_word(clean)
  local target_norm = norm_str(clean)
  for _k, it in ipairs(l.items) do
    if norm_str(it.text) == target_norm then
      if imp and not it.important then it.important = true end
      if it.done then
        it.done = false
        sort_items(l)
        sort_lists_priority()
        touch_list(l)
        return 'reopened'
      end
      sort_items(l)
      return 'dup'
    end
  end
  l.items[#l.items + 1] = { text = clean, done = false, important = imp }
  sort_items(l)
  sort_lists_priority()
  touch_list(l)
  return 'added'
end

local RESERVED_FILES = {
  ['lists.txt'] = true, ['settings.txt'] = true, ['lock.txt'] = true,
  ['lists_bak.txt'] = true, ['list_meta.txt'] = true, ['readme.txt'] = true,
  ['archive.txt'] = true, ['words_db.txt'] = true,
  ['шаблон_пример.txt'] = true, ['справка_инструкция.txt'] = true
}

local function scan_pc_files()
  local out = {}
  if not ctx or not ctx.files or not ctx.files.list then return out end
  local ok, res = pcall(function() return ctx.files:list() end)
  if not ok or type(res) ~= 'table' then return out end
  for k, v in pairs(res) do
    local raw = type(v) == 'table' and (v.name or v.path or tostring(k)) or tostring(v)
    local fn = raw:gsub('/+$', ''):match('([^/]+)$') or raw
    local low = fn:lower()
    if low:match('%.txt$') and fn:sub(1, 1) ~= '.' and fn:sub(1, 1) ~= '_' and not RESERVED_FILES[low] then
      out[#out + 1] = fn
    end
  end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

local function extract_items_from_file_text(raw)
  local text = ensure_utf8(raw):gsub('^\239\187\191', '')
  local first_header_seen = false
  local items = {}

  local function push_piece(p)
    p = p:gsub('^%s+', ''):gsub('%s+$', ''):gsub('%.+$', ''):gsub('^%d+[%.)]%s+', '')
    p = p:gsub('^%s+', ''):gsub('%s+$', '')
    if p == '' or not utf8.len(p) then return end
    local clean_t = p:match('^(.-)%s*{[^{}]*}%s*$')
    items[#items + 1] = (clean_t and clean_t:match('%S')) and clean_t or p
  end

  for raw_line in (text .. '\n'):gmatch('([^\n]*)\n') do
    local line = raw_line:gsub('\r', ''):gsub('^%s+', ''):gsub('%s+$', '')
    if line ~= '' and line:sub(1, 1) ~= ';' and line:sub(1, 2) ~= '//' then
      local hname = line:match('^#+%s*(.-)%s*$')
      if hname then
        if first_header_seen or #items > 0 then break end
        first_header_seen = true
      else
        local body = line
        local mark, rest = line:match('^%[([ xX])%]%s*(.*)$')
        if mark then
          body = rest
        elseif line:match('^[%+%-•%*]%s+') then
          body = line:gsub('^[%+%-•%*]%s+', '')
        end
        body = body:gsub('^%d+[%.)]%s+', '')
        local safe = body:gsub('(%d)%.(%d)', '%1\1%2')
        safe = safe:gsub('([тТ]%.[дДпП])%.', '%1\1')
        safe = safe:gsub('(%s[а-яА-Яa-zA-Z])%.', '%1\1')
        safe = safe:gsub('%.%s+', ',')
        for part in (safe .. ','):gmatch('([^,]*),') do
          push_piece((part:gsub('\1', '.')))
        end
      end
    end
  end
  return items
end

local function import_file_as_lists(filename)
  local raw = kit.file_read(filename)
  if not raw then return 0, 0 end
  local list_name = filename:gsub('%.[tT][xX][tT]$', ''):gsub('_', ' '):gsub('^%s+', ''):gsub('%s+$', '')
  if list_name == '' then list_name = INBOX_NAME end

  local items_to_add = extract_items_from_file_text(raw)
  if #items_to_add == 0 then return 0, 0 end

  local target_l = get_or_create_list(list_name)
  local added_cnt, dup_cnt = 0, 0
  for _j, txt in ipairs(items_to_add) do
    local st = add_unique_item(target_l, txt)
    if st == 'added' or st == 'reopened' then added_cnt = added_cnt + 1
    elseif st == 'dup' then dup_cnt = dup_cnt + 1 end
  end
  if added_cnt > 0 then save() end
  return added_cnt, dup_cnt
end

local function export_list_to_file(l)
  if not l then return false end
  local clean_name = tostring(l.name or 'Список'):gsub('[\\/:%*%?"<>|]', '_'):gsub('%s+', '_')
  if clean_name == '' then clean_name = 'Список' end
  local fname = clean_name .. '.txt'
  local lines = { '; Экспортировано из Задач (' .. now_stamp() .. ')', '' }
  for _j, it in ipairs(l.items) do
    local pref = it.important and '! ' or ''
    lines[#lines + 1] = pref .. it.text
  end
  lines[#lines + 1] = ''
  return kit.file_write(fname, table.concat(lines, '\n')), fname
end

local function tick(it)
  local l = current()
  it.done = not it.done
  if it.done and it.every then it.last = local_day() end
  sort_items(l)
  if screen == 'list' then sort_lists_priority() end
  touch_list(l)
  save()
end

local function repeat_status(it)
  local s, d = every_ru_label(it.every), due(it)
  if not d then return s end
  if it.done then return s .. ', след. ' .. date_label(d) end
  local late = local_day() - d
  if late > 0 then return s .. ', просрочено ' .. late .. ' ' .. plural_ru(late, 'день', 'дня', 'дней') end
  if late == 0 then return s .. ', срок сегодня' end
  return s .. ', срок ' .. date_label(d)
end

local function ask(title, value, fn)
  ctx.input:text({ title = title, text = value or '', max_bytes = 256 }, function(c, s)
    s = (s or ''):gsub('^%s+', ''):gsub('%s+$', ''):gsub('\n', ' ')
    if s ~= '' then pcall(fn, s); save() end
    kit.refresh()
  end)
end

local function counts(l)
  local open, done = 0, 0
  for _k, it in ipairs(l.items) do if it.done then done = done + 1 else open = open + 1 end end
  return open, done
end

local function apply_lock_target(l)
  local L = ctx.lockscreen
  lock_name = l.name
  dirty = true
  save_now()
  if not L then msg = 'Прошивка без экрана блокировки.'; return end
  local okd, isdef = pcall(function() return L:is_default() end)
  if not (okd and isdef == true) then pcall(function() L:set_default() end) end
  msg = 'На экране: ' .. l.name
end

local function set_lock(l)
  local L = ctx.lockscreen
  if lock_name == l.name then
    lock_name = nil
    pcall(function() ctx.storage:remove('lock.txt') end)
    local okd, isdef = pcall(function() return L:is_default() end)
    if L and okd and isdef == true then pcall(function() L:clear_default() end) end
    msg = 'Экран блокировки: выкл.'
    dirty = true
    save_now()
    return
  end
  if lock_name and lock_name ~= '' and lock_name ~= l.name then
    local old_name = lock_name
    kit.show({
      title = 'Заменить список на экране?',
      lines = {
        'Сейчас на экране блокировки: «' .. kit.short(old_name, 22) .. '».',
        'Заменить на «' .. kit.short(l.name, 22) .. '»?'
      },
      rows = {
        { { 'Заменить', function() kit.close(); apply_lock_target(l) end },
          { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
    return
  end
  apply_lock_target(l)
end

local item_menu

local function transfer_menu(i, is_copy)
  local src_l = current()
  local it = src_l.items[i]
  local function apply_to(dst_l)
    local st = add_unique_item(dst_l, it.text, it.important)
    if not is_copy then
      table.remove(src_l.items, i)
      touch_list(src_l)
      sort_lists_priority()
    end
    save()
    local act = is_copy and 'Скопировано в «' or 'Перенесено в «'
    msg = act .. kit.short(dst_l.name, 16) .. '»' .. (st == 'dup' and ' (уже было)' or '')
  end

  local rows, others = {}, {}
  for _k, l in ipairs(lists) do
    if l ~= src_l then others[#others + 1] = l end
  end
  for k = 1, math.min(#others, 6), 2 do
    local row = {}
    for j = k, math.min(k + 1, #others) do
      local target_l = others[j]
      row[#row + 1] = { kit.short(target_l.name, 16), function() kit.close(); apply_to(target_l) end }
    end
    rows[#rows + 1] = row
  end
  rows[#rows + 1] = {
    { '+ В новый список', function()
        kit.close()
        ask('Новый список', '', function(s)
          local nl = get_or_create_list(s)
          apply_to(nl)
        end)
      end },
    { 'Отмена', kit.close }
  }
  kit.show({
    title = (is_copy and 'Копировать: ' or 'Перенести: ') .. kit.short(it.text, 22),
    lines = { #others == 0 and 'Других списков пока нет — создайте новый:' or 'Выберите список назначения:' },
    rows = rows,
    cancel = kit.close
  })
end

local function repeat_menu(i)
  local it = current().items[i]
  local function set(ev)
    return function()
      kit.close()
      it.every = ev
      if ev and not it.last and it.done then it.last = local_day() end
      touch_list(current())
      save()
    end
  end
  kit.show({
    title = 'Повтор: ' .. kit.short(it.text, 22),
    lines = {
      'Отмеченная задача снова станет активной, когда подойдёт срок от дня выполнения.',
      it.every and ('Сейчас: ' .. every_ru_label(it.every) .. '.') or 'Сейчас: без повтора.'
    },
    rows = {
      { { 'Каждый день', set({ n = 1, unit = 'day' }) }, { 'Каждую неделю', set({ n = 1, unit = 'week' }) } },
      { { 'Раз в 2 недели', set({ n = 2, unit = 'week' }) }, { 'Каждый месяц', set({ n = 1, unit = 'month' }) } },
      { { 'Другое', function()
            kit.close()
            local cur_val = it.every and every_ru_label(it.every):gsub('^каждый%s*', ''):gsub('^каждую%s*', ''):gsub('^каждые%s*', '') or ''
            ask('Повтор (напр.: 3 дня, 2 недели, 6 мес)', cur_val, function(s)
              local ev = parse_every(s)
              if not ev then msg = 'Непонятно: ' .. s; return end
              set(ev)()
            end)
          end },
        { 'Выкл', set(nil), it.every ~= nil } },
      { { 'Назад', function() item_menu(i) end } }
    },
    cancel = kit.close
  })
end

function item_menu(i)
  local l = current()
  local it = l.items[i]
  local is_arch = (screen == 'archive_list')
  local can_up = not is_arch and i > 1 and (l.items[i - 1].done == it.done) and (l.items[i - 1].important == it.important)
  local can_down = not is_arch and i < #l.items and (l.items[i + 1].done == it.done) and (l.items[i + 1].important == it.important)
  local is_land = W > H
  local rows = {
    { { 'Изменить', function() kit.close(); ask('Изменить задачу', it.text, function(s) it.text = s; remember_word(s); touch_list(l) end) end },
      { it.important and 'Снять (!)' or 'Важное !', function()
          kit.close()
          it.important = not it.important
          sort_items(l)
          touch_list(l)
          save()
        end },
      { 'Удалить', function() kit.close(); table.remove(l.items, i); touch_list(l); if not is_arch then sort_lists_priority() end; save() end } }
  }
  if not is_arch then
    rows[#rows + 1] = {
      { 'Перенести', function() transfer_menu(i, false) end },
      { 'Копировать', function() transfer_menu(i, true) end }
    }
    rows[#rows + 1] = {
      { 'Вверх', function() kit.close(); if can_up then l.items[i], l.items[i - 1] = l.items[i - 1], it; touch_list(l); save() end end, can_up },
      { 'Вниз', function() kit.close(); if can_down then l.items[i], l.items[i + 1] = l.items[i + 1], it; touch_list(l); save() end end, can_down }
    }
  end
  if is_land then
    rows[#rows + 1] = {
      { 'Показать полностью', function()
          kit.show({
            title = (it.important and '[!] ' or '') .. it.text,
            max_title_lines = 8,
            lines = it.every and { repeat_status(it) } or {},
            rows = { { { 'Назад', function() item_menu(i) end }, { 'Закрыть', kit.close } } },
            cancel = kit.close
          })
        end },
      { 'Повтор', function() repeat_menu(i) end, not is_arch },
      { 'Закрыть', kit.close }
    }
  else
    rows[#rows + 1] = { { 'Повтор', function() repeat_menu(i) end, not is_arch }, { 'Закрыть', kit.close } }
  end
  kit.show({
    title = (it.important and '[!] ' or '') .. it.text,
    lines = it.every and { repeat_status(it) } or {},
    rows = rows,
    cancel = kit.close
  })
end

local function archive_list_menu(k)
  local l = archive[k]
  local upd = list_times[l.name]
  local info = { 'Список находится в Архиве.' }
  if upd and upd ~= '' then info[#info + 1] = 'Обновлён: ' .. upd end
  kit.show({
    title = l.name,
    lines = info,
    rows = {
      { { 'Вернуть в работу', function()
            kit.close()
            table.remove(archive, k)
            lists[#lists + 1] = l
            touch_list(l)
            sort_lists_priority()
            save()
            msg = 'Возвращено из архива.'
          end } },
      { { 'Вернуть (снять галочки)', function()
            kit.close()
            table.remove(archive, k)
            for _j, it in ipairs(l.items) do it.done = false end
            sort_items(l)
            lists[#lists + 1] = l
            touch_list(l)
            sort_lists_priority()
            save()
            msg = 'Список обновлён и возвращён.'
          end } },
      { { 'Удалить навсегда', function()
            kit.close()
            table.remove(archive, k)
            list_times[l.name] = nil
            save()
            msg = 'Удалено из архива.'
          end },
        { 'Закрыть', kit.close } }
    },
    cancel = kit.close
  })
end

local function list_menu(k)
  if screen == 'archive' then archive_list_menu(k); return end
  local l = lists[k]
  local is_inbox = (l.name == INBOX_NAME)
  local upd = list_times[l.name]
  local _op, dn = counts(l)
  local info = {}
  if upd and upd ~= '' then info[#info + 1] = 'Обновлён: ' .. upd end
  info[#info + 1] = lock_name == l.name and 'Этот список на экране блокировки.' or 'Экран блокировки: покажет активные задачи.'
  local r1 = {}
  if not is_inbox then
    r1[#r1 + 1] = { 'Переименовать', function()
      kit.close()
      ask('Новое название', l.name, function(s)
        if lock_name == l.name then lock_name = s end
        if list_times[l.name] then list_times[s] = list_times[l.name]; list_times[l.name] = nil end
        l.name = s
        touch_list(l)
        sort_lists_priority()
      end)
    end }
  end
  r1[#r1 + 1] = { 'В архив', function()
    kit.close()
    if lock_name == l.name then set_lock(l) end
    for i, x in ipairs(lists) do if x == l then table.remove(lists, i); break end end
    archive[#archive + 1] = l
    touch_list(l)
    cur = 1
    if screen == 'list' then screen, top = 'lists', 1 end
    save()
    msg = 'Перенесено в Архив.'
  end }
  kit.show({
    title = l.name,
    lines = info,
    rows = {
      r1,
      { { 'Снять все галочки', function()
            kit.close()
            for _j, it in ipairs(l.items) do it.done = false end
            sort_items(l)
            sort_lists_priority()
            touch_list(l)
            save()
            msg = 'Все галочки сняты.'
          end, dn > 0 },
        { 'Сохранить в файл', function()
            kit.close()
            local ok_w, fn = export_list_to_file(l)
            msg = ok_w and ('Сохранено: ' .. fn) or 'Ошибка записи файла'
          end } },
      { { auto_down and 'Автоспуск: ВКЛ' or 'Автоспуск: ВЫКЛ', function()
            kit.close()
            auto_down = not auto_down
            if auto_down then
              for _idx, lst in ipairs(lists) do sort_items(lst) end
            end
            save()
            msg = auto_down and 'Автоспуск вниз: ВКЛ' or 'Автоспуск вниз: ВЫКЛ'
          end },
        { lock_name == l.name and 'Убрать с экрана' or 'На экран блок.', function() kit.close(); set_lock(l) end } },
      { { 'Удалить', function()
            kit.close()
            if lock_name == l.name then set_lock(l) end
            list_times[l.name] = nil
            for i, x in ipairs(lists) do if x == l then table.remove(lists, i); break end end
            cur = 1
            if #lists == 0 then screen, top = 'lists', 1 end
            save()
          end },
        { 'Закрыть', kit.close } }
    },
    cancel = kit.close
  })
end
------------------------------------------------------------------ импорт, база слов и экраны

local function open_import_files(mode_after)
  imp_files = scan_pc_files()
  imp_cur_file = mode_after or 'lists'
  screen, top = 'import_files', 1
end

local function open_import_items(filename)
  local raw = kit.file_read(filename) or ''
  local extracted = extract_items_from_file_text(raw)
  local seen, flat = {}, {}
  for _j, txt in ipairs(extracted) do
    local n = norm_str(txt)
    if n ~= '' and not seen[n] then
      seen[n] = true
      flat[#flat + 1] = { text = txt, checked = false }
    end
  end
  imp_cur_file, imp_items, imp_search, imp_sort_az, screen, top = filename, flat, '', false, 'import_items', 1
end

local function filtered_imp_items()
  local out, q = {}, norm_str(imp_search)
  for _k, it in ipairs(imp_items) do
    if q == '' or norm_str(it.text):find(q, 1, true) then out[#out + 1] = it end
  end
  if imp_sort_az then table.sort(out, function(a, b) return norm_str(a.text) < norm_str(b.text) end) end
  return out
end

local function checked_imp_count()
  local c = 0
  for _k, it in ipairs(imp_items) do if it.checked then c = c + 1 end end
  return c
end

local function open_words_db(target_mode)
  db_target = target_mode or 'list'
  db_letter = 'ВСЕ'
  db_checked = {}
  screen, top = 'words_db', 1
end

local function filtered_db_words()
  if db_letter == 'ВСЕ' then return words_db end
  local out = {}
  for _k, w in ipairs(words_db) do
    if first_letter_group(w) == db_letter then out[#out + 1] = w end
  end
  return out
end

local function checked_db_count()
  local c = 0
  for _k, v in pairs(db_checked) do if v then c = c + 1 end end
  return c
end

local ALPHA_ROWS = {
  { 'ВСЕ', 'А', 'Б', 'В', 'Г', 'Д', 'Е', 'Ж', 'З', 'И', 'Й' },
  { 'К', 'Л', 'М', 'Н', 'О', 'П', 'Р', 'С', 'Т', 'У', 'Ф' },
  { 'Х', 'Ц', 'Ч', 'Ш', 'Щ', 'Ы', 'Э', 'Ю', 'Я', '0-9' }
}

local function alpha_area_h() return 118 end

local function draw_alpha_grid(gg, y0)
  for r_idx, row in ipairs(ALPHA_ROWS) do
    local n = #row
    local bw = math.floor((W - 24 - (n - 1) * 4) / n)
    local by = y0 + (r_idx - 1) * 38
    for c_idx, ch in ipairs(row) do
      local bx = 12 + (c_idx - 1) * (bw + 4)
      local act = (db_letter == ch)
      kit.button(gg, bx, by, bw, 34, ch, { font = 'small', line_width = act and 3 or 1 })
    end
  end
end

local function tap_alpha_grid(x, y, y0)
  if y < y0 or y >= y0 + 114 then return false end
  local r_idx = (y - y0) // 38 + 1
  local row = ALPHA_ROWS[r_idx]
  if not row then return false end
  local n = #row
  local bw = math.floor((W - 24 - (n - 1) * 4) / n)
  local c_idx = math.floor((x - 12) / (bw + 4)) + 1
  if row[c_idx] then
    db_letter = row[c_idx]
    top = 1
    return true
  end
  return false
end

local function rows()
  if screen == 'lists' then return lists end
  if screen == 'archive' then return archive end
  if screen == 'import_files' then return imp_files end
  if screen == 'import_items' then return filtered_imp_items() end
  if screen == 'words_db' then return filtered_db_words() end
  return current().items
end

local function buttons()
  if screen == 'lists' then
    local b = { '+ Задача', 'Новый список' }
    if #archive > 0 then b[#b + 1] = 'Архив (' .. #archive .. ')' end
    if #lists > 0 then b[#b + 1] = 'Очистить всё' end
    return b
  elseif screen == 'archive' then
    return { 'Назад' }
  elseif screen == 'import_files' then
    return #imp_files > 0 and { 'Назад', 'Импортировать ВСЕ' } or { 'Назад' }
  elseif screen == 'import_items' then
    local c = checked_imp_count()
    return { 'Назад', 'Поиск', imp_sort_az and 'А-Я: ВКЛ' or 'А-Я', c > 0 and ('Добавить (' .. c .. ')') or 'Добавить' }
  elseif screen == 'words_db' then
    local c = checked_db_count()
    return { 'Назад', c > 0 and ('Добавить (' .. c .. ')') or 'Добавить' }
  elseif screen == 'archive_list' then
    return { 'Назад', 'Список' }
  end
  return { 'Назад', 'Добавить', 'Очистить', 'Список' }
end
local LIST_WIDTHS = { 84, 134, 134, 88 }
local function button_rect(k, n)
  local cw = W - 24
  if n == 4 and screen == 'list' then
    local scale, x = cw / 456, 12
    for i = 1, k - 1 do x = x + math.floor(LIST_WIDTHS[i] * scale) + 6 end
    return x, BTN_Y, math.floor(LIST_WIDTHS[k] * scale), BTN_H
  end
  local bw = math.floor((cw - (n - 1) * 6) / n)
  return 12 + (k - 1) * (bw + 6), BTN_Y, bw, BTN_H
end

local function list_top_y() return (screen == 'words_db') and (TOP + alpha_area_h()) or TOP end
local function visible_rows()
  local avail = (BTN_Y - 34) - list_top_y()
  return math.max(2, math.floor(avail / ROW_H))
end
local function per_page()
  local vr = visible_rows()
  return #rows() > vr and (vr - 1) or vr
end
local function page_y() return list_top_y() + (visible_rows() - 1) * ROW_H + 8 end
local function in_rect(b, x, y) return x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h end
local function page_btns()
  local py = page_y()
  return { x = W - 12 - 2 * 96 - 6, y = py, w = 96, h = 42 }, { x = W - 12 - 96, y = py, w = 96, h = 42 }
end

local function page(dir)
  local n, pp = #rows(), per_page()
  if dir > 0 and top + pp <= n then top = top + pp elseif dir < 0 and top > 1 then top = math.max(1, top - pp) end
end

local function draw_checkbox(gg, x, y, done, imp)
  gg:rect(x, y, 34, 34, { line_width = imp and 4 or 3 })
  if done then
    for o = 0, 2 do gg:line(x + 6, y + 17 + o, x + 14, y + 26 + o); gg:line(x + 14, y + 26 + o, x + 29, y + 8 + o) end
  end
end

function on_draw(c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    pcall(function() if ctx.budget and ctx.budget.extend then ctx.budget:extend() end end)
    kit.sync_dims()
    W, H = kit.W, kit.H
    BTN_Y = H - 70
    gg:clear(0)
    local f_large, f_med, f_small = kit.font('large'), kit.font('medium'), kit.font('small')

    if screen == 'lists' then
      local n = #lists
      gg:text(12, 12, 'Задачи', { font = f_large })
      local line = n .. ' ' .. plural_ru(n, 'список', 'списка', 'списков') .. '  •  2× тап — блок. сенсора'
      gg:text(12, 52, kit.fit_px(line, 'small', W - 24), { font = f_small })
    elseif screen == 'archive' then
      local n = #archive
      gg:text(12, 12, 'Архив списков', { font = f_large })
      local line = n .. ' ' .. plural_ru(n, 'список', 'списка', 'списков') .. ' в архиве  •  удержание — вернуть'
      gg:text(12, 52, kit.fit_px(line, 'small', W - 24), { font = f_small })
    elseif screen == 'import_files' then
      gg:text(12, 12, 'Импорт с ПК', { font = f_large })
      gg:text(12, 52, kit.fit_px('Папка: AppFiles/tasks/ (нажмите на файл)', 'small', W - 24), { font = f_small })
    elseif screen == 'import_items' then
      gg:text(12, 12, kit.fit_px(imp_cur_file, 'large', W - 24), { font = f_large })
      local st_s = imp_search ~= '' and ('Поиск: «' .. imp_search .. '» • ') or ''
      gg:text(12, 52, kit.fit_px(st_s .. 'Отметьте пункты галочками', 'small', W - 24), { font = f_small })
    elseif screen == 'words_db' then
      gg:text(12, 12, 'База слов (' .. #words_db .. ')', { font = f_large })
      gg:text(12, 52, kit.fit_px('Буква: ' .. db_letter .. ' • тап — выбор, удержание — удалить', 'small', W - 24), { font = f_small })
    else
      local l = current()
      local open, done = counts(l)
      gg:text(12, 12, kit.fit_px(l.name, 'large', W - 24), { font = f_large })
      local sub = (screen == 'archive_list' and '[АРХИВ] ' or '') .. 'Активных: ' .. open .. ', готово: ' .. done ..
                  (lock_name == l.name and ' • экран блок.' or ' • 2× тап — блок.')
      gg:text(12, 52, kit.fit_px(sub, 'small', W - 24), { font = f_small })
    end
    gg:line(0, 88, W, 88)

    if touch_locked then
      local lock_txt = 'Сенсор заблокирован'
      local tw = math.floor(kit.width(f_small, lock_txt))
      local lw = math.max(246, tw + 28)
      local lx = math.floor((W - lw) / 2)
      gg:rect(lx, 4, lw, 26, { fill = true, color = 0 })
      gg:rect(lx, 4, lw, 26, { line_width = 2 })
      gg:text(lx + math.floor((lw - tw) / 2), 6, lock_txt, { font = f_small })
    end

    if kit.modal() then kit.draw_modal(gg); return end
    if screen == 'words_db' then draw_alpha_grid(gg, TOP) end

    local rs = rows()
    local pp = per_page()
    local y0 = list_top_y()
    for k = top, math.min(#rs, top + pp - 1) do
      local y = y0 + (k - top) * ROW_H
      local r = rs[k]
      if screen == 'lists' or screen == 'archive' then
        local open, done = counts(r)
        local upd = list_times[r.name]
        local done_all = is_list_completed(r)
        local title_txt = (done_all and '[✓] ' or '') .. r.name
        gg:text(20, y + 8, kit.fit_px(title_txt, 'medium', W - 40), { font = f_med })
        local sub = 'Активных: ' .. open .. ', готово: ' .. done ..
                    (lock_name == r.name and ' • экран' or '') ..
                    ((upd and upd ~= '') and (' • ' .. upd) or '')
        gg:text(20, y + 36, kit.fit_px(sub, 'small', W - 40), { font = f_small })
      elseif screen == 'import_files' then
        gg:text(20, y + 18, kit.fit_px(r, 'medium', W - 40), { font = f_med })
      elseif screen == 'import_items' then
        draw_checkbox(gg, 16, y + 14, r.checked, false)
        local tx, tw = 64, W - 84
        local lines_ = kit.wrap(r.text, 'medium', tw)
        gg:text(tx, y + (#lines_ > 1 and 6 or 18), kit.fit_px(lines_[1], 'medium', tw), { font = f_med })
        if lines_[2] then gg:text(tx, y + 32, kit.fit_px(lines_[2], 'medium', tw), { font = f_med }) end
      elseif screen == 'words_db' then
        local chk = db_checked[norm_str(r)] == true
        draw_checkbox(gg, 16, y + 14, chk, false)
        local tx, tw = 64, W - 84
        local lines_ = kit.wrap(r, 'medium', tw)
        gg:text(tx, y + (#lines_ > 1 and 6 or 18), kit.fit_px(lines_[1], 'medium', tw), { font = f_med })
        if lines_[2] then gg:text(tx, y + 32, kit.fit_px(lines_[2], 'medium', tw), { font = f_med }) end
      else
        draw_checkbox(gg, 16, y + 14, r.done, r.important)
        local tx, tw = 64, W - 84
        local disp_text = (r.important and '[!] ' or '') .. r.text
        local status = r.every and repeat_status(r) or nil
        if status then
          local s = kit.fit_px(disp_text, 'medium', tw)
          gg:text(tx, y + 4, s, { font = f_med })
          gg:text(tx, y + 36, kit.fit_px(status, 'small', tw), { font = f_small })
          if r.done then gg:line(tx, y + 16, tx + math.min(tw, kit.width(f_med, s)), y + 16) end
        else
          local lines_ = kit.wrap(disp_text, 'medium', tw)
          local l1 = kit.fit_px(lines_[1], 'medium', tw)
          gg:text(tx, y + (#lines_ > 1 and 6 or 18), l1, { font = f_med })
          if lines_[2] then
            local l2 = lines_[2] .. (#lines_ > 2 and '...' or '')
            gg:text(tx, y + 32, kit.fit_px(l2, 'medium', tw), { font = f_med })
          end
          if r.done then gg:line(tx, y + 30, tx + math.min(tw, kit.width(f_med, l1)), y + 30) end
        end
      end
      gg:line(12, y + ROW_H - 2, W - 12, y + ROW_H - 2)
    end

    if #rs == 0 then
      local empty = 'Списков пока нет.'
      if screen == 'archive' then empty = 'Архив пуст.'
      elseif screen == 'import_files' then empty = 'Файлы .txt не найдены в AppFiles/tasks/'
      elseif screen == 'import_items' then empty = 'Ничего не найдено.'
      elseif screen == 'words_db' then empty = 'На эту букву слов пока нет.'
      elseif screen == 'list' or screen == 'archive_list' then empty = 'Задач нет.' end
      gg:text(20, y0 + 20, kit.fit_px(empty, 'medium', W - 40), { font = f_med })
    end
    if #rs > visible_rows() then
      local pb, nb = page_btns()
      gg:text(20, page_y() + 10, top .. '–' .. math.min(#rs, top + pp - 1) .. ' из ' .. #rs, { font = f_med })
      kit.button(gg, pb.x, pb.y, pb.w, pb.h, 'Назад', { font = 'medium', line_width = top > 1 and 2 or 1 })
      kit.button(gg, nb.x, nb.y, nb.w, nb.h, 'Вперёд', { font = 'medium', line_width = top + pp <= #rs and 2 or 1 })
    end
    if msg then gg:text(12, BTN_Y - 28, kit.fit_px(msg, 'small', W - 24), { font = f_small }) end
    local bs = buttons()
    for k, b in ipairs(bs) do
      local x, y, bw, bh = button_rect(k, #bs)
      kit.button(gg, x, y, bw, bh, b, { font = 'medium' })
    end
    if ERR then gg:text(12, H - 22, kit.fit_px('ОШИБКА: ' .. ERR, 'small', W - 24), { font = f_small }) end
  end)
  if not ok then pcall(function() gg:text(8, H - 60, kit.short('Ошибка отрисовки: ' .. tostring(e), 46)) end) end
end
local function press(b)
  msg = nil
  if b == '+ Задача' then
    kit.show({
      title = 'Быстрая задача (в «Вне категории»)',
      lines = { 'Напишите задачу с клавиатуры или выберите из Базы ранее введённых слов.' },
      rows = {
        { { 'Написать вручную', function()
              kit.close()
              ask('Быстрая задача', '', function(s)
                local inb = get_or_create_list(INBOX_NAME)
                local st = add_unique_item(inb, s)
                msg = st == 'dup' and 'Уже есть в «Вне категории»' or 'Добавлено в «Вне категории»'
              end)
            end },
          { 'Из базы слов', function() kit.close(); open_words_db('inbox') end } },
        { { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
  elseif b == 'Новый список' then
    kit.show({
      title = 'Создать список',
      lines = { 'Создайте пустой список или импортируйте готовые файлы из AppFiles/tasks/.' },
      rows = {
        { { 'Создать пустой', function()
              kit.close()
              ask('Название списка', '', function(s)
                local nl = get_or_create_list(s)
                for i, l in ipairs(lists) do if l == nl then cur = i; break end end
                screen, top = 'list', 1
              end)
            end },
          { 'Импорт с ПК', function() kit.close(); open_import_files('lists') end } },
        { { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
  elseif b:find('^Архив') then
    screen, top = 'archive', 1
  elseif b == 'Очистить всё' then
    kit.show({
      title = 'Очистить активные списки?',
      lines = { 'Активные списки будут удалены. Архив, База слов и файлы на ПК останутся.' },
      rows = {
        { { 'Да, очистить', function()
              kit.close()
              if lock_name then
                lock_name = nil
                pcall(function() ctx.storage:remove('lock.txt') end)
                local L = ctx.lockscreen
                local okd, isdef = pcall(function() return L:is_default() end)
                if L and okd and isdef == true then pcall(function() L:clear_default() end) end
              end
              lists, cur, top = {}, 1, 1
              msg = 'Активные списки очищены.'
              save()
            end },
          { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
  elseif b == 'Назад' then
    if screen == 'archive_list' then screen, top = 'archive', 1
    elseif screen == 'words_db' then
      screen = (db_target == 'inbox') and 'lists' or 'list'
      top = 1
    elseif screen == 'import_items' then
      if imp_cur_file == 'lists' then screen, top = 'lists', 1
      else open_import_files('pick_items') end
    elseif screen == 'import_files' then
      screen = (imp_cur_file == 'pick_items') and 'list' or 'lists'
      top = 1
    else
      screen, top = 'lists', 1
    end
  elseif b == 'Импортировать ВСЕ' then
    local tot_a, tot_d = 0, 0
    for _k, fn in ipairs(imp_files) do
      local a, d = import_file_as_lists(fn)
      tot_a, tot_d = tot_a + a, tot_d + d
    end
    screen, top = 'lists', 1
    msg = 'Импорт: +' .. tot_a .. (tot_d > 0 and (', повторов: ' .. tot_d) or '')
  elseif b == 'Добавить' and screen == 'list' then
    kit.show({
      title = 'Добавить в «' .. kit.short(current().name, 18) .. '»',
      lines = { 'Выберите способ добавления пунктов:' },
      rows = {
        { { 'Написать вручную', function()
              kit.close()
              ask('Новая задача', '', function(s)
                local st = add_unique_item(current(), s)
                if st == 'dup' then msg = 'Такая задача уже есть.' end
              end)
            end } },
        { { 'Из базы слов', function() kit.close(); open_words_db('list') end },
          { 'Из файлов ПК', function() kit.close(); open_import_files('pick_items') end } },
        { { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
  elseif b == 'Поиск' and screen == 'import_items' then
    ask('Поиск по пунктам (пусто — сброс)', imp_search, function(s) imp_search = s; top = 1 end)
  elseif b == 'А-Я' or b == 'А-Я: ВКЛ' then
    imp_sort_az = not imp_sort_az; top = 1
  elseif b:find('^Добавить') and screen == 'import_items' then
    local l, a, d = current(), 0, 0
    for _k, it in ipairs(imp_items) do
      if it.checked then
        local st = add_unique_item(l, it.text)
        if st == 'added' or st == 'reopened' then a = a + 1 elseif st == 'dup' then d = d + 1 end
      end
    end
    if a > 0 then save() end
    screen, top = 'list', 1
    msg = 'Добавлено: ' .. a .. (d > 0 and (', дублей: ' .. d) or '')
  elseif b:find('^Добавить') and screen == 'words_db' then
    local l = (db_target == 'inbox') and get_or_create_list(INBOX_NAME) or current()
    local a, d = 0, 0
    for _k, w in ipairs(words_db) do
      if db_checked[norm_str(w)] then
        local st = add_unique_item(l, w)
        if st == 'added' or st == 'reopened' then a = a + 1 elseif st == 'dup' then d = d + 1 end
      end
    end
    if a > 0 then save() end
    screen = (db_target == 'inbox') and 'lists' or 'list'
    top = 1
    msg = 'Добавлено: ' .. a .. (d > 0 and (', дублей: ' .. d) or '')
  elseif b == 'Очистить' then
    local items, keep = current().items, {}
    for _k, it in ipairs(items) do if not it.done or it.every then keep[#keep + 1] = it end end
    local n = #items - #keep
    if n == 0 then msg = 'Нечего очищать.'; return end
    kit.show({
      title = 'Удалить выполненные (' .. n .. ')?',
      lines = { 'Отмеченные задачи будут удалены из списка «' .. kit.short(current().name, 20) .. '».' },
      rows = {
        { { 'Удалить', function() kit.close(); current().items = keep; touch_list(current()); sort_lists_priority(); msg = 'Удалено: ' .. n; save() end },
          { 'Отмена', kit.close } }
      },
      cancel = kit.close
    })
  elseif b == 'Список' then
    if screen == 'archive_list' then archive_list_menu(cur) else list_menu(cur) end
  end
end
local function row_at(y)
  local y0 = list_top_y()
  if y < y0 or y >= y0 + per_page() * ROW_H then return nil end
  local k = top + (y - y0) // ROW_H
  return rows()[k] and k or nil
end

local function tap(x, y, long)
  if kit.tap_modal(x, y) then return end
  local bs = buttons()
  for k, b in ipairs(bs) do
    local bx, by, bw, bh = button_rect(k, #bs)
    if x >= bx and x < bx + bw and y >= by and y < by + bh then press(b); return end
  end
  if screen == 'words_db' and tap_alpha_grid(x, y, TOP) then return end
  local pb, nb = page_btns()
  if #rows() > visible_rows() and (in_rect(pb, x, y) or in_rect(nb, x, y)) then
    page(in_rect(nb, x, y) and 1 or -1)
    return
  end
  local k = row_at(y)
  if not k then return end
  msg = nil
  if screen == 'lists' then
    if long then list_menu(k) else cur, screen, top = k, 'list', 1; save() end
  elseif screen == 'archive' then
    if long then archive_list_menu(k) else cur, screen, top = k, 'archive_list', 1 end
  elseif screen == 'import_files' then
    local fn = imp_files[k]
    if imp_cur_file == 'pick_items' then open_import_items(fn)
    else
      local a, d = import_file_as_lists(fn)
      screen, top = 'lists', 1
      msg = 'Импорт: +' .. a .. (d > 0 and (', повторов: ' .. d) or '')
    end
  elseif screen == 'import_items' then
    local rs = rows()
    if rs[k] then rs[k].checked = not rs[k].checked end
  elseif screen == 'words_db' then
    local w = rows()[k]
    if not w then return end
    if long then
      kit.show({
        title = 'Удалить из базы слов?',
        lines = { w },
        rows = {
          { { 'Удалить', function() kit.close(); remove_word_from_db(w); db_checked[norm_str(w)] = nil; save(); msg = 'Удалено из базы.' end },
            { 'Отмена', kit.close } }
        },
        cancel = kit.close
      })
    else
      local key = norm_str(w)
      db_checked[key] = not db_checked[key]
    end
  else
    local it = current().items[k]
    if long then item_menu(k) else tick(it) end
  end
end

local ptr_down_x, ptr_down_y, ptr_down_ms = 0, 0, 0
local long_done, suppress_up = false, false

function on_input(c, ev)
  local handled, redraw = true, false
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end

    if touch_locked then
      if ev.type == 'key' then
        if not kit.key_accepted(ev) then return end
        touch_locked = false
        last_tap_ms = 0
        msg = nil
        redraw = true
        return
      end
      if ev.type == 'pointer' then
        local x, y = ev.x or 0, ev.y or 0
        if ev.phase == 'down' then ptr_down_x, ptr_down_y = x, y; return end
        if ev.phase == 'up' then
          local dx, dy = x - ptr_down_x, y - ptr_down_y
          if math.abs(dx) < 30 and math.abs(dy) < 30 then
            local now_ms = tonumber(ev.time_ms) or kit.now_ms() or 0
            if last_tap_ms > 0 and now_ms > 0 and (now_ms - last_tap_ms) <= 600
              and math.abs(x - last_tap_x) <= 80 and math.abs(y - last_tap_y) <= 80 then
              touch_locked = false
              last_tap_ms = 0
              msg = nil
              redraw = true
              return
            end
            last_tap_ms, last_tap_x, last_tap_y = now_ms, x, y
            msg = 'Сенсор заблокирован (2× тап — разблок.)'
            redraw = true
          end
        end
      end
      return
    end

    if ev.type == 'pointer' then
      local x, y = ev.x or 0, ev.y or 0
      if ev.phase == 'down' then
        ptr_down_x, ptr_down_y = x, y
        ptr_down_ms = tonumber(ev.time_ms) or kit.now_ms() or 0
        long_done = false
        return
      end
      if ev.phase == 'move' then return end
      if (ev.gesture == 'long' or ev.phase == 'hold') and not kit.modal() then
        if not long_done then tap(x, y, true); redraw = true end
        long_done = true
        suppress_up = ev.phase ~= 'up'
        if ev.phase == 'up' then long_done = false end
        return
      end
      if ev.phase ~= 'up' then return end
      ERR = nil
      long_done = false
      if suppress_up then suppress_up = false; return end

      local dx, dy = x - ptr_down_x, y - ptr_down_y
      local gst = ev.gesture or ''
      if gst:find('^swipe') or math.abs(dx) > 45 or math.abs(dy) > 45 then
        last_tap_ms = 0
        if not kit.modal() then
          local is_next = (gst == 'swipe_up' or gst == 'swipe_left' or dx < -45 or dy < -45)
          page(is_next and 1 or -1)
          redraw = true
        end
        return
      end

      local now = tonumber(ev.time_ms) or kit.now_ms() or 0
      local held = (ptr_down_ms > 0 and now >= ptr_down_ms) and (now - ptr_down_ms) or 0
      ptr_down_ms = 0
      local is_long = (held >= 600 and math.abs(dx) < 25 and math.abs(dy) < 25)
      local is_quick = (not is_long and math.abs(dx) < 25 and math.abs(dy) < 25)

      -- Двойной тап по верхней шапке (y < 88) мгновенно блокирует экран для кармана
      if is_quick and not kit.modal() and y < 88 then
        if last_tap_ms > 0 and now > 0 and (now - last_tap_ms) <= 600
          and math.abs(x - last_tap_x) <= 80 and math.abs(y - last_tap_y) <= 80 then
          last_tap_ms = 0
          touch_locked = true
          msg = nil
          redraw = true
          return
        end
        last_tap_ms, last_tap_x, last_tap_y = now, x, y
        msg = '2× тап по шапке — блокировка сенсора'
        redraw = true
        return
      else
        last_tap_ms = 0
      end

      tap(x, y, is_long)
      redraw = true
      action_cnt = action_cnt + 1
      if action_cnt % 25 == 0 then refresh_due(); free_mem() end
    elseif ev.type == 'key' then
      if ev.key == 'back' and screen == 'lists' and not kit.modal() then
        handled, redraw = false, false
        return
      end
      if not kit.key_accepted(ev) then return end
      if kit.modal() then
        if ev.key == 'back' and kit.modal().cancel then kit.modal().cancel(); redraw = true end
      elseif ev.key == 'down' or ev.key == 'right' then page(1); redraw = true
      elseif ev.key == 'up' or ev.key == 'left' then page(-1); redraw = true
      elseif ev.key == 'back' and screen ~= 'lists' then press('Назад'); redraw = true end
    end
  end)
  if not ok then ERR = tostring(e); redraw = true end
  if redraw then kit.refresh() end
  return handled
end


function on_load(c)
  local ok, e = pcall(function()
    load()
    refresh_due()
  end)
  if not ok then ERR = tostring(e) end
end

function on_leave()
  pcall(save_now)
end
