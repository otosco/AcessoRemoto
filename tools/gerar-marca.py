"""Gera a identidade do SunMoonDesk: icone (PNG/ICO), logo horizontal e banner do README."""
import sys, os, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)

NAVY_TOP = (16, 20, 52)
NAVY_BOT = (44, 36, 112)
SUN_A = (255, 196, 61)
SUN_B = (255, 122, 24)
MOON = (214, 222, 255)
STAND = (139, 147, 201)
S = 4  # supersampling


def grad(size, top, bot, diagonal=False):
    w, h = size
    g = Image.new("RGB", (w, h))
    px = g.load()
    for y in range(h):
        for x in range(w) if diagonal else [0]:
            t = ((x / w) * 0.35 + (y / h) * 0.65) if diagonal else y / h
            c = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
            if diagonal:
                px[x, y] = c
        if not diagonal:
            ImageDraw.Draw(g).line([(0, y), (w, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * (y / h)) for i in range(3)))
    return g


def circle_mask(size, cx, cy, r):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
    return m


def simbolo(n, fundo=True):
    """Desenha o simbolo em n x n (com supersampling)."""
    N = n * S
    img = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    k = N / 1024.0
    if fundo:
        bg = grad((N, N), NAVY_TOP, NAVY_BOT).convert("RGBA")
        m = Image.new("L", (N, N), 0)
        ImageDraw.Draw(m).rounded_rectangle([0, 0, N - 1, N - 1], radius=int(230 * k), fill=255)
        img.paste(bg, (0, 0), m)
    size = (N, N)
    cy = 455 * k
    # sol: crescente quente a esquerda (disco menos disco deslocado)
    sol = ImageChops.subtract(circle_mask(size, 452 * k, cy, 262 * k), circle_mask(size, 590 * k, cy, 238 * k))
    sun_fill = grad(size, SUN_A, SUN_B, diagonal=True).convert("RGBA")
    img.paste(sun_fill, (0, 0), sol)
    # lua: crescente clara a direita (espelho)
    lua = ImageChops.subtract(circle_mask(size, 572 * k, cy, 262 * k), circle_mask(size, 434 * k, cy, 238 * k))
    img.paste(Image.new("RGBA", size, MOON + (255,)), (0, 0), lua)
    # suporte de monitor (a "mesa"/desk) - some em tamanhos minusculos
    if n >= 32:
        d = ImageDraw.Draw(img)
        d.rounded_rectangle([492 * k, 742 * k, 532 * k, 808 * k], radius=int(8 * k), fill=STAND)
        d.rounded_rectangle([362 * k, 800 * k, 662 * k, 846 * k], radius=int(23 * k), fill=STAND)
    # estrelinhas no lado da lua, raios no lado do sol (so em tamanhos grandes)
    if n >= 64:
        d = ImageDraw.Draw(img)
        for (x, y, r) in [(640, 330, 16), (700, 520, 11), (610, 590, 8)]:
            d.ellipse([(x - r) * k, (y - r) * k, (x + r) * k, (y + r) * k], fill=MOON)
        for ang in (150, 180, 210):
            a = math.radians(ang)
            r1, r2 = 300, 345
            x1, y1 = 452 + r1 * math.cos(a), 455 + r1 * math.sin(a)
            x2, y2 = 452 + r2 * math.cos(a), 455 + r2 * math.sin(a)
            d.line([(x1 * k, y1 * k), (x2 * k, y2 * k)], fill=SUN_A, width=int(26 * k))
    return img.resize((n, n), Image.LANCZOS)


# icone em varios tamanhos
grande = simbolo(1024)
grande.save(os.path.join(OUT, "icon-1024.png"))
simbolo(256).save(os.path.join(OUT, "icon-256.png"))
tam = [16, 24, 32, 48, 64, 128, 256]
imgs = [simbolo(t) for t in tam]
imgs[-1].save(os.path.join(OUT, "sunmoondesk.ico"), format="ICO", sizes=[(t, t) for t in tam], append_images=imgs[:-1])

# previa dos tamanhos pequenos lado a lado (para conferir legibilidade)
prev = Image.new("RGBA", (16 + 24 + 32 + 48 + 64 + 128 + 7 * 16, 140), (255, 255, 255, 255))
x = 8
for t, im in zip(tam[:-1], imgs[:-1]):
    prev.paste(im, (x, 70 - t // 2), im)
    x += t + 16
prev.save(os.path.join(OUT, "previa-tamanhos.png"))


def fonte(px, bold=True):
    return ImageFont.truetype("C:/Windows/Fonts/seguisb.ttf" if bold else "C:/Windows/Fonts/segoeui.ttf", px)


def wordmark(d, x, y, px, escuro_fundo=True):
    f = fonte(px)
    partes = [("Sun", SUN_B if not escuro_fundo else SUN_A), ("Moon", (99, 102, 241) if not escuro_fundo else MOON), ("Desk", (17, 24, 39) if not escuro_fundo else (255, 255, 255))]
    for txt, cor in partes:
        d.text((x, y), txt, font=f, fill=cor)
        x += d.textlength(txt, font=f)
    return x


# banner do README (1280x400) fundo escuro
W, H = 1280, 400
ban = grad((W, H), NAVY_TOP, NAVY_BOT).convert("RGBA")
ic = simbolo(240, fundo=False)
ban.paste(ic, (90, 70), ic)
d = ImageDraw.Draw(ban)
wordmark(d, 370, 105, 104)
d.text((374, 245), "Low-latency remote desktop between your PCs", font=fonte(34, False), fill=(199, 210, 254))
d.text((374, 295), "Sunshine  +  Moonlight  +  Tailscale", font=fonte(30), fill=(253, 186, 116))
ban.convert("RGB").save(os.path.join(OUT, "banner.png"))

# logo horizontal com icone (fundo transparente, para fundo claro)
L = Image.new("RGBA", (900, 220), (0, 0, 0, 0))
ic = simbolo(200)
L.paste(ic, (10, 10), ic)
wordmark(ImageDraw.Draw(L), 240, 48, 96, escuro_fundo=False)
L.save(os.path.join(OUT, "logo.png"))
print("ok")
