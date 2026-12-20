#!/usr/bin/env python3
"""Require an observed failure in the intended test, never just a nonzero exit."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[1]
# Name, source, original, replacement, test identifier, expected diagnostic.
SWIFT = [
    ("proof", "Wire", "hash.first == UInt8(value >> 16)", "code.utf8.count == 6",
     "ProtocolTests/testPairingAndDirections", "XCTAssertThrowsError failed"),
    ("action", "Wire", "Wire.number(2, action.rawValue)", "Wire.number(2, 1)",
     "ProtocolTests/testDirectionalHoldAndMediaKeys", "520408131002"),
    ("length", "Wire", "1...1_048_576", "1...1_048_577",
     "ProtocolTests/testStreamBoundaries", "FRAME_LIMIT"),
    ("deadZone", "Motion", "max(abs(dx), abs(dy)) < 12", "max(abs(dx), abs(dy)) < 0",
     "ContextTests/testSwipeTurnsAndStopsWithoutExtraSelection", 'XCTAssertEqual failed: ("1") is not equal to ("0")'),
    ("oldCapture", "VoiceSearch", "self.generation == token, self.state", "self.state",
     "ProtocolTests/testVoiceRetryIgnoresCancelledCapture", "STALE_AUDIO"),
    ("earlyStart", "Wire", "if let report = try message.child(40), features.contains(.keys) {",
     "if let report = try message.child(40) {", "ProtocolTests/testControlOrdering", "CONTROL_ORDER"),
]
ANDROID = [
    ("action", "Wire", "num(1, code), num(2, 3)", "num(1, code), num(2, 1)", "KEY_ACTION"),
    ("coast", "Motion", "speed < 650", "speed < 0", "COAST"),
]


def run(work, args):
    return sp.run(args, cwd=work, stdout=sp.PIPE, stderr=sp.STDOUT, text=True, timeout=240)


def swift(work, case):
    tests = [case[4]] if case else [m[4] for m in SWIFT]
    bundle = work / ((case[0] if case else "baseline") + ".xcresult")
    result = run(work, [
        "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
        "-destination", "platform=iOS Simulator,name=iPhone 17,OS=latest",
        "-parallel-testing-enabled", "NO", "-derivedDataPath", "DerivedData",
        "-resultBundlePath", bundle, "-collect-test-diagnostics", "never",
        "TVREMOTE_BUNDLE_ID=org.example.TVRemote.Mutation",
        *["-only-testing:TVRemoteTests/" + name for name in tests], "test",
    ])
    report = run(work, ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle])
    summary = json.loads(report.stdout) if report.returncode == 0 else {}
    if case is None:
        if result.returncode == 0 and summary.get("passedTests") == len(tests):
            return
    elif result.returncode == 0 and summary.get("passedTests") == 1:
        raise RuntimeError(f"{case[0]} survived")
    elif result.returncode == 65 and summary.get("failedTests") == 1:
        failures = summary.get("testFailures", [])
        if (failures and all(f["testIdentifierString"].removesuffix("()") == case[4] for f in failures)
                and any(case[5] in f["failureText"] for f in failures)):
            return
    raise RuntimeError(f"Unexpected Xcode result: {result.stdout[-1500:]} {report.stdout[:1200]}")


def android(work, case):
    result = run(work, ["./test.sh"])
    if case is None:
        if result.returncode == 0 and "PASS: key bytes" in result.stdout:
            return
    elif result.returncode == 0:
        raise RuntimeError(f"{case[0]} survived")
    elif (result.returncode == 1 and f"java.lang.AssertionError: {case[4]}\n" in result.stdout
          and "tw.yician.tvremote.Checks.main(Checks.java:" in result.stdout):
        return
    raise RuntimeError(f"Unexpected Android result: {result.stdout[-1500:]}")


def check(platform, cases):
    with tempfile.TemporaryDirectory(prefix="tvremote-mutation-") as folder:
        work = Path(folder)
        if platform is swift:
            for name in ("TVRemote", "TVRemoteTests", "TVRemoteWatch", "TVRemoteWatchTests", "Share", "QuickRemote", "TVRemote.xcodeproj"):
                shutil.copytree(ROOT / name, work / name, ignore=shutil.ignore_patterns("xcuserdata"))
            (work / "Config").mkdir()
            shutil.copy(ROOT / "Config/Signing.xcconfig", work / "Config")
            source, suffix = work / "TVRemote", ".swift"
        else:
            (work / "TVRemoteTests").mkdir()
            shutil.copy(ROOT / "TVRemoteTests/Keyboard.tsv", work / "TVRemoteTests")
            work /= "Android"
            work.mkdir()
            shutil.copy(ROOT / "Android/test.sh", work)
            for name in ("tests", "app/src"):
                shutil.copytree(ROOT / "Android" / name, work / name)
            source, suffix = work / "app/src/main/java/tw/yician/tvremote", ".java"
        for name, file, old, *_ in cases:
            if (source / (file + suffix)).read_text().count(old) != 1:
                raise RuntimeError(f"{name}: expected one mutation site in {file}")
        platform(work, None)
        print(platform.__name__, "baseline passed", flush=True)
        for case in cases:
            name, file, old, new = case[:4]
            path = source / (file + suffix)
            original = path.read_text()
            path.write_text(original.replace(old, new))
            platform(work, case)
            path.write_text(original)
            print(platform.__name__, name, "detected by", case[4], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    choice = parser.add_mutually_exclusive_group()
    choice.add_argument("--swift-only", action="store_true")
    choice.add_argument("--android-only", action="store_true")
    args = parser.parse_args()
    if not args.swift_only:
        check(android, ANDROID)
    if not args.android_only:
        check(swift, SWIFT)
