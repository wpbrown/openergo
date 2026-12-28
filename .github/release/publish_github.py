"""Publish the approved files as a GitHub release.

Runs in the github job, after the maintainer approves that job. Reads MANIFEST_ID,
MANIFEST_SHA256 and GH_TOKEN, which can write to the repository here.

The release is prepared as a draft, so nobody sees it half uploaded. If a run stops
partway, running this again continues with the same draft. If the release is already
public, this only checks it.
"""
import subprocess

from release_lib import github
from release_lib.actions import env, report, require
from release_lib.candidate import (CANDIDATE_DIR, github_asset_names, load_verified_manifest,
                                   select_tag, sha256_file)


def collect_assets(manifest):
    """Write the .sha256 files and return every asset as {name: path} and {name: SHA-256}."""
    names = github_asset_names(manifest)
    require(manifest["public"] == list(names), "Unexpected public asset list")
    require(manifest["github_assets"] == names, "Unexpected public asset names")

    paths = {}
    digests = {}
    for candidate_file, name in names.items():
        paths[name] = CANDIDATE_DIR / candidate_file
        digests[name] = manifest["files"][candidate_file]
        checksum = CANDIDATE_DIR / f"{name}.sha256"
        checksum.write_text(f"{digests[name]}  {name}\n")
        paths[checksum.name] = checksum
        digests[checksum.name] = sha256_file(checksum)
    return paths, digests


def missing_assets(draft, digests):
    """Return the names not uploaded yet, after checking those that are."""
    uploaded = {asset["name"] for asset in draft["assets"]}
    unexpected = uploaded - digests.keys()
    require(not unexpected, f"Unexpected draft assets: {sorted(unexpected)}")
    github.check_release_assets(draft, {name: digests[name] for name in uploaded})
    return digests.keys() - uploaded


def discard_partial_uploads(draft, digests):
    """Delete assets of our own draft whose upload was interrupted.

    Returns the names to upload, including the deleted ones. GitHub keeps a partial
    asset, and it would block another upload with the same name.
    """
    partial = [asset for asset in draft["assets"]
               if asset["name"] in digests and asset["state"] != "uploaded"]
    # Check all the other assets before deleting anything.
    others = [asset for asset in draft["assets"] if asset not in partial]
    missing = missing_assets({**draft, "assets": others}, digests)
    for asset in partial:
        github.api(f'releases/assets/{asset["id"]}', "DELETE")
    return missing


def create_or_resume_draft(manifest, draft, body):
    """Return a draft release whose tag exists and points at the approved commit."""
    tag, sha = manifest["tag"], manifest["sha"]
    prerelease = manifest["github"] == "prerelease"
    tags = github.list_tags()

    # Another release may have been published since this run chose its tag.
    require(select_tag(manifest["base"], tags.keys() - {tag}, not prerelease) == tag,
            "Version sequence changed")
    if draft:
        # The body names the run and manifest, so this only resumes our own draft.
        require(draft["body"] == body, "Unrelated draft")
        require(draft["target_commitish"] == sha, "Draft is for a different commit")
        require(draft["prerelease"] == prerelease, "Draft is for a different channel")
    else:
        require(tag not in tags, "Tag already exists")
        draft = github.api("releases", "POST", tag_name=tag, target_commitish=sha, name=tag,
                           body=body, draft=True, prerelease=prerelease)
    if tag not in tags:
        github.api("git/refs", "POST", ref=f"refs/tags/{tag}", sha=sha)
    require(github.list_tags().get(tag) == sha, "Conflicting tag")
    return draft


def upload_asset(release_id, name, path):
    url = f"https://uploads.github.com/{github.API_ROOT}/releases/{release_id}/assets?name={name}"
    subprocess.run(["gh", "api", "--method", "POST",
                    "-H", "Content-Type: application/octet-stream", "--input", path, url],
                   check=True, stdout=subprocess.DEVNULL)


def publish_draft(manifest, draft, body, digests):
    """Check the draft as GitHub now has it, then make it public."""
    prerelease = manifest["github"] == "prerelease"
    release_path = f'releases/{draft["id"]}'
    draft = github.api(release_path)
    require(draft["draft"], "Draft is already published")
    # Uploading takes a while, and the draft could have been edited meanwhile.
    require(draft["body"] == body, "Draft changed")
    require(draft["tag_name"] == manifest["tag"], "Draft has a different tag")
    require(draft["target_commitish"] == manifest["sha"], "Draft is for a different commit")
    require(draft["prerelease"] == prerelease, "Draft is for a different channel")
    require(not missing_assets(draft, digests), "Draft is missing assets")
    require(github.list_tags().get(manifest["tag"]) == manifest["sha"], "Tag changed")
    github.api(release_path, "PATCH", draft=False, prerelease=prerelease,
               make_latest="false" if prerelease else "true")


def check_published_release(manifest, digests):
    tag = manifest["tag"]
    prerelease = manifest["github"] == "prerelease"
    release = github.find_release(tag)
    require(release and not release["draft"], "Release is not public")
    require(release["prerelease"] == prerelease, "Release is on the wrong channel")
    require(github.list_tags().get(tag) == manifest["sha"], "Tag is on the wrong commit")
    require(len(release["assets"]) == len(digests), "Unexpected number of assets")
    github.check_release_assets(release, digests)

    # GitHub has no "latest" release to ask for until there is a stable one.
    has_stable = any(not other["draft"] and not other["prerelease"]
                     for page in github.pages("releases") for other in page)
    latest_tag = github.api("releases/latest")["tag_name"] if has_stable else None
    require((latest_tag == tag) == (not prerelease), "Unexpected Latest release")
    report(f'Verified tag, channel, Latest and all assets at {release["html_url"]}')


def publish(manifest):
    paths, digests = collect_assets(manifest)
    body = (f'Openergo {manifest["tag"]} from {manifest["sha"]}\n\n'
            f'<!-- run {manifest["run"]} manifest {env["MANIFEST_SHA256"]} -->')

    release = github.find_release(manifest["tag"])
    if not release or release["draft"]:
        draft = create_or_resume_draft(manifest, release, body)
        for name in sorted(discard_partial_uploads(draft, digests)):
            upload_asset(draft["id"], name, paths[name])
        publish_draft(manifest, draft, body, digests)
    check_published_release(manifest, digests)


if __name__ == "__main__":
    publish(load_verified_manifest(["sources", "deb", "srpm"]))
