#!/usr/bin/env python3
"""Run a small, deterministic mutation check against the critical wire and gesture paths."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]


@dataclass(frozen=True)
class Mutant:
    name: str
    project: str
    path: str
    old: str
    new: str
    command: tuple[str, ...]


SWIFT_DESTINATION = "platform=iOS Simulator,name=iPhone 17,OS=latest"
SWIFT_MUTANTS = (
    Mutant(
        "swift-pairing-proof-check",
        "iOS",
        "TVRemote/Wire.swift",
        "guard hash.first == UInt8(value >> 16) else { throw RemoteError.invalidCode }",
        "guard hash.first != UInt8(value >> 16) else { throw RemoteError.invalidCode }",
        (
            "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
            "-destination", SWIFT_DESTINATION, "-parallel-testing-enabled", "NO",
            "-only-testing:TVRemoteTests/ProtocolTests/testPairingAndDirections", "test",
        ),
    ),
    Mutant(
        "swift-key-action-wire",
        "iOS",
        "TVRemote/Wire.swift",
        "Wire.number(2, action.rawValue)",
        "Wire.number(2, 1)",
        (
            "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
            "-destination", SWIFT_DESTINATION, "-parallel-testing-enabled", "NO",
            "-only-testing:TVRemoteTests/ProtocolTests/testPairingAndDirections",
            "-only-testing:TVRemoteTests/ProtocolTests/testDirectionalHoldAndMediaKeys", "test",
        ),
    ),
    Mutant(
        "swift-frame-size-limit",
        "iOS",
        "TVRemote/Wire.swift",
        "guard (1...1_048_576).contains(length) else { throw RemoteError.invalidPacket }",
        "guard (1...1).contains(length) else { throw RemoteError.invalidPacket }",
        (
            "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
            "-destination", SWIFT_DESTINATION, "-parallel-testing-enabled", "NO",
            "-only-testing:TVRemoteTests/ProtocolTests/testStreamBoundaries", "test",
        ),
    ),
    Mutant(
        "swift-pad-dead-zone",
        "iOS",
        "TVRemote/Motion.swift",
        "if key == nil && max(abs(dx), abs(dy)) < 12 { return 0 }",
        "if key == nil && max(abs(dx), abs(dy)) < 0 { return 0 }",
        (
            "xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
            "-destination", SWIFT_DESTINATION, "-parallel-testing-enabled", "NO",
            "-only-testing:TVRemoteTests/ContextTests/testSwipeTurnsAndStopsWithoutExtraSelection", "test",
        ),
    ),
)

ANDROID_MUTANTS = (
    Mutant(
        "android-key-action-wire",
        "Android",
        "app/src/main/java/tw/yician/tvremote/Wire.java",
        "return bytes(10, cat(num(1, code), num(2, 3)));",
        "return bytes(10, cat(num(1, code), num(2, 1)));",
        ("./test.sh",),
    ),
    Mutant(
        "android-coast-threshold",
        "Android",
        "app/src/main/java/tw/yician/tvremote/Motion.java",
        "if (time - last >= 75 || travel < 2 * stride || speed < 650) return 0;",
        "if (time - last >= 75 || travel < 2 * stride || speed < 0) return 0;",
        ("./test.sh",),
    ),
)


def mutate(source: Path, mutant: Mutant, work: Path) -> None:
    target = work / ("Android" if mutant.project == "Android" else "") / mutant.path
    text = target.read_text()
    if text.count(mutant.old) != 1:
        raise RuntimeError(f"{mutant.name}: expected one mutation site in {mutant.path}")
    target.write_text(text.replace(mutant.old, mutant.new))


def run(command: tuple[str, ...], cwd: Path, log: Path) -> int:
    with log.open("w") as stream:
        return subprocess.run(command, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT).returncode


def run_group(mutants: tuple[Mutant, ...], root: Path, label: str) -> tuple[int, int]:
    killed = 0
    for mutant in mutants:
        with tempfile.TemporaryDirectory(prefix=f"tvremote-mutant-{mutant.name}-") as folder:
            work = Path(folder)
            if mutant.project == "iOS":
                (work / "TVRemote.xcodeproj").mkdir()
                shutil.copytree(root / "TVRemote", work / "TVRemote")
                shutil.copytree(root / "TVRemoteTests", work / "TVRemoteTests")
                shutil.copytree(root / "Share", work / "Share")
                shutil.copytree(root / "QuickRemote", work / "QuickRemote")
                shutil.copytree(root / "Config", work / "Config")
                shutil.copy(root / "project.yml", work / "project.yml")
                shutil.copy(root / "TVRemote.xcodeproj/project.pbxproj", work / "TVRemote.xcodeproj/project.pbxproj")
            else:
                shutil.copytree(root / "Android", work / "Android")
            mutate(work, mutant, work)
            log = work / "mutation.log"
            code = run(mutant.command, work / "Android" if mutant.project == "Android" else work, log)
            if code != 0:
                killed += 1
                print(f"{label}/{mutant.name}: killed")
            else:
                print(f"{label}/{mutant.name}: SURVIVED")
                print(log.read_text()[-4000:])
    return killed, len(mutants)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift-only", action="store_true")
    parser.add_argument("--android-only", action="store_true")
    args = parser.parse_args()
    if args.swift_only and args.android_only:
        parser.error("choose at most one platform")

    # Baselines prove that a killed mutant is caused by the mutation, not a broken test setup.
    if not args.android_only:
        print("iOS baseline: running")
        with tempfile.TemporaryDirectory(prefix="tvremote-mutation-baseline-") as folder:
            work = Path(folder)
            (work / "TVRemote.xcodeproj").mkdir()
            shutil.copytree(ROOT / "TVRemote", work / "TVRemote")
            shutil.copytree(ROOT / "TVRemoteTests", work / "TVRemoteTests")
            shutil.copytree(ROOT / "Share", work / "Share")
            shutil.copytree(ROOT / "QuickRemote", work / "QuickRemote")
            shutil.copytree(ROOT / "Config", work / "Config")
            shutil.copy(ROOT / "project.yml", work / "project.yml")
            shutil.copy(ROOT / "TVRemote.xcodeproj/project.pbxproj", work / "TVRemote.xcodeproj/project.pbxproj")
            command = ("xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
                       "-destination", SWIFT_DESTINATION, "-parallel-testing-enabled", "NO", "test")
            log = work / "baseline.log"
            if run(command, work, log) != 0:
                print(log.read_text())
                return 1
        print("iOS baseline: passed")
    if not args.swift_only:
        print("Android baseline: running")
        with tempfile.NamedTemporaryFile(prefix="tvremote-android-baseline-") as stream:
            if run(("./test.sh",), ROOT / "Android", Path(stream.name)) != 0:
                print("Android baseline: FAILED")
                return 1
        print("Android baseline: passed")

    total_killed = total = 0
    if not args.android_only:
        killed, count = run_group(SWIFT_MUTANTS, ROOT, "iOS")
        total_killed += killed
        total += count
    if not args.swift_only:
        killed, count = run_group(ANDROID_MUTANTS, ROOT, "Android")
        total_killed += killed
        total += count
    print(f"Mutation score: {total_killed}/{total} killed")
    return 0 if total_killed == total else 1


if __name__ == "__main__":
    raise SystemExit(main())
