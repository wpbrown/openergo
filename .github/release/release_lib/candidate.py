"""The release candidate: its versions, its files and the manifest that lists them.

The maintainer reviews the manifest before approving the publishing jobs, and every
publisher checks its files against it. Its keys are read by tools outside this repository
and must not change.

The manifest grows in steps. release_metadata() gives the versions and destinations.
validate.py adds the artifact IDs, file digests and public names, and saves it. The
publishers load it again with load_verified_manifest().
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tomllib

from . import github
from .actions import env, require

# Where validation and the publishers put downloaded candidate files.
CANDIDATE_DIR = Path("candidate")


def select_tag(version, tags, stable):
    """Return the tag to release X.Y.Z as, given the existing tags.

    Release candidates are numbered from 1. Fails if this version or a newer one is
    already released. Release candidates of other versions do not matter, so a patch
    release can go out while a newer version is being tested.
    """
    target = tuple(map(int, version.split(".")))
    highest_rc = 0
    for tag in tags:
        match = re.fullmatch(r"v(\d+\.\d+\.\d+)(?:-rc\.(\d+))?", tag, re.ASCII)
        if not match:
            continue
        tag_version, rc = match.groups()
        existing = tuple(map(int, tag_version.split(".")))
        require(rc or existing < target, f"Already released or newer: {tag}")
        if rc and existing == target:
            highest_rc = max(highest_rc, int(rc))
    return f"v{version}" if stable else f"v{version}-rc.{highest_rc + 1}"


def release_metadata(tag):
    """Return the manifest keys that follow from the checkout, workflow inputs and tag.

    The first job passes None to choose the next free tag. Later jobs pass that tag,
    and so work out the same values again instead of trusting an earlier job's copy.
    """
    cargo = tomllib.loads(Path("Cargo.toml").read_text())
    version = cargo["workspace"]["package"]["version"]
    require(re.fullmatch(r"(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}", version, re.ASCII),
            "Bad version")
    for name in ("REVISION", "PKGREL"):
        require(re.fullmatch("[1-9][0-9]*", env[name]), f"Bad {name}")

    ref = env["GITHUB_REF"]
    require(ref.startswith("refs/heads/"), "Expected branch")
    require(not ref.startswith("refs/heads/refs/"), "Expected branch")

    channel = env["CHANNEL"]
    require(channel in ("rc", "stable"), "Expected rc or stable channel")
    stable = channel == "stable"

    if tag is None:
        tags = subprocess.check_output(["git", "tag"], text=True).splitlines()
        require(ref.removeprefix("refs/heads/") not in tags, "Ambiguous branch")
        tag = select_tag(version, tags, stable)
    rc_suffix = "" if stable else r"-rc\.[1-9][0-9]*"
    require(re.fullmatch("v" + re.escape(version) + rc_suffix, tag), "Wrong channel or version")

    # For example v0.4.0-rc.2 is 0.4.0rc2 on Arch and 0.4.0~rc2 on Debian and Fedora.
    arch_version = tag.removeprefix("v").replace("-rc.", "rc")
    native_version = arch_version.replace("rc", "~rc")
    return {
        "schema": 1,
        "run": env["GITHUB_RUN_ID"],
        "sha": env["GITHUB_SHA"],
        "ref": ref,
        "tag": tag,
        "channel": channel,
        "base": version,
        "arch": arch_version,
        "pkgrel": env["PKGREL"],
        "package": native_version,
        "revision": env["REVISION"],
        "rpm_release": "1",
        "fedora": [44, 45],
        "github": "stable" if stable else "prerelease",
        "copr": "openergo" if stable else "openergo-preview",
        "aur": stable,
    }


def candidate_files(manifest):
    """Return the file names in each build job's artifact.

    The order within a group matters, because callers take the first name.
    """
    source = f'openergo-{manifest["base"]}'
    native_version = manifest["package"]
    revision = int(manifest["revision"])
    return {
        "sources": [f"{source}.tar.gz", f"{source}-vendor.tar.zst"],
        # The second revision is never published. It is for testing upgrades.
        "deb": [f"openergo_{native_version}-{revision}_amd64.deb",
                f"openergo_{native_version}-{revision + 1}_amd64.deb"],
        "srpm": [f"openergo-{native_version}-1.fc44.src.rpm"],
        "arch": ["PKGBUILD", ".SRCINFO", "aur-head"],
    }


def github_asset_names(manifest):
    """Return the files to publish on GitHub, as {candidate file: download name}.

    GitHub replaces "~" in asset names with ".", so use that name from the start.
    Otherwise the .sha256 files would name files that nobody can download.
    """
    files = candidate_files(manifest)
    published = [*files["sources"], files["deb"][0], *files["srpm"]]
    return {name: name.replace("~", ".") for name in published}


def sha256_file(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download_candidate(manifest, groups):
    """Download some groups of candidate_files() and return {name: SHA-256}."""
    digests = {}
    for group, names in candidate_files(manifest).items():
        if group in groups:
            github.download_artifact(manifest["artifacts"][group], names, CANDIDATE_DIR)
            digests.update({name: sha256_file(CANDIDATE_DIR / name) for name in names})
    return digests


def check_recipe(manifest):
    """Check the downloaded AUR recipe against the manifest.

    packaging/arch/render-recipe.sh already rendered PKGBUILD from the same template.
    Rendering it again here is deliberate. The rendered recipe sat in a directory that
    third-party build code can write to, so it is not taken on trust.
    """
    source = candidate_files(manifest)["sources"][0]
    source_sha256 = manifest["files"][source]
    source_url = f'https://github.com/{github.REPO}/releases/download/{manifest["tag"]}/{source}'

    srcinfo = [line.strip() for line in (CANDIDATE_DIR / ".SRCINFO").read_text().splitlines()]
    expected_fields = {
        "pkgver": manifest["arch"],
        "pkgrel": manifest["pkgrel"],
        "source": source_url,
        "sha256sums": source_sha256,
    }
    for key, value in expected_fields.items():
        found = [line for line in srcinfo if line.startswith(f"{key} = ")]
        require(found == [f"{key} = {value}"], f"Bad .SRCINFO {key}")

    recipe = Path("packaging/arch/PKGBUILD.in").read_text()
    placeholders = {
        "@TAG@": manifest["tag"],
        "@UPSTREAM@": manifest["base"],
        "@VERSION@": manifest["arch"],
        "@PKGREL@": manifest["pkgrel"],
        "@SHA256@": source_sha256,
    }
    for placeholder, value in placeholders.items():
        recipe = recipe.replace(placeholder, value)
    require(recipe == (CANDIDATE_DIR / "PKGBUILD").read_text(), "Wrong recipe")

    # packaging/arch/compare-with-aur.sh records the AUR commit it compared with.
    aur_head = (CANDIDATE_DIR / "aur-head").read_text().strip()
    expected_head = "[0-9a-f]{40}" if manifest["aur"] else "disabled"
    require(re.fullmatch(expected_head, aur_head), "Missing AUR comparison")


def load_verified_manifest(groups):
    """Download the manifest and some groups of its files, and check them all.

    Reads MANIFEST_ID, the manifest's artifact ID, and MANIFEST_SHA256. Both come from
    the validate job. GitHub's approval does not include the digest. The maintainer's
    private release tool checks the manifest against it before approving.
    """
    github.download_artifact(env["MANIFEST_ID"], ["manifest.json"], CANDIDATE_DIR)
    path = CANDIDATE_DIR / "manifest.json"
    require(sha256_file(path) == env["MANIFEST_SHA256"], "Manifest digest mismatch")
    manifest = json.loads(path.read_bytes())

    for key, value in release_metadata(manifest["tag"]).items():
        require(manifest[key] == value, f"Changed {key}")
    for name, sha256 in download_candidate(manifest, groups).items():
        require(manifest["files"][name] == sha256, f"Changed {name}")
    if "arch" in groups:
        check_recipe(manifest)
    return manifest
