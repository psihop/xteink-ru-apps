local S = {
    W = 480, H = 800,
    mode = "list",      -- "list" | "read"
    show_settings = false,
    tab = "files",      -- "files" | "series"
    s_level = 1,
    sel_author = "",
    sel_series = "",
    books = {},
    view_items = {},
    sel_idx = 1,
    cur_book = nil,
    cur_page = 1,
    cur_img = nil,
    pf_book = nil,
    pf_page = -1,
    pf_bytes = nil,
    pf_ready = false,
    turns_since_gc = 0,
    turns_since_save = 0,
    dirty_progress = false,
    ghost_cnt = 0,
    rtl = true,
    one_hand = false,   -- false = 50/50, true = 75% Вперёд / 25% Назад
    screen_deg = 90,
    show_pbar = true,
    ghost_every = 10,   -- 0 | 5 | 10 | 15
    auto_next = true,
    show_hud = false,
    progress = {},
    last_key_ms = 0,
    last_ptr_ms = 0,
    ptr_down_x = 0,
    ptr_down_y = 0,
    status_msg = ""
}

local F = {}

function F.now_ms()
    local ok, t = pcall(function() return ctx.clock:millis() end)
    return (ok and tonumber(t)) or 0
end

function F.u16_le(s, pos)
    local b1, b2 = string.byte(s, pos, pos + 1)
    return b2 and (b1 + b2 * 256) or 0
end

function F.u32_le(s, pos)
    local b1, b2, b3, b4 = string.byte(s, pos, pos + 3)
    return b4 and (b1 + b2 * 256 + b3 * 65536 + b4 * 16777216) or 0
end
function F.nat_less(a, b)
    a, b = tostring(a):lower(), tostring(b):lower()
    local ia, ib = 1, 1
    while ia <= #a and ib <= #b do
        local da = string.match(a, "^(%d+)", ia)
        local db = string.match(b, "^(%d+)", ib)
        if da and db then
            local na, nb = tonumber(da), tonumber(db)
            if na ~= nb then return na < nb end
            ia, ib = ia + #da, ib + #db
        else
            local ca, cb = string.sub(a, ia, ia), string.sub(b, ib, ib)
            if ca ~= cb then return ca < cb end
            ia, ib = ia + 1, ib + 1
        end
    end
    return #a < #b
end

function F.utf8_cut(str, max_chars)
    if not str or str == "" then return "" end
    local res, count, i, len = {}, 0, 1, #str
    while i <= len and count < max_chars do
        local c = string.byte(str, i)
        local step = (c >= 240 and 4) or (c >= 224 and 3) or (c >= 192 and 2) or 1
        res[#res + 1] = string.sub(str, i, i + step - 1)
        i, count = i + step, count + 1
    end
    if i <= len then res[#res + 1] = "..." end
    return table.concat(res)
end

function F.set_orient(deg)
    local str_map = { [0] = "portrait", [90] = "landscape", [180] = "portrait_inverted", [270] = "landscape_inverted" }
    pcall(function()
        if ctx.screen then
            if ctx.screen.set_rotation then ctx.screen:set_rotation(deg) end
            if ctx.screen.rotate then ctx.screen:rotate(deg) end
            if ctx.screen.set_orientation then ctx.screen:set_orientation(str_map[deg] or "portrait") end
        end
    end)
    if deg == 90 or deg == 270 then S.W, S.H = 800, 480 else S.W, S.H = 480, 800 end
end

function F.ensure_folder()
    local ex = false
    pcall(function() ex = ctx.files and ctx.files:exists("readme.txt") end)
    if not ex then
        pcall(function() ctx.files:write("readme.txt", "Положите сюда файлы томов .xtm\r\n") end)
    end
end
function F.load_progress()
    local ok, raw = pcall(function() return ctx.storage:read("progress.json") end)
    if ok and type(raw) == "string" and #raw > 2 then
        local ok2, dec = pcall(function() return ctx.json:decode(raw) end)
        if ok2 and type(dec) == "table" then
            S.progress = dec
            if dec._rtl ~= nil then S.rtl = dec._rtl end
            if dec._one_hand ~= nil then S.one_hand = dec._one_hand end
            if dec._screen_deg == 0 or dec._screen_deg == 90 or dec._screen_deg == 270 then S.screen_deg = dec._screen_deg end
            if dec._show_pbar ~= nil then S.show_pbar = dec._show_pbar end
            if dec._ghost_every ~= nil then S.ghost_every = tonumber(dec._ghost_every) or 10 end
            if dec._auto_next ~= nil then S.auto_next = dec._auto_next end
        end
    end
end

function F.flush_progress()
    if not S.dirty_progress then return end
    if S.cur_book then S.progress[S.cur_book.file] = S.cur_page end
    S.progress._rtl, S.progress._one_hand = S.rtl, S.one_hand
    S.progress._screen_deg, S.progress._show_pbar = S.screen_deg, S.show_pbar
    S.progress._ghost_every, S.progress._auto_next = S.ghost_every, S.auto_next
    local ok, enc = pcall(function() return ctx.json:encode(S.progress) end)
    if ok and enc then
        pcall(function() ctx.storage:write("progress.json", enc) end)
        S.dirty_progress, S.turns_since_save = false, 0
    end
end

function F.clear_prefetch() S.pf_book, S.pf_page, S.pf_bytes = nil, -1, nil end
function F.free_image()
    if S.cur_img then pcall(function() S.cur_img:release() end); S.cur_img = nil end
end

function F.read_chunked(fname, offset, total_len)
    local parts, got, CHUNK = {}, 0, 16384
    while got < total_len do
        local ask = math.min(CHUNK, total_len - got)
        local ok, piece = pcall(function() return ctx.files:read(fname, offset + got, ask) end)
        if not ok or type(piece) ~= "string" or #piece == 0 then break end
        parts[#parts + 1] = piece
        got = got + #piece
        if #piece < ask then break end
        pcall(function() if ctx.budget and ctx.budget.extend then ctx.budget:extend() end end)
    end
    return (got >= total_len) and table.concat(parts) or nil
end
function F.probe_book_header(fname)
    local ok, hdr = pcall(function() return ctx.files:read(fname, 0, 16) end)
    if not ok or type(hdr) ~= "string" or #hdr < 16 then return nil end
    local sig = string.sub(hdr, 1, 4)
    if sig ~= "XTM2" and sig ~= "XTM3" and sig ~= "XTM4" then return nil end
    local count = F.u16_le(hdr, 5)
    local is_land = (string.byte(hdr, 7) == 1)
    if count <= 0 then return nil end

    local meta_len = (sig == "XTM3" or sig == "XTM4") and F.u16_le(hdr, 8) or 0
    local orig_total = (sig == "XTM4") and F.u16_le(hdr, 10) or count
    local clean_base = string.sub(fname, 1, -5):gsub("_land$", ""):gsub("_port$", "")
    local author, series, chapter = "Без автора", clean_base, clean_base

    if meta_len > 0 then
        local mraw = F.read_chunked(fname, 16, meta_len)
        if mraw then
            local okm, dec = pcall(function() return ctx.json:decode(mraw) end)
            if okm and type(dec) == "table" then
                if dec.a and dec.a ~= "" then author = dec.a end
                if dec.s and dec.s ~= "" then series = dec.s end
                if dec.c and dec.c ~= "" then chapter = dec.c end
            end
        end
    end
    return {
        file = fname, title = clean_base, author = author, series = series, chapter = chapter,
        sig = sig, count = count, orig_total = orig_total, is_land = is_land,
        data_start = 16 + meta_len, offsets = nil, sizes = nil, orig_pages = nil
    }
end

function F.load_book_index(book)
    if book.offsets then return true end
    local tbl_bytes = book.count * 4
    local tbl = F.read_chunked(book.file, book.data_start, tbl_bytes)
    if not tbl or #tbl < tbl_bytes then return false end
    local pmap_bytes = (book.sig == "XTM4") and (book.count * 2) or 0
    local pmap = (pmap_bytes > 0) and F.read_chunked(book.file, book.data_start + tbl_bytes, pmap_bytes) or nil

    local offsets, sizes, orig_pages = {}, {}, {}
    local cur_off = book.data_start + tbl_bytes + pmap_bytes
    for i = 1, book.count do
        local sz = F.u32_le(tbl, 1 + (i - 1) * 4)
        sizes[i], offsets[i], cur_off = sz, cur_off, cur_off + sz
        orig_pages[i] = pmap and F.u16_le(pmap, 1 + (i - 1) * 2) or i
    end
    book.offsets, book.sizes, book.orig_pages = offsets, sizes, orig_pages
    return true
end
function F.rebuild_view()
    S.view_items = {}
    if S.tab == "files" then
        for _, b in ipairs(S.books) do
            local saved = S.progress[b.file] or 0
            local sub = string.format("Кадр: %d / %d  %s", saved, b.count, b.is_land and "[Альбом]" or "[Портрет]")
            S.view_items[#S.view_items + 1] = { kind = "book", label = b.title, sub = sub, book = b }
        end
    else
        if S.s_level == 1 then
            local seen, list = {}, {}
            for _, b in ipairs(S.books) do
                if not seen[b.author] then seen[b.author] = { name = b.author, n = 0 }; list[#list + 1] = seen[b.author] end
                seen[b.author].n = seen[b.author].n + 1
            end
            table.sort(list, function(x, y) return F.nat_less(x.name, y.name) end)
            for _, a in ipairs(list) do
                S.view_items[#S.view_items + 1] = { kind = "author", label = a.name, sub = "Файлов: " .. a.n, val = a.name }
            end
        elseif S.s_level == 2 then
            S.view_items[#S.view_items + 1] = { kind = "back", label = "◀ Назад к авторам", sub = S.sel_author }
            local seen, list = {}, {}
            for _, b in ipairs(S.books) do
                if b.author == S.sel_author then
                    if not seen[b.series] then seen[b.series] = { name = b.series, n = 0 }; list[#list + 1] = seen[b.series] end
                    seen[b.series].n = seen[b.series].n + 1
                end
            end
            table.sort(list, function(x, y) return F.nat_less(x.name, y.name) end)
            for _, sr in ipairs(list) do
                S.view_items[#S.view_items + 1] = { kind = "series", label = sr.name, sub = "Глав/томов: " .. sr.n, val = sr.name }
            end
        else
            S.view_items[#S.view_items + 1] = { kind = "back", label = "◀ Назад к сериям", sub = S.sel_series }
            local chaps = {}
            for _, b in ipairs(S.books) do
                if b.author == S.sel_author and b.series == S.sel_series then chaps[#chaps + 1] = b end
            end
            table.sort(chaps, function(x, y) return F.nat_less(x.chapter, y.chapter) end)
            for _, b in ipairs(chaps) do
                local saved = S.progress[b.file] or 0
                local sub = string.format("Кадр: %d / %d  %s", saved, b.count, b.is_land and "[Альбом]" or "[Портрет]")
                S.view_items[#S.view_items + 1] = { kind = "book", label = b.chapter, sub = sub, book = b }
            end
        end
    end
    if S.sel_idx > #S.view_items then S.sel_idx = math.max(1, #S.view_items) end
end

function F.scan_books()
    S.books = {}
    local ok, res = pcall(function() return ctx.files:list() end)
    local xtm_files = {}
    if ok and type(res) == "table" then
        for k, v in pairs(res) do
            local raw = type(v) == "table" and (v.name or v.path or tostring(k)) or tostring(v)
            local fn = raw:gsub("/+$", ""):match("([^/]+)$") or raw
            if fn:lower():match("%.xtm$") and fn:sub(1, 1) ~= "." then xtm_files[#xtm_files + 1] = fn end
        end
    end
    table.sort(xtm_files, F.nat_less)
    for _, fname in ipairs(xtm_files) do
        local info = F.probe_book_header(fname)
        if info then S.books[#S.books + 1] = info end
    end
    F.rebuild_view()
end

function F.find_next_chapter(cur)
    if not cur then return nil end
    local same = {}
    for _, b in ipairs(S.books) do
        if b.author == cur.author and b.series == cur.series then same[#same + 1] = b end
    end
    table.sort(same, function(x, y) return F.nat_less(x.chapter, y.chapter) end)
    for i, b in ipairs(same) do
        if b.file == cur.file and same[i + 1] then return same[i + 1] end
    end
    local pref = string.sub(cur.file, 1, 8)
    for i, b in ipairs(S.books) do
        if b.file == cur.file and S.books[i + 1] then
            if string.sub(S.books[i + 1].file, 1, 8) == pref then return S.books[i + 1] end
        end
    end
    return nil
end
function F.load_page(page_num)
    local book = S.cur_book
    if not book or book.count == 0 then return end
    if not F.load_book_index(book) then S.status_msg = "Ошибка оглавления"; return end
    page_num = math.max(1, math.min(book.count, page_num))
    S.cur_page = page_num

    local jpg_bytes = nil
    if S.pf_book == book.file and S.pf_page == page_num and S.pf_bytes then
        jpg_bytes = S.pf_bytes; F.clear_prefetch()
    else
        F.clear_prefetch()
        jpg_bytes = F.read_chunked(book.file, book.offsets[page_num], book.sizes[page_num])
    end
    if not jpg_bytes then S.status_msg = "Ошибка кадра " .. tostring(page_num); return end

    F.free_image()
    S.turns_since_gc = S.turns_since_gc + 1
    if S.turns_since_gc >= 6 then pcall(function() ctx.gc() end); S.turns_since_gc = 0 end

    local ok_d, img = pcall(function() return ctx.image:decode(jpg_bytes) end)
    jpg_bytes = nil
    if not ok_d or not img then
        pcall(function() ctx.gc() end)
        local rb = F.read_chunked(book.file, book.offsets[page_num], book.sizes[page_num])
        if rb then ok_d, img = pcall(function() return ctx.image:decode(rb) end) end
    end
    if ok_d and img then S.cur_img = img; S.status_msg = ""
    else S.status_msg = "Ошибка JPEG стр. " .. tostring(page_num) end

    S.progress[book.file] = page_num
    S.dirty_progress = true
    S.turns_since_save = S.turns_since_save + 1
    if S.turns_since_save >= 6 then F.flush_progress() end

    if S.ghost_every > 0 then
        S.ghost_cnt = S.ghost_cnt + 1
        if S.ghost_cnt >= S.ghost_every then
            S.ghost_cnt = 0
            pcall(function() if ctx.screen and ctx.screen.refresh then ctx.screen:refresh(true) end end)
        end
    end
    S.pf_ready = true
end

function F.prefetch_next()
    if not S.pf_ready or S.mode ~= "read" or not S.cur_book then return end
    S.pf_ready = false
    local book, next_p = S.cur_book, S.cur_page + 1
    if next_p > book.count or not book.offsets then return end
    if S.pf_book == book.file and S.pf_page == next_p and S.pf_bytes then return end
    local off, sz = book.offsets[next_p], book.sizes[next_p]
    if sz and sz < 220000 then
        local b = F.read_chunked(book.file, off, sz)
        if b then S.pf_book, S.pf_page, S.pf_bytes = book.file, next_p, b end
    end
end

function F.open_book(book, force_start)
    if not book then return end
    if S.cur_book and S.cur_book.file ~= book.file then
        F.flush_progress()
        S.cur_book.offsets, S.cur_book.sizes = nil, nil
    end
    S.cur_book = book
    S.mode, S.show_hud, S.show_settings, S.ghost_cnt = "read", false, false, 0
    F.clear_prefetch(); F.free_image()
    if book.is_land and S.screen_deg == 0 then F.set_orient(90)
    else F.set_orient(book.is_land and S.screen_deg or 0) end
    local start_p = force_start and 1 or (S.progress[book.file] or 1)
    if start_p >= book.count then start_p = 1 end
    F.load_page(start_p)
    pcall(function()
        ctx:invalidate()
        if ctx.timer and ctx.timer.after then
            ctx.timer:after(250, function()
                if S.mode == "read" then pcall(function() ctx:invalidate() end); F.prefetch_next() end
            end)
        end
    end)
end

function F.close_book()
    F.flush_progress(); F.clear_prefetch(); F.free_image()
    if S.cur_book then S.cur_book.offsets, S.cur_book.sizes = nil, nil end
    S.cur_book, S.mode, S.show_settings = nil, "list", false
    F.set_orient(S.screen_deg); F.rebuild_view()
    pcall(function() ctx.gc() end)
end

function F.cycle_orient()
    if S.screen_deg == 0 then S.screen_deg = 90
    elseif S.screen_deg == 90 then S.screen_deg = 270
    else S.screen_deg = 0 end
    if S.mode == "read" and S.cur_book and S.cur_book.is_land and S.screen_deg == 0 then F.set_orient(90)
    else F.set_orient(S.screen_deg) end
    S.dirty_progress = true; F.flush_progress()
end

function F.toggle_setting(idx)
    if idx == 1 then S.rtl = not S.rtl
    elseif idx == 2 then F.cycle_orient(); return
    elseif idx == 3 then S.show_pbar = not S.show_pbar
    elseif idx == 4 then
        local map = { [10] = 15, [15] = 0, [0] = 5, [5] = 10 }
        S.ghost_every = map[S.ghost_every] or 10
    elseif idx == 5 then S.auto_next = not S.auto_next
    elseif idx == 6 then S.one_hand = not S.one_hand end
    S.dirty_progress = true; F.flush_progress()
end

function F.turn_page(delta)
    if not S.cur_book then return end
    if delta > 0 and S.cur_page >= S.cur_book.count and S.auto_next then
        local nxt = F.find_next_chapter(S.cur_book)
        if nxt then F.open_book(nxt, true); return end
    end
    local next_p = math.max(1, math.min(S.cur_book.count, S.cur_page + delta))
    if next_p ~= S.cur_page then
        F.load_page(next_p)
        pcall(function() if ctx.timer and ctx.timer.after then ctx.timer:after(60, F.prefetch_next) end end)
    end
end
function F.draw_settings_modal(gg)
    local mw, mh = S.W - 48, 412
    local mx, my = 24, math.floor((S.H - mh) / 2)
    gg:rect(mx, my, mw, mh, { fill = true, color = 0 })
    gg:rect(mx, my, mw, mh, { line_width = 3 })
    gg:text(mx + 18, my + 12, "НАСТРОЙКИ ЧИТАЛКИ", { font = ctx.fonts.medium })
    gg:line(mx + 12, my + 44, mx + mw - 12, my + 44)

    local scr_lbl = ({ [0] = "0° (Портрет)", [90] = "90° (Альбом правша)", [270] = "270° (Альбом левша)" })[S.screen_deg] or "90°"
    local gh_lbl = (S.ghost_every == 0) and "Выкл" or ("Каждые " .. S.ghost_every .. " кадр.")
    local rows = {
        "1. Чтение: " .. (S.rtl and "Манга (<- справа налево)" or "Комикс (-> слева направо)"),
        "2. Экран: " .. scr_lbl,
        "3. Полоска прогресса: " .. (S.show_pbar and "Тонкая (2 px)" or "Выкл"),
        "4. Анти-гостинг E-Ink: " .. gh_lbl,
        "5. Автопереход след. главы: " .. (S.auto_next and "Вкл" or "Выкл"),
        "6. Зоны тапа: " .. (S.one_hand and "Под одну руку (75% / 25%)" or "Обычные (50% / 50%)")
    }
    for i, txt in ipairs(rows) do
        local ry = my + 52 + (i - 1) * 46
        gg:rect(mx + 14, ry, mw - 28, 38, { line_width = 1 })
        gg:text(mx + 24, ry + 9, txt, { font = ctx.fonts.small })
    end
    gg:rect(mx + 14, my + mh - 50, mw - 28, 38, { line_width = 2 })
    gg:text(mx + math.floor(mw / 2) - 42, my + mh - 41, "ГОТОВО", { font = ctx.fonts.medium })
end

function F.draw_list(gg)
    local is_land = (S.W > S.H)
    local half = math.floor(S.W / 2)
    gg:rect(16, 10, half - 22, 38, { line_width = (S.tab == "files") and 3 or 1 })
    gg:rect(half + 6, 10, half - 22, 38, { line_width = (S.tab == "series") and 3 or 1 })
    gg:text(32, 18, (S.tab == "files" and "● " or "") .. "Файлы", { font = ctx.fonts.medium })
    gg:text(half + 22, 18, (S.tab == "series" and "● " or "") .. "Серии", { font = ctx.fonts.medium })

    local row_h, max_chars = is_land and 66 or 72, is_land and 44 or 24
    if #S.view_items == 0 then
        gg:text(20, 80, "Нет файлов .xtm в AppFiles/mangareader/", { font = ctx.fonts.medium })
    else
        local y = 60
        for i, it in ipairs(S.view_items) do
            if i == S.sel_idx then gg:rect(16, y - 4, S.W - 32, row_h - 6, { line_width = 3 }) end
            gg:text(26, y + 2, F.utf8_cut(it.label, max_chars), { font = ctx.fonts.medium })
            gg:text(26, y + 32, F.utf8_cut(it.sub, max_chars + 6), { font = ctx.fonts.small })
            y = y + row_h
            if y > S.H - 64 then break end
        end
    end
    gg:line(20, S.H - 54, S.W - 20, S.H - 54)
    local st_line = string.format("%s  |  %d°  |  [ ⚙ Настройки ]", S.rtl and "Манга <-" or "Комикс ->", S.screen_deg)
    gg:text(20, S.H - 42, st_line, { font = ctx.fonts.small })
    if S.show_settings then F.draw_settings_modal(gg) end
end

function F.draw_read(gg)
    local PAD = 10
    if S.cur_img then gg:image(S.cur_img, PAD, PAD, { w = S.W - PAD * 2, h = S.H - PAD * 2 })
    else gg:text(30, 220, S.status_msg ~= "" and S.status_msg or "Загрузка...", { font = ctx.fonts.medium }) end

    if S.show_pbar and S.cur_book and S.cur_book.count > 0 and not S.show_hud then
        local bw = math.floor((S.W - PAD * 2) * (S.cur_page / S.cur_book.count))
        gg:rect(PAD, S.H - 5, math.max(4, bw), 2, { fill = true, color = 1 })
    end

    if S.show_hud and S.cur_book then
        gg:rect(PAD, PAD, 190, 46, { fill = true, color = 0 })
        gg:rect(PAD, PAD, 190, 46, { line_width = 2 })
        gg:text(PAD + 14, PAD + 11, "◀ К списку", { font = ctx.fonts.medium })

        local y0 = S.H - 114 - PAD
        gg:rect(PAD, y0, S.W - PAD * 2, 106, { fill = true, color = 0 })
        gg:rect(PAD, y0, S.W - PAD * 2, 106, { line_width = 2 })
        local real_p = (S.cur_book.orig_pages and S.cur_book.orig_pages[S.cur_page]) or S.cur_page
        local p_txt = string.format("Стр. %d / %d (кадр %d/%d)", real_p, S.cur_book.orig_total or S.cur_book.count, S.cur_page, S.cur_book.count)
        gg:text(PAD + 12, y0 + 8, p_txt, { font = ctx.fonts.medium })

        local sx, sw = PAD + 12, S.W - PAD * 2 - 24
        gg:rect(sx, y0 + 38, sw, 14, { line_width = 1 })
        local fill_w = math.max(4, math.floor(sw * (S.cur_page / S.cur_book.count)))
        gg:rect(sx, y0 + 38, fill_w, 14, { fill = true, color = 1 })

        local labels = { "-10", "+10", "Опции", "Скрыть" }
        local col_w = math.floor((S.W - PAD * 2) / 4)
        for i = 1, 4 do
            local bx = PAD + (i - 1) * col_w + 4
            gg:rect(bx, y0 + 60, col_w - 8, 38, { line_width = 1 })
            gg:text(bx + 12, y0 + 70, labels[i], { font = ctx.fonts.small })
        end
    end
    if S.show_settings then F.draw_settings_modal(gg) end
end
function F.activate_item(item)
    if not item then return end
    if item.kind == "book" then F.open_book(item.book, false)
    elseif item.kind == "author" then S.sel_author = item.val; S.s_level = 2; S.sel_idx = 1; F.rebuild_view()
    elseif item.kind == "series" then S.sel_series = item.val; S.s_level = 3; S.sel_idx = 1; F.rebuild_view()
    elseif item.kind == "back" then S.s_level = math.max(1, S.s_level - 1); S.sel_idx = 1; F.rebuild_view() end
end

function on_load(c) F.load_progress(); F.set_orient(S.screen_deg); F.ensure_folder(); F.scan_books() end
function on_draw(c, gg)
    if not gg then return end; gg:clear(0)
    if S.mode == "list" then F.draw_list(gg) else F.draw_read(gg) end
end

function on_input(c, ev)
    if type(ev) ~= "table" then return true end
    local now = F.now_ms()
    if ev.type == "pointer" then
        local x, y = ev.x or 0, ev.y or 0
        if ev.phase == "down" then S.ptr_down_x, S.ptr_down_y = x, y; return true
        elseif ev.phase == "up" then
            if now - S.last_ptr_ms < 180 then return true end; S.last_ptr_ms = now
            if math.abs(x - S.ptr_down_x) > 35 or math.abs(y - S.ptr_down_y) > 35 then return true end
            if S.show_settings then
                local mh = 412; local my = math.floor((S.H - mh) / 2)
                if y > my + mh - 56 then S.show_settings = false
                elseif y >= my + 48 and y <= my + 332 then F.toggle_setting(math.floor((y - (my + 52)) / 46) + 1) end
            elseif S.mode == "list" then
                if y < 52 then S.tab = (x < S.W / 2) and "files" or "series"; S.s_level, S.sel_idx = 1, 1; F.rebuild_view()
                elseif y > S.H - 56 then S.show_settings = true
                elseif #S.books == 0 then F.scan_books()
                else
                    local idx = math.floor((y - 58) / ((S.W > S.H) and 66 or 72)) + 1
                    if S.view_items[idx] then S.sel_idx = idx; F.activate_item(S.view_items[idx]) end
                end
            elseif S.mode == "read" then
                if S.show_hud and y < 70 and x < 220 then F.close_book()
                elseif S.show_hud and y > S.H - 128 then
                    local y0 = S.H - 124
                    if y >= y0 + 30 and y <= y0 + 56 then
                        local pct = math.max(0, math.min(1, (x - 22) / math.max(1, S.W - 44)))
                        F.load_page(math.max(1, math.floor(pct * S.cur_book.count + 0.5)))
                    elseif y > y0 + 56 then
                        local col_w = math.floor((S.W - 20) / 4)
                        local btn = math.floor((x - 10) / col_w) + 1
                        if btn == 1 then F.turn_page(-10)
                        elseif btn == 2 then F.turn_page(10)
                        elseif btn == 3 then S.show_settings = true
                        else S.show_hud = false end
                    end
                elseif x > S.W * 0.36 and x < S.W * 0.64 and y > S.H * 0.30 and y < S.H * 0.70 then S.show_hud = not S.show_hud
                else
                    local split_x = S.one_hand and (S.rtl and (S.W * 0.75) or (S.W * 0.25)) or (S.W * 0.5)
                    if x < split_x then F.turn_page(S.rtl and 1 or -1) else F.turn_page(S.rtl and -1 or 1) end
                end
            end
            pcall(function() ctx:invalidate() end)
        end
    elseif ev.type == "key" then
        if ev.key == "back" then
            if S.show_settings then S.show_settings = false; pcall(function() ctx:invalidate() end); return true end
            if S.mode == "read" then F.close_book(); pcall(function() ctx:invalidate() end); return true end
        end
        if now - S.last_key_ms < 200 then return true end; S.last_key_ms = now
        if S.show_settings then return true end
        if S.mode == "list" then
            if ev.key == "down" and S.sel_idx < #S.view_items then S.sel_idx = S.sel_idx + 1
            elseif ev.key == "up" and S.sel_idx > 1 then S.sel_idx = S.sel_idx - 1
            elseif ev.key == "ok" then F.activate_item(S.view_items[S.sel_idx])
            elseif ev.key == "left" or ev.key == "right" then
                S.tab = (S.tab == "files") and "series" or "files"; S.s_level, S.sel_idx = 1, 1; F.rebuild_view()
            end
        elseif S.mode == "read" then
            local k = ev.key
            if S.screen_deg == 270 then
                if k == "left" then k = "right" elseif k == "right" then k = "left"
                elseif k == "up" then k = "down" elseif k == "down" then k = "up" end
            end
            if k == "left" then F.turn_page(S.rtl and 1 or -1)
            elseif k == "right" then F.turn_page(S.rtl and -1 or 1)
            elseif k == "down" then F.turn_page(1)
            elseif k == "up" then F.turn_page(-1)
            elseif k == "ok" then S.show_hud = not S.show_hud end
        end
        pcall(function() ctx:invalidate() end)
    end
    return true
end
function on_tick() F.prefetch_next() end
function on_leave() F.flush_progress(); F.set_orient(0) end
