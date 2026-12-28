"""Download the output of an earlier job for a build job: fetch_artifact.py sources|srpm

Runs before the packaging scripts, which expect these files and their .sha256 files in
target/package/sources/. Reads TAG, ARTIFACT_ID and GH_TOKEN.
"""
from pathlib import Path
import sys

from release_lib.actions import env
from release_lib.candidate import candidate_files, release_metadata, sha256_file
from release_lib.github import download_artifact


def main():
    group = sys.argv[1]
    names = candidate_files(release_metadata(env["TAG"]))[group]
    directory = Path("target/package/sources")
    directory.mkdir(parents=True)
    download_artifact(env["ARTIFACT_ID"], names, directory)
    for name in names:
        checksum = f"{sha256_file(directory / name)}  {name}\n"
        (directory / f"{name}.sha256").write_text(checksum)


if __name__ == "__main__":
    main()
