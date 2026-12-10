#!/usr/bin/env python3
"""Make the media samples in pictures/ and music/ (see README.md).
Needs Pillow, NumPy and ffmpeg (with libvorbis, libopus, libmp3lame).
Run from this folder: python3 make-samples.py"""
import math, os, random, subprocess, wave
import numpy as np
from PIL import Image, ImageDraw

os.makedirs("pictures", exist_ok=True)
os.makedirs("music", exist_ok=True)

# ---- Pictures -------------------------------------------------------------
random.seed(20)
W, H = 720, 480
im = Image.new("RGB", (W, H)); d = ImageDraw.Draw(im)
top, bot = (40, 48, 90), (250, 170, 110)
for y in range(H):
    t = min(y / (H * 0.62), 1)
    d.line([(0, y), (W, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
d.ellipse([470, 170, 570, 270], fill=(255, 214, 140))
def ridge(base, amp, col, seed):
    random.seed(seed); pts = [(0, H)]
    for x in range(0, W + 1, 8):
        y = base - amp * (0.6 * math.sin(x / 97 + seed) + 0.4 * math.sin(x / 41 + seed * 2)) - random.uniform(0, 6)
        pts.append((x, y))
    pts.append((W, H)); d.polygon(pts, fill=col)
ridge(250, 45, (122, 92, 120), 1); ridge(275, 35, (88, 66, 98), 2); ridge(300, 25, (58, 46, 74), 3)
for y in range(300, H):
    t = (y - 300) / (H - 300)
    d.line([(0, y), (W, y)], fill=(int(70 - 30 * t), int(80 - 30 * t), int(120 - 40 * t)))
for i in range(12):
    y = 310 + i * 12; w = 60 - i * 4
    d.line([(520 - w, y), (520 + w, y)], fill=(240, 190, 130), width=2)
im.save("pictures/landscape.jpg", quality=85)

im = Image.new("RGB", (720, 720), (30, 30, 30)); d = ImageDraw.Draw(im)
bars = [(235, 235, 235), (235, 235, 16), (16, 235, 235), (16, 235, 16), (235, 16, 235), (235, 16, 16), (16, 16, 235)]
for i, c in enumerate(bars):
    d.rectangle([i * 720 // 7, 0, (i + 1) * 720 // 7, 400], fill=c)
for i in range(12):
    g = int(i * 255 / 11); d.rectangle([i * 60, 400, (i + 1) * 60, 520], fill=(g, g, g))
for x in range(720):
    h = x / 720 * 6; i = int(h); f = h - i
    rgb = [(1, f, 0), (1 - f, 1, 0), (0, 1, f), (0, 1 - f, 1), (f, 0, 1), (1, 0, 1 - f)][i % 6]
    d.line([(x, 520), (x, 640)], fill=tuple(int(v * 255) for v in rgb))
d.ellipse([260, 260, 460, 460], outline=(255, 255, 255), width=4)
d.line([(360, 0), (360, 720)], fill=(255, 255, 255)); d.line([(0, 360), (720, 360)], fill=(255, 255, 255))
d.text((300, 660), "RGB20SX 720x720", fill=(255, 255, 255))
im.save("pictures/test-card.png", optimize=True)

frames = []
for k in range(24):
    f = Image.new("P", (240, 240)); f.putpalette([40, 40, 40, 250, 189, 47, 131, 165, 152, 235, 219, 178] + [0] * 756)
    dd = ImageDraw.Draw(f); y = 40 + int(150 * abs(math.sin(k * math.pi / 24)))
    dd.rectangle([0, 220, 240, 240], fill=2); dd.ellipse([95, 200 - y, 145, 250 - y], fill=1)
    frames.append(f)
frames[0].save("pictures/bounce.gif", save_all=True, append_images=frames[1:], duration=50, loop=0)

im = Image.new("RGB", (480, 480)); px = im.load()
for y in range(480):
    for x in range(480):
        r = math.hypot(x - 240, y - 240)
        px[x, y] = (int(128 + 127 * math.sin(r / 9)), int(128 + 127 * math.sin(r / 13 + 2)), int(128 + 127 * math.sin(r / 17 + 4)))
im.save("pictures/rings.webp", quality=80)

# ---- Music ------------------------------------------------------------------
sr = 22050
def note(f, dur, amp=0.3, kind="pluck"):
    t = np.arange(int(sr * dur)) / sr
    if f == 0:
        return np.zeros_like(t)
    if kind == "pluck":
        w = (np.sin(2 * np.pi * f * t) + 0.5 * np.sin(4 * np.pi * f * t) + 0.25 * np.sin(6 * np.pi * f * t)) * np.exp(-t * 4)
    elif kind == "pad":
        w = (np.sin(2 * np.pi * f * t) + 0.3 * np.sin(2 * np.pi * f * 1.005 * t)) * np.minimum(1, t * 4) * np.minimum(1, (dur - t) * 4)
    else:
        w = np.sign(np.sin(2 * np.pi * f * t)) * 0.4 * np.exp(-t * 6)
    return amp * w
def hz(n):
    return 440 * 2 ** ((n - 69) / 12)
def wav(name, x):
    x = np.clip(x, -1, 1); data = (x * 32000).astype("<i2")
    with wave.open(name, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(sr); w.writeframes(data.tobytes())
def encode(src, dst, *args):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", src, *args, dst], check=True)
    os.remove(src)

mel = [72, 76, 79, 76, 77, 74, 71, 74, 72, 76, 79, 84, 83, 79, 74, 0,
       72, 76, 79, 76, 77, 81, 79, 77, 76, 74, 71, 74, 72, 0, 0, 0]
bass = [48, 48, 53, 53, 48, 48, 55, 55, 48, 48, 53, 53, 55, 55, 48, 48]
m = np.concatenate([note(hz(n) if n else 0, 0.25) for n in mel])
ba = np.concatenate([note(hz(n), 0.5, 0.25, "pad") for n in bass])
wav("_tune.wav", 0.8 * m + ba[:len(m)]); encode("_tune.wav", "music/tune.flac", "-c:a", "flac", "-compression_level", "8")

ch = [(60, 64, 67), (57, 60, 64), (53, 57, 60), (55, 59, 62)] * 2
wav("_chords.wav", np.concatenate([sum(note(hz(n), 1.0, 0.18, "pad") for n in c) for c in ch]))
encode("_chords.wav", "music/chords.ogg", "-c:a", "libvorbis", "-q:a", "2")

arp = [60, 64, 67, 72, 67, 64] * 4 + [57, 60, 64, 69, 64, 60] * 4
wav("_arp.wav", np.concatenate([note(hz(n), 0.125, 0.35) for n in arp]))
encode("_arp.wav", "music/arpeggio.opus", "-ar", "48000", "-c:a", "libopus", "-b:a", "48k")

chip = [76, 76, 0, 76, 0, 72, 76, 0, 79, 0, 0, 0, 67, 0, 0, 0] * 2
wav("_chip.wav", np.concatenate([note(hz(n) if n else 0, 0.15, 0.3, "square") for n in chip]))
encode("_chip.wav", "music/chiptune.mp3", "-c:a", "libmp3lame", "-b:a", "64k")

t = np.arange(sr * 2) / sr
wav("music/tone-440hz.wav", 0.3 * np.sin(2 * np.pi * 440 * t) * np.minimum(1, np.minimum(t, 2 - t) * 20))
