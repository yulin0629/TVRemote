"""Fast policy checks, with real Git trees. No SDK or network needed."""
import itertools
import os
from pathlib import Path
import tempfile
import unittest

import verify as v


class Checks(unittest.TestCase):
    def test_selection(self):
        changes = {"README.md": set(), "TVRemote/Remote.swift": {"iphone"},
                   "TVRemoteWatch/Remote.swift": {"watch"}, "Reports/worker.mjs": {"reports"},
                   "TVRemoteTests/Keyboard.tsv": {"iphone", "android"},
                   "TVRemote/Brand/fr.lproj/Localizable.strings": {"locale"},
                   "Tests/VirtualTV/Flow.swift": {"scripts"}}
        for n in range(len(changes) + 1):
            for paths in itertools.combinations(changes, n):
                self.assertCountEqual(v.select(paths), set().union(*(changes[p] for p in paths)))
        for path in ("TVRemote/Events.swift", "TVRemote/Wire.swift"):
            self.assertCountEqual(v.select([path]), ["reports", "iphone"])
        self.assertCountEqual(v.select(["project.yml"]), ["iphone", "watch"])
        self.assertCountEqual(v.select(["TVRemote/WatchProtocol.swift"]), ["iphone", "watch"])
        self.assertCountEqual(v.select(["new/platform"], ci=True), v.ALL)
        self.assertCountEqual(v.select(["Android/app/src/main/res/values/strings.xml"], ci=True),
                              ["locale", "android"])
        self.assertNotIn("android", v.select(["TVRemote/Sheets.swift", "TVRemote.xcodeproj/project.pbxproj"], ci=True))
        self.assertEqual(len(v.FULL), len(set(v.FULL)))
        self.assertNotIn("virtual", v.FULL)  # --verify-faults runs its own two normal flows. Only a candidate needs all.

    def test_freshness(self):
        with tempfile.TemporaryDirectory() as folder:
            previous = Path.cwd()
            try:
                os.chdir(folder)
                v.git("init", "-q")
                Path("TVRemote").mkdir()
                source = Path("TVRemote/App.swift")
                source.write_text("1")
                v.git("add", ".")
                v.git("-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                      "-c", "commit.gpgsign=false", "commit", "-qm", "fixture")
                head = v.revision()
                checks = {name: v.git("ls-tree", "-rz", "HEAD", "--", *v.inputs(name)).hex() for name in v.IOS}
                v.save(head, checks)
                v.verify_candidate(head, checks, head, v.receipt())
                for review, evidence in [("", v.receipt()), ("other", v.receipt()), (head, {}),
                                         (head, dict(head=head, checks={"iphone": checks["iphone"]}))]:
                    with self.assertRaises(SystemExit):
                        v.verify_candidate(head, checks, review, evidence)
                source.rename("untracked file.md")
                self.assertCountEqual(v.changes("HEAD"), [str(source), "untracked file.md"])
                with self.assertRaises(SystemExit):
                    v.revision()
                v.git("add", "-A")
                self.assertIn("iphone", v.select(v.changes("HEAD")))
                tree = v.git("write-tree").decode().strip()
                different = [name for name in v.IOS
                             if v.git("ls-tree", "-rz", tree, "--", *v.inputs(name)).hex() != checks[name]]
                self.assertCountEqual(different, ("iphone", "ipad", "virtual"))
                with self.assertRaises(SystemExit):
                    v.verify_candidate(head, {**checks, "virtual": "new"}, head, v.receipt())
            finally:
                os.chdir(previous)


if __name__ == "__main__":
    for script in Path("Tests").rglob("*.py"):
        compile(script.read_bytes(), str(script), "exec")
    unittest.main()
