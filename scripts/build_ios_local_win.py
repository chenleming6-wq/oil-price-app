# -*- coding: utf-8 -*-
"""Local Windows cross-build of OilPriceApp (pure SwiftUI) using local Swift 5.10 + iOS 16.4 SDK + ld64.lld."""
import os, sys, glob, json, struct, subprocess, time, shutil, zipfile, plistlib

REPO = r"C:\Users\Administrator\WorkBuddy\2027-01-01-19-08-31\oil-price-app"
WORK = r"C:\Users\Administrator\WorkBuddy\2026-12-22-12-32-47"
BUILD = os.path.join(WORK, "_oil_local_build")
STAGE = os.path.join(BUILD, "pkg")
APP_NAME = "OilPriceApp"
BUNDLE_ID = "com.example.oilprice"
VERSION = sys.argv[1] if len(sys.argv) > 1 else "1.3.1"
BUILD_NUM = sys.argv[2] if len(sys.argv) > 2 else "226"
MIN_IOS = "14.0"

TC = r"C:\swiftwin\LocalApp\Programs\Swift\Toolchains\5.10.1+Asserts\usr"
SDK = r"C:\ios_sdk\iPhoneOS16.4.sdk"
WC = r"C:\Users\Administrator\WorkBuddy\2026-12-20-10-59-51\work_clone"
EXT_DIR = os.path.join(WC, "widgetkit_ext")
LLD = os.path.join(WC, "lld_pkg", "bin", "ld64.lld.exe")
MC = r"C:\swiftmc_oil"

os.makedirs(MC, exist_ok=True)
OBJ_DIR = os.path.join(MC, "oil_objs_v1")
os.makedirs(OBJ_DIR, exist_ok=True)
if os.path.exists(BUILD):
    shutil.rmtree(BUILD)
os.makedirs(BUILD, exist_ok=True)

sys.path.insert(0, WC)
sys.path.insert(0, os.path.join(WC, "pydeps"))
sys.path.insert(0, EXT_DIR)
import clone_tools as ct
import link_widgetkit as lw

env = os.environ.copy()
env["PATH"] = os.path.join(TC, "bin") + os.pathsep + r"C://swiftwin" + os.pathsep + env.get("PATH", "")

t0 = time.time()
import hashlib
srcs = sorted(glob.glob(os.path.join(REPO, "ios", "*.swift")))
h = hashlib.sha256()
for sp in srcs:
    h.update(open(sp, "rb").read())
h.update(b"flags-v3")
src_hash = h.hexdigest()
hash_file = os.path.join(OBJ_DIR, "src_hash.txt")
objs = []
objmap = {}
for sp in srcs:
    o = os.path.join(OBJ_DIR, os.path.splitext(os.path.basename(sp))[0] + ".o")
    objs.append(o)
    objmap[sp] = {"object": o}

old_hash = open(hash_file).read().strip() if os.path.exists(hash_file) else ""
if old_hash == src_hash and all(os.path.exists(o) for o in objs):
    print(f"[1/5] Source unchanged, reusing cached .o files ({len(objs)} files)", flush=True)
else:
    print(f"[1/5] Compiling {len(srcs)} Swift files...", flush=True)
    map_path = os.path.join(OBJ_DIR, "output_map.json")
    json.dump(objmap, open(map_path, "w", encoding="utf-8"), indent=2)
    resdir = os.path.join(TC, "lib", "clang", "16.0.0")
    cmd = [
        os.path.join(TC, "bin", "swiftc.exe"),
        "-target", f"arm64-apple-ios{MIN_IOS}",
        "-sdk", SDK,
        "-resource-dir", os.path.join(TC, "lib", "swift"),
        "-parse-as-library",
        "-swift-version", "5",
        "-module-name", APP_NAME,
        "-O", "-num-threads", "4",
        "-module-cache-path", MC,
        "-I", r"C://swift_prebuilt",
        "-Xcc", "-resource-dir", "-Xcc", resdir,
        "-Xcc", "-isystem", "-Xcc", os.path.join(resdir, "include"),
        "-c",
    ] + srcs + ["-output-file-map", map_path]
    p = subprocess.run(cmd, env=env, capture_output=True, text=True)
    if p.stdout:
        print(p.stdout[:3000], flush=True)
    if p.returncode != 0:
        print("SWIFTC FAILED stderr://n" + p.stderr[-12000:], flush=True)
        sys.exit(1)
    open(hash_file, "w").write(src_hash)
    print(f"  swiftc OK in {time.time()-t0:.1f}s", flush=True)
resdir = os.path.join(TC, "lib", "clang", "16.0.0")

# Collect undefined force-load symbols and generate C stubs + __isPlatformVersionAtLeast
all_unds = set()
all_defs = set()
for o in objs:
    d, u = lw.obj_defs_unds(o)
    all_defs |= d
    all_unds |= u
print("  has _main:", "_main" in all_defs, "undef count:", len(all_unds - all_defs), flush=True)

stub_lines = [
    "#import <Foundation/Foundation.h>",
    "int __isPlatformVersionAtLeast(int platform, int major, int minor, int patch) {",
    "    NSOperatingSystemVersion v = [[NSProcessInfo processInfo] operatingSystemVersion];",
    "    if (platform != 2) return 0;",
    "    if ((int)v.majorVersion != major) return (int)v.majorVersion > major;",
    "    if ((int)v.minorVersion != minor) return (int)v.minorVersion > minor;",
    "    return (int)v.patchVersion >= patch;",
    "}",
]
for s in sorted(all_unds - all_defs):
    if s.startswith("__swift_FORCE_LOAD_$_"):
        cname = s[1:]
        stub_lines.append(f"void *{cname} = 0;")
stub_m = os.path.join(BUILD, "link_stubs.m")
stub_o = os.path.join(BUILD, "link_stubs.o")
open(stub_m, "w", encoding="utf-8", newline="\n").write("\n".join(stub_lines) + "\n")
p = subprocess.run([
    os.path.join(TC, "bin", "clang.exe"), "-target", f"arm64-apple-ios{MIN_IOS}",
    "-isysroot", SDK, "-resource-dir", resdir, "-O2", "-fobjc-arc", "-c", stub_m, "-o", stub_o
], env=env, capture_output=True, text=True)
if p.returncode != 0:
    print("stub clang failed:\n" + p.stderr, flush=True)
    sys.exit(1)
objs.append(stub_o)


import re, yaml

def load_db_cached():
    import yaml as _yaml
    cache_p = os.path.join(MC, "tbd_db_cache_v3.json")
    if os.path.exists(cache_p):
        raw = json.load(open(cache_p, "r", encoding="utf-8"))
        db = {k: {"exports": set(v["direct"]), "direct": set(v["direct"]), "reexports": v["reexports"]} for k, v in raw.items()}
    else:
        import re as _re
        patterns = [
            os.path.join(SDK, "System", "Library", "Frameworks", "*.framework", "*.tbd"),
            os.path.join(SDK, "System", "Library", "PrivateFrameworks", "*.framework", "*.tbd"),
            os.path.join(SDK, "usr", "lib", "*.tbd"),
            os.path.join(SDK, "usr", "lib", "swift", "libswift*.tbd"),
        ]
        files = set()
        for pat in patterns:
            files.update(glob.glob(pat))
        db = {}
        hide_re = _re.compile(r"^\$ld\$hide\$[^$]+\$(.+)$")
        def norm_sym(sym):
            m = hide_re.match(sym)
            return m.group(1) if m else sym
        for fp in sorted(files):
            try:
                txt = open(fp, encoding="utf-8").read().replace("!tapi-tbd", "")
                docs = list(_yaml.safe_load_all(txt))
            except Exception:
                continue
            for doc in docs:
                if not isinstance(doc, dict):
                    continue
                iname = doc.get("install-name")
                if not iname:
                    continue
                ent = db.setdefault(iname, {"exports": set(), "direct": set(), "reexports": []})
                for exp in doc.get("exports", []) or []:
                    if not isinstance(exp, dict):
                        continue
                    tg = exp.get("targets") or exp.get("archs") or []
                    if any("arm64" in str(t) for t in tg) or not tg:
                        for sym in exp.get("symbols", []) or []:
                            ent["direct"].add(norm_sym(sym))
                        for sym in exp.get("weak-symbols", []) or []:
                            ent["direct"].add(norm_sym(sym))
                        for c in exp.get("objc-classes", []) or []:
                            if isinstance(c, str):
                                ent["direct"].add("_OBJC_CLASS_$_" + c)
                                ent["direct"].add("_OBJC_METACLASS_$_" + c)
                        for c in exp.get("objc-eh-types", []) or []:
                            if isinstance(c, str):
                                ent["direct"].add("_OBJC_EHTYPE_$_" + c)
                        for c in exp.get("objc-ivars", []) or []:
                            if isinstance(c, str):
                                ent["direct"].add("_OBJC_IVAR_$_" + c)
                for libblk in doc.get("reexported-libraries", []) or []:
                    if isinstance(libblk, dict):
                        tg = libblk.get("targets") or []
                        if any("arm64" in str(t) for t in tg) or not tg:
                            for rn in libblk.get("libraries") or []:
                                if isinstance(rn, str) and rn not in ent["reexports"]:
                                    ent["reexports"].append(rn)
                for rexblk in doc.get("reexports", []) or []:
                    if isinstance(rexblk, dict):
                        tg = rexblk.get("targets") or []
                        if any("arm64" in str(t) for t in tg) or not tg:
                            for sym in rexblk.get("symbols") or []:
                                ent["direct"].add(norm_sym(sym))
                for legacy in doc.get("re-exports", []) or []:
                    if isinstance(legacy, str) and legacy not in ent["reexports"]:
                        ent["reexports"].append(legacy)
        json.dump({k: {"direct": sorted(v["direct"]), "reexports": v["reexports"]} for k, v in db.items()},
                  open(cache_p, "w", encoding="utf-8"))
    memo = {}
    def full_exports(iname, stack=()):
        if iname in memo: return memo[iname]
        if iname in stack or iname not in db: return set()
        res = set(db[iname]["direct"])
        for r in db[iname]["reexports"]:
            res |= full_exports(r, stack + (iname,))
        memo[iname] = res
        return res
    return db, full_exports

db, full_exports = load_db_cached()
all_defs2, all_unds2 = set(), set()
for o in objs:
    d, u = lw.obj_defs_unds(o)
    all_defs2 |= d
    all_unds2 |= u
need = sorted(all_unds2 - all_defs2 - {"__mh_execute_header", "___dso_handle"})
print(f"  loaded {len(db)} tbd libs, need {len(need)} symbols", flush=True)

preferred = [
    "/System/Library/Frameworks/SwiftUI.framework/SwiftUI",
    "/usr/lib/swift/libswiftSwiftUI.dylib",
    "/System/Library/Frameworks/UIKit.framework/UIKit",
    "/usr/lib/swift/libswiftUIKit.dylib",
    "/System/Library/Frameworks/MapKit.framework/MapKit",
    "/System/Library/Frameworks/CoreLocation.framework/CoreLocation",
    "/System/Library/Frameworks/Combine.framework/Combine",
    "/usr/lib/swift/libswiftCombine.dylib",
    "/System/Library/Frameworks/Foundation.framework/Foundation",
    "/usr/lib/swift/libswiftFoundation.dylib",
    "/usr/lib/swift/libswiftCore.dylib",
    "/usr/lib/swift/libswiftDispatch.dylib",
    "/usr/lib/swift/libswift_Concurrency.dylib",
    "/usr/lib/swift/libswift_StringProcessing.dylib",
    "/usr/lib/swift/libswift_RegexParser.dylib",
    "/usr/lib/swift/libswiftObjectiveC.dylib",
    "/usr/lib/swift/libswiftCoreGraphics.dylib",
    "/usr/lib/swift/libswiftCoreFoundation.dylib",
    "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
    "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation",
    "/usr/lib/libobjc.A.dylib",
    "/usr/lib/libSystem.B.dylib",
]
nonpriv_direct = sorted(lib for lib in db if "/PrivateFrameworks/" not in lib)

by_lib = {}
unres = []
for s in need:
    chosen = None
    for lib in preferred:
        if lib in db and s in db[lib]["direct"]:
            chosen = lib
            break
    if chosen is None:
        cands = [lib for lib in nonpriv_direct if s in db[lib]["direct"]]
        if cands:
            cands.sort(key=lambda l: (0 if "/usr/lib/swift/" in l else 1, len(l)))
            chosen = cands[0]
    if chosen is None:
        cands = [lib for lib in preferred if s in full_exports(lib)] + \
                [lib for lib in nonpriv_direct if lib not in preferred and s in full_exports(lib)]
        if cands:
            chosen = cands[0]
    if chosen is None:
        unres.append(s)
        continue
    by_lib.setdefault(chosen, []).append(s)

if unres:
    print(f"UNRESOLVED {len(unres)} symbols: {unres[:50]}", flush=True)
    sys.exit(1)

sys_lib = "/usr/lib/libSystem.B.dylib"
by_lib.setdefault(sys_lib, [])
for extra in ("_dyld_stub_binder", "dyld_stub_binder"):
    if extra not in by_lib[sys_lib]:
        by_lib[sys_lib].append(extra)

tbd_dir = os.path.join(BUILD, "tbd")
os.makedirs(tbd_dir, exist_ok=True)
tbd_paths = []
q = lambda x: "'" + x.replace("'", "''") + "'"
for lib in sorted(by_lib.keys()):
    keep = sorted(set(by_lib[lib]))
    fn = lib.replace("/", "_").strip("_") + ".tbd"
    op = os.path.join(tbd_dir, fn)
    lines = [
        "--- !tapi-tbd", "tbd-version: 4", "targets: [ arm64-ios ]",
        f"install-name: '{lib}'", "current-version: 1", "compatibility-version: 1",
        "exports:", "  - targets: [ arm64-ios ]",
        "    symbols: [" + ", ".join(q(x) for x in keep) + "]", "...",
    ]
    open(op, "wb").write(("\n".join(lines) + "\n").encode("utf-8"))
    tbd_paths.append(op)

raw_bin = os.path.join(BUILD, "raw_bin")
clean_bin = os.path.join(BUILD, "clean_bin")
lld_cmd = [
    LLD, "-arch", "arm64", "-platform_version", "ios", MIN_IOS, "16.4",
    "-pagezero_size", "0x100000000", "-e", "_main", "-u", "_main",
    "-syslibroot", SDK,
    "-L", os.path.join(SDK, "usr", "lib", "swift"),
    "-L", os.path.join(SDK, "usr", "lib"),
    "-F", os.path.join(SDK, "System", "Library", "Frameworks"),
    "-rpath", "/usr/lib/swift",
    "-rpath", "@executable_path/Frameworks",
    "-rpath", "@executable_path/../../Frameworks",
    "-o", raw_bin,
] + objs + tbd_paths
p = subprocess.run(lld_cmd, capture_output=True, text=True)
if p.returncode != 0:
    print("LLD FAILED:\n" + p.stderr[-12000:], flush=True)
    sys.exit(1)
ct.clean_main_executable(raw_bin, clean_bin)
print(f"  linked OK: {os.path.getsize(clean_bin)} bytes, {time.time()-t0:.1f}s total", flush=True)

print("[3/5] Staging Payload bundle & icons...", flush=True)
app_dir = os.path.join(STAGE, "Payload", APP_NAME + ".app")
os.makedirs(app_dir, exist_ok=True)
info = {
    "CFBundleDevelopmentRegion": "zh_CN",
    "CFBundleDisplayName": "油价查询",
    "CFBundleExecutable": APP_NAME,
    "CFBundleIdentifier": BUNDLE_ID,
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": APP_NAME,
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": VERSION,
    "CFBundleVersion": BUILD_NUM,
    "CFBundleSupportedPlatforms": ["iPhoneOS"],
    "LSRequiresIPhoneOS": True,
    "MinimumOSVersion": MIN_IOS,
    "UIDeviceFamily": [1, 2],
    "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
    "UILaunchScreen": {},
    "UIStatusBarStyle": "UIStatusBarStyleDefault",
    "UIViewControllerBasedStatusBarAppearance": True,
    "NSLocationWhenInUseUsageDescription": "用于查找您附近的加油站并计算距离",
    "LSApplicationQueriesSchemes": ["iosamap", "amapuri"],
    "UIRequiredDeviceCapabilities": ["arm64"],
    "CFBundleIcons": {
        "CFBundlePrimaryIcon": {
            "CFBundleIconName": "AppIcon",
            "CFBundleIconFiles": ["AppIcon60x60"],
        }
    },
    "CFBundleIcons~ipad": {
        "CFBundlePrimaryIcon": {
            "CFBundleIconName": "AppIcon",
            "CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76"],
        }
    },
}
info_bytes = plistlib.dumps(info, fmt=plistlib.FMT_XML, sort_keys=False)
open(os.path.join(app_dir, "Info.plist"), "wb").write(info_bytes)
open(os.path.join(app_dir, "PkgInfo"), "wb").write(b"APPL????")

icon_dir = os.path.join(REPO, "ios", "Assets.xcassets", "AppIcon.appiconset")
shutil.copy2(os.path.join(icon_dir, "icon-60@2x.png"), os.path.join(app_dir, "AppIcon60x60@2x.png"))
shutil.copy2(os.path.join(icon_dir, "icon-60@3x.png"), os.path.join(app_dir, "AppIcon60x60@3x.png"))
shutil.copy2(os.path.join(icon_dir, "icon-76@2x.png"), os.path.join(app_dir, "AppIcon76x76@2x~ipad.png"))

print("[4/5] Signing main executable (ad-hoc) & embedding dylibs...", flush=True)
ent_xml = plistlib.dumps({
    "application-identifier": BUNDLE_ID,
    "get-task-allow": False,
}, fmt=plistlib.FMT_XML, sort_keys=False).decode()
ct.sign_main_executable(clean_bin, os.path.join(app_dir, APP_NAME), BUNDLE_ID, info_bytes,
                        entitlements_xml=ent_xml, exec_seg_flags=1)
assert ct.verify_signature(os.path.join(app_dir, APP_NAME))
vm = ct.verify_standard_vm_layout(os.path.join(app_dir, APP_NAME))

# Inspect LC_LOAD_DYLIB deps
b = open(os.path.join(app_dir, APP_NAME), "rb").read()
ncmds = struct.unpack_from("<I", b, 16)[0]; off = 32
deps = []
for _ in range(ncmds):
    cm, cs = struct.unpack_from("<II", b, off)
    if cm in (0xc, 0x80000018, 0x18):
        no = struct.unpack_from("<I", b, off+8)[0]
        deps.append(b[off+no:off+cs].split(b"\x00")[0].decode())
    off += cs
print("  linked dylibs:", deps, flush=True)

gh_ipa = os.path.join(WORK, "_ios_131_extract", "OilPriceApp.ipa")
with zipfile.ZipFile(gh_ipa) as z:
    for dep in deps:
        if dep.startswith("@rpath/"):
            fn = dep.split("/")[-1]
            arc = "Payload/OilPriceApp.app/Frameworks/" + fn
            if arc in z.namelist():
                fw_dir = os.path.join(app_dir, "Frameworks")
                os.makedirs(fw_dir, exist_ok=True)
                tmp_d = os.path.join(BUILD, "raw_" + fn)
                open(tmp_d, "wb").write(z.read(arc))
                ct.clean_main_executable(tmp_d, os.path.join(fw_dir, fn))
                ct.sign_main_executable(os.path.join(fw_dir, fn), os.path.join(fw_dir, fn + ".s"), BUNDLE_ID + "." + fn, info_bytes)
                # dylib signing with exec_seg_flags=1 is main-only; re-do with flags=0:
                ct.clean_main_executable(tmp_d, os.path.join(fw_dir, fn))
                # clean removes code signature; use clean temp first then sign
                tmp_clean = os.path.join(BUILD, "clean_" + fn)
                ct.clean_main_executable(tmp_d, tmp_clean)
                ct.sign_main_executable(tmp_clean, os.path.join(fw_dir, fn), BUNDLE_ID + "." + fn, b"", entitlements_xml=None, exec_seg_flags=0)
                for junk in [os.path.join(fw_dir, fn + ".s"), tmp_d, tmp_clean]:
                    if os.path.exists(junk): os.remove(junk)
                print("  bundled & adhoc-signed", fn, flush=True)
            else:
                print("  WARNING rpath dep not in github IPA:", dep, flush=True)

print("[5/5] Packaging IPA...", flush=True)
dst = os.path.join(WORK, "output", "OilPriceApp.ipa")
shutil.copy2(dst, os.path.join(WORK, "output", "OilPriceApp-1.3.1-github-unsigned.ipa")) if not os.path.exists(os.path.join(WORK, "output", "OilPriceApp-1.3.1-github-unsigned.ipa")) else None
tmp_zip = os.path.join(WORK, "output", "OilPriceApp-local-tmp.zip")
with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(os.path.join(STAGE, "Payload")):
        for f in sorted(files):
            full = os.path.join(root, f)
            arc = os.path.relpath(full, STAGE).replace(os.sep, "/")
            z.write(full, arc)
shutil.move(tmp_zip, dst)
print("SAVED LOCAL IPA:", dst, os.path.getsize(dst), "bytes, total time %.1fs" % (time.time()-t0), flush=True)
