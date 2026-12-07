from PIL import Image, ImageDraw, ImageFont

# Создаём чистый белый холст 96x96 без альфа-канала (идеально для xtpack.py и E-Ink)
img = Image.new("L", (96, 96), 255)
d = ImageDraw.Draw(img)

# Внешняя рамка со скруглением
d.rounded_rectangle([4, 4, 91, 91], radius=14, fill=255, outline=0, width=4)

# Обложка/страница манги внутри
d.rectangle([16, 12, 80, 66], fill=255, outline=0, width=3)

# Сетка фреймов комикса (панели манги)
d.line([16, 38, 80, 38], fill=0, width=3)   # горизонтальный разделитель
d.line([46, 12, 46, 38], fill=0, width=3)   # верхний вертикальный разделитель
d.line([54, 38, 54, 66], fill=0, width=3)   # нижний вертикальный разделитель

# Имитация "пузыря" с репликой и линий действия
d.ellipse([21, 17, 41, 33], fill=0)
d.ellipse([24, 20, 38, 30], fill=255)
d.line([52, 20, 74, 20], fill=0, width=2)
d.line([52, 26, 70, 26], fill=0, width=2)
d.line([22, 46, 48, 58], fill=0, width=2)
d.line([22, 58, 48, 46], fill=0, width=2)
d.ellipse([60, 44, 75, 59], fill=0)

# Чёрная плашка снизу с белой надписью MANGA
d.rectangle([12, 70, 84, 86], fill=0)
try:
    font = ImageFont.truetype("arialbd.ttf", 13)
except Exception:
    font = ImageFont.load_default()
d.text((21, 71), "MANGA", fill=255, font=font)

out_path = r"C:\xteink-dev2\mangareader\icon.png"
img.save(out_path, format="PNG")
print("Готово! Иконка сохранена:", out_path)
