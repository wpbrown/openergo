"""Build the release contract and verify immutable Actions artifacts by ID."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib
import zipfile

env = os.environ
REPO = "wpbrown/openergo"
ROOT = f"repos/{REPO}"
PUBLIC = Path("candidate")


def require(test, message):
    if not test:
        raise SystemExit(message)


def output(**values):
    with open(env["GITHUB_OUTPUT"], "a") as stream:
        for key, value in values.items():
            print(f"{key}={value}", file=stream)


def report(message):
    print(message, flush=True)
    with open(env["GITHUB_STEP_SUMMARY"], "a") as stream:
        print(message, file=stream)


def api(path, method="GET", **data):
    cmd = ["gh", "api", f"{ROOT}/{path}", "--method", method]
    if data:
        cmd += ["--input", "-"]
    return json.loads(subprocess.check_output(cmd, input=json.dumps(data).encode() if data else None))


def pages(path):
    return json.loads(subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"{ROOT}/{path}?per_page=100"]))


def select_tag(base, tags, stable):
    numbers = tuple(map(int, base.split(".")))
    highest = 0
    for tag in tags:
        match = re.fullmatch(r"v(\d+\.\d+\.\d+)(?:-rc\.(\d+))?", tag, re.ASCII)
        if not match:
            continue
        version, rc = match.groups()
        other = tuple(map(int, version.split(".")))
        require(other < numbers or (other == numbers and rc), f"Already released or newer: {tag}")
        if version == base:
            highest = max(highest, int(rc))
    return f"v{base}" + ("" if stable else f"-rc.{highest + 1}")


def metadata(tag):
    base = tomllib.loads(Path("Cargo.toml").read_text())["workspace"]["package"]["version"]
    require(re.fullmatch(r"(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}", base, re.ASCII), "Bad version")
    for field in ("REVISION", "PKGREL"):
        require(re.fullmatch("[1-9][0-9]*", env[field]), f"Bad {field}")
    ref = env["GITHUB_REF"]
    require(ref.startswith("refs/heads/") and not ref.startswith("refs/heads/refs/"), "Expected branch")
    channel = env["CHANNEL"]
    require(channel in ("rc", "stable"), "Expected rc or stable channel")
    stable = channel == "stable"
    if tag is None:
        tags = subprocess.check_output(["git", "tag"], text=True).splitlines()
        require(ref.removeprefix("refs/heads/") not in tags, "Ambiguous branch")
        tag = select_tag(base, tags, stable)
    pattern = "v" + re.escape(base) + ("" if stable else r"-rc\.[1-9][0-9]*")
    require(re.fullmatch(pattern, tag), "Wrong channel or version")
    arch = tag[1:].replace("-rc.", "rc")
    package = arch.replace("rc", "~rc")
    return dict(schema=1, run=env["GITHUB_RUN_ID"], sha=env["GITHUB_SHA"], ref=ref, tag=tag,
                channel=channel, base=base, arch=arch, pkgrel=env["PKGREL"], package=package,
                revision=env["REVISION"], rpm_release="1", fedora=[44, 45],
                github="stable" if stable else "prerelease",
                copr="openergo" if stable else "openergo-preview",
                aur=stable and env["AUR_ENABLED"] == "true")


def layout(m):
    name = f'openergo-{m["base"]}'
    return {
        "sources": [name + ".tar.gz", name + "-vendor.tar.zst"],
        "deb": [f'openergo_{m["package"]}-{int(m["revision"]) + offset}_amd64.deb'
                for offset in (0, 1)],
        "srpm": [f'openergo-{m["package"]}-1.fc44.src.rpm'],
        "arch": ["PKGBUILD", ".SRCINFO", "aur-head"],
    }


def github_assets(m):
    # GitHub replaces tildes with dots. Keep native package versions in the
    # build artifacts and record the exact download names before approval.
    names = layout(m)
    public = [*names["sources"], names["deb"][0], *names["srpm"]]
    return {name: name.replace("~", ".") for name in public}


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download(artifact, names, destination):
    require(str(artifact).isdecimal(), "Missing artifact ID")
    info = api(f"actions/artifacts/{artifact}")
    run = info["workflow_run"]
    require(not info["expired"] and str(run["id"]) == env["GITHUB_RUN_ID"]
            and run["head_sha"] == env["GITHUB_SHA"], "Wrong or expired artifact")
    destination.mkdir(exist_ok=True)
    with tempfile.TemporaryFile() as tmp:
        subprocess.run(["gh", "api", f"{ROOT}/actions/artifacts/{artifact}/zip"],
                       stdout=tmp, check=True)
        tmp.seek(0)
        require("sha256:" + hashlib.file_digest(tmp, "sha256").hexdigest() == info["digest"],
                "Artifact digest mismatch")
        with zipfile.ZipFile(tmp) as archive:
            require(sorted(archive.namelist()) == sorted(names), "Unexpected artifact contents")
            for name in names:
                (destination / name).write_bytes(archive.read(name))


def collect(m, groups):
    files = {}
    for group, names in layout(m).items():
        if group in groups:
            download(m["artifacts"][group], names, PUBLIC)
            files.update({name: digest(PUBLIC / name) for name in names})
    return files


def check_recipe(m):
    source = layout(m)["sources"][0]
    sha = m["files"][source]
    url = f'https://github.com/{REPO}/releases/download/{m["tag"]}/{source}'
    fields = dict(pkgver=m["arch"], pkgrel=m["pkgrel"], source=url, sha256sums=sha)
    lines = (PUBLIC / ".SRCINFO").read_text().splitlines()
    for key, value in fields.items():
        require([s.strip() for s in lines if s.strip().startswith(key + " = ")]
                == [f"{key} = {value}"], f"Bad .SRCINFO {key}")
    recipe = Path("packaging/arch/PKGBUILD.in").read_text()
    for key, value in dict(TAG=m["tag"], UPSTREAM=m["base"], VERSION=m["arch"],
                           PKGREL=m["pkgrel"], SHA256=sha).items():
        recipe = recipe.replace(f"@{key}@", value)
    require(recipe == (PUBLIC / "PKGBUILD").read_text(), "Wrong recipe")
    head = (PUBLIC / "aur-head").read_text().strip()
    require(re.fullmatch("[0-9a-f]{40}" if m["aur"] else "disabled", head),
            "Missing AUR comparison")


def validate():
    m = metadata(env["TAG"])
    m["artifacts"] = {key: env[key.upper() + "_ID"] for key in layout(m)}
    m["files"] = collect(m, layout(m))
    m["github_assets"] = github_assets(m)
    m["public"] = list(m["github_assets"])
    m["upgrade_test_only"] = layout(m)["deb"][1]
    check_recipe(m)
    path = Path("manifest.json")
    path.write_text(json.dumps(m, indent=2, sort_keys=True) + "\n")
    output(digest=digest(path))
    aur = "update AUR" if m["aur"] else "no AUR push"
    report(f'Publish GitHub {m["github"]} {m["tag"]}, submit SRPM to {m["copr"]}, {aur}.\n'
           f'\nManifest SHA-256 `{digest(path)}`\n\n```json\n{path.read_text()}```')


def verified(groups):
    download(env["MANIFEST_ID"], ["manifest.json"], PUBLIC)
    path = PUBLIC / "manifest.json"
    require(digest(path) == env["EXPECTED"], "Manifest digest mismatch")
    m = json.loads(path.read_bytes())
    for key, value in metadata(m["tag"]).items():
        require(m[key] == value, f"Changed {key}")
    for name, sha in collect(m, groups).items():
        require(m["files"][name] == sha, f"Changed {name}")
    if "arch" in groups:
        check_recipe(m)
    return m


if __name__ == "__main__":
    if sys.argv[1] == "prepare":
        m = metadata(None)
        output(tag=m["tag"], base=m["base"], package=m["package"], arch=m["arch"],
               aur=str(m["aur"]).lower())
    else:
        require(sys.argv[1] == "validate", "Unknown command")
        validate()
