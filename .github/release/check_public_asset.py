"""Check the approved files and the public GitHub release: check_public_asset.py copr|aur

Runs first in the copr and aur jobs, before any step that has their credentials. Reads
MANIFEST_ID, MANIFEST_SHA256 and GH_TOKEN. Leaves the manifest and the files to submit
in candidate/ for the next steps.
"""
from pathlib import Path
import subprocess
import sys

from release_lib import github
from release_lib.actions import report, require
from release_lib.candidate import (candidate_files, github_asset_names, load_verified_manifest,
                                   sha256_file)


def check_public_asset(manifest, group):
    """Check that the first file of a group downloads from GitHub with the approved digest."""
    tag = manifest["tag"]
    candidate_file = candidate_files(manifest)[group][0]
    name = github_asset_names(manifest)[candidate_file]
    sha256 = manifest["files"][candidate_file]

    release = github.find_release(tag)
    require(release and not release["draft"], "Release is not public")
    require(github.list_tags().get(tag) == manifest["sha"], "Tag is on the wrong commit")
    require(release["prerelease"] == (manifest["github"] == "prerelease"),
            "Release is on the wrong channel")
    github.check_release_assets(release, {name: sha256})

    directory = Path("published")
    subprocess.run(["gh", "release", "download", tag, "-R", github.REPO,
                    "--pattern", name, "--dir", str(directory)], check=True)
    require(sha256_file(directory / name) == sha256, "Public download mismatch")
    report(f'Verified {name} at {release["html_url"]}')


def main():
    publisher = sys.argv[1]
    if publisher == "copr":
        # COPR gets the same SRPM that is on GitHub.
        manifest = load_verified_manifest(["srpm"])
        check_public_asset(manifest, "srpm")
    elif publisher == "aur":
        # The AUR gets a recipe that downloads the source archive from GitHub.
        manifest = load_verified_manifest(["arch"])
        require(manifest["aur"], "AUR requires a stable release")
        check_public_asset(manifest, "sources")
    else:
        raise SystemExit("usage: check_public_asset.py copr|aur")


if __name__ == "__main__":
    main()
