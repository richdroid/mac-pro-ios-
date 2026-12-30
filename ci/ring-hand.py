#!/usr/bin/env python3
"""A hand on the simulator through WebDriverAgent (port 8100), for what Device Hub's keys can't do: lock the phone, press
iOS's own alarm, and turn on the app's Alarms switch in Settings (this simulator answers "denied" without asking).
ring-hand.py lock | unlock | home | locked | press LABEL [BUNDLE] | labels [BUNDLE] | alarms APP [0]"""
import json, sys, time, urllib.request

BASE, SPRINGBOARD, SETTINGS = "http://127.0.0.1:8100", "com.apple.springboard", "com.apple.Preferences"

def ask(method, path, body=None, timeout=40):
    r = urllib.request.Request(BASE + path, method=method, data=None if body is None else json.dumps(body).encode(), headers={"content-type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=timeout) as f: return json.load(f)
    except urllib.error.HTTPError as e: return {"value": None, "error": e.read().decode()[:300]}

def session(bundle=None):
    s = ask("POST", "/session", {"capabilities": {"alwaysMatch": {}}})["value"]["sessionId"]
    ask("POST", f"/session/{s}/appium/settings", {"settings": {"defaultActiveApplication": bundle or "auto", "snapshotMaxDepth": 60}})
    return f"/session/{s}"

def find(s, predicate):
    got = ask("POST", s + "/elements", {"using": "predicate string", "value": predicate}, 60)["value"]
    return [next(iter(e.values())) for e in got] if isinstance(got, list) else []

def press(s, label, kinds=""):
    for e in find(s, f"(label == '{label}' OR name == '{label}') AND visible == 1{kinds}"):
        if "error" not in ask("POST", f"{s}/element/{e}/click", {}): return True
    return False

def labels(s): return [x for x in (ask("GET", f"{s}/element/{e}/attribute/label")["value"] for e in find(s, "visible == 1 AND label != ''")[:70]) if x]

def scroll(s):
    w = ask("GET", s + "/window/size")["value"]; x, h = w["width"] * 0.5, w["height"]
    ask("POST", s + "/wda/dragfromtoforduration", {"fromX": x, "fromY": h * 0.75, "toX": x, "toY": h * 0.3, "duration": 0.1}); time.sleep(1)

def row(s, label, scrolls=9):
    for _ in range(scrolls):
        if press(s, label, " AND type != 'XCUIElementTypeSwitch'"): time.sleep(2); return True
        scroll(s)
    print(f"no {label}; shown:", labels(s)); return False

def alarms(app, want="1"):
    s = session(SETTINGS)
    if not row(s, "Apps") or not row(s, app, 12): return False
    for _ in range(5):
        got = find(s, "type == 'XCUIElementTypeSwitch' AND label CONTAINS[c] 'alarm'")
        if got:
            on = lambda: ask("GET", f"{s}/element/{got[0]}/attribute/value")["value"]
            if on() != want:
                r = ask("GET", f"{s}/element/{got[0]}/rect")["value"]
                ask("POST", s + "/wda/tap", {"x": r["x"] + r["width"] - 32, "y": r["y"] + r["height"] / 2}); time.sleep(2)
            if on() != want: ask("POST", f"{s}/element/{got[0]}/click", {}); time.sleep(2)
            print("the switch reads", on()); return on() == want
        scroll(s)
    print("no switch; shown:", labels(s)); return False

a = sys.argv[1:]
if a[0] in ("lock", "unlock"): print(ask("POST", "/wda/" + a[0], {})); time.sleep(1); print("locked:", ask("GET", "/wda/locked")["value"])
elif a[0] == "home": print(ask("POST", "/wda/homescreen", {}))
elif a[0] == "locked": print(ask("GET", "/wda/locked")["value"])
elif a[0] == "press": ok = press(session(a[2] if len(a) > 2 else SPRINGBOARD), a[1]); print("pressed" if ok else "not there:", a[1]); sys.exit(not ok)
elif a[0] == "labels": print(labels(session(a[1] if len(a) > 1 else SPRINGBOARD)))
elif a[0] == "alarms": sys.exit(not alarms(*a[1:3]))
