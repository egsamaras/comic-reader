"""Spike only: runs the Inkwell ONNX detector on a folder of pages and saves raw boxes for comictool to score."""
import json, sys, time, os
import numpy as np, onnxruntime as ort
from PIL import Image
d, model, letterbox = sys.argv[1], sys.argv[2], "stretch" not in sys.argv
s = ort.InferenceSession(model, providers=["CPUExecutionProvider"]); out, spent = {}, 0
for p in json.load(open(f"{d}/pages.json")):
    im = Image.open(f"{d}/{p['file']}").convert("RGB"); W, H = im.size
    t = time.time(); k = 640 / max(W, H); w, h = (round(W*k), round(H*k)) if letterbox else (640, 640); ox, oy = (640-w)//2, (640-h)//2
    a = np.full((640, 640, 3), 114, np.uint8); a[oy:oy+h, ox:ox+w] = np.asarray(im.resize((w, h), Image.BILINEAR))
    o = s.run(None, {s.get_inputs()[0].name: (a.astype(np.float32)/255).transpose(2, 0, 1)[None]})[0][0].T
    spent += time.time() - t; o = o[o[:, 4] > 0.05]; o = o[np.argsort(-o[:, 4])][:300]
    out[p["file"]] = [[float((x-bw/2-ox)/w), float((y-bh/2-oy)/h), float(bw/w), float(bh/h), float(c)] for x, y, bw, bh, c in o]
json.dump({"boxes": out, "ms": 1000*spent/len(out)}, open(f"{d}/inkwell.json", "w"))
