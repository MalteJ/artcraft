#!/usr/bin/env python3
"""Check a built .app for macOS 10.15 (Intel): architecture, minimum version, linked libraries, and
imported system functions that need macOS 11 or newer according to the SDK headers.
Usage: audit.py path/to/App.app
Fails on a wrong architecture or version and on frameworks Catalina does not have. Functions are only
listed, because an app may check the system version before it calls them. Objective-C methods are looked
up at run time and are not covered."""
import os, re, subprocess, sys

def run(*a): return subprocess.run(a, capture_output=True, text=True, errors="replace").stdout

SDK = os.environ.get("SDKROOT") or run("xcrun", "--sdk", "macosx", "--show-sdk-path").strip()
FIRST = 11
# Frameworks that came after 10.15: linking one (not weakly) keeps the app from starting.
NEW_FRAMEWORKS = set("""Accessibility AdServices AppTrackingTransparency AVFAudio AVRouting BackgroundAssets Charts
Cinematic CollaborationKit CoreHaptics CryptoTokenKitUI DataDetection DeveloperToolsSupport ExtensionFoundation ExtensionKit
GroupActivities KernelManagement LocalAuthenticationEmbeddedUI MLCompute MetalFX MetalPerformanceShadersGraph
MetricKit OSLog ParavirtualizedGraphics PassKit PHASE ReplayKit ScreenCaptureKit ScreenTime SensitiveContentAnalysis
ServiceManagementUI SharedWithYou ShazamKit SoundAnalysisUI Symbols ThreadNetwork UniformTypeIdentifiers UserNotificationsUI
Virtualization WidgetKit _AppIntents_SwiftUI""".split()) - {"OSLog", "MetricKit"}
# Missing on 10.15 although Apple's headers say 10.15.
KNOWN = {"CGPreflightScreenCaptureAccess": 11, "CGRequestScreenCaptureAccess": 11}

app = sys.argv[1]
bad, imports = [], {}
macos = os.path.join(app, "Contents/MacOS")
minimum = run("plutil", "-extract", "LSMinimumSystemVersion", "raw", "-o", "-", os.path.join(app, "Contents/Info.plist")).strip()
print("Info.plist minimum:", minimum)
if minimum != "10.15": bad.append("Info.plist minimum")
for f in sorted(os.listdir(macos)):
    p = os.path.join(macos, f)
    arch = run("lipo", "-archs", p).strip()
    minos = re.findall(r"(?:minos|version) (\d+\.\d+)\n\s+sdk", run("otool", "-l", p))
    print(f"{f}: arch={arch} minos={minos}")
    if arch != "x86_64" or minos != ["10.15"]: bad.append(f"{f}: architecture or minimum version")
    for line in run("otool", "-L", p).splitlines()[1:]:
        lib = line.strip().split(" (")[0]
        name = os.path.basename(lib)
        if not lib.startswith(("/usr/lib/", "/System/Library/")): bad.append(f"{f}: not a system library: {lib}")
        if ".framework/" in lib and name in NEW_FRAMEWORKS and " weak" not in line: bad.append(f"{f}: Catalina has no {name}")
    for line in run("nm", "-m", "-u", p).splitlines():
        m = re.search(r"external (?:\[.*?\] )?_?(\S+) \(from (.*?)\)$", line)
        if m and " weak " not in line: imports.setdefault(m.group(1), set()).add((f, m.group(2)))
print(len(imports), "imported symbols")

# The version that introduced a declaration is the first macOS number in its availability attribute.
attr = re.compile(r"\b\w*(?:AVAILABLE|DEPRECATED)\w*\s*\((?:[^;{}]{0,300}?\bmacosx?\s*\(\s*|\s*(?:__MAC_)?)(\d+)[._,)]")
func = re.compile(r"\b([A-Za-z_]\w+)\s*\([^;{}]*\)$")   # name(arguments) right before the attribute
const = re.compile(r"\b([A-Za-z_]\w+)(?:\s*\[\s*\])?$")   # or a constant
klass = re.compile(r"[\s)]*(?:\w+\s+)*@interface\s+(\w+)")
hits = {n: (v, "built-in list") for n, v in KNOWN.items() if n in imports}
for root in ("System/Library/Frameworks", "usr/include"):
    for d, _, files in os.walk(os.path.join(SDK, root)):
        for h in files:
            if not h.endswith(".h"): continue
            text = open(os.path.join(d, h), errors="replace").read()
            if "AVAILABLE" not in text: continue
            text = re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S)
            seen = -1
            for m in attr.finditer(text):
                start = max(text.rfind(c, 0, m.start()) for c in ";{}") + 1
                if start == seen: continue   # only the first attribute of a declaration
                seen = start
                if int(m.group(1)) < FIRST or re.match(r"\w*UNAVAILABLE", m.group(0)): continue
                k = klass.match(text, m.end())
                before = text[max(start, m.start() - 1500):m.start()].rstrip()
                f = func.search(before) or const.search(before)
                n = "OBJC_CLASS_$_" + k.group(1) if k else f.group(1) if f else None
                # Short C library names (read, close, ...) collide with method names in other headers.
                if n in imports and not (root.startswith("System") and all(l == "libSystem" for _, l in imports[n])):
                    hits.setdefault(n, (int(m.group(1)), h))
for n, (v, h) in sorted(hits.items()):
    print(f"  REVIEW {n}: macOS {v}+ ({h}), used by {', '.join(sorted(b for b, _ in imports[n]))}")
for b in bad: print("  FAILED", b)
print("RESULT:", "failed" if bad else "ok", "-", len(hits), "functions to review")
sys.exit(bool(bad))
