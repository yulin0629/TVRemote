"""Select checks for a working tree or a CI diff. Only clean candidates can be archived."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
PORTABLE = ("scripts", "locale", "reports", "android")
ALL = (*PORTABLE, "iphone", "watch")
IOS = ("locale", "iphone", "ipad", "watch", "virtual")
FULL = (*PORTABLE, "iphone", "ipad", "watch", "faults", "mutation")
SHARED = ("TVRemote/Brand/", "TVRemote/Assets.xcassets/", "TVRemote/Watch")
PROJECT = ("TVRemote.xcodeproj/", "Config/", "project.yml")
DEVICES = {"iphone": ("IOS", "iPhone 17"), "ipad": ("IPAD", "iPad (A16)"),
           "watch": ("WATCH", "Apple Watch SE 3 (40mm)")}


def affected(path, ci=False):
    if path.startswith("docs/") or path.endswith(".md") or path in (
            ".gitignore", "LICENSE", ".coderabbit.yaml", "sonar-project.properties"):
        return ()
    if path in ("TVRemote/Events.swift", "TVRemote/Wire.swift"):
        return ("reports", "iphone")
    if path.startswith("Reports/"):
        return ("reports",)
    if path.startswith("Android/"):
        if path.endswith(("/strings.xml", "/locales_config.xml")):
            return ("locale", "android") if ci else ("locale",)
        return ("android",)
    if path == "TVRemoteTests/Keyboard.tsv":
        return ("iphone", "android")
    if path.startswith("TVRemote/Brand/") and path.endswith(".strings"):
        return ("locale",)
    if path.startswith(("TVRemoteWatch/", "TVRemoteWatchTests/")):
        return ("watch", "iphone") if ci else ("watch",)
    if path.startswith(SHARED + PROJECT):
        return ("iphone", "watch")
    if path.startswith(("TVRemote/", "TVRemoteTests/", "Share/", "QuickRemote/")):
        return ("iphone",)
    if path == "Tests/check-localizations.py":
        return ("scripts", "locale")
    if path.startswith(("Tests/", ".github/workflows/")):
        return ("scripts",)
    # New code outside known targets must not silently skip a platform.
    return ALL


def select(paths, ci=False):
    needed = {stage for path in paths for stage in affected(path, ci)}
    return [stage for stage in ALL if stage in needed]


def git(*args):
    return sp.check_output(["git", *args])


def changes(ref):
    tracked = git("diff", "--no-renames", "--name-only", "-z", ref, "--")
    extra = git("ls-files", "--others", "--exclude-standard", "-z")
    return [os.fsdecode(name) for name in (tracked + extra).split(b"\0") if name]


def revision():
    if git("status", "--porcelain", "--untracked-files=normal"):
        raise SystemExit("Candidate and archive require a clean, committed worktree.")
    return git("rev-parse", "HEAD").decode().strip()


def simulator(name):
    key, default = DEVICES[name]
    return os.getenv("TVREMOTE_" + key + "_DEVICE") or default


def command(stage, apk=False):
    if stage in DEVICES:
        platform, scheme = ("watchOS", "TVRemoteWatch") if stage == "watch" else ("iOS", "TVRemote")
        return ["xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", scheme, "-destination",
                f"platform={platform} Simulator,name={simulator(stage)},OS=latest",
                "-parallel-testing-enabled", "NO", "test"]
    python = [sys.executable, "-B"]
    return {
        "scripts": python + ["Tests/test_verify.py"],
        "locale": python + ["Tests/check-localizations.py"],
        "reports": ["node", "--test", "Reports/worker.test.mjs"],
        "android": ["./Android/test.sh"] + (["--apk"] if apk else []),
        "virtual": python + ["Tests/VirtualTV/run.py", "--all"],
        "faults": python + ["Tests/VirtualTV/run.py", "--verify-faults"],
        "mutation": python + ["Tests/mutation.py"],
    }[stage]


def run(stage, args):
    print(f"[{stage}] {' '.join(args)}", flush=True)
    with tempfile.TemporaryFile("w+") as log:
        result = sp.run(args, stdout=log, stderr=sp.STDOUT)
        log.seek(0)
        lines = log.readlines()
        print("".join(lines if result.returncode else lines[-9:]), end="", flush=True)
        if result.returncode:
            raise SystemExit(result.returncode)


def inputs(stage):
    common = ["Tests/verify.py", "Tests/verify.sh"]
    if stage == "locale":
        return common + ["Tests/check-localizations.py", "TVRemote/Brand", "Android/app/src/main/res"]
    if stage == "watch":
        return common + list(PROJECT) + ["TVRemote/Brand", "TVRemote/Assets.xcassets",
                                          "TVRemote/WatchProtocol.swift", "TVRemoteWatch", "TVRemoteWatchTests"]
    paths = common + list(PROJECT) + ["TVRemote", "TVRemoteTests", "TVRemoteWatch", "Share", "QuickRemote"]
    if stage == "virtual":
        paths += ["Tests/VirtualTV", "TVRemoteWatchTests"]
    return paths


def fingerprints():
    # Paths include all embedded targets. Hash the local signing overrides, never store their contents.
    config = Path("Config/Local.xcconfig")
    sdk = sp.check_output(["xcodebuild", "-version"]) + sp.check_output(["xcrun", "simctl", "list", "runtimes"])
    sdk += config.read_bytes() if config.exists() else b""
    result = {}
    for stage in IOS:
        digest = hashlib.sha256(git("ls-tree", "-rz", "HEAD", "--", *inputs(stage)))
        digest.update(json.dumps(command(stage)).encode())
        if stage != "locale":
            digest.update(sdk)
        if stage == "virtual":
            for tool in ("xcodegen", "node", "npm"):
                digest.update(sp.check_output([tool, "--version"]))
        result[stage] = digest.hexdigest()
    return result


def receipt_path():
    return Path(os.fsdecode(git("rev-parse", "--git-path", "wheremote-candidate.json")).strip())


def receipt():
    try:
        data = json.loads(receipt_path().read_text())
        if isinstance(data, dict) and isinstance(data.get("checks"), dict):
            return data
    except (OSError, ValueError):
        pass
    return {}


def save(head, checks):
    path = receipt_path()
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as out:
        json.dump(dict(head=head, checks=checks), out)
    os.replace(out.name, path)


def verify_candidate(head, checks, reviewed, record):
    if not reviewed or reviewed != head or record != dict(head=head, checks=checks):
        raise SystemExit("Missing or stale review/candidate. Verify this revision and review it before archiving.")


def candidate(plan, fresh):
    head, checks = revision(), fingerprints()
    previous = {} if fresh else receipt().get("checks", {})
    done = {name: key for name, key in checks.items() if key == previous.get(name)}
    if not plan:
        save(head, done)
    for name in IOS:
        if name in done:
            print(f"[{name}] reuse matching inputs")
        elif plan:
            print(f"[{name}] would run")
        else:
            run(name, command(name))
            if head != revision() or checks != fingerprints():
                raise SystemExit("Candidate inputs changed during verification.")
            done[name] = checks[name]
            save(head, done)
    if not plan:
        verify_candidate(revision(), fingerprints(), head, receipt())
        print(f"Tested {head}. Review this exact revision before archive.")


def archive(reviewed, path):
    def check():
        verify_candidate(revision(), fingerprints(), reviewed, receipt())
    check()
    target = Path(path).expanduser().resolve()
    if target.exists() or target.suffix != ".xcarchive":
        raise SystemExit("Choose a new .xcarchive path.")
    run("archive", ["xcodebuild", "-project", "TVRemote.xcodeproj", "-scheme", "TVRemote",
                    "-configuration", "Release", "-destination", "generic/platform=iOS", "-jobs", "2",
                    "-archivePath", str(target), "archive"])
    check()
    if not (target / "Products/Applications/TVRemote.app/Info.plist").is_file():
        raise SystemExit("Archive does not contain the app.")
    print(f"Archived reviewed revision {reviewed}. Verify signing before distribution.")


def main():
    os.chdir(ROOT)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["quick", "ci", "candidate", "android", "refactor", "archive"])
    parser.add_argument("--base", help="Diff against this Git revision (default HEAD for local edits)")
    parser.add_argument("--plan", action="store_true", help="Print selection without running tests")
    parser.add_argument("--fresh", action="store_true", help="Rerun all iOS candidate stages")
    parser.add_argument("--reviewed", help="Full commit reviewed after candidate verification")
    parser.add_argument("--archive-path")
    args = parser.parse_args()
    if args.mode == "archive":
        if not args.reviewed or not args.archive_path or args.plan:
            parser.error("archive requires --reviewed COMMIT --archive-path NEW.xcarchive")
        return archive(args.reviewed, args.archive_path)
    ci = args.mode == "ci"
    base = args.base or "HEAD"
    all_checks = ci and (not args.base or set(base) == {"0"} or
                         sp.run(["git", "cat-file", "-e", base + "^{commit}"], stderr=sp.DEVNULL).returncode)
    if not args.plan:
        sp.run(["git", "diff", "--check", "HEAD" if all_checks else base, "--"], check=True)
    if args.mode == "candidate":
        return candidate(args.plan, args.fresh)
    if args.mode == "refactor":
        stages = FULL
    elif args.mode == "android":
        stages = ("locale", "android")
    else:
        stages = ALL if all_checks else select(changes(base), ci)
    print("Selected:", ", ".join(stages) or "no affected targets", flush=True)
    if args.plan:
        return
    if ci:
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            for name in ALL:
                print(f"{name}={str(name in stages).lower()}", file=out)
        return
    for stage in stages:
        run(stage, command(stage, apk=args.mode != "quick"))


if __name__ == "__main__":
    main()
