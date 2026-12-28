"""Publish only files named by the validated manifest. Never execute artifact code."""
import json
from pathlib import Path
import subprocess
import sys

from release import (PUBLIC, REPO, ROOT, api, digest, env, github_assets, layout, pages,
                     report, require, select_tag, verified)


def tags():
    return {t["name"]: t["commit"]["sha"] for page in pages("tags") for t in page}


def release(tag):
    matches = [r for page in pages("releases") for r in page if r["tag_name"] == tag]
    require(len(matches) <= 1, "Ambiguous release")
    return matches[0] if matches else None


def check_assets(record, files, draft=False):
    assets = {a["name"]: a for a in record["assets"]}
    if draft:
        unexpected = assets.keys() - files.keys()
        require(not unexpected, f"Unexpected draft assets: {sorted(unexpected)}")
    for name, sha in files.items():
        if draft and name not in assets:
            continue
        asset = assets[name]
        require(asset["state"] == "uploaded" and asset["digest"] == "sha256:" + sha,
                f"Conflicting asset: {name}")
    return files.keys() - assets.keys()


def public_asset(m, group):
    original = layout(m)[group][0]
    name = github_assets(m)[original]
    expected = m["files"][original]
    record = release(m["tag"])
    require(record and not record["draft"] and tags().get(m["tag"]) == m["sha"]
            and record["prerelease"] == (m["github"] == "prerelease"), "Wrong public release")
    check_assets(record, {name: expected})
    subprocess.run(["gh", "release", "download", m["tag"], "-R", REPO, "--pattern", name,
                    "--dir", "published"], check=True)
    require(digest(Path("published") / name) == expected, "Public download mismatch")
    report(f'Verified {name} at {record["html_url"]}')


def publish(m):
    tag, sha = m["tag"], m["sha"]
    preview = m["github"] == "prerelease"
    names = github_assets(m)
    require(m["public"] == list(names) and m["github_assets"] == names,
            "Unexpected public asset list")
    files = {}
    uploads = {}
    for original, name in names.items():
        uploads[name] = PUBLIC / original
        files[name] = m["files"][original]
        sidecar = PUBLIC / (name + ".sha256")
        sidecar.write_text(f"{files[name]}  {name}\n")
        uploads[sidecar.name] = sidecar
        files[sidecar.name] = digest(sidecar)

    record = release(tag)
    refs = tags()
    marker = f'Openergo {tag} from {sha}\n\n<!-- run {m["run"]} manifest {env["EXPECTED"]} -->'
    if not record or record["draft"]:
        require(select_tag(m["base"], refs.keys() - {tag}, not preview) == tag,
                "Version sequence changed")
        if record:
            require(record["body"] == marker and record["target_commitish"] == sha
                    and record["prerelease"] == preview, "Unrelated draft")
        else:
            require(tag not in refs, "Tag already exists")
            record = api("releases", "POST", tag_name=tag, target_commitish=sha, name=tag,
                         body=marker, draft=True, prerelease=preview)
        if tag not in refs:
            api("git/refs", "POST", ref=f"refs/tags/{tag}", sha=sha)
        require(tags().get(tag) == sha, "Conflicting tag")
        for name in sorted(check_assets(record, files, draft=True)):
            subprocess.run(["gh", "api", "--method", "POST", "-H",
                            "Content-Type: application/octet-stream", "--input", uploads[name],
                            f'https://uploads.github.com/{ROOT}/releases/{record["id"]}/assets?name={name}'],
                           check=True, stdout=subprocess.DEVNULL)
        draft = api(f'releases/{record["id"]}')
        require(draft["draft"] and draft["body"] == marker and not check_assets(draft, files, True)
                and tags().get(tag) == sha, "Draft changed")
        api(f'releases/{record["id"]}', "PATCH", draft=False, prerelease=preview,
            make_latest="false" if preview else "true")

    record = release(tag)
    require(record and not record["draft"] and record["prerelease"] == preview
            and tags().get(tag) == sha and len(record["assets"]) == len(files), "Release mismatch")
    check_assets(record, files)
    # A project with only RCs has no /latest endpoint yet.
    stable = any(not r["draft"] and not r["prerelease"] for page in pages("releases") for r in page)
    latest = api("releases/latest")["tag_name"] if stable else None
    require((latest == tag) == (not preview), "Unexpected Latest release")
    report(f'Verified tag, channel, Latest and all assets at {record["html_url"]}')


if __name__ == "__main__":
    job = sys.argv[1]
    groups = {"github": ["sources", "deb", "srpm"], "copr": ["srpm"], "aur": ["arch"]}[job]
    manifest = verified(groups)
    require(job != "aur" or manifest["aur"], "AUR requires a stable release")
    if job == "github":
        publish(manifest)
    else:
        public_asset(manifest, "sources" if job == "aur" else "srpm")
