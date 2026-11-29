"""Repetitive capture + aedifica/14 test with the ESP32-CAM's white LED as the operator signal.

  LED on  = capture/inference in progress: do not touch the piece.
  LED off = 10 s (--swap) to swap the piece.

  python3 led_loop.py preview --ip 10.30.210.163          # one capture, LED and servo untouched
  python3 led_loop.py run --ip 10.30.210.163 [--duty 8]  # Ctrl+C to stop

run: servo to the 90 deg requested centre once, then per cycle: LED on -> fresh /capture -> POST to
aedifica/14 (same contract as roboflow_capture.py) -> LED off as soon as the response arrives ->
print class, confidence and time -> servo to the destination of the most confident class
(DESTINATIONS; no detection = no movement) -> wait --swap s -> repeat. One request at a time; no retries. Any
network, HTTP, contract or timeout error switches the LED off and stops. Ctrl+C switches the LED
off and exits without moving the servo. The API key is never printed.
"""
import argparse
import datetime
import json
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from roboflow_capture import (DEFAULT_FLUTTER_ENV, ENDPOINT, PARAMS, ROOT, TIMEOUT_S, load_key, multipart,
                              validate)

OUT = ROOT / "evidence" / "led_loop"
SERVO_CENTER_DEG = 90   # requested, not measured; centre of the rotated mount (2026-10-29)
SERVO_SETTLE_S = 1.0
# Destinations chosen by the user (requested angles, not measured): 45/130/90 on 2026-10-29, changed on
# 2026-11-28 to a symmetric +/-30 deg around the centre for the longer tube. Must match firmware/CameraWebServer_GT.
DESTINATIONS = {"3003": 60, "3001": 120, "3040": 90}   # left, right, centre
LED_SETTLE_S = 0.5      # lets auto exposure follow the LED before the frame is taken
SWAP_WINDOW_S = 10.0    # 5 s on 2026-10-29 felt tight
CAPTURE_TIMEOUT_S = 20
CONTROL_TIMEOUT_S = 5


class Stop(Exception):
    pass


def get_json(ip, path):
    try:
        with urllib.request.urlopen(f"http://{ip}{path}", timeout=CONTROL_TIMEOUT_S) as r:
            return json.loads(r.read())
    except (urllib.error.URLError, TimeoutError, ValueError) as e:
        raise Stop(f"{path}: {type(e).__name__} {e}")


def set_led(ip, duty):
    state = get_json(ip, f"/led?duty={duty}")
    if state.get("indicator_duty") != duty:
        raise Stop(f"/led reported {state}, expected duty {duty}")


def led_off_quietly(ip):
    try:
        set_led(ip, 0)
        return True
    except Stop as e:
        print(f"WARNING: could not switch the LED off: {e}")
        return False


def capture(ip, path):
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(f"http://{ip}/capture", timeout=CAPTURE_TIMEOUT_S) as r:
            jpg = r.read()
            ts = r.headers.get("X-Timestamp")
    except (urllib.error.URLError, TimeoutError) as e:
        raise Stop(f"/capture: {type(e).__name__} {e}")
    if jpg[:3] != b"\xff\xd8\xff" or jpg[-2:] != b"\xff\xd9":
        raise Stop("/capture did not return a complete JPEG")
    path.write_bytes(jpg)
    return jpg, ts, time.monotonic() - t0


def infer(jpg, key):
    boundary, body = multipart(jpg)
    req = urllib.request.Request(f"{ENDPOINT}?{urllib.parse.urlencode(PARAMS)}", data=body, method="POST",
                                 headers={"Authorization": f"Bearer {key}",
                                          "Content-Type": f"multipart/form-data; boundary={boundary}"})
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT_S) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        return None, f"HTTP error {e.code}", time.monotonic() - t0
    except (urllib.error.URLError, TimeoutError) as e:
        return None, f"network error or timeout: {type(e).__name__}", time.monotonic() - t0
    return raw, None, time.monotonic() - t0


def preview(args):
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / f"{datetime.datetime.now():%Y%m%d_%H%M%S}_preview.jpg"
    try:
        _, ts, dt = capture(args.ip, path)
    except Stop as e:
        sys.exit(str(e))
    print(json.dumps({"file": str(path), "x_timestamp": ts, "capture_s": round(dt, 3),
                      "servo": get_json(args.ip, "/servo"), "led": get_json(args.ip, "/led")}))


def load_sequence(path):
    """One piece per line: '<class> <colour>', e.g. '3040 roja'."""
    seq = []
    for line in pathlib.Path(path).read_text().splitlines():
        if line.strip():
            cls, _, colour = line.strip().partition(" ")
            if cls not in DESTINATIONS:
                sys.exit(f"sequence: unknown class {cls!r}")
            seq.append((cls, colour.strip()))
    return seq


def summarize(rows):
    print("\nSummary (expected -> predicted):")
    for cls in DESTINATIONS:
        mine = [r for r in rows if r[0] == cls]
        if mine:
            hits = sum(1 for r in mine if r[2] == cls)
            print(f"  {cls}: {hits}/{len(mine)} correct; " +
                  ", ".join(f"{colour}->{pred}" for _, colour, pred in mine))
    hits = sum(1 for r in rows if r[0] == r[2])
    print(f"  total: {hits}/{len(rows)} correct, {sum(1 for r in rows if r[2] == '-')} without detection")


def run(args):
    seq = load_sequence(args.sequence) if args.sequence else None
    rows = []
    key = load_key(pathlib.Path(args.flutter_env))
    if not key:
        sys.exit(f"ROBOFLOW_API_KEY not found (environment or {args.flutter_env})")
    session = OUT / f"{datetime.datetime.now():%Y%m%d_%H%M%S}_run"
    session.mkdir(parents=True)
    log = (session / "cycles.tsv").open("w")
    log.write("cycle\tstarted\tx_timestamp\tcapture_s\tinfer_s\tled_on_s\tclass\tconfidence\tn_predictions"
              "\tservo_angle\texpected\tcolour\n")
    try:
        servo = get_json(args.ip, f"/servo?angle={SERVO_CENTER_DEG}")
        print(f"servo: {servo}  (centre at start)")
        time.sleep(SERVO_SETTLE_S)
        cycle = 0
        if seq:
            print(f"place piece 1/{len(seq)}: {seq[0][0]} {seq[0][1]}")
        while True:
            cycle += 1
            expected, colour = seq[cycle - 1] if seq else ("", "")
            started = datetime.datetime.now().strftime("%H:%M:%S")
            set_led(args.ip, args.duty)
            led_on = time.monotonic()
            time.sleep(LED_SETTLE_S)
            img = session / f"cycle{cycle:03d}.jpg"
            jpg, ts, cap_s = capture(args.ip, img)
            raw, error, inf_s = infer(jpg, key)
            result_path = img.with_suffix(".result.json")
            if raw is not None:
                result_path.write_bytes(raw)        # kept even if switching the LED off fails
            set_led(args.ip, 0)                     # off as soon as the response (or error) is in
            led_on_s = time.monotonic() - led_on
            if error:
                raise Stop(f"cycle {cycle}: {error} after {inf_s:.2f} s (no retry)")
            try:
                resp = json.loads(raw)
            except ValueError:
                raise Stop(f"cycle {cycle}: invalid JSON")
            result_path.write_text(json.dumps(resp, indent=2))
            try:
                _, _, preds = validate(resp)
            except ValueError as e:
                raise Stop(f"cycle {cycle}: contract violation: {e} (saved {result_path.name})")
            top = max(preds, key=lambda p: p["confidence"]) if preds else None
            cls, conf = (top["class"], f"{top['confidence']:.2f}") if top else ("-", "-")
            if seq:
                rows.append((expected, colour, cls))
                verdict = "OK" if cls == expected else "MISS"
                print(f"[{cycle:3d}] expected {expected} {colour}: {verdict}")
            if top:
                print(f"[{cycle:3d}] PIEZA {cls} al {top['confidence'] * 100:.0f} %   "
                      f"(inferencia {inf_s:.2f} s, LED {led_on_s:.2f} s)")
                for p in sorted(preds, key=lambda p: -p["confidence"])[1:]:
                    print(f"      también en la foto: {p['class']} al {p['confidence'] * 100:.0f} %")
            else:
                print(f"[{cycle:3d}] SIN DETECCIONES   (inferencia {inf_s:.2f} s, LED {led_on_s:.2f} s)")
            angle = DESTINATIONS.get(cls)
            if angle is None:
                print("      no destination: servo not moved")
            else:
                servo = get_json(args.ip, f"/servo?angle={angle}")
                if servo.get("requested_angle") != angle:
                    raise Stop(f"/servo reported {servo}, expected {angle}")
                print(f"      servo -> {angle} deg ({cls})")
            log.write(f"{cycle}\t{started}\t{ts}\t{cap_s:.3f}\t{inf_s:.3f}\t{led_on_s:.3f}\t{cls}\t{conf}\t{len(preds)}"
                      f"\t{angle if angle is not None else '-'}\t{expected}\t{colour}\n")
            log.flush()
            if seq and cycle == len(seq):
                print("sequence complete. LED off; servo left where it was.")
                summarize(rows)
                break
            if seq:
                print(f"      next {cycle + 1}/{len(seq)}: {seq[cycle][0]} {seq[cycle][1]}  ({args.swap:.0f} s)")
            time.sleep(args.swap)                   # from LED off (the servo command takes a few ms)
    except Stop as e:
        led = "LED off" if led_off_quietly(args.ip) else "LED state UNKNOWN"
        print(f"STOPPED: {e}. {led}; servo left where it was.")
        if rows:
            summarize(rows)
        sys.exit(1)
    except KeyboardInterrupt:
        led = "LED off" if led_off_quietly(args.ip) else "LED state UNKNOWN"
        print(f"\nStopped by user. {led}; no servo command sent.")
        if rows:
            summarize(rows)
    finally:
        log.close()
        print(f"evidence: {session}")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("preview")
    p.add_argument("--ip", required=True)
    r = sub.add_parser("run")
    r.add_argument("--ip", required=True)
    r.add_argument("--duty", type=int, default=8, help="LED duty 1..64 of 255 (low but visible)")
    r.add_argument("--sequence", help="file with the expected piece per cycle; stops after the last one")
    r.add_argument("--swap", type=float, default=SWAP_WINDOW_S, help="seconds to swap the piece (LED off)")
    r.add_argument("--flutter-env", default=str(DEFAULT_FLUTTER_ENV))
    args = ap.parse_args()
    if args.cmd == "run" and not 1 <= args.duty <= 64:
        sys.exit("--duty must be 1..64")
    preview(args) if args.cmd == "preview" else run(args)


if __name__ == "__main__":
    main()
