"""Choose the release tag and package versions.

Runs first, in the prepare job, on a full checkout with tags. Fails if the version in
Cargo.toml is already released. The outputs are used by all the build jobs.
"""
from release_lib.actions import set_outputs
from release_lib.candidate import release_metadata


def main():
    metadata = release_metadata(None)
    set_outputs(tag=metadata["tag"],
                version=metadata["base"],
                native_version=metadata["package"],
                arch_version=metadata["arch"])


if __name__ == "__main__":
    main()
