"""Check the files from all the build jobs and write the manifest for approval.

Runs in the validate job, after every build job succeeded and before any publisher.
Reads TAG, GH_TOKEN and the artifact IDs in SOURCES_ID, DEB_ID, SRPM_ID and ARCH_ID.
Writes manifest.json and outputs its SHA-256 as "digest".
"""
import json
from pathlib import Path

from release_lib.actions import env, report, set_outputs
from release_lib.candidate import (candidate_files, check_recipe, download_candidate,
                                   github_asset_names, release_metadata, sha256_file)


def main():
    manifest = release_metadata(env["TAG"])
    groups = candidate_files(manifest)
    manifest["artifacts"] = {group: env[f"{group.upper()}_ID"] for group in groups}
    manifest["files"] = download_candidate(manifest, groups)
    manifest["github_assets"] = github_asset_names(manifest)
    manifest["public"] = list(manifest["github_assets"])
    manifest["upgrade_test_only"] = groups["deb"][1]
    check_recipe(manifest)

    path = Path("manifest.json")
    path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    digest = sha256_file(path)
    set_outputs(digest=digest)

    aur_plan = "update AUR" if manifest["aur"] else "no AUR push"
    report(f'Publish GitHub {manifest["github"]} {manifest["tag"]}, '
           f'submit SRPM to {manifest["copr"]}, {aur_plan}.\n\n'
           f"Manifest SHA-256 `{digest}`\n\n"
           f"```json\n{path.read_text()}```")


if __name__ == "__main__":
    main()
