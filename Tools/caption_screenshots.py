#!/usr/bin/env python3
"""Build the captioned App Store screenshots from the plain ones.

Each plain screenshot is set inside a drawn phone under a headline and one line of detail,
then saved at App Store size (1320 x 2868, no alpha) to
`AppStore/screenshots/iPhone 6.9 captioned/`.

It also removes the alpha channel the simulator leaves on the plain screenshots, since
App Store Connect turns away images that have one.

Needs Python with Pillow, Playwright and a Chrome or Chromium it can drive:

    pip install pillow playwright && playwright install chromium
    ./Tools/caption_screenshots.py

Set CHROME to a browser binary to use an installed one instead.
"""
import html
import os
import pathlib
import sys

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLAIN = ROOT / "AppStore" / "screenshots" / "iPhone 6.9 plain"
OUT = ROOT / "AppStore" / "screenshots" / "iPhone 6.9 captioned"
WIDTH, HEIGHT = 1320, 2868

# (output name, plain screenshot, canvas, headline lines, detail lines)
SHOTS = [
    ("1-widget", "2-one-speaker", "black",
     ["Your speakers,", "on the Home Screen"],
     ["Play, pause, skip and volume,", "without opening an app."]),
    ("2-speakers", "3-more-speakers", "black",
     ["Every room,", "one widget"],
     ["Up to six speakers,", "each with its own volume."]),
    ("3-remote", "1-remote", "black",
     ["A full remote", "when you want it"],
     ["Add a room to the music", "with one tap."]),
    ("4-away", "5-away", "black",
     ["Back home?", "One tap to refresh"],
     ["Away from your Wi-Fi,", "the widget simply goes grey."]),
    ("5-direct", "7-remote-dark", "white",
     ["Straight to", "your speakers"],
     ["No account and no cloud.", "Every tap stays on your Wi-Fi."]),
]

PAGE = """<!doctype html>
<meta charset="utf-8">
<style>
  * {{ margin: 0; box-sizing: border-box; }}
  html, body {{ width: {w}px; height: {h}px; overflow: hidden; }}
  body {{
    font-family: "SF Pro Display", "Inter Display", "Inter", -apple-system, system-ui, sans-serif;
    -webkit-font-smoothing: antialiased;
    text-align: center;
  }}
  body.black {{ background: #000; color: #fff; --detail: #98989f; --bezel: #1c1c1e; --edge: #3a3a3c; }}
  body.white {{ background: #fff; color: #000; --detail: #6e6e73; --bezel: #000; --edge: #000; }}
  h1 {{
    padding-top: 176px;
    font-size: 116px; line-height: 1.12; font-weight: 700; letter-spacing: -0.035em;
  }}
  p {{
    margin-top: 40px;
    font-size: 56px; line-height: 1.24; font-weight: 400; letter-spacing: -0.02em;
    color: var(--detail);
  }}
  /* The phone runs off the bottom of the canvas, so only its top corners show. */
  .phone {{
    position: absolute; left: 50%; top: 700px; width: 1056px; margin-left: -528px;
    padding: 24px; border-radius: 166px;
    background: var(--bezel); box-shadow: inset 0 0 0 3px var(--edge);
  }}
  .screen {{ position: relative; border-radius: 142px; overflow: hidden; }}
  .screen img {{ display: block; width: 100%; }}
  .island {{
    position: absolute; left: 50%; top: 32px; width: 290px; height: 85px; margin-left: -145px;
    border-radius: 43px; background: #000;
  }}
</style>
<body class="{canvas}">
  <h1>{headline}</h1>
  <p>{detail}</p>
  <div class="phone"><div class="screen"><img src="{src}"><div class="island"></div></div></div>
</body>
"""


def lines(parts):
    return "<br>".join(html.escape(part) for part in parts)


def flatten_plain():
    """Rewrites any plain screenshot that has an alpha channel as plain RGB."""
    for path in sorted(PLAIN.glob("*.png")):
        with Image.open(path) as image:
            if image.mode == "RGB":
                continue
            flat = image.convert("RGB")
        flat.save(path, optimize=True)
        print(f"{path.relative_to(ROOT)}: removed alpha")


def main():
    flatten_plain()
    OUT.mkdir(parents=True, exist_ok=True)
    work = OUT / ".compose.html"
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=os.environ.get("CHROME") or None)
        page = browser.new_page(viewport={"width": WIDTH, "height": HEIGHT}, device_scale_factor=1)
        for name, plain, canvas, headline, detail in SHOTS:
            source = PLAIN / f"{plain}.png"
            if not source.exists():
                sys.exit(f"Missing {source}. Run ./Tools/screenshots.sh first.")
            work.write_text(PAGE.format(w=WIDTH, h=HEIGHT, canvas=canvas, headline=lines(headline),
                                        detail=lines(detail), src=source.as_uri()))
            page.goto(work.as_uri())
            page.wait_for_function("document.images[0].complete && document.fonts.status === 'loaded'")
            target = OUT / f"{name}.png"
            # A full-page PNG has no transparency, which is what App Store Connect wants.
            page.screenshot(path=str(target), omit_background=False)
            print(target.relative_to(ROOT))
        browser.close()
    work.unlink()


if __name__ == "__main__":
    main()
