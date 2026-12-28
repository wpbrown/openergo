"""GitHub API calls, made with the runner's gh command. They need GH_TOKEN."""
import hashlib
import json
import subprocess
import tempfile
import zipfile

from .actions import env, require

REPO = "wpbrown/openergo"
API_ROOT = f"repos/{REPO}"


def api(path, method="GET", **fields):
    """Call one endpoint of this repository, sending any fields as a JSON body.

    Returns the JSON response, or None if it is empty, as it is for DELETE.
    """
    command = ["gh", "api", f"{API_ROOT}/{path}", "--method", method]
    body = None
    if fields:
        command += ["--input", "-"]
        body = json.dumps(fields).encode()
    response = subprocess.check_output(command, input=body)
    return json.loads(response) if response else None


def pages(path):
    """Return every page of a listing, as a list of the pages' JSON values."""
    return json.loads(subprocess.check_output(
        ["gh", "api", "--paginate", "--slurp", f"{API_ROOT}/{path}?per_page=100"]))


def list_tags():
    """Return all tags as {name: commit SHA}."""
    return {tag["name"]: tag["commit"]["sha"] for page in pages("tags") for tag in page}


def find_release(tag):
    """Return the release for a tag, or None. This includes drafts."""
    matches = [release for page in pages("releases") for release in page
               if release["tag_name"] == tag]
    # Unlike published releases, several drafts can share a tag.
    require(len(matches) <= 1, "Ambiguous release")
    return matches[0] if matches else None


def check_release_assets(release, expected):
    """Check that a release has each expected asset, given as {name: SHA-256}."""
    assets = {asset["name"]: asset for asset in release["assets"]}
    for name, sha256 in expected.items():
        require(name in assets, f"Missing asset: {name}")
        require(assets[name]["state"] == "uploaded", f"Incomplete asset: {name}")
        require(assets[name]["digest"] == f"sha256:{sha256}", f"Conflicting asset: {name}")


def download_artifact(artifact_id, names, destination):
    """Unpack an artifact of this workflow run that holds exactly the named files.

    Artifacts are looked up by ID, not name, because a later attempt of the run
    could upload another artifact with the same name.
    """
    require(str(artifact_id).isdecimal(), "Missing artifact ID")
    info = api(f"actions/artifacts/{artifact_id}")
    run = info["workflow_run"]
    require(not info["expired"], "Expired artifact")
    require(str(run["id"]) == env["GITHUB_RUN_ID"], "Artifact is from a different run")
    require(run["head_sha"] == env["GITHUB_SHA"], "Artifact is from a different commit")

    destination.mkdir(exist_ok=True)
    with tempfile.TemporaryFile() as download:
        subprocess.run(["gh", "api", f"{API_ROOT}/actions/artifacts/{artifact_id}/zip"],
                       stdout=download, check=True)
        download.seek(0)
        sha256 = hashlib.file_digest(download, "sha256").hexdigest()
        require(info["digest"] == f"sha256:{sha256}", "Artifact digest mismatch")
        with zipfile.ZipFile(download) as archive:
            require(sorted(archive.namelist()) == sorted(names), "Unexpected artifact contents")
            for name in names:
                (destination / name).write_bytes(archive.read(name))
