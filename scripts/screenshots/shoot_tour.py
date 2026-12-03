"""A short animated tour for the README: Tonight, a hot flash, then a Settings search that jumps to the setting.

Run after the demo server is set up (README.md in this folder, steps 1-3). Writes shots/tour.webp; needs Pillow.
"""
import base64, io, os, sys, time
from cdp import OUT, Browser
from PIL import Image

W, H, DPR = 390, 760, 1.5
frames: list[tuple[Image.Image, int]] = []
b = Browser()


def grab(ms: int = 120):
    r = b.send("Page.captureScreenshot", format="png")
    frames.append((Image.open(io.BytesIO(base64.b64decode(r["data"]))).convert("RGB"), ms))


def hold(seconds: float, step: float = 0.25):
    end = time.time() + seconds
    while time.time() < end:
        grab(int(step * 1000)); time.sleep(step)


def typed(text: str):
    for ch in text:
        b.send("Input.insertText", text=ch); time.sleep(0.12); grab(130)


try:
    b.view(W, H, True, DPR, "dark")
    b.go("/"); b.js("localStorage.setItem('et-me','p1')")
    b.go("/", 4)
    hold(2.2)
    if not b.click_text("Hot flash"):
        sys.exit("no Hot flash button")
    hold(2.6)
    b.go("/settings", 3); hold(1.0)
    b.js("document.querySelector('.set-sticky input')?.focus()")
    typed("too hot"); hold(1.8)
    b.js("document.querySelector('[role=listbox] [role=option]')?.dispatchEvent(new MouseEvent('mousedown',{bubbles:true}));"
         "document.querySelector('[role=listbox] [role=option]')?.click()")
    hold(3.2)
finally:
    b.close()

out = os.path.join(OUT, "tour.webp")
imgs = [f for f, _ in frames]
imgs[0].save(out, save_all=True, append_images=imgs[1:], duration=[d for _, d in frames], loop=0, quality=70, method=6)
print(out, len(frames), "frames", os.path.getsize(out) // 1024, "KB")
