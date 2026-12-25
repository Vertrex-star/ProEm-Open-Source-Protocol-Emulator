# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: docs/diagram/make_diagram.py
# Type: Script: architecture diagram generator
# Author: Paul Vincent Bezzina
# Language: Python 3
# Description: Draws the block diagram of the chip as an SVG and saves it as docs/images/protocol_emulator_architecture.png.
# A box is a block of the RTL. Blue is what is received, red what is sent, grey the settings; dark cells are the ones in use.
# =============================================================================
import base64
import os
import sys

from playwright.sync_api import sync_playwright

W, H = 1840, 1070
INK, GREY, PAPER = "#161616", "#8c8c8c", "#f6f5f2"
RECV, SEND = "#1f5f99", "#b8431f"
HERE = os.path.dirname(os.path.abspath(__file__))
out = []


def rect(x, y, w, h, fill="#ffffff", sw=2.4, col=INK, dash=""):
    out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}" stroke="{col}" stroke-width="{sw}" stroke-dasharray="{dash}"/>')


def text(x, y, s, size=25, weight=500, anchor="middle", col=INK, style="normal"):
    out.append(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" text-anchor="{anchor}" fill="{col}" font-style="{style}">{s}</text>')


def note(x, y, s, anchor="middle", col=INK):
    text(x, y, s, 21, 400, anchor, col, "italic")


def box(x, y, w, h, *lines):
    rect(x, y, w, h)
    for i, s in enumerate(lines):
        text(x + w / 2, y + h / 2 + 9 + 30 * (i - (len(lines) - 1) / 2), s)


def fifo(x, y, w, h, *lines):
    """A buffer: a box with its cells drawn at the output end."""
    box(x, y, w, h, *lines)
    for k in range(1, 4):
        wire([(x + 11 * k, y), (x + 11 * k, y + 13)], head=False, sw=1.6)
        wire([(x + 11 * k, y + h - 13), (x + 11 * k, y + h)], head=False, sw=1.6)
        wire([(x + w - 11 * k, y), (x + w - 11 * k, y + 13)], head=False, sw=1.6)
        wire([(x + w - 11 * k, y + h - 13), (x + w - 11 * k, y + h)], head=False, sw=1.6)


def wire(points, col=INK, sw=2.6, head=True, tail=False):
    """A line through the points; a head at the end, and one at the start for a two-way path."""
    name = {INK: "k", GREY: "g", RECV: "b", SEND: "r"}[col]
    path = "M" + " L".join(f"{x},{y}" for x, y in points)
    ends = (f' marker-end="url(#{name})"' if head else "") + (f' marker-start="url(#{name})"' if tail else "")
    out.append(f'<path d="{path}" fill="none" stroke="{col}" stroke-width="{sw}"{ends}/>')



def face(weight, style, name):
    data = base64.b64encode(open(os.path.join(HERE, "fonts", name), "rb").read()).decode()
    return f'@font-face{{font-family:Plex;font-weight:{weight};font-style:{style};src:url(data:font/woff2;base64,{data}) format("woff2")}}'


# ---- the chip and its two channels
rect(150, 40, 1540, 962, "none", 2, GREY, "10 7")
text(172, 78, "ProEm", 28, 600, "start")
rect(440, 84, 1080, 596, PAPER, 2.4)
text(462, 122, "Channel A", 28, 600, "start")

# ---- host side
box(190, 200, 170, 90, "Host link")
note(275, 184, "UART or quad SPI")
box(190, 385, 170, 90, "Control", "unit")
box(190, 720, 170, 90, "Return", "path")
text(94, 184, "Host", 28, 600)
wire([(36, 245), (190, 245)])
note(94, 232, "program")
wire([(190, 765), (36, 765)], RECV)
note(94, 752, "results")
wire([(275, 290), (275, 385)])

# ---- settings
wire([(360, 452), (440, 452)], GREY)
wire([(400, 452), (400, 920), (440, 920)], GREY)
note(388, 600, "settings", "end", GREY)

# ---- the frame chain; the dark cell is the block that has the line
rect(690, 140, 440, 335, sw=3.2)
text(910, 177, "Frame chain", 27, 600)
x = 710
for name, w in (("START", 88), ("1", 27), ("2", 27), ("3", 27), ("4", 27), ("5", 27), ("6", 27), ("MAIN", 82), ("END", 68)):
    on = name == "MAIN"
    rect(x, 203, w, 84, INK if on else "#ffffff", 2)
    text(x + w / 2, 253, name, 22, 600 if on else 500, col="#ffffff" if on else INK)
    x += w
wire([(801, 295), (801, 302), (957, 302), (957, 295)], head=False, sw=1.6)
note(879, 324, "headers")
note(910, 354, "one block has the line at a time")
for x, *names in ((710, "Branch", "unit"), (850, "CRC", "unit"), (990, "Watchdog")):
    rect(x, 375, 120, 80, sw=2)
    for k, n in enumerate(names):
        text(x + 60, 423 + 28 * (k - (len(names) - 1) / 2), n, 23)

# ---- sending
fifo(480, 200, 150, 90, "Host FIFO")
wire([(360, 412), (400, 412), (400, 245), (480, 245)], SEND)
note(390, 340, "data", "end")
wire([(630, 245), (690, 245)], SEND)
wire([(1130, 430), (1190, 430)], SEND)
note(1159, 390, "CRC,")
note(1159, 416, "reply")
wire([(1150, 600), (1255, 600), (1255, 475)], SEND)
note(1268, 560, "to send", "start")
wire([(1320, 430), (1370, 430)], SEND)
wire([(1490, 430), (1804, 430)], SEND)

# ---- both ways: what was received and what is to be sent share the buffer, in order
fifo(800, 555, 150, 90, "Frame", "buffer")
wire([(875, 475), (875, 555)])
box(1000, 555, 150, 90, "Entry", "dispatcher")
wire([(950, 600), (1000, 600)])

# ---- the line
box(1190, 200, 130, 275)
text(1255, 238, "Line-code")
text(1255, 268, "tables")
for r in range(6):
    for q, w in enumerate((22, 48, 22)):
        rect(1209 + (0, 22, 70)[q], 292 + 26 * r, w, 26, INK if r == 2 else "#ffffff", 1.4)
box(1370, 200, 120, 275, "Line", "codec")

# ---- receiving
box(1565, 200, 90, 90, "Sync")
wire([(1804, 245), (1655, 245)], RECV)
wire([(1565, 245), (1490, 245)], RECV)
wire([(1370, 245), (1320, 245)], RECV)
wire([(1190, 245), (1130, 245)], RECV)
note(1160, 232, "bits")
out.append(f'<circle cx="1542" cy="245" r="5.5" fill="{RECV}"/>')
out.append(f'<path d="M1542,245 L1542,421 A9,9 0 0 1 1542,439 L1542,898 L1520,898" fill="none" stroke="{RECV}" stroke-width="2.6" marker-end="url(#b)"/>')
text(1760, 184, "Pins", 28, 600)
note(1700, 462, "data, pair,", "start")
note(1700, 488, "clock, select", "start")

# ---- received data goes to the host, or across to the other channel
box(480, 720, 170, 90, "Bridge")
wire([(1075, 645), (1075, 765), (650, 765)], RECV)
note(1062, 752, "received data", "end")
wire([(480, 765), (360, 765)], RECV)
wire([(535, 720), (535, 290)], SEND)
note(548, 520, "from B", "start")

# ---- channel B, folded up
rect(440, 868, 1080, 104, PAPER, 2.4)
text(462, 929, "Channel B", 28, 600, "start")
wire([(565, 868), (565, 810)], tail=True)
for x, w, name in ((650, 110, "FIFO"), (790, 230, "frame chain"), (1050, 110, "buffer"), (1190, 110, "tables"), (1330, 110, "codec")):
    rect(x, 894, w, 52, "#ffffff", 1.8, GREY)
    text(x + w / 2, 927, name, 21, 400, col="#5c5c5c")
wire([(1520, 942), (1804, 942)], SEND)

# ---- key
for x, col, name in ((1000, RECV, "receiving"), (1185, SEND, "sending"), (1355, INK, "both"), (1490, GREY, "settings")):
    wire([(x, 1036), (x + 52, 1036)], col)
    text(x + 64, 1043, name, 21, 400, "start")

css = face(400, "italic", "ibm-plex-sans-latin-400-italic.woff2") + face(400, "normal", "ibm-plex-sans-latin-400-normal.woff2") \
    + face(500, "normal", "ibm-plex-sans-latin-500-normal.woff2") + face(600, "normal", "ibm-plex-sans-latin-600-normal.woff2")
marks = "".join(f'<marker id="{n}" viewBox="0 0 12 10" refX="11" refY="5" markerWidth="16" markerHeight="13" markerUnits="userSpaceOnUse" orient="auto-start-reverse">'
                f'<path d="M0,0 L12,5 L0,10 z" fill="{c}"/></marker>' for n, c in (("k", INK), ("g", GREY), ("b", RECV), ("r", SEND)))
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Plex"><defs><style>{css}</style>{marks}</defs>' \
      f'<rect width="{W}" height="{H}" fill="#ffffff"/>{"".join(out)}</svg>'

target = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..", "images", "protocol_emulator_architecture.png")
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": W, "height": H}, device_scale_factor=2)
    page.set_content(f'<body style="margin:0">{svg}</body>')
    page.evaluate("document.fonts.ready")
    page.screenshot(path=target, clip={"x": 0, "y": 0, "width": W, "height": H})
    browser.close()
