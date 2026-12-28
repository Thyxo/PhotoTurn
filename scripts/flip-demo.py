#!/usr/bin/env python3
"""Prøv kortskiftet i et klip uden iPhone: flip-demo.py klip.mp4 KH ud.mp4  (kræver swiftc, ffmpeg, numpy, Pillow)"""
import json, os, subprocess, sys, tempfile
import numpy as np
from PIL import Image

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
clip, card, out = sys.argv[1:4]
exe = os.environ.get("FLIP_EXE")
tmp = tempfile.mkdtemp()
if not exe:
    exe = os.path.join(tmp, "flip")
    m = os.path.join(root, "ios/PhotoTurn/Model")
    files = [os.path.join(m, f + ".swift") for f in ("CardSwap", "CardFinder", "CardMatch", "Homography", "Quad", "CardScan", "FlipTrack", "FaceSwap")]
    subprocess.check_call([os.environ.get("SWIFTC", "swiftc"), "-O", "-swift-version", "5", *files, os.path.join(root, "ios/Tests/Flip/main.swift"), "-o", exe])
cards = os.path.join(tmp, "cards"); os.makedirs(cards)
src = os.path.join(root, "ios/PhotoTurn/Resources/Cards")
for f in sorted(os.listdir(src)):
    if f.endswith(".png") and "back" not in f:
        im = Image.open(os.path.join(src, f)).convert("RGBA").resize((360, 502), Image.LANCZOS)
        np.array(im).tofile(os.path.join(cards, "%s_%d_%d.rgba" % (f[:-4], *im.size)))
info = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate", "-of", "json", clip]))
rate = info["streams"][0]["r_frame_rate"]
raw = os.path.join(tmp, "in.rgba")
subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-i", clip, "-frames:v", "1", os.path.join(tmp, "f.png")])
w, h = Image.open(os.path.join(tmp, "f.png")).size
subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-i", clip, "-f", "rawvideo", "-pix_fmt", "rgba", raw])
n = os.path.getsize(raw) // (w * h * 4)
res = os.path.join(tmp, "out.rgba")
subprocess.check_call([exe, raw, str(w), str(h), str(n), cards, card, res, out + ".json"])
subprocess.check_call(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{w}x{h}", "-r", rate, "-i", res, "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p", out])
for f in (raw, res): os.remove(f)
