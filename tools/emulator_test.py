#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Android emulator E2E test via Chrome DevTools Protocol (WebView debug bridge).

Runs inside reactivecircus/android-emulator-runner. Requires websocket-client.
Writes screenshots, JSON snapshots and logcat/dropbox to test-results/.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.request

import websocket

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
    try:
        open(os.path.join(OUT, "test.log"), "w", encoding="utf-8").write("\n".join(LOG_LINES))
    except Exception:
        pass


def run(cmd, timeout=20):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except Exception as e:
        return "ERR: %s" % e


def adb(*args, timeout=20):
    return run([ADB] + list(args), timeout=timeout).replace("\r", "")


def shell(cmd, timeout=20):
    return adb("shell", cmd, timeout=timeout)


def screencap(name):
    path = os.path.join(OUT, name + ".png")
    try:
        with open(path, "wb") as f:
            subprocess.run([ADB, "exec-out", "screencap", "-p"], stdout=f, timeout=20)
        sz = os.path.getsize(path) if os.path.exists(path) else 0
        log("screenshot %s -> %d bytes" % (name, sz))
        return sz
    except Exception as e:
        log("screenshot failed %s: %s" % (name, e))
        return 0


report = {
    "package": PKG,
    "steps": [],
    "console_errors": [],
    "js_exceptions": [],
    "network_failures": [],
    "anr_log_lines": [],
    "fatal_log_lines": [],
}


def save_report():
    try:
        json.dump(report, open(os.path.join(OUT, "report.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    except Exception as e:
        log("save report err: %s" % e)


class CDP:
    def __init__(self, ws_url):
        self.ws = websocket.create_connection(ws_url, timeout=10, suppress_origin=True)
        self.ws.settimeout(10)
        self.next_id = 0

    def _handle_event(self, msg):
        m = msg.get("method")
        p = msg.get("params", {})
        if m == "Runtime.exceptionThrown":
            d = p.get("exceptionDetails", {})
            txt = d.get("text") or ""
            ex = (d.get("exception") or {}).get("description", "")
            if len(report["js_exceptions"]) < 30:
                report["js_exceptions"].append((txt + " " + ex)[:400])
                log("JS EXCEPTION: %s" % (txt + " " + ex)[:200])
        elif m == "Runtime.consoleAPICalled":
            t = p.get("type")
            if t in ("error", "warning"):
                args = " ".join(str(a.get("value") or a.get("description") or "") for a in p.get("args", []))
                if len(report["console_errors"]) < 60:
                    report["console_errors"].append("[%s] %s" % (t, args[:300]))
        elif m == "Network.loadingFailed":
            if not p.get("canceled"):
                err = p.get("errorText", "")
                if len(report["network_failures"]) < 40:
                    report["network_failures"].append("%s (%s)" % (err, p.get("type")))

    def call(self, method, params=None, timeout=12):
        self.next_id += 1
        mid = self.next_id
        self.ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
        deadline = time.time() + timeout
        while time.time() < deadline:
            self.ws.settimeout(max(0.5, deadline - time.time()))
            try:
                raw = self.ws.recv()
                if not raw:
                    break
                msg = json.loads(raw)
            except Exception:
                break
            if msg.get("id") == mid:
                self._handle_event_safe_drain()
                return msg.get("result", msg)
            else:
                self._handle_event(msg)
        return {}

    def _handle_event_safe_drain(self):
        self.ws.settimeout(0.05)
        try:
            while True:
                raw = self.ws.recv()
                if not raw:
                    break
                self._handle_event(json.loads(raw))
        except Exception:
            pass
        finally:
            self.ws.settimeout(10)

    def js(self, expr):
        r = self.call("Runtime.evaluate", {"expression": expr, "returnByValue": True})
        try:
            if "exceptionDetails" in r:
                return {"__js_error__": str(r["exceptionDetails"])[:300]}
            return r.get("result", {}).get("value")
        except Exception:
            return {"__error__": str(r)[:300]}


def find_webview_socket():
    out = adb("shell", "cat /proc/net/unix", timeout=10)
    socks = []
    for line in out.splitlines():
        if "webview_devtools_remote_" in line:
            name = line.split()[-1].lstrip("@")
            if name not in socks:
                socks.append(name)
    return socks


def connect_cdp(max_wait=45):
    deadline = time.time() + max_wait
    attempt = 0
    while time.time() < deadline:
        attempt += 1
        socks = find_webview_socket()
        for s in socks:
            try:
                adb("forward", "tcp:9222", "localabstract:" + s, timeout=8)
                targets = json.loads(urllib.request.urlopen("http://127.0.0.1:9222/json", timeout=4).read().decode())
                pages = [t for t in targets if t.get("type") == "page" and t.get("webSocketDebuggerUrl")]
                if pages:
                    prefer = next((p for p in pages if "appassets.androidplatform.net" in p.get("url", "")), pages[0])
                    c = CDP(prefer["webSocketDebuggerUrl"])
                    c.call("Runtime.enable")
                    c.call("Page.enable")
                    c.call("Network.enable")
                    log("CDP connected to %s (url=%s)" % (s, prefer.get("url")))
                    return c
            except Exception as e:
                if attempt % 5 == 1:
                    log("cdp retry (sock=%s): %s" % (s, str(e)[:120]))
        time.sleep(2)
    return None


SNAP_JS = r"""(function(){
  var r={url:location.href, theme:document.documentElement.getAttribute('data-theme'), cls:document.documentElement.className, hasBridge:typeof AndroidBridge!=='undefined'};
  var sc=document.querySelector('.screen.active'); r.screen=sc?sc.id:'';
  r.stationCount=document.querySelectorAll('#stationList .station').length;
  r.detailVisible=!!(document.getElementById('detailView') && document.getElementById('detailView').style.display!=='none');
  r.historyVisible=!!(document.getElementById('historyView') && document.getElementById('historyView').style.display==='block');
  r.natCount=document.querySelectorAll('.nat-card').length;
  r.bodyText=document.body?document.body.innerText.replace(/\s+/g,' ').slice(0,420):'';
  return JSON.stringify(r);
})()"""


def snapshot(name, c, extra_sleep=0):
    if extra_sleep:
        time.sleep(extra_sleep)
    screencap(name)
    st = None
    if c is not None:
        st = c.js(SNAP_JS)
        if isinstance(st, str):
            try:
                st = json.loads(st)
            except Exception:
                pass
    resumed = shell("dumpsys activity activities | grep -E 'ResumedActivity|mResumedActivity' | head -2").strip()
    entry = {"name": name, "time": time.strftime("%H:%M:%S"), "state": st, "resumed": resumed[:300]}
    report["steps"].append(entry)
    save_report()
    log("SNAP %s state=%s" % (name, json.dumps(st, ensure_ascii=False)[:500] if st is not None else "N/A"))
    return st


# ---- preflight API reachability from runner ----
for label, url in [
    ("qqsuu", "https://api.qqsuu.cn/api/dm-oilprice?prov=%E6%B9%96%E5%8D%97"),
    ("xxapi", "https://v2.xxapi.cn/api/oilPrice?prov=%E6%B9%96%E5%8D%97"),
    ("photon", "https://photon.komoot.io/api/?q=%E5%8A%A0%E6%B2%B9%E7%AB%99&lat=28.22821&lon=112.93881&limit=10&osm_tag=amenity%3Afuel"),
]:
    t0 = time.time()
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=12) as r:
            r.read(200)
            report["apis_from_runner"] = report.get("apis_from_runner", {})
            report["apis_from_runner"][label] = {"status": r.status, "ms": int((time.time() - t0) * 1000)}
    except Exception as e:
        report.setdefault("apis_from_runner", {})[label] = {"error": str(e)[:120]}
log("API reachability: %s" % json.dumps(report.get("apis_from_runner"), ensure_ascii=False))

# ---- wait boot ----
adb("wait-for-device", timeout=60)
deadline = time.time() + 120
while time.time() < deadline:
    if shell("getprop sys.boot_completed", timeout=8).strip() == "1":
        break
    time.sleep(2)
time.sleep(8)
shell("input keyevent KEYCODE_WAKEUP")
shell("wm dismiss-keyguard")
shell("settings put secure location_mode 3")
run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])

report["device"] = {
    "model": shell("getprop ro.product.model").strip(),
    "android": shell("getprop ro.build.version.release").strip(),
    "sdk": shell("getprop ro.build.version.sdk").strip(),
}
for wpkg in ("com.google.android.webview", "com.android.webview", "com.android.chrome"):
    out = shell("dumpsys package %s | grep -m1 versionName" % wpkg)
    if "versionName" in out:
        report["device"]["webview_" + wpkg] = out.strip()
save_report()
log("device info: %s" % json.dumps(report["device"], ensure_ascii=False))

# ---- install ----
apk_path = sys.argv[1] if len(sys.argv) > 1 else "app-under-test.apk"
inst = adb("install", "-r", "-t", apk_path, timeout=120)
report["install"] = inst.strip()
save_report()
log("install: %s" % inst.strip())

if "Success" in inst:
    shell("pm grant %s android.permission.ACCESS_FINE_LOCATION" % PKG)
    shell("pm grant %s android.permission.ACCESS_COARSE_LOCATION" % PKG)
    shell("am force-stop %s" % PKG)
    adb("logcat", "-c")
    try:
        t0 = time.time()
        out = adb("shell", "am start -W -n " + ACT, timeout=30)
        report["am_start"] = out
        log("am start -W: %s" % " | ".join(l.strip() for l in out.splitlines() if l.strip() and not l.startswith("Starting")))

        time.sleep(2)
        screencap("00_launch_t2s")

        c = connect_cdp(max_wait=45)
        report["cdp_connected"] = c is not None
        save_report()
        if c is not None:
            # wait for page JS bootstrap
            boot_dl = time.time() + 25
            while time.time() < boot_dl:
                ok = c.js("typeof showScreen === 'function'")
                if ok is True:
                    break
                time.sleep(1.5)
            snapshot("01_home_dark", c)
            # light theme
            c.js("var b=document.getElementById('themeBtn'); if(b) b.click(); 'ok'")
            snapshot("02_home_light", c, extra_sleep=3)
            # dark again
            c.js("var b=document.getElementById('themeBtn'); if(b) b.click(); 'ok'")
            snapshot("03_home_dark_again", c, extra_sleep=2.5)

            # nearby tab
            run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])
            c.js("var b=document.querySelector('[data-tab=\"nearby\"]'); if(b) b.click(); 'ok'")
            snapshot("04_nearby_8s", c, extra_sleep=8)
            run([ADB, "emu", "geo", "fix", "112.93881", "28.22821"])
            snapshot("05_nearby_16s", c, extra_sleep=8)

            # national tab
            c.js("var b=document.querySelector('[data-tab=\"search\"]'); if(b) b.click(); 'ok'")
            snapshot("06_national", c, extra_sleep=6)

            # settings tab
            c.js("var b=document.querySelector('[data-tab=\"settings\"]'); if(b) b.click(); 'ok'")
            snapshot("07_settings", c, extra_sleep=3)

            # Android back key
            adb("shell", "input keyevent KEYCODE_BACK")
            snapshot("08_after_back", c, extra_sleep=2.5)

            # home -> history
            c.js("var b=document.querySelector('[data-tab=\"home\"]'); if(b) b.click(); 'ok'")
            time.sleep(2)
            clicked_hist = c.js(
                "(function(){var all=document.querySelectorAll('button,div,span,a');"
                "for(var i=0;i<all.length;i++){var e=all[i]; if(e.children.length===0 && e.textContent.trim()==='历史走势'){e.click(); return true;}}"
                "return false;})()"
            )
            report["clicked_history"] = clicked_hist
            snapshot("09_history", c, extra_sleep=4)
            adb("shell", "input keyevent KEYCODE_BACK")
            snapshot("10_after_history_back", c, extra_sleep=2)
        else:
            log("CDP not connected; capturing 12s and 20s screenshots for native fallback check")
            snapshot("01_no_cdp_t12s", None, extra_sleep=10)
            snapshot("02_no_cdp_t20s", None, extra_sleep=8)
    finally:
        logcat = adb("logcat", "-d", "-v", "threadtime", timeout=30)
        open(os.path.join(OUT, "logcat.txt"), "w", encoding="utf-8").write(logcat)
        report["anr_log_lines"] = [l for l in logcat.splitlines() if re.search(r"ANR in|ANR triggered|Input dispatching timed out", l, re.I)][:30]
        report["fatal_log_lines"] = [l for l in logcat.splitlines() if "FATAL EXCEPTION" in l][:20]
        report["app_log_lines"] = [l for l in logcat.splitlines() if "OilPrice" in l][:80]
        anr_db = shell("dumpsys dropbox data_app_anr --print", timeout=20)
        crash_db = shell("dumpsys dropbox data_app_crash --print", timeout=20)
        open(os.path.join(OUT, "dropbox_anr.txt"), "w", encoding="utf-8").write(anr_db)
        open(os.path.join(OUT, "dropbox_crash.txt"), "w", encoding="utf-8").write(crash_db)
        report["app_anr_in_dropbox"] = (PKG in anr_db)
        report["app_crash_in_dropbox"] = (PKG in crash_db)
        save_report()

log("TEST_SCRIPT_FINISHED anr_log=%d fatal_log=%d js_exc=%d" % (
    len(report["anr_log_lines"]), len(report["fatal_log_lines"]), len(report["js_exceptions"])))
