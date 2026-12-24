#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Run inside reactivecircus/android-emulator-runner on an emulator host.

Installs the APK, exercises launch / theme toggle / nearby / national / settings /
back button, captures screenshots, UI hierarchies and logcat/dropbox ANR evidence.
Writes everything to test-results/.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request
import xml.etree.ElementTree as ET

OUT = os.environ.get("TEST_OUT", "test-results")
os.makedirs(OUT, exist_ok=True)

PKG = "com.example.oilprice"
ACT = PKG + "/.MainActivity"

ADB = shutil.which("adb")
if not ADB:
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    ADB = os.path.join(sdk, "platform-tools", "adb") if sdk else "adb"

LOG_LINES = []


def log(msg):
    line = "%s %s" % (time.strftime("%H:%M:%S"), msg)
    print(line, flush=True)
    LOG_LINES.append(line)


def run(cmd, timeout=30):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except Exception as e:
        return "ERR: %s" % e


def adb(*args, timeout=30):
    return run([ADB] + list(args), timeout=timeout).replace("\r", "")


def shell(cmd, timeout=30):
    return adb("shell", cmd, timeout=timeout)


def screencap(name):
    path = os.path.join(OUT, name + ".png")
    try:
        with open(path, "wb") as f:
            p = subprocess.run([ADB, "exec-out", "screencap", "-p"], stdout=f, timeout=25)
        sz = os.path.getsize(path) if os.path.exists(path) else 0
        log("screenshot %s -> %d bytes" % (name, sz))
        return sz
    except Exception as e:
        log("screenshot failed %s: %s" % (name, e))
        return 0


BOUNDS_RE = re.compile(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]")


def ui_nodes(tag="ui"):
    xml_text = adb("shell", "uiautomator dump /sdcard/__ui.xml", timeout=30)
    raw = adb("exec-out", "cat /sdcard/__ui.xml", timeout=30)
    if raw and "<hierarchy" in raw:
        fname = os.path.join(OUT, "%s.xml" % tag) if tag else None
        if fname:
            try:
                open(fname, "w", encoding="utf-8").write(raw)
            except Exception:
                pass
        try:
            root = ET.fromstring(raw[raw.find("<hierarchy"):])
            nodes = []
            for n in root.iter("node"):
                m = BOUNDS_RE.search(n.get("bounds") or "")
                if not m:
                    continue
                x1, y1, x2, y2 = map(int, m.groups())
                nodes.append({
                    "text": n.get("text") or "",
                    "desc": n.get("content-desc") or "",
                    "cls": n.get("class") or "",
                    "clickable": n.get("clickable") == "true",
                    "bounds": (x1, y1, x2, y2),
                    "cx": (x1 + x2) // 2,
                    "cy": (y1 + y2) // 2,
                })
            return nodes, raw
        except Exception as e:
            log("ui xml parse failed: %s" % e)
    return [], raw or xml_text or ""


def all_texts(nodes):
    out = []
    for n in nodes:
        for k in ("text", "desc"):
            v = n[k].strip()
            if v and v not in out:
                out.append(v)
    return out


def tap(x, y):
    adb("shell", "input tap %d %d" % (x, y))


def tap_text(nodes, needle, prefer_bottom=False):
    matches = [n for n in nodes if needle in n["text"] or needle in n["desc"]]
    if not matches:
        return False
    matches.sort(key=lambda n: (n["cy"] if prefer_bottom else -n["cy"]), reverse=prefer_bottom)
    n = matches[0]
    log("tap text '%s' at (%d,%d) [node text=%r desc=%r]" % (needle, n["cx"], n["cy"], n["text"][:30], n["desc"][:30]))
    tap(n["cx"], n["cy"])
    return True


def screen_size():
    s = shell("wm size")
    m = re.search(r"(\d+)x(\d+)", s)
    if m:
        return int(m.group(1)), int(m.group(2))
    return 1080, 2340


report = {
    "package": PKG,
    "anr_events": [],
    "crash_events": [],
    "steps": [],
    "ui_texts": {},
    "apis_from_runner": {},
}

W, H = screen_size()

# ---- preflight: can the runner reach the data APIs? ----
for label, url in [
    ("qqsuu", "https://api.qqsuu.cn/api/dm-oilprice?prov=%E6%B9%96%E5%8D%97"),
    ("xxapi", "https://v2.xxapi.cn/api/oilPrice?prov=%E6%B9%96%E5%8D%97"),
    ("photon", "https://photon.komoot.io/api/?q=%E5%8A%A0%E6%B2%B9%E7%AB%99&lat=28.22821&lon=112.93881&limit=10&osm_tag=amenity%3Afuel"),
]:
    t0 = time.time()
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=15) as r:
            body = r.read(200)
            report["apis_from_runner"][label] = {"status": r.status, "ms": int((time.time() - t0) * 1000)}
    except Exception as e:
        report["apis_from_runner"][label] = {"error": str(e)[:120], "ms": int((time.time() - t0) * 1000)}
log("API reachability from runner: %s" % json.dumps(report["apis_from_runner"], ensure_ascii=False))

# ---- wait for boot ----
adb("wait-for-device", timeout=60)
boot_deadline = time.time() + 180
while time.time() < boot_deadline:
    if shell("getprop sys.boot_completed").strip() == "1":
        break
    time.sleep(3)
time.sleep(10)
W, H = screen_size()
report["screen"] = [W, H]
log("device booted, screen=%dx%d" % (W, H))

shell("settings put secure location_mode 3")
shell("settings put global location_mode 3")
shell("input keyevent KEYCODE_WAKEUP")
shell("wm dismiss-keyguard")
run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])

# ---- device info ----
report["device"] = {
    "model": shell("getprop ro.product.model").strip(),
    "android": shell("getprop ro.build.version.release").strip(),
    "sdk": shell("getprop ro.build.version.sdk").strip(),
}
for wpkg in ("com.google.android.webview", "com.android.webview", "com.android.chrome"):
    out = shell("dumpsys package %s | grep -m1 versionName" % wpkg)
    if "versionName" in out:
        report["device"]["webview_" + wpkg] = out.strip()

# ---- install ----
apk_path = sys.argv[1] if len(sys.argv) > 1 else "app-under-test.apk"
inst = adb("install", "-r", "-t", apk_path, timeout=120)
report["install"] = inst.strip()
log("install output: %s" % inst.strip())
if "Success" not in inst:
    report["fatal"] = "APK install failed: " + inst
    json.dump(report, open(os.path.join(OUT, "report.json"), "w"), ensure_ascii=False, indent=2)
    sys.exit(0)

report["device"]["app_version"] = shell("dumpsys package %s | grep -m1 versionName" % PKG).strip()


def check_dialogs(nodes, stage):
    texts = all_texts(nodes)
    joined = " ".join(texts)
    # ANR dialog
    if any(k in joined for k in ("isn't responding", "is not responding", "无响应")) and \
       any(k in joined for k in ("Wait", "等待")):
        log("ANR DIALOG detected at stage %s" % stage)
        report["anr_events"].append({"stage": stage, "texts": texts[:15]})
        if not tap_text(nodes, "Wait"):
            tap_text(nodes, "等待")
        time.sleep(1)
        return True
    # Crash dialog
    if any(k in joined for k in ("keeps stopping", "has stopped", "屡次停止运行", "已停止运行")):
        log("CRASH DIALOG detected at stage %s" % stage)
        report["crash_events"].append({"stage": stage, "texts": texts[:15]})
        tap_text(nodes, "OK") or tap_text(nodes, "确定") or tap_text(nodes, "关闭")
        return True
    # Location permission dialog (WebView geolocation prompt is native dialog from WebView)
    if any(k in joined for k in ("location permission", "权限", "Location permission")) or (
        "location" in joined.lower() and ("Allow" in joined or "允许" in joined)
    ):
        log("permission prompt candidate at stage %s" % stage)
        for lbl in ("While using the app", "While using this app", "仅在使用中允许", "在使用中允许", "ALLOW", "Allow", "允许"):
            if tap_text(nodes, lbl):
                time.sleep(0.8)
                return True
    return False


def dump_state(name):
    nodes, raw = ui_nodes(name)
    texts = all_texts(nodes)
    report["ui_texts"][name] = texts[:80]
    report["steps"].append({"name": name, "time": time.strftime("%H:%M:%S"), "texts_sample": texts[:25]})
    return nodes


# ---- cold start timing ----
shell("am force-stop %s" % PKG)
adb("logcat", "-c")
# Grant location permission before launch so geolocation can resolve immediately; prompt also tested later if shown.
shell("pm grant %s android.permission.ACCESS_FINE_LOCATION" % PKG)
shell("pm grant %s android.permission.ACCESS_COARSE_LOCATION" % PKG)

t_launch = time.time()
start_out = adb("shell", "am start -W -n " + ACT, timeout=30)
log("am start -W: %s" % " | ".join(l for l in start_out.splitlines() if l.strip()))
report["am_start"] = start_out
run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])

milestones = [(2.0, "01_launch_t2s"), (5.0, "02_launch_t5s"), (10.0, "03_launch_t10s"), (16.0, "04_launch_t16s")]
for target, name in milestones:
    dt = time.time() - t_launch
    if dt < target:
        time.sleep(target - dt)
    screencap(name)
    nodes = dump_state(name)
    # Dismiss permission prompts that might appear despite pm grant
    for _ in range(3):
        if check_dialogs(nodes, name):
            time.sleep(1)
            nodes, _ = ui_nodes(name)
        else:
            break
    resumed = shell("dumpsys activity activities | grep -E 'ResumedActivity|mResumedActivity' | head -2").strip()
    log("%s resumed=%s" % (name, resumed.replace("\n", " ")))
    report["steps"][-1]["resumed"] = resumed

# ---- interactions ----
def step_interact(name, action, wait_s, fallback_xy=None):
    if action:
        action()
    if fallback_xy is not None and not action:
        tap(*fallback_xy)
    time.sleep(wait_s)
    screencap(name)
    nodes = dump_state(name)
    if check_dialogs(nodes, name):
        time.sleep(2)
        nodes, _ = ui_nodes(name)
    return nodes


# Theme toggle: find theme button by content-desc or coordinate top-right
nodes_now, _ = ui_nodes("pre_theme")
theme_xy = (W - int(W * 0.09), int(H * 0.073))
tapped_theme = False
for n in nodes_now:
    if "模式" in n["desc"] and (n["cy"] < H * 0.15):
        tap(n["cx"], n["cy"])
        tapped_theme = True
        log("tapped theme button via content-desc at (%d,%d)" % (n["cx"], n["cy"]))
        break
if not tapped_theme:
    tap(*theme_xy)
    log("tapped theme button via fallback (%d,%d)" % theme_xy)
time.sleep(3)
screencap("05_light_home")
dump_state("05_light_home")
time.sleep(2)
# Toggle back to dark to test both directions
if not tap_text(ui_nodes("t6")[0], "切换到深色模式"):
    tap(*theme_xy)
time.sleep(2)
screencap("06_dark_home_again")
dump_state("06_dark_home_again")

# Nearby tab (bottom tab bar)
run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])
n_after_near = tap_text(ui_nodes("t_near_pre")[0], "附近油站", prefer_bottom=True)
if not n_after_near:
    tap(int(W * 0.375), int(H * 0.955))
time.sleep(7)
screencap("07_nearby_7s")
nodes_near = dump_state("07_nearby_7s")
check_dialogs(nodes_near, "07_nearby_7s")
run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])
time.sleep(9)
screencap("08_nearby_16s")
dump_state("08_nearby_16s")

# National tab
if not tap_text(ui_nodes("t_nat_pre")[0], "全国油价", prefer_bottom=True):
    tap(int(W * 0.625), int(H * 0.955))
time.sleep(6)
screencap("09_national")
dump_state("09_national")

# Settings tab
if not tap_text(ui_nodes("t_set_pre")[0], "设置", prefer_bottom=True):
    tap(int(W * 0.875), int(H * 0.955))
time.sleep(3)
screencap("10_settings")
dump_state("10_settings")

# Back button -> should return to home tab (or close page)
adb("shell", "input keyevent KEYCODE_BACK")
time.sleep(2.5)
screencap("11_after_back")
dump_state("11_after_back")

# Home tab + history/forecast attempt
if not tap_text(ui_nodes("t_home_pre")[0], "首页", prefer_bottom=True):
    tap(int(W * 0.125), int(H * 0.955))
time.sleep(2.5)
nodes_h, _ = ui_nodes("home_before_hist")
if tap_text(nodes_h, "历史走势") or tap_text(nodes_h, "历史"):
    time.sleep(4)
    screencap("12_history")
    dump_state("12_history")
    adb("shell", "input keyevent KEYCODE_BACK")
    time.sleep(2)
    screencap("13_after_history_back")
    dump_state("13_after_history_back")

# ---- collect diagnostics ----
logcat = adb("logcat", "-d", "-v", "threadtime", timeout=40)
open(os.path.join(OUT, "logcat.txt"), "w", encoding="utf-8").write(logcat)

anr_lines = [l for l in logcat.splitlines() if re.search(r"ANR in|ANR triggered|anr in|Input dispatching timed out", l, re.I)]
fatal_lines = [l for l in logcat.splitlines() if "FATAL EXCEPTION" in l]
oilprice_logs = [l for l in logcat.splitlines() if "OilPrice" in l or "chromium" in l.lower() and ("CONSOLE" in l or "ERROR" in l)]
report["logcat_anr_lines"] = anr_lines[:20]
report["logcat_fatal_lines"] = fatal_lines[:20]
report["logcat_app_lines"] = oilprice_logs[:120]
report["native_timeout_or_error_logs"] = [l for l in logcat.splitlines() if "OilPrice" in l and ("W/" in l or "E/" in l)]

dropbox = shell("dumpsys dropbox --print", timeout=40)
open(os.path.join(OUT, "dropbox.txt"), "w", encoding="utf-8").write(dropbox)
db_anr = []
cur = ""
for line in dropbox.splitlines():
    if re.match(r"^\d{4}-\d{2}-\d{2} ", line):
        if "anr" in cur.lower() and PKG in cur:
            db_anr.append(cur[:800])
        cur = line
    else:
        cur += "\n" + line
report["dropbox_anr_count"] = dropbox.count("data_app_anr")
if PKG in dropbox and "ANR" in dropbox:
    # crude extract of ANR sections mentioning package
    blocks = re.split(r"\n(?=\d{4}-\d{2}-\d{2} )", dropbox)
    report["app_anr_blocks"] = [b[:1200] for b in blocks if ("anr" in b[:200].lower() and PKG in b)][:3]

open(os.path.join(OUT, "test.log"), "w", encoding="utf-8").write("\n".join(LOG_LINES))
json.dump(report, open(os.path.join(OUT, "report.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
log("DONE. anr_dialogs=%d anr_log_lines=%d fatal_log_lines=%d native_err_logs=%d" % (
    len(report["anr_events"]), len(report["logcat_anr_lines"]), len(report["logcat_fatal_lines"]),
    len(report["native_timeout_or_error_logs"])))
