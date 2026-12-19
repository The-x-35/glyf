"""App Store screenshots for Glyf 1.0 (iPhone 6.9" and iPad 13").

  python3 marketing/appstore/src/frame.py            # both sets
  python3 marketing/appstore/src/frame.py iphone     # one set

Needs Pillow and Google Chrome. Writes marketing/appstore/iphone/0N-*.png
(1320 x 2868, App Store Connect's 6.9" iPhone size) and
marketing/appstore/ipad/0N-*.png (2064 x 2752, its 13" iPad size): a caption
above a real screen of the Glyf keyboard in Messages, in the site's Inter and
colours, like the Play listing graphics (marketing/play/src/frame.py).

Captures live in captures/iphone and captures/ipad: simulator screenshots
(xcrun simctl io <udid> screenshot) with the status bar at 9:41
(simctl status_bar override), US examples only, demo details Alex Morgan,
alex@example.com, 123 Market St, San Francisco. Caption text must not say
"best", "#1", "top", "new", prices or "download now" (docs/PLAY-STORE.md).
"""
import html, os, subprocess, sys, tempfile
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.dirname(HERE)
ROOT = os.path.dirname(os.path.dirname(OUT))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
FONT = "file://" + os.path.join(ROOT, "site/public/fonts/Inter-Variable.ttf")

# (file, capture, caption, line under it)
SHOTS = [
    ("01-rewrite", "rewrite", "Rewrite any message<br>in one tap",
     "Basic, professional, polite, shorter or with emoji."),
    ("02-answers", "answer", "Answers right<br>in your message",
     "Ask while you type, then Insert the answer."),
    ("03-search", "search", "Search without<br>leaving the chat",
     "The web, videos and places, inside the keyboard."),
    ("04-translate", "translate", "Translate<br>as you type",
     "Write in English, send it in Spanish."),
    ("05-details", "details", "Your details,<br>one tap away",
     "Saved encrypted on your phone, filled into any field."),
    ("06-split", "split", "Split the bill<br>as you type",
     "Sums, tips and splits worked out on your phone."),
]

# Canvas, then the screen's width, corner radius and how far it runs past the
# bottom edge, and the caption sizes. iPad screens are shown smaller than the
# canvas so the caption keeps room above them.
SETS = {
    "iphone": dict(size=(1320, 2868), shot_w=1110, radius=92, bleed=100,
                   top=140, h1=104, p=46, gap=28, cap_w=1160),
    "ipad": dict(size=(2064, 2752), shot_w=1560, radius=56, bleed=80,
                 top=150, h1=120, p=52, gap=34, cap_w=1700),
}

PAGE = """<!doctype html><html><head><meta charset="utf-8"><style>
@font-face {{ font-family: "InterV"; src: url("{font}") format("truetype"); font-weight: 100 900; }}
html, body {{ margin: 0; padding: 0; }}
body {{ width: {w}px; height: {h}px; overflow: hidden; position: relative;
  background: #f5f5f7; color: #1d1d1f; font-family: "InterV", -apple-system, sans-serif; -webkit-font-smoothing: antialiased; }}
.cap {{ position: absolute; left: 50%; transform: translateX(-50%); width: {cap_w}px; top: {top}px;
  display: flex; flex-direction: column; align-items: center; gap: {gap}px; text-align: center; }}
h1 {{ margin: 0; font-weight: 800; font-size: {h1}px; line-height: 1.04; letter-spacing: -0.04em; }}
p {{ margin: 0; font-weight: 500; font-size: {p}px; line-height: 1.3; letter-spacing: -0.01em; color: #6e6e73; text-wrap: balance; }}
.shot {{ position: absolute; left: 50%; transform: translateX(-50%); bottom: -{bleed}px; width: {shot_w}px;
  border-radius: {radius}px; overflow: hidden; background: #fff;
  box-shadow: 0 50px 110px -40px rgba(0,0,0,.36), 0 0 0 2px rgba(0,0,0,.07); }}
.shot img {{ display: block; width: 100%; }}
</style></head><body>
<div class="cap"><h1>{title}</h1><p>{sub}</p></div>
<div class="shot"><img src="file://{img}"></div>
</body></html>"""


def clean(src, dst):
    """Some simulator captures draw the Dynamic Island; paint it out with the
    status bar's own colour so every screen matches."""
    im = Image.open(src).convert("RGB")
    w, _ = im.size
    box = None
    for y in range(0, 220):
        for x in range(int(w * 0.3), int(w * 0.7)):
            if sum(im.getpixel((x, y))) < 60:
                box = (min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)) if box else (x, y, x, y)
    if box and box[2] - box[0] > w * 0.15:   # a pill, not a glyph of the clock
        bg = im.getpixel((int(w * 0.25), (box[1] + box[3]) // 2))
        im.paste(bg, (box[0] - 8, box[1] - 8, box[2] + 9, box[3] + 9))
    im.save(dst)


def shoot(page, out, size):
    raw = out + ".raw.png"
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                    f"--window-size={size[0]},{size[1]}", "--allow-file-access-from-files",
                    f"--screenshot={raw}", f"file://{page}"], check=True, capture_output=True)
    im = Image.open(raw).convert("RGB")   # App Store Connect takes no alpha
    assert im.size == size, im.size
    im.save(out, optimize=True)
    os.remove(raw)
    print(os.path.relpath(out, ROOT), im.size)


def build(name):
    cfg = SETS[name]
    w, h = cfg["size"]
    os.makedirs(os.path.join(OUT, name), exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for out, cap, title, sub in SHOTS:
            src = os.path.join(HERE, "captures", name, cap + ".png")
            img = os.path.join(tmp, cap + ".png")
            clean(src, img)
            page = os.path.join(tmp, f"{out}.html")
            with open(page, "w", encoding="utf-8") as f:
                f.write(PAGE.format(font=FONT, w=w, h=h, title=title, sub=html.escape(sub), img=img,
                                    **{k: v for k, v in cfg.items() if k != "size"}))
            shoot(page, os.path.join(OUT, name, f"{out}.png"), (w, h))


for name in (sys.argv[1:] or SETS):
    build(name)
