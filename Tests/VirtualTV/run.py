#!/usr/bin/env python3
"""Exercise selected iPhone controls on isolated, local TV receivers."""
import argparse
import inspect
import json
import re
import hashlib
from pathlib import Path
import shutil
import subprocess as sp
import tempfile
import time
import uuid

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TESTS = {
    "baseline": "testPadAfterSwitch",
    "lifecycle": "testLifecycle",
    "pairing": "testPairing",
    "first-connection": "testFirstConnection",
    "google-volume": "testGoogleVolume",
    "samsung-volume": "testSamsungVolume",
    "playback": "testPlayback",
    "switching": "testSwitching",
    "lock-screen": "testLockScreen",
    "lock-consent": "testLockConsent",
    "samsung-lock": "testSamsungLockScreen",
    "shortcuts": "testShortcuts",
    "usage-log": "testUsageLog",
    "share": "testShare",
    "sony-wake": "testSonyWake",
    "bravia-inputs": "testBraviaInputs",
    "bravia-native": "testBraviaNative",
    "bravia-power": "testBraviaPower",
    "bravia-picker": "testBraviaPicker",
    "bravia-legacy": "testBraviaLegacyPairing",
}
TEMPLATE = "virtual-tv-template-"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-16"
FIRST = '["Samsung Click KEY_ENTER"]'
FAULTS = {
    "drop": "[]",
    "duplicate": '["Samsung Click KEY_ENTER", "Samsung Click KEY_ENTER"]',
    "wrong": '["Google 23 3"]',
}
GESTURE_FAULTS = {
    "doubleUp": ('DELIVERY expected=["Samsung Click KEY_ENTER", "Samsung Click KEY_UP"]',
                 '"Samsung Click KEY_UP", "Samsung Click KEY_UP"]'),
    "swipeOK": ("SWIPE expected Samsung Click KEY_UP", "Samsung Click KEY_ENTER"),
    "noRelease": ("EDGE expected Samsung Click KEY_DOWN", '"Samsung Press KEY_DOWN"]'),
    "leak": ("SWITCH expected Samsung Click KEY_RIGHT", "Google 22 3"),
}


def replace_once(text, old, new):
    # Tolerate formatting changes, but don't inject a fault into an ambiguous location.
    tokens = re.findall(r"\w+|[^\w\s]", old)
    pattern = r"\s*".join(map(re.escape, tokens))
    result, count = re.subn(pattern, lambda _: new, text)
    if count != 1:
        raise RuntimeError(f"Expected one virtual TV injection site for {old!r}, found {count}")
    return result


def prepare(work):
    for folder in ["TVRemote", "TVRemoteTests", "TVRemoteWatch", "TVRemoteWatchTests", "Share", "QuickRemote"]:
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
    text = text[:start] + '''        if CommandLine.arguments.contains("-LabAsleep") || CommandLine.arguments.contains("-LabEmpty") { devices = []; return }
        let name = CommandLine.arguments.contains("-LabBravia") ? "KD-Test" : "Google Test"
        devices = [Television(id: "google", name: name,
                              host: "127.0.0.1", port: 6466)]''' + text[end:]
    start = text.index("\n", text.index("    static func privateIPv4("))
    end = text.index("\n    }", start)
    text = text[:start] + '\n        host == "127.0.0.1"' + text[end:]
    # Substitute only discovery. The normal Cast connection still verifies the
    # receiver UUID from its TLS certificate, on the authenticated Remote peer.
    cast_id = uuid.uuid4()
    start = text.index("\n", text.index("    func castTarget(at host:"))
    end = text.index("\n    }", start)
    text = text[:start] + '''
        guard CommandLine.arguments.contains("-LabCast"), host == NWEndpoint.Host("127.0.0.1") else { return nil }
        return CastTarget(lab: host)''' + text[end:]
    discovery.write_text(text + f'''
extension CastTarget {{
    init(lab: NWEndpoint.Host) {{
        host = lab
        id = UUID(uuidString: "{cast_id}")!
    }}
}}
''')
    # Keep the optional BRAVIA queries on the loopback receiver.
    inputs = work / "TVRemote/SonyInput.swift"
    inputs.write_text(replace_once(inputs.read_text(), r'http://\(host)/sony/', r'http://\(host):18217/sony/'))
    # A synthetic link-local adapter for the pinned loopback peer. Only a
    # receiver identifying itself as Sony will remember it for explicit wake.
    sony = work / "TVRemote/SonyWake.swift"
    text = replace_once(sony.read_text(),
                        "guard let addresses = resolvedAddresses(for: tv) else { return nil }",
                        '''if CommandLine.arguments.contains("-LabAsleep") { return nil }
        if CommandLine.arguments.contains("-LabIPv4Only") {
            return SonyWake.Endpoint(peer: peer, addresses: [Data([127, 0, 0, 1])])
        }
        let addresses: Set<Data> = [Data([127, 0, 0, 1]),
            Data([0xfe, 0x80, 0, 0, 0, 0, 0, 0, 2, 0x11, 0x22, 0xff, 0xfe, 0x33, 0x44, 0x55])]''')
    sony.write_text(text)
    search = work / "TVRemote/SamsungSearch.swift"
    text = replace_once(search.read_text(), "let ip = localPeer(device.tv.host)", "let ip = UInt32(exactly: 0x7F000001)")
    text = replace_once(text, "let routes = LAN.attached().filter { $0.peers.contains(ip) }.map { ($0.local, $0.index) }",
                        'let routes = [(UInt32(0x7F000001), if_nametoindex("lo0"))]')
    text = replace_once(text, "address(ip, port: 9)", "address(ip, port: 18218)")
    start = text.index("\n", text.index("    static func search(found:"))
    end = text.index("\n    }", start)
    search.write_text(text[:start] + '''
        if !CommandLine.arguments.contains("-LabEmpty"),
           let device = try? await SamsungRemote.identify(host: "127.0.0.1") {
            await found(device.tv)
        }''' + text[end:])

    # The last TV used is paired but absent, so the share sheet must offer the nearby one.
    sheet = work / "Share/ShareViewController.swift"
    sheet.write_text(replace_once(sheet.read_text(), "guard let last = library.known.first",
        'library.remember(Television(id: "away", name: "Away TV", host: "away.local.", port: 6466)); guard let last = library.known.first'))

    # Exercise the real panel without submitting a fixture ID to YouTube.
    for file in ["YouTubeLounge.swift", "YouTubeSheet.swift"]:
        path = work / "TVRemote" / file
        path.write_text(replace_once(path.read_text(), "https://www.youtube.com/", "http://127.0.0.1:18217/"))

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
    for stem, name in [("cert", "localhost"), ("other", "localhost"), ("cast", str(cast_id))]:
        sp.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                "-subj", f"/CN={name}", "-keyout", f"{stem}.key", "-out", f"{stem}.pem"],
               cwd=work, check=True, stderr=sp.PIPE)


def source(case):
    text = (ROOT / "TVRemote/Remote.swift").read_text()
    tap = "input.tap(key)"
    if case in ("drop", "duplicate", "doubleUp"):
        key = ".up" if case == "doubleUp" else ".ok"
        inject = "return" if case == "drop" else tap
        return replace_once(text, tap, f"if key == {key} {{ {inject} }}; {tap}")
    if case == "swipeOK":
        guard = "guard isOnline(), [.left, .right, .up, .down].contains(key), steps > 0"
        return replace_once(text, guard, "if key == .up { transmit(.ok, .tap) }\n        " + guard)
    if case == "noRelease":
        return replace_once(text, "transmit(heldKey, .longEnd)", "return")
    if case in ("queued", "leak"):
        # Delay one rightward coast until after the picker switches TVs.
        # The queued case must be cancelled. The leak case deliberately keeps it.
        interval = "let interval = key == .right ? .milliseconds(1500) : self?.navigationDelay(index == 0 ? 650 : 250) ?? .milliseconds(150)"
        original = "let interval = self?.navigationDelay(index == 0 ? 650 : 250) ?? .milliseconds(150)"
        text = replace_once(text, original, interval)
        if case == "leak":
            text = replace_once(text, "drift?.cancel()", "// Fault: abandon the handle without cancelling")
            text = replace_once(text, "guard isOnline(), [.left, .right, .up, .down].contains(key), steps > 0",
                                "guard isOnline(), [.left, .right, .up, .down].contains(key), steps > 0 || key == .right")
            text = replace_once(text, "0..<min(steps, 2)", "0..<(key == .right ? 1 : min(steps, 2))")
            text = replace_once(text, "guard let self, !Task.isCancelled, self.isOnline() else { return }",
                                "guard let self, !Task.isCancelled else { return }")
        return text
    if case == "wrong":
        # Keep the previous Google socket alive and route the new OK to it.
        text = replace_once(text, "private var channel: Channel?",
                            "private var channel: Channel?\n    private var previous: Channel?")
        text = replace_once(text, "channel?.close() channel = nil",
                            "if online { previous = channel } else { channel?.close() }\n        channel = nil")
        return replace_once(text, tap, "if key == .ok { previous?.send(key.packet); return }; " + tap)
    if case != "restored":
        raise ValueError(case)
    return text


def xcodebuild(work, device, case, *action, timeout=None):
    with (work / "test.log").open("w") as log:
        return sp.run([
            "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "VirtualTV",
            "-destination", f"id={device}", "-derivedDataPath", "DerivedData",
            "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
            "-test-timeouts-enabled", "YES", f"TVREMOTE_BUNDLE_ID=org.example.TVRemote.Lab.{case}",
            f"-only-testing:VirtualTests/Routing/{TESTS.get(case, 'testPadAfterSwitch')}", *action
        ], cwd=work, stdout=log, stderr=sp.STDOUT, timeout=timeout)


def print_log(work):
    lines = (work / "test.log").read_text().splitlines()
    print(*[line for line in lines if "error:" in line], *lines[-20:], sep="\n")


def simulator_load(device):
    """Summed %CPU of the processes inside one simulator, or None if it is not running."""
    rows = [line.split(None, 3) for line in
            sp.check_output(["ps", "-axo", "pid=,ppid=,%cpu=,command="], text=True).splitlines()]
    root = next((pid for pid, _, _, name in rows if name.startswith("launchd_sim") and device in name), None)
    return root and sum(float(cpu) for _, parent, cpu, _ in rows if parent == root)


def template():
    """A simulator that finished its first-boot work and never had the app installed.

    Cloning it spares every run the migration and indexing of a new device. The name
    covers the device type, Xcode and runtime builds and this recipe, so a change of any
    makes a new one. The second boot matters: some first-boot work only runs then, and
    clones of a template booted once repeated it in every run.
    """
    sim = ["xcrun", "simctl"]
    versions = sp.check_output(["xcodebuild", "-version"]) + sp.check_output(sim + ["list", "runtimes"])
    recipe = DEVICE_TYPE + inspect.getsource(template) + inspect.getsource(simulator_load)
    name = TEMPLATE + hashlib.sha256(versions + recipe.encode()).hexdigest()[:12]
    listed = json.loads(sp.check_output(sim + ["list", "devices", "-j"]))["devices"]
    found = [d for group in listed.values() for d in group if d["name"].startswith(TEMPLATE)]
    ready = next((d["udid"] for d in found if d["name"] == name and d["state"] == "Shutdown"), None)
    if ready:
        return ready
    print("Preparing the simulator template, about 5 minutes (new Xcode, runtime, device type or recipe)", flush=True)
    for old in found:
        sp.run(sim + ["delete", old["udid"]], check=True)
    device = sp.check_output(sim + ["create", TEMPLATE + "preparing", DEVICE_TYPE], text=True).strip()
    try:
        for _ in range(2):
            sp.run(sim + ["bootstatus", device, "-b"], check=True, stdout=sp.DEVNULL, timeout=300)
            started, quiet = time.monotonic(), 0
            while quiet < 6:
                if time.monotonic() - started > 600:
                    raise RuntimeError("The simulator template did not settle within 10 minutes")
                time.sleep(5)
                load = simulator_load(device)
                if load is None:
                    raise RuntimeError("The simulator template stopped while settling")
                quiet = quiet + 1 if load < 15 else 0
            sp.run(sim + ["shutdown", device], check=True)
        # Only a finished template gets the name that later runs look for.
        sp.run(sim + ["rename", device, name], check=True)
    except BaseException:
        sp.run(sim + ["delete", device], check=False)
        raise
    return device


def run_case(work, device, case):
    started = time.monotonic()
    print(f"{case}: starting", flush=True)
    if case not in TESTS:
        (work / "TVRemote/Remote.swift").write_text(source(case))
    ready = work / "ready"
    ready.unlink(missing_ok=True)
    command = ["node", "receivers.mjs"]
    if case in ("lifecycle", "playback"):
        command.append("--cast")
    if case == "sony-wake":
        command.append("--sony")
    elif case.startswith("bravia-"):
        command.extend(["--sony", "--bravia-2015"])
    with sp.Popen(command, cwd=work) as server:
        try:
            while not ready.exists():
                if server.poll() is not None or time.monotonic() - started > 10:
                    raise RuntimeError("Receivers failed to start")
                time.sleep(0.1)
            bundle = work / f"{case}.xcresult"
            result = xcodebuild(work, device, case, "-resultBundlePath", bundle, "test", timeout=300)
            summary = {}
            if bundle.exists():
                report = sp.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle],
                                stdout=sp.PIPE)
                if report.returncode == 0:
                    summary = json.loads(report.stdout)
            failures = summary.get("testFailures", [])
            if case in FAULTS or case in GESTURE_FAULTS:
                parts = ((f"DELIVERY expected={FIRST} received={FAULTS[case]}",)
                         if case in FAULTS else GESTURE_FAULTS[case])
                marker = failures[0]["failureText"] if failures else "missing failure"
                ok = (result.returncode == 65 and len(failures) == 1
                      and all(part in marker for part in parts))
            else:
                marker = "one passing UI test"
                ok = result.returncode == 0 and summary.get("passedTests") == 1
            if not ok or server.poll() is not None:
                print_log(work)
                print(failures)
                raise RuntimeError(f"{case}: expected {marker}")
            print(f"{case}: {marker} ({time.monotonic() - started:.1f}s)", flush=True)
        finally:
            server.terminate()
            # Every case installs its own app under the same name. The share sheet would list them all.
            sp.run(["xcrun", "simctl", "uninstall", device, f"org.example.TVRemote.Lab.{case}"], check=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--case", choices=TESTS, action="append",
                           help="Repeat for several flows on one disposable simulator. Default: baseline + lifecycle.")
    selection.add_argument("--all", action="store_true", help="Every flow, as required before a release.")
    selection.add_argument("--verify-faults", action="store_true")
    args = parser.parse_args()
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="virtual-tv-") as folder:
        work = Path(folder)
        prepare(work)
        sim = ["xcrun", "simctl"]
        device = sp.check_output(sim + ["clone", template(), work.name], text=True).strip()
        try:
            cases = list(dict.fromkeys(TESTS if args.all else args.case or ("baseline", "lifecycle")))
            # Compile before booting, so the two heaviest phases do not overlap.
            if xcodebuild(work, device, cases[0], "build-for-testing").returncode:
                print_log(work)
                raise RuntimeError("Build failed")
            print(f"Built in {time.monotonic() - started:.1f}s", flush=True)
            sp.run(sim + ["bootstatus", device, "-b"], check=True, stdout=sp.DEVNULL, timeout=150)
            for case in cases:
                run_case(work, device, case)
            if args.verify_faults:
                for case in [*FAULTS, "queued", *GESTURE_FAULTS, "restored"]:
                    run_case(work, device, case)
        finally:
            sp.run(sim + ["delete", device], check=True)
    print(f"Total: {time.monotonic() - started:.1f}s")


if __name__ == "__main__":
    main()
