"""Capture from the ESP32-CAM and run aedifica/14 with the request contract the app uses
(aedifica-app-m4/lib/data/detector_client.dart and detector_prediction.dart).

Two steps, so the exact JPEG can be reviewed before it is sent:
  python3 roboflow_capture.py capture --ip 10.29.120.163 --label 3001
  python3 roboflow_capture.py infer --image evidence/roboflow/<file>.jpg --expected 3001

Contract: POST https://serverless.roboflow.com/aedifica/14 with confidence=0.5, overlap=0.30,
format=json, disable_active_learning=true; Authorization: Bearer <key>; multipart/form-data with a
single "file" part holding the JPEG bytes unchanged; 60 s timeout, no retries.
The response must come from resolved_model.model_id jdelvallegalileo/aedifica-14-yolo26l-t1 and every
(class_id, class) pair must belong to {0: 3003, 1: 3001, 2: 3040}. Package
b52f1abcfce2895b9ec8b010689e3317 is recorded, not required: it was observed for /13 on 2026-10-22 and
for /14 on 2026-11-26, so it does not identify the weights.

aedifica/14 serves the v14 candidate (best.pt SHA-256 dafc4a98…, epoch 98), integrated in GT on
2026-11-26. The remote service did NOT pass the pre-registered equivalence criteria against the Colab
evaluation (neither did /13); remote results at confidence 0.5 are reported apart from Colab AP.
Restoring /13: docs/2026-11-26_detector_aedifica14_en_GT.md.

The key comes from ROBOFLOW_API_KEY or, read-only, from the app's local Flutter config
(--flutter-env, default ../aedifica-app/config/flutter_env.local.json). It is never printed.
"""
import argparse
import datetime
import json
import math
import os
import pathlib
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "evidence" / "roboflow"
ENDPOINT = "https://serverless.roboflow.com/aedifica/14"
PARAMS = {"confidence": "0.5", "overlap": "0.30", "format": "json", "disable_active_learning": "true"}
TIMEOUT_S = 60
SERVED_MODEL_ID = "jdelvallegalileo/aedifica-14-yolo26l-t1"
OBSERVED_PACKAGE = "b52f1abcfce2895b9ec8b010689e3317"
TAXONOMY = {0: "3003", 1: "3001", 2: "3040"}
DEFAULT_FLUTTER_ENV = ROOT.parent / "aedifica-app" / "config" / "flutter_env.local.json"


def load_key(flutter_env):
    key = os.environ.get("ROBOFLOW_API_KEY", "")
    if not key and flutter_env.exists():
        key = json.loads(flutter_env.read_text()).get("ROBOFLOW_API_KEY", "")
    return key


def capture(args):
    OUT.mkdir(parents=True, exist_ok=True)
    t0 = time.monotonic()
    with urllib.request.urlopen(f"http://{args.ip}/capture", timeout=20) as r:
        jpg = r.read()
        frame_ts = r.headers.get("X-Timestamp")
    capture_s = time.monotonic() - t0
    if jpg[:3] != b"\xff\xd8\xff" or jpg[-2:] != b"\xff\xd9":
        sys.exit("capture is not a complete JPEG")
    stamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    path = OUT / f"{stamp}_{args.label}.jpg"
    path.write_bytes(jpg)
    size = subprocess.run(["magick", "identify", "-format", "%wx%h", str(path)],
                          capture_output=True, text=True, check=True).stdout
    meta = {"file": path.name, "bytes": len(jpg), "size": size, "x_timestamp": frame_ts,
            "capture_http_s": round(capture_s, 3)}
    path.with_suffix(".capture.json").write_text(json.dumps(meta, indent=2))
    print(json.dumps(meta))


def multipart(jpg):
    boundary = "aedifica-" + secrets.token_hex(16)
    body = (f"--{boundary}\r\n"
            'Content-Disposition: form-data; name="file"; filename="image.jpg"\r\n'
            "Content-Type: image/jpeg\r\n\r\n").encode() + jpg + f"\r\n--{boundary}--\r\n".encode()
    return boundary, body


def validate(resp):
    """Mirror of parseDetectorResponse: raises ValueError on any contract break."""
    if not isinstance(resp, dict):
        raise ValueError("response is not an object")
    model = resp.get("resolved_model")
    model_id = model.get("model_id") if isinstance(model, dict) else None
    if model_id != SERVED_MODEL_ID:
        raise ValueError(f"resolved_model.model_id is {model_id!r}, expected {SERVED_MODEL_ID!r}")
    image = resp.get("image")
    w = image.get("width") if isinstance(image, dict) else None
    h = image.get("height") if isinstance(image, dict) else None
    if not (isinstance(w, (int, float)) and isinstance(h, (int, float)) and w > 0 and h > 0
            and w == int(w) and h == int(h)):
        raise ValueError("invalid image size")
    preds = resp.get("predictions")
    if not isinstance(preds, list):
        raise ValueError("predictions is not a list")
    for i, p in enumerate(preds, 1):
        if not isinstance(p, dict):
            raise ValueError(f"prediction {i} is not an object")
        cid, cls = p.get("class_id"), p.get("class")
        if not isinstance(cid, (int, float)) or cid != int(cid) or TAXONOMY.get(int(cid)) != cls:
            raise ValueError(f"prediction {i} has ({cid!r}, {cls!r}) outside the taxonomy")
        conf = p.get("confidence")
        if not isinstance(conf, (int, float)) or not 0 <= conf <= 1:
            raise ValueError(f"prediction {i} has an invalid confidence")
        x, y, bw, bh = (p.get(k) for k in ("x", "y", "width", "height"))
        if not all(isinstance(v, (int, float)) and math.isfinite(v) for v in (x, y, bw, bh)):
            raise ValueError(f"prediction {i} has an incomplete box")
        if not (0 <= x <= w and 0 <= y <= h and 0 < bw <= w and 0 < bh <= h):
            raise ValueError(f"prediction {i} has a box outside the image")
    return int(w), int(h), preds


def find_package(obj):
    """Return the first 32-hex string found in resolved_model, if any (recorded only)."""
    if isinstance(obj, dict):
        for v in obj.values():
            found = find_package(v)
            if found:
                return found
    elif isinstance(obj, str) and len(obj) == 32 and all(c in "0123456789abcdef" for c in obj):
        return obj
    return None


def overlay(img, preds, out):
    cmd = ["magick", str(img), "-fill", "none", "-strokewidth", "2"]
    colors = {"3003": "lime", "3001": "magenta", "3040": "orange"}
    for p in preds:
        x0, y0 = p["x"] - p["width"] / 2, p["y"] - p["height"] / 2
        x1, y1 = p["x"] + p["width"] / 2, p["y"] + p["height"] / 2
        c = colors.get(p["class"], "yellow")
        cmd += ["-stroke", c, "-draw", f"rectangle {x0:.1f},{y0:.1f} {x1:.1f},{y1:.1f}",
                "-stroke", "none", "-fill", c, "-pointsize", "11",
                "-draw", f"text {x0 + 2:.1f},{max(y0 - 3, 10):.1f} '{p['class']} {p['confidence']:.2f}'",
                "-fill", "none"]
    subprocess.run(cmd + [str(out)], check=True)


def infer(args):
    img = pathlib.Path(args.image).resolve()
    jpg = img.read_bytes()
    if jpg[:3] != b"\xff\xd8\xff":
        sys.exit("image is not a JPEG")
    key = load_key(pathlib.Path(args.flutter_env))
    if not key:
        sys.exit(f"ROBOFLOW_API_KEY not found (environment or {args.flutter_env})")
    boundary, body = multipart(jpg)
    req = urllib.request.Request(f"{ENDPOINT}?{urllib.parse.urlencode(PARAMS)}", data=body, method="POST",
                                 headers={"Authorization": f"Bearer {key}",
                                          "Content-Type": f"multipart/form-data; boundary={boundary}"})
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_S) as r:
            raw = r.read()
            status = r.status
    except urllib.error.HTTPError as e:
        sys.exit(f"HTTP error {e.code} after {time.monotonic() - t0:.2f} s (no retry)")
    except (urllib.error.URLError, TimeoutError) as e:
        sys.exit(f"network error or timeout after {time.monotonic() - t0:.2f} s (no retry): "
                 f"{type(e).__name__}")
    infer_s = time.monotonic() - t0
    result_path = img.with_suffix(".result.json")
    try:
        resp = json.loads(raw)
    except ValueError:
        sys.exit(f"HTTP {status} but invalid JSON")
    result_path.write_text(json.dumps(resp, indent=2))
    try:
        w, h, preds = validate(resp)
    except ValueError as e:
        sys.exit(f"contract violation: {e} (response saved to {result_path.name})")
    overlay(img, preds, img.with_suffix(".overlay.png"))
    package = find_package(resp.get("resolved_model"))
    summary = {
        "image": img.name, "expected": args.expected, "infer_http_s": round(infer_s, 3),
        "response_image": f"{w}x{h}", "model_id": resp["resolved_model"]["model_id"],
        "package": package, "package_matches_observed": package == OBSERVED_PACKAGE if package else None,
        "predictions": [{"class_id": p["class_id"], "class": p["class"], "confidence": round(p["confidence"], 4),
                         "x": p["x"], "y": p["y"], "width": p["width"], "height": p["height"]} for p in preds],
    }
    img.with_suffix(".summary.json").write_text(json.dumps(summary, indent=2))
    print(json.dumps(summary, indent=2))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("capture")
    c.add_argument("--ip", required=True)
    c.add_argument("--label", required=True)
    i = sub.add_parser("infer")
    i.add_argument("--image", required=True)
    i.add_argument("--expected", required=True)
    i.add_argument("--flutter-env", default=str(DEFAULT_FLUTTER_ENV))
    args = ap.parse_args()
    capture(args) if args.cmd == "capture" else infer(args)


if __name__ == "__main__":
    main()
