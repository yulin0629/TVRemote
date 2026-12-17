#!/usr/bin/env python3
"""Run the iPhone switching contract without touching a real television."""
import argparse
import json
import hashlib
from pathlib import Path
import shutil
import subprocess as sp
import tempfile
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
FIRST = '["Samsung Click KEY_ENTER"]'
FAULTS = {
    "drop": "[]",
    "duplicate": '["Samsung Click KEY_ENTER", "Samsung Click KEY_ENTER"]',
    "wrong": '["Google 23 3"]',
}


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError(f"Update the virtual TV fixture for {old!r}")
    return text.replace(old, new)


def prepare(work):
    for folder in ["TVRemote", "TVRemoteTests", "Share", "QuickRemote"]:
        shutil.copytree(ROOT / folder, work / folder)
    (work / "Config").mkdir()
    (work / "VirtualTests").mkdir()
    for path in ["project.yml", "Config/Signing.xcconfig"]:
        shutil.copy(ROOT / path, work / path)
    shutil.copy(HERE / "Flow.swift", work / "VirtualTests")
    for path in ["lab.yml", "receivers.mjs", "package.json", "package-lock.json"]:
        shutil.copy(HERE / path, work)

    # Cut off discovery at its two entry points, in the disposable copy only.
    discovery = work / "TVRemote/Discovery.swift"
    text = discovery.read_text()
    start = text.index("        let search = NetServiceBrowser()")
    end = text.index("\n    }", start)
    text = text[:start] + '''        devices = [Television(id: "google", name: "Google Test",
                              host: "127.0.0.1", port: 6466)]''' + text[end:]
    start = text.index("        guard let address = IPv4Address(host)")
    end = text.index("        return Television(", start)
    discovery.write_text(text[:start] + '        guard host == "127.0.0.1" else { return nil }\n' + text[end:])
    search = work / "TVRemote/SamsungSearch.swift"
    text = search.read_text()
    start = text.index("\n", text.index("    static func search(found:"))
    end = text.index("\n    }", start)
    search.write_text(text[:start] + '''
        if let device = try? await SamsungRemote.identify(host: "127.0.0.1") {
            await found(device.tv)
        }''' + text[end:])

    generator = shutil.which("xcodegen")
    if not generator:
        url = "https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip"
        sp.run(["curl", "-fsSL", "--max-time", "90", "-o", "tool.zip", url], cwd=work, check=True)
        digest = hashlib.sha256((work / "tool.zip").read_bytes()).hexdigest()
        if digest != "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b":
            raise RuntimeError("XcodeGen checksum mismatch")
        sp.run(["unzip", "-q", "tool.zip"], cwd=work, check=True)
        generator = work / "xcodegen/bin/xcodegen"
    sp.run([generator, "generate", "--spec", "lab.yml"], cwd=work, check=True)
    sp.run(["npm", "ci", "--no-audit", "--no-fund", "--ignore-scripts"], cwd=work, check=True)
    sp.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=localhost", "-keyout", "key.pem", "-out", "cert.pem"],
           cwd=work, check=True, stderr=sp.PIPE)


def source(case):
    text = (ROOT / "TVRemote/Remote.swift").read_text()
    if case not in FAULTS:
        return text
    if case == "wrong":
        # Keep the previous Google socket alive and actually deliver to it.
        text = replace_once(text, "private var channel: Channel?",
                            "private var channel: Channel?\n    private var previous: Channel?")
        text = replace_once(text, "channel?.close()",
                            "if online { previous = channel } else { channel?.close() }")
    inject = {"drop": "return", "duplicate": "transmit(key, .tap)",
              "wrong": "previous?.send(key.packet); return"}[case]
    tap = "        transmit(key, .tap)\n    }"
    return replace_once(text, tap, "        if key == .ok { " + inject + " }\n" + tap)


def run_case(work, device, case):
    started = time.monotonic()
    print(f"{case}: starting", flush=True)
    (work / "TVRemote/Remote.swift").write_text(source(case))
    ready = work / "ready"
    ready.unlink(missing_ok=True)
    with sp.Popen(["node", "receivers.mjs"], cwd=work) as server:
        try:
            while not ready.exists():
                if server.poll() is not None or time.monotonic() - started > 10:
                    raise RuntimeError("Receivers failed to start")
                time.sleep(0.1)
            bundle = work / f"{case}.xcresult"
            with (work / "test.log").open("w") as log:
                result = sp.run([
                    "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "VirtualTV",
                    "-resultBundlePath", bundle, "-destination", f"id={device}",
                    "-derivedDataPath", "DerivedData", "-parallel-testing-enabled", "NO",
                    "-collect-test-diagnostics", "never", "-test-timeouts-enabled", "YES",
                    f"TVREMOTE_BUNDLE_ID=org.example.TVRemote.Lab.{case}", "test"
                ], cwd=work, stdout=log, stderr=sp.STDOUT, timeout=300)
            summary = {}
            if bundle.exists():
                report = sp.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle],
                                stdout=sp.PIPE)
                if report.returncode == 0:
                    summary = json.loads(report.stdout)
            failures = summary.get("testFailures", [])
            if case in FAULTS:
                marker = f"DELIVERY expected={FIRST} received={FAULTS[case]}"
                ok = (result.returncode == 65 and len(failures) == 1
                      and marker in failures[0]["failureText"])
            else:
                marker = "one passing routing test"
                ok = result.returncode == 0 and summary.get("passedTests") == 1
            if not ok or server.poll() is not None:
                lines = (work / "test.log").read_text().splitlines()
                print(*[line for line in lines if "error:" in line], *lines[-20:], failures, sep="\n")
                raise RuntimeError(f"{case}: expected {marker}")
            print(f"{case}: {marker} ({time.monotonic() - started:.1f}s)", flush=True)
        finally:
            server.terminate()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify-faults", action="store_true")
    args = parser.parse_args()
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="virtual-tv-") as folder:
        work = Path(folder)
        prepare(work)
        sim = ["xcrun", "simctl"]
        device = sp.check_output(sim + ["create", work.name, "com.apple.CoreSimulator.SimDeviceType.iPhone-16"],
                                 text=True).strip()
        try:
            sp.run(sim + ["bootstatus", device, "-b"], check=True, stdout=sp.DEVNULL, timeout=150)
            run_case(work, device, "baseline")
            if args.verify_faults:
                for case in [*FAULTS, "restored"]:
                    run_case(work, device, case)
        finally:
            sp.run(sim + ["delete", device], check=True)
    print(f"Total: {time.monotonic() - started:.1f}s")


if __name__ == "__main__":
    main()
