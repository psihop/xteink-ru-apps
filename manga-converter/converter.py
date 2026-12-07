import io
import json
import os
import re
import struct
import zipfile
import threading
import xml.etree.ElementTree as ET
import tkinter as tk
from tkinter import filedialog, messagebox, ttk
from PIL import Image, ImageEnhance, ImageFilter, ImageTk

CONFIG_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "converter_config.json")

def load_cfg():
    try:
        if os.path.isfile(CONFIG_FILE):
            with open(CONFIG_FILE, "r", encoding="utf-8") as f:
                return json.load(f)
    except Exception:
        pass
    return {}

def save_cfg(data):
    try:
        with open(CONFIG_FILE, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
    except Exception:
        pass

def natural_sort_key(text):
    return [int(c) if c.isdigit() else c.lower() for c in re.split(r'(\d+)', text)]

def sanitize_name(name):
    base = os.path.splitext(os.path.basename(name))[0]
    clean = re.sub(r'[^A-Za-z0-9_-]+', '_', base).strip('_')
    return (clean[:40] or "manga").lower()

def extract_manga_metadata(zip_path):
    meta = {"author": "", "series": "", "chapter": "", "rtl": None}
    try:
        with zipfile.ZipFile(zip_path, "r") as zf:
            xml_name = next((n for n in zf.namelist() if n.lower().endswith("comicinfo.xml")), None)
            if xml_name:
                root = ET.fromstring(zf.read(xml_name))
                def tag_val(t):
                    el = root.find(t)
                    return el.text.strip() if (el is not None and el.text) else ""
                meta["author"] = tag_val("Writer") or tag_val("Penciller")
                meta["series"] = tag_val("Series")
                vol, num, title = tag_val("Volume"), tag_val("Number"), tag_val("Title")
                parts = []
                if vol: parts.append(f"Том {vol}")
                if num: parts.append(f"Глава {num}")
                if title and title.lower() not in (f"глава {num}".lower(), f"chapter {num}".lower()):
                    parts.append(title)
                meta["chapter"] = " - ".join(parts)
                mf = tag_val("Manga").lower()
                if mf in ("yes", "yesandrighttoleft"): meta["rtl"] = True
                elif mf == "no": meta["rtl"] = False
    except Exception:
        pass
    base = os.path.splitext(os.path.basename(zip_path))[0]
    if not meta["series"]:
        chunks = [c.strip() for c in re.split(r'\s+-\s+|\s+—\s+', base) if c.strip()]
        if len(chunks) >= 3:
            if not meta["author"]: meta["author"] = chunks[0]
            meta["series"] = chunks[1]
            if not meta["chapter"]: meta["chapter"] = " - ".join(chunks[2:])
        elif len(chunks) == 2:
            meta["series"] = chunks[0]
            if not meta["chapter"]: meta["chapter"] = chunks[1]
        else:
            pretty = base.replace("_", " ").strip()
            m = re.search(r'\b(glava|глава|tom|том|vol|volume|ch|chapter)\b.*$', pretty, re.IGNORECASE)
            if m:
                before, chap_part = pretty[:m.start()].strip(), pretty[m.start():].strip()
                words = before.split()
                if len(words) >= 2 and not meta["author"]:
                    meta["author"] = " ".join(words[:2]).title()
                    rem = " ".join(words[2:]).strip()
                    meta["series"] = rem.title() if rem else chap_part
                else:
                    meta["series"] = before.title() or pretty
                if not meta["chapter"]: meta["chapter"] = chap_part
            else:
                meta["series"] = pretty
    if not meta["chapter"]:
        meta["chapter"] = base.replace("_", " ").strip()
    return meta

def trim_white_margins(img, threshold=245):
    gray = img.convert("L")
    mask = gray.point([255 if p < threshold else 0 for p in range(256)])
    bbox = mask.getbbox()
    if bbox:
        w, h = img.size
        x0, y0 = max(0, bbox[0] - 4), max(0, bbox[1] - 4)
        x1, y1 = min(w, bbox[2] + 4), min(h, bbox[3] + 4)
        if (x1 - x0) > w * 0.4 and (y1 - y0) > h * 0.4:
            return img.crop((x0, y0, x1, y1))
    return img

def find_smart_cut_y(gray_img, target_y, search_radius=65):
    w, h = gray_img.size
    y_min, y_max = max(100, target_y - search_radius), min(h - 100, target_y + search_radius)
    if y_min >= y_max: return target_y
    best_y, best_score = target_y, float("inf")
    for y in range(y_min, y_max + 1, 2):
        row = [gray_img.getpixel((x, y)) for x in range(12, w - 12, 4)]
        if not row: continue
        mean = sum(row) / len(row)
        var = sum((p - mean) ** 2 for p in row) / len(row)
        score = var + abs(y - target_y) * 1.5
        if score < best_score:
            best_score, best_y = score, y
    return best_y if best_score < 450 else target_y
def encode_frame_eink(img, target_w, target_h, contrast=1.25, dither=False, quality=65, fill_width=False):
    gray = img.convert("L")
    if contrast != 1.0:
        gray = ImageEnhance.Contrast(gray).enhance(contrast)
    gray = gray.point([0 if p < 35 else (255 if p > 225 else int((p - 35) * 255 / 190)) for p in range(256)])
    if gray.width > target_w * 1.3:
        gray = gray.filter(ImageFilter.GaussianBlur(radius=0.5))

    w, h = gray.size
    if fill_width:
        new_w, new_h = target_w, max(1, int(round(h * (target_w / w))))
    else:
        scale = min(target_w / w, target_h / h)
        new_w, new_h = max(1, int(round(w * scale))), max(1, int(round(h * scale)))

    resized = gray.resize((new_w, new_h), Image.Resampling.LANCZOS)
    resized = resized.filter(ImageFilter.UnsharpMask(radius=1.2, percent=135, threshold=3))

    if fill_width and new_h == target_h:
        canvas = resized
    else:
        canvas = Image.new("L", (target_w, target_h), 255)
        canvas.paste(resized, ((target_w - new_w) // 2, (target_h - new_h) // 2))

    if dither:
        canvas = canvas.convert("1").convert("L")
    buf = io.BytesIO()
    canvas.save(buf, format="JPEG", quality=int(quality), optimize=True)
    return buf.getvalue(), canvas

def prepare_frames_from_image(raw_bytes, auto_crop=True, split_spreads=True, rtl=True, contrast=1.25, dither=False, quality=65, land_zoom=True):
    img = Image.open(io.BytesIO(raw_bytes))
    img.load()
    if auto_crop:
        img = trim_white_margins(img)

    w, h = img.size
    if split_spreads and w > h * 1.15:
        mid = w // 2
        right_half, left_half = img.crop((mid, 0, w, h)), img.crop((0, 0, mid, h))
        pages = [right_half, left_half] if rtl else [left_half, right_half]
    else:
        pages = [img]

    results = []
    for p in pages:
        if land_zoom:
            pw, ph = p.size
            scaled_h = max(480, int(round(ph * (800.0 / pw))))
            full_w = p.resize((800, scaled_h), Image.Resampling.LANCZOS)
            gray_map = full_w.convert("L")
            y = 0
            while True:
                if y + 480 >= scaled_h:
                    sub = full_w.crop((0, scaled_h - 480, 800, scaled_h))
                    results.append(encode_frame_eink(sub, 800, 480, contrast, dither, quality, fill_width=True))
                    break
                cut_y = find_smart_cut_y(gray_map, y + 455, search_radius=65)
                sub_h = cut_y - y
                sub = full_w.crop((0, y, 800, cut_y))
                fh = max(1, int(round(sub_h * (480.0 / max(1, sub_h))))) if sub_h > 480 else sub_h
                sub_fit = sub.resize((800, fh), Image.Resampling.LANCZOS) if fh != sub_h else sub
                results.append(encode_frame_eink(sub_fit, 800, 480, contrast, dither, quality, fill_width=False))
                y = max(y + 260, cut_y - 24)
        else:
            results.append(encode_frame_eink(p, 480, 800, contrast, dither, quality, fill_width=False))
    return results
def write_xtm4_book(out_path, frame_items, orig_total, is_land=True, meta_dict=None):
    # frame_items: список (jpg_bytes, orig_page_num)
    meta_bytes = json.dumps(meta_dict or {}, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    # XTM4 (16Б): 'XTM4'(4) + frames_cnt u16(2) + orient u8(1) + meta_len u16(2) + orig_total u16(2) + 5Б резерв
    header = struct.pack("<4sHBHH5s", b"XTM4", len(frame_items), 1 if is_land else 0, len(meta_bytes), orig_total, b"\x00" * 5)
    sizes_table = b"".join(struct.pack("<I", len(b)) for b, _ in frame_items)
    pages_table = b"".join(struct.pack("<H", pnum) for _, pnum in frame_items)
    with open(out_path, "wb") as f:
        f.write(header)
        f.write(meta_bytes)
        f.write(sizes_table)
        f.write(pages_table)
        for b, _ in frame_items:
            f.write(b)

def encode_xtch_page_bytes(pil_img, is_land=True):
    # Поворачиваем альбомный кадр 800x480 в буфер 480x800 для стокового просмотрщика Xteink
    im = pil_img.rotate(270, expand=True) if is_land else pil_img
    im = im.convert("L").resize((480, 800), Image.Resampling.LANCZOS)
    px = im.tobytes()
    plane0 = bytearray(48000)
    plane1 = bytearray(48000)
    for byte_i in range(48000):
        b0 = 0
        b1 = 0
        base = byte_i * 8
        for bit in range(8):
            v = px[base + bit]
            # 2-бит (4 уровня серого): 0=чёрный, 1=тёмно-серый, 2=светло-серый, 3=белый
            lvl = 3 if v >= 200 else (2 if v >= 135 else (1 if v >= 70 else 0))
            if lvl & 1: b0 |= (1 << (7 - bit))
            if lvl & 2: b1 |= (1 << (7 - bit))
        plane0[byte_i] = b0
        plane1[byte_i] = b1
    xth_hdr = struct.pack("<4sHHBBI", b"XTH\x00", 480, 800, 0, 0, 96000) + (b"\x00" * 8)
    return xth_hdr + bytes(plane0) + bytes(plane1)

def write_xtch_book(out_path, pil_list, is_land=True, meta_dict=None):
    n = len(pil_list)
    pages_bin = [encode_xtch_page_bytes(im, is_land=is_land) for im in pil_list]
    hdr_size = 56
    idx_offset = hdr_size
    data_offset = idx_offset + n * 16
    xtch_hdr = struct.pack("<4sHHBBBIQQQQ", b"XTCH", 1, n, 0, 0, 0, 0, 0, idx_offset, data_offset, 0)
    idx_entries = bytearray()
    cur = data_offset
    for pb in pages_bin:
        idx_entries += struct.pack("<QIBB2s", cur, len(pb), 0, 0, b"\x00\x00")
        cur += len(pb)
    with open(out_path, "wb") as f:
        f.write(xtch_hdr)
        f.write(idx_entries)
        for pb in pages_bin:
            f.write(pb)
class MangaConverterApp:
    def __init__(self, root):
        self.root = root
        self.root.title("Xteink X4 Pro — Конвертер манги v2.0 (.xtm / .xtch)")
        self.root.geometry("950x755")
        self.root.resizable(False, False)

        cfg = load_cfg()
        self.archive_path = tk.StringVar()
        self.out_dir = tk.StringVar(value=cfg.get("out_dir", os.path.join(os.getcwd(), "output_xtm")))
        self.out_fmt = tk.StringVar(value=cfg.get("out_fmt", "xtm"))
        self.meta_author = tk.StringVar()
        self.meta_series = tk.StringVar()
        self.meta_chapter = tk.StringVar()

        self.auto_crop = tk.BooleanVar(value=cfg.get("auto_crop", True))
        self.split_spreads = tk.BooleanVar(value=cfg.get("split_spreads", True))
        self.rtl = tk.BooleanVar(value=cfg.get("rtl", True))
        self.dither = tk.BooleanVar(value=cfg.get("dither", False))
        self.land_zoom = tk.BooleanVar(value=cfg.get("land_zoom", True))
        self.contrast = tk.DoubleVar(value=cfg.get("contrast", 1.25))
        self.quality = tk.IntVar(value=cfg.get("quality", 65))
        self.real_scale_px = tk.IntVar(value=cfg.get("real_scale_px", 355))

        self.preview_page_idx = 0
        self.preview_sub_idx = 0
        self.status_text = tk.StringVar(value="Выберите архив .cbz/.zip или папку с главами")
        self.preview_photo = None
        self.root.protocol("WM_DELETE_WINDOW", self.on_close)
        self._build_ui()

    def on_close(self):
        save_cfg({
            "out_dir": self.out_dir.get(), "out_fmt": self.out_fmt.get(),
            "auto_crop": self.auto_crop.get(), "split_spreads": self.split_spreads.get(),
            "rtl": self.rtl.get(), "dither": self.dither.get(),
            "land_zoom": self.land_zoom.get(), "contrast": round(self.contrast.get(), 2),
            "quality": int(self.quality.get()), "real_scale_px": int(self.real_scale_px.get())
        })
        self.root.destroy()

    def apply_preset(self, kind):
        if kind == "manga":
            self.rtl.set(True); self.split_spreads.set(True); self.auto_crop.set(True); self.contrast.set(1.30)
        elif kind == "comic":
            self.rtl.set(False); self.split_spreads.set(True); self.auto_crop.set(True); self.contrast.set(1.20)
        elif kind == "webtoon":
            self.rtl.set(False); self.split_spreads.set(False); self.auto_crop.set(False); self.contrast.set(1.15)
        self.reset_and_preview()
    def _build_ui(self):
        left = ttk.Frame(self.root, padding=12)
        left.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)

        right = ttk.LabelFrame(self.root, text="Реальный экран Xteink (1:1)", padding=8)
        right.pack(side=tk.RIGHT, fill=tk.Y, padx=10, pady=10)

        cal_row = ttk.Frame(right)
        cal_row.pack(fill=tk.X, pady=(0, 6))
        ttk.Label(cal_row, text="Подгонка (94 мм):").pack(side=tk.LEFT)
        ttk.Scale(cal_row, from_=250, to=430, variable=self.real_scale_px, orient=tk.HORIZONTAL, command=lambda _: self.make_preview()).pack(side=tk.RIGHT, fill=tk.X, expand=True, padx=(6, 0))

        self.preview_canvas = tk.Canvas(right, width=440, height=600, bg="#f0f0f0", highlightthickness=0)
        self.preview_canvas.pack(expand=True)
        self.preview_canvas.create_text(220, 300, text="Приложите ридер к экрану\nи подгоните ползунок сверху", justify="center", fill="#555555")

        ttk.Label(left, text="Архив манги (.cbz / .zip):").pack(anchor="w")
        row1 = ttk.Frame(left)
        row1.pack(fill=tk.X, pady=(2, 6))
        ttk.Entry(row1, textvariable=self.archive_path).pack(side=tk.LEFT, fill=tk.X, expand=True)
        ttk.Button(row1, text="Обзор...", command=self.pick_archive).pack(side=tk.RIGHT, padx=(6, 0))

        ttk.Label(left, text="Папка для готовых файлов:").pack(anchor="w")
        row2 = ttk.Frame(left)
        row2.pack(fill=tk.X, pady=(2, 8))
        ttk.Entry(row2, textvariable=self.out_dir).pack(side=tk.LEFT, fill=tk.X, expand=True)
        ttk.Button(row2, text="Папка...", command=self.pick_out_dir).pack(side=tk.RIGHT, padx=(6, 0))

        pr_row = ttk.LabelFrame(left, text="Быстрые пресеты", padding=6)
        pr_row.pack(fill=tk.X, pady=(0, 8))
        ttk.Button(pr_row, text="Манга (ч/б <-)", command=lambda: self.apply_preset("manga")).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=2)
        ttk.Button(pr_row, text="Комикс (->)", command=lambda: self.apply_preset("comic")).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=2)
        ttk.Button(pr_row, text="Вебтун (лента)", command=lambda: self.apply_preset("webtoon")).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=2)

        def enable_clip(w):
            def on_k(e):
                if (e.state & 0x4) != 0:
                    if e.keycode == 67: w.event_generate("<<Copy>>"); return "break"
                    if e.keycode == 86: w.event_generate("<<Paste>>"); return "break"
                    if e.keycode == 88: w.event_generate("<<Cut>>"); return "break"
                    if e.keycode == 65: w.select_range(0, tk.END); return "break"
            w.bind("<KeyPress>", on_k)

        meta_box = ttk.LabelFrame(left, text="Метаданные (Автор / Серия / Глава)", padding=6)
        meta_box.pack(fill=tk.X, pady=(0, 8))
        for lbl, var in (("Автор:", self.meta_author), ("Серия:", self.meta_series), ("Глава:", self.meta_chapter)):
            r = ttk.Frame(meta_box); r.pack(fill=tk.X, pady=1)
            ttk.Label(r, text=lbl, width=8).pack(side=tk.LEFT)
            ent = ttk.Entry(r, textvariable=var); ent.pack(side=tk.RIGHT, fill=tk.X, expand=True)
            enable_clip(ent)

        opts = ttk.LabelFrame(left, text="Параметры кадра и формат", padding=6)
        opts.pack(fill=tk.X, pady=(0, 8))
        fmt_r = ttk.Frame(opts); fmt_r.pack(fill=tk.X, pady=(0, 4))
        ttk.Radiobutton(fmt_r, text=".xtm (для Манга.xtapp — 16 градаций)", variable=self.out_fmt, value="xtm").pack(side=tk.LEFT)
        ttk.Radiobutton(fmt_r, text=".xtch (стоковый ридер)", variable=self.out_fmt, value="xtch").pack(side=tk.RIGHT)

        ttk.Checkbutton(opts, text="Альбомный режим 800×480 (умный рез по пробелам)", variable=self.land_zoom, command=self.reset_and_preview).pack(anchor="w")
        ttk.Checkbutton(opts, text="Обрезать белые поля | Резать развороты", variable=self.auto_crop, command=self.reset_and_preview).pack(anchor="w")
        ttk.Checkbutton(opts, text="Порядок манги (справа налево) | 1-бит дизеринг", variable=self.rtl, command=self.reset_and_preview).pack(anchor="w")

        q_row = ttk.Frame(opts); q_row.pack(fill=tk.X, pady=(4, 0))
        ttk.Label(q_row, text="Контраст / Качество:").pack(side=tk.LEFT)
        ttk.Scale(q_row, from_=1.0, to=1.8, variable=self.contrast, orient=tk.HORIZONTAL).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=4)
        ttk.Scale(q_row, from_=50, to=85, variable=self.quality, orient=tk.HORIZONTAL).pack(side=tk.RIGHT, fill=tk.X, expand=True, padx=4)

        btns = ttk.Frame(left); btns.pack(fill=tk.X, pady=(2, 6))
        ttk.Button(btns, text="◀ Пред.", command=self.prev_preview).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=(0, 2))
        ttk.Button(btns, text="Обновить", command=self.make_preview).pack(side=tk.LEFT, fill=tk.X, expand=True, padx=2)
        ttk.Button(btns, text="След. ▶", command=self.next_preview).pack(side=tk.RIGHT, fill=tk.X, expand=True, padx=(2, 0))

        act = ttk.Frame(left); act.pack(fill=tk.X, pady=(0, 6))
        self.btn_convert = ttk.Button(act, text="Конвертировать файл", command=self.start_convert)
        self.btn_convert.pack(side=tk.LEFT, fill=tk.X, expand=True, padx=(0, 3))
        self.btn_batch = ttk.Button(act, text="Конвертировать папку...", command=self.start_batch_folder)
        self.btn_batch.pack(side=tk.RIGHT, fill=tk.X, expand=True, padx=(3, 0))

        self.progress = ttk.Progressbar(left, mode="determinate")
        self.progress.pack(fill=tk.X, pady=(2, 4))
        ttk.Label(left, textvariable=self.status_text, wraplength=430).pack(anchor="w")
    def pick_archive(self):
        p = filedialog.askopenfilename(filetypes=[("Архивы манги", "*.cbz *.zip"), ("Все файлы", "*.*")])
        if p:
            self.archive_path.set(p)
            meta = extract_manga_metadata(p)
            self.meta_author.set(meta["author"]); self.meta_series.set(meta["series"]); self.meta_chapter.set(meta["chapter"])
            if meta["rtl"] is not None: self.rtl.set(meta["rtl"])
            self.reset_and_preview()

    def pick_out_dir(self):
        d = filedialog.askdirectory()
        if d: self.out_dir.set(d)

    def reset_and_preview(self):
        self.preview_page_idx, self.preview_sub_idx = 0, 0
        self.make_preview()

    def _get_image_entries(self, zf):
        exts = (".jpg", ".jpeg", ".png", ".webp", ".bmp")
        names = [n for n in zf.namelist() if not n.endswith("/") and n.lower().endswith(exts)]
        names.sort(key=natural_sort_key)
        return names

    def next_preview(self): self.preview_sub_idx += 1; self.make_preview()
    def prev_preview(self):
        if self.preview_sub_idx > 0: self.preview_sub_idx -= 1
        elif self.preview_page_idx > 0: self.preview_page_idx -= 1; self.preview_sub_idx = 99
        self.make_preview()

    def make_preview(self):
        path = self.archive_path.get()
        if not path or not os.path.isfile(path): return
        try:
            with zipfile.ZipFile(path, "r") as zf:
                names = self._get_image_entries(zf)
                if not names: return
                if self.preview_page_idx >= len(names): self.preview_page_idx = 0
                raw = zf.read(names[self.preview_page_idx])
            frames = prepare_frames_from_image(
                raw, self.auto_crop.get(), self.split_spreads.get(),
                self.rtl.get(), self.contrast.get(), self.dither.get(), self.quality.get(), self.land_zoom.get()
            )
            if self.preview_sub_idx == 99: self.preview_sub_idx = len(frames) - 1
            elif self.preview_sub_idx >= len(frames):
                self.preview_page_idx = (self.preview_page_idx + 1) % len(names)
                self.preview_sub_idx = 0
                with zipfile.ZipFile(path, "r") as zf: raw = zf.read(names[self.preview_page_idx])
                frames = prepare_frames_from_image(
                    raw, self.auto_crop.get(), self.split_spreads.get(),
                    self.rtl.get(), self.contrast.get(), self.dither.get(), self.quality.get(), self.land_zoom.get()
                )
            jpg_bytes, pil_img = frames[self.preview_sub_idx]
            long_px = int(self.real_scale_px.get())
            short_px = max(1, int(round(long_px * 0.6)))
            size_1to1 = (long_px, short_px) if self.land_zoom.get() else (short_px, long_px)
            thumb = pil_img.resize(size_1to1, Image.Resampling.LANCZOS)
            bordered = Image.new("L", (size_1to1[0] + 4, size_1to1[1] + 4), 0)
            bordered.paste(thumb, (2, 2))
            self.preview_photo = ImageTk.PhotoImage(bordered)
            self.preview_canvas.delete("all")
            self.preview_canvas.create_image(220, 300, image=self.preview_photo, anchor="center")
            self.status_text.set(f"Стр. {self.preview_page_idx + 1}/{len(names)} (ч.{self.preview_sub_idx + 1}/{len(frames)}) | Вес: {len(jpg_bytes) // 1024} КБ")
        except Exception as e:
            messagebox.showerror("Ошибка предпросмотра", str(e))

    def _process_one_archive(self, path, out_folder, meta_override=None):
        prefix = sanitize_name(path)
        is_land = self.land_zoom.get()
        fmt = self.out_fmt.get()
        out_name = f"{prefix}_{'land' if is_land else 'port'}.{fmt}"
        out_path = os.path.join(out_folder, out_name)
        meta_dict = meta_override or {"a": self.meta_author.get().strip(), "s": self.meta_series.get().strip(), "c": self.meta_chapter.get().strip()}

        with zipfile.ZipFile(path, "r") as zf:
            names = self._get_image_entries(zf)
            total = len(names)
            if total == 0: raise RuntimeError(f"В {os.path.basename(path)} нет картинок.")
            xtm_items, pil_items = [], []
            for p_idx, name in enumerate(names, 1):
                raw = zf.read(name)
                frames = prepare_frames_from_image(
                    raw, self.auto_crop.get(), self.split_spreads.get(),
                    self.rtl.get(), self.contrast.get(), self.dither.get(), self.quality.get(), is_land
                )
                for jpg_b, pil_im in frames:
                    xtm_items.append((jpg_b, p_idx))
                    if fmt == "xtch": pil_items.append(pil_im)
                self.root.after(0, self._update_progress, p_idx, total, len(xtm_items))
            if fmt == "xtch": write_xtch_book(out_path, pil_items, is_land=is_land, meta_dict=meta_dict)
            else: write_xtm4_book(out_path, xtm_items, total, is_land=is_land, meta_dict=meta_dict)
        return out_name, len(xtm_items), os.path.getsize(out_path) / (1024 * 1024)

    def start_convert(self):
        path = self.archive_path.get()
        if not path or not os.path.isfile(path):
            messagebox.showwarning("Файл не выбран", "Сначала выберите .cbz или .zip файл."); return
        self.btn_convert.configure(state=tk.DISABLED); self.btn_batch.configure(state=tk.DISABLED)
        threading.Thread(target=self._single_worker, args=(path,), daemon=True).start()

    def _single_worker(self, path):
        try:
            os.makedirs(self.out_dir.get(), exist_ok=True)
            name, cnt, mb = self._process_one_archive(path, self.out_dir.get())
            self.root.after(0, self._done_ui, f"Готово: {name} ({cnt} кадр., {mb:.1f} МБ)")
        except Exception as e:
            self.root.after(0, self._err_ui, str(e))

    def start_batch_folder(self):
        src_dir = filedialog.askdirectory(title="Выберите папку с файлами .cbz / .zip")
        if not src_dir: return
        files = [os.path.join(src_dir, f) for f in os.listdir(src_dir) if f.lower().endswith((".cbz", ".zip"))]
        files.sort(key=natural_sort_key)
        if not files:
            messagebox.showwarning("Пусто", "В выбранной папке нет файлов .cbz или .zip."); return
        self.btn_convert.configure(state=tk.DISABLED); self.btn_batch.configure(state=tk.DISABLED)
        threading.Thread(target=self._batch_worker, args=(files,), daemon=True).start()

    def _batch_worker(self, files):
        try:
            out_folder = self.out_dir.get()
            os.makedirs(out_folder, exist_ok=True)
            bases = [os.path.splitext(os.path.basename(f))[0].replace("_", " ").strip() for f in files]
            common = os.path.commonprefix(bases).strip(" -_") if len(bases) > 1 else ""
            for idx, fpath in enumerate(files, 1):
                m = extract_manga_metadata(fpath)
                if common and len(common) >= 4:
                    m["series"] = common
                    tail = os.path.splitext(os.path.basename(fpath))[0].replace("_", " ").strip()[len(common):].strip(" -_")
                    if tail: m["chapter"] = tail
                self.root.after(0, lambda i=idx, n=len(files), fn=os.path.basename(fpath): self.status_text.set(f"Пакет [{i}/{n}]: {fn}"))
                self._process_one_archive(fpath, out_folder, {"a": m["author"], "s": m["series"], "c": m["chapter"]})
            self.root.after(0, self._done_ui, f"Пакетная конвертация завершена! Файлов: {len(files)}")
        except Exception as e:
            self.root.after(0, self._err_ui, str(e))

    def _update_progress(self, cur, total, pages):
        self.progress["maximum"] = total; self.progress["value"] = cur
        self.status_text.set(f"Страница: {cur}/{total} | Кадров: {pages}")

    def _done_ui(self, msg):
        self.btn_convert.configure(state=tk.NORMAL); self.btn_batch.configure(state=tk.NORMAL)
        self.status_text.set(msg); messagebox.showinfo("Готово", msg)

    def _err_ui(self, err):
        self.btn_convert.configure(state=tk.NORMAL); self.btn_batch.configure(state=tk.NORMAL)
        self.status_text.set(f"Ошибка: {err}"); messagebox.showerror("Ошибка", err)

if __name__ == "__main__":
    root = tk.Tk()
    app = MangaConverterApp(root)
    root.mainloop()
