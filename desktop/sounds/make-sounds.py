#!/usr/bin/env python3
"""Make the desktop's UI sounds (see README.md): short mono WAVs, synthesised
with NumPy, so they are ours to ship (CC0). Run here: python3 make-sounds.py"""
import wave
import numpy as np

SR = 22050
rng = np.random.default_rng(20)

def t(dur):
    return np.arange(int(SR * dur)) / SR

def env(n, attack=0.004, release=0.03):
    x = np.ones(n)
    a, r = int(SR * attack), int(SR * release)
    if a: x[:a] = np.linspace(0, 1, a)
    if r: x[-r:] *= np.linspace(1, 0, r)
    return x

def bell(f, dur, amp=0.25, decay=5.0):
    tt = t(dur)
    w = np.sin(2 * np.pi * f * tt) + 0.35 * np.sin(2 * np.pi * 2.01 * f * tt) + 0.12 * np.sin(2 * np.pi * 3.02 * f * tt)
    return amp * w * np.exp(-tt * decay) * env(len(tt), 0.002, 0.01)

def blip(f, dur, amp=0.2):
    tt = t(dur)
    tri = 2 / np.pi * np.arcsin(np.sin(2 * np.pi * f * tt))
    return amp * tri * env(len(tt), 0.002, dur * 0.6)

def sweep(f0, f1, dur, amp=0.2):
    tt = t(dur)
    f = np.linspace(f0, f1, len(tt))
    ph = 2 * np.pi * np.cumsum(f) / SR
    noise = rng.normal(0, 1, len(tt))
    noise = np.convolve(noise, np.ones(8) / 8, mode="same")
    return amp * (0.8 * np.sin(ph) + 0.15 * noise) * env(len(tt), 0.01, dur * 0.5)

def mix(parts, total):
    out = np.zeros(int(SR * total))
    for start, sig in parts:
        i = int(SR * start)
        out[i:i + len(sig)] += sig[:len(out) - i]
    return out

def save(name, x):
    x = np.clip(x, -1, 1)
    with wave.open(name + ".wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32000).astype("<i2").tobytes())

hz = lambda n: 440 * 2 ** ((n - 69) / 12)

# Startup: a bright rising chord, C major arpeggio, then the octave
save("startup", mix([(0.00, bell(hz(72), 1.2)), (0.09, bell(hz(76), 1.1)),
                     (0.18, bell(hz(79), 1.0)), (0.30, bell(hz(84), 1.0, 0.3))], 1.4))
# Menu: two quick notes up to open, down to close
save("menu-open", mix([(0, blip(hz(88), 0.05)), (0.05, blip(hz(93), 0.07))], 0.13))
save("menu-close", mix([(0, blip(hz(93), 0.05)), (0.05, blip(hz(88), 0.07))], 0.13))
# Keyboard: a soft swish up to show, down to hide
save("osk-open", sweep(320, 1100, 0.14))
save("osk-close", sweep(1100, 320, 0.14))
# Key click: a short tick; menu click: a tiny higher blip
tick = rng.normal(0, 1, int(SR * 0.012)) * np.exp(-t(0.012) * 400)
save("key", 0.35 * tick + blip(2400, 0.012, 0.15))
save("click", blip(1760, 0.018, 0.12))
