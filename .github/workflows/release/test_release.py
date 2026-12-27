"""Local release tests. Run from the checkout root with Python 3.11+ and PyYAML."""
from contextlib import chdir
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import yaml

import copr
import publish
import release


class Release(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.dict(os.environ, GITHUB_REF="refs/heads/topic", GITHUB_RUN_ID="42",
                                    GITHUB_SHA="1" * 40, AUR_ENABLED="true", LIVE="false",
                                    REVISION="2", PKGREL="1", GITHUB_STEP_SUMMARY="summary",
                                    GITHUB_OUTPUT="outputs", GITHUB_RUN_ATTEMPT="2"))
        self.root = Path.cwd()
        self.enterContext(chdir(self.enterContext(tempfile.TemporaryDirectory())))
        Path("Cargo.toml").write_text('[workspace.package]\nversion="0.4.0"\n')
        Path("packaging").symlink_to(self.root / "packaging")
        self.m = release.metadata("v0.4.0-rc.10")

    def test_sequence(self):
        refs = ["v0.4.0-rc.9", "v0.4.0-rc.2", "v0.4.0-rc.30x", "v0.3.9"]
        self.assertEqual(release.select_tag("0.4.0", refs, False), self.m["tag"])
        self.assertEqual(release.select_tag("0.4.0", refs, True), "v0.4.0")
        self.assertEqual(release.select_tag("0.4.0", [], False), "v0.4.0-rc.1")
        self.assertFalse(self.m["aur"])
        for conflict in ("v0.4.0", "v0.10.0", "v1.0.0-rc.1"):
            with self.assertRaises(SystemExit):
                release.select_tag("0.4.0", [conflict], False)
        os.environ["GITHUB_REF"] = "refs/heads/master"
        self.assertTrue(release.metadata("v0.4.0")["aur"])
        with self.assertRaises(SystemExit):
            release.metadata(self.m["tag"])

    def test_workflow_gate(self):
        jobs = yaml.safe_load((self.root / ".github/workflows/release.yml").read_text())["jobs"]
        required = {"prepare", "deb", "arch", "srpm", "rpm"}
        self.assertEqual(set(jobs["validate"]["needs"]), required)
        self.assertFalse(jobs["rpm"]["strategy"]["fail-fast"])
        self.assertEqual(jobs["rpm"]["strategy"]["matrix"]["fedora"], [44, 45])
        self.assertEqual(jobs["github"]["needs"], "validate")
        for job in ["copr", "aur"]:
            self.assertEqual(jobs[job]["needs"], ["validate", "github"])
        for job in ["github", "copr", "aur"]:
            self.assertEqual(jobs[job]["environment"], "release")
            self.assertNotIn("always()", jobs[job]["if"])
        for failed in required:
            gate = jobs["validate"]["if"].replace("success()", "true")
            for name in required:
                test = f"needs.{name}.result == 'success'"
                self.assertIn(test, gate)
                gate = gate.replace(test, "false" if failed == name else "true")
            self.assertIn("false", [s.strip() for s in gate.split("&&")])

    def test_artifact_integrity(self):
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as archive:
            archive.writestr("manifest.json", json.dumps(self.m))
        info = dict(expired=False, workflow_run=dict(id=42, head_sha=self.m["sha"]),
                    digest="sha256:" + hashlib.sha256(buf.getvalue()).hexdigest())
        os.environ.update(MANIFEST_ID="123", EXPECTED=hashlib.sha256(json.dumps(self.m).encode()).hexdigest())

        def download(cmd, stdout, check):
            stdout.write(buf.getvalue())

        with patch.object(release, "api", return_value=info), patch.object(release.subprocess, "run", download):
            self.assertEqual(release.verified([]), self.m)
            with self.assertRaises(SystemExit):
                release.download(123, ["PKGBUILD", ".SRCINFO"], release.PUBLIC)
            with patch.dict(os.environ, EXPECTED="0" * 64), self.assertRaises(SystemExit):
                release.verified([])
            with patch.dict(info, expired=True), self.assertRaises(SystemExit):
                release.verified([])
            with patch.dict(info, digest="bad"), self.assertRaises(SystemExit):
                release.verified([])
            info["workflow_run"]["id"] = 11
            with self.assertRaises(SystemExit):
                release.verified([])

    def test_publication_and_replay(self):
        release.PUBLIC.mkdir()
        self.m["files"] = {}
        for names in release.layout(self.m).values():
            for name in names:
                path = release.PUBLIC / name
                path.write_text(name)
                self.m["files"][name] = release.digest(path)
        names = release.layout(self.m)
        self.m["public"] = [*names["sources"], names["deb"][0], *names["srpm"]]
        record = {}
        refs = {}
        os.environ["EXPECTED"] = "a" * 64

        def api(path, method="GET", **data):
            if path == "git/refs":
                refs[self.m["tag"]] = data["sha"]
            elif path == "releases":
                record.update(data, id=1, assets=[], html_url="simulated")
            else:
                self.assertEqual(path, "releases/1")
                record.update(data)
            return record

        def upload(cmd, **kwargs):
            name = cmd[-1].split("=")[-1]
            record["assets"].append(dict(name=name, state="uploaded",
                                         digest="sha256:" + release.digest(release.PUBLIC / name)))

        with patch.object(publish, "release", side_effect=lambda tag: record or None), \
                patch.object(publish, "tags", return_value=refs), patch.object(publish, "api", api), \
                patch.object(publish, "pages", return_value=[[record]]), \
                patch.object(publish.subprocess, "run", upload):
            refs[self.m["tag"]] = "wrong"
            with self.assertRaises(SystemExit):
                publish.publish(self.m)
            refs.clear()
            refs["v0.4.0-rc.9"] = "prior"
            publish.publish(self.m)
            self.assertTrue(record["prerelease"])
            self.assertEqual(record["make_latest"], "false")
            publish.publish(self.m)
            self.assertEqual(len(record["assets"]), 8)
            record["assets"][0]["digest"] = "wrong"
            with self.assertRaises(SystemExit):
                publish.publish(self.m)

    def test_copr_identity_and_both_chroots(self):
        intent = dict(owner="maintainer", project="openergo-preview", version="0.4.0~rc10-1")
        build = dict(ownername=intent["owner"], projectname=intent["project"], id=7,
                     source_package=dict(name="openergo", version="0.4.0~rc10-1.fc44"),
                     state="succeeded", chroots=copr.TARGETS)
        chroots = [dict(name=name, state="succeeded") for name in copr.TARGETS]
        with patch.object(copr, "get", side_effect=[build, *chroots]):
            self.assertEqual(copr.status(intent, 7), "succeeded")
        chroots[1]["state"] = "failed"
        with patch.object(copr, "get", side_effect=[build, *chroots]), self.assertRaises(SystemExit):
            copr.status(intent, 7)
        with patch.object(copr, "get", return_value=build), self.assertRaises(SystemExit):
            copr.status(intent, 8)

    def test_copr_recovery(self):
        os.environ.update(COPR_OWNER="owner", EXPECTED="sha")
        self.m["files"] = {release.layout(self.m)["srpm"][0]: "digest"}
        release.PUBLIC.mkdir()
        items = [dict(name="intent-1", id=1)]
        with patch.object(copr, "pages", side_effect=lambda path: [dict(artifacts=items, jobs=[])]):
            with self.assertRaisesRegex(SystemExit, "Ambiguous"):
                copr.plan(self.m)
            items.append(dict(name="receipt-1", id=2))
            intent = json.loads(copr.INTENT.read_text())
            (release.PUBLIC / copr.INTENT).write_text(json.dumps(intent))
            (release.PUBLIC / copr.RECEIPT).write_text(json.dumps(dict(intent=intent, id=3)))
            with patch.object(copr, "download"), patch.object(copr, "status") as status:
                for state in ["running", "succeeded", "failed"]:
                    status.return_value = state
                    copr.plan(self.m)
                    self.assertEqual(Path("outputs").read_text().splitlines()[-1],
                                     "submit=" + str(state == "failed").lower())


if __name__ == "__main__":
    unittest.main()
