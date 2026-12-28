"""Push the approved recipe to the AUR.

Runs last in the aur job, after "check_public_asset.py aur" has checked the recipe and
left it in candidate/. Reads AUR_MAINTAINER, AUR_GIT_NAME, AUR_GIT_EMAIL and the secret
AUR_SSH_KEY. Only this step has that key.

Only PKGBUILD and .SRCINFO change, in a normal push that cannot rewrite history. If the
AUR already has this recipe, nothing is pushed.
"""
import json
from pathlib import Path
import shlex
import subprocess
import tempfile

from release_lib.actions import env, report, require
from release_lib.candidate import CANDIDATE_DIR

AUR_HOST = "aur.archlinux.org"
GIT_URL = f"ssh://aur@{AUR_HOST}/openergo.git"
PACKAGE_INFO_URL = f"https://{AUR_HOST}/rpc/v5/info/openergo"
PACKAGE_PAGE = f"https://{AUR_HOST}/packages/openergo"
RECIPE_FILES = ("PKGBUILD", ".SRCINFO")

# https://archlinux.org/news/aur-migration-new-ssh-hostkeys/
HOST_KEY_FINGERPRINT = "SHA256:RFzBCUItH9LZS0cKB5UE6ceAYhBD5C8GeOBip8Z11+4"


def run(*command, **options):
    """Run a command, stop the step if it fails, and return its output."""
    result = subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE, **options)
    return result.stdout.strip()


def write_known_hosts(path):
    """Fetch the AUR's host key and save it if it is the published one."""
    keys = run("ssh-keyscan", "-t", "ed25519", AUR_HOST)
    path.write_text("".join(f"{key}\n" for key in sorted(set(keys.splitlines()))))
    # Each line is "<bits> <fingerprint> <host> (<type>)".
    fingerprints = [line.split()[1] for line in run("ssh-keygen", "-lf", path).splitlines()]
    require(fingerprints == [HOST_KEY_FINGERPRINT], "Unexpected AUR host key")


def ssh_command(private_key, directory):
    """Return an SSH command that uses only our key and the pinned host key."""
    key = directory / "key"
    key.touch(mode=0o600)
    key.write_text(private_key + "\n")
    known_hosts = directory / "known_hosts"
    write_known_hosts(known_hosts)
    return shlex.join([
        "ssh", "-F", "/dev/null", "-i", str(key),
        "-o", "IdentitiesOnly=yes",
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=yes",
        "-o", "GlobalKnownHostsFile=/dev/null",
        "-o", f"UserKnownHostsFile={known_hosts}",
    ])


def check_maintainer():
    """Check that we still own the package. Anyone can adopt an abandoned one."""
    info = json.loads(run("curl", "-fsS", PACKAGE_INFO_URL))
    require(info["resultcount"] == 1, "Package not found on the AUR")
    package = info["results"][0]
    require(package["PackageBase"] == "openergo", "Unexpected AUR package base")
    require(package["Maintainer"] == env["AUR_MAINTAINER"], "Unexpected AUR maintainer")


def push_recipe(repo, git_env):
    """Commit and push the candidate recipe, unless the AUR already has it."""
    def git(*arguments):
        return run("git", *arguments, cwd=repo, env=git_env)

    def remote_head():
        # Prints a "<commit>\t<ref>" line for every ref that ends in this name, so
        # refs/heads/backup/refs/heads/master would match too.
        lines = git("ls-remote", "--exit-code", "origin", "refs/heads/master").splitlines()
        require(len(lines) == 1, "Ambiguous AUR master branch")
        commit, ref = lines[0].split("\t")
        require(ref == "refs/heads/master", "Unexpected AUR branch")
        return commit

    for name in RECIPE_FILES:
        published = repo / name
        require(published.is_file() and not published.is_symlink(),
                f"{name} on the AUR is not a regular file")

    recipe = {name: (CANDIDATE_DIR / name).read_bytes() for name in RECIPE_FILES}
    if any((repo / name).read_bytes() != content for name, content in recipe.items()):
        # packaging/arch/compare-with-aur.sh checked the update against this commit, before
        # the maintainer approved it. Stop if anyone has pushed to the AUR since then.
        checked_head = (CANDIDATE_DIR / "aur-head").read_text().strip()
        require(git("rev-parse", "HEAD") == checked_head, "The AUR changed since validation")

        for name, content in recipe.items():
            (repo / name).write_bytes(content)
            (repo / name).chmod(0o644)
        git("add", "--", *RECIPE_FILES)
        manifest = json.loads((CANDIDATE_DIR / "manifest.json").read_bytes())
        git("-c", f'user.name={env["AUR_GIT_NAME"]}', "-c", f'user.email={env["AUR_GIT_EMAIL"]}',
            "commit", "-m", f'Update openergo to {manifest["arch"]}-{manifest["pkgrel"]}')

        require(remote_head() == checked_head, "The AUR changed before the push")
        git("push", "origin", "HEAD:master")

    head = git("rev-parse", "HEAD")
    require(remote_head() == head, "The AUR does not have the expected commit")
    report(f"Verified {PACKAGE_PAGE} at {head}")


def main():
    for name in ("AUR_MAINTAINER", "AUR_GIT_NAME", "AUR_GIT_EMAIL", "AUR_SSH_KEY"):
        require(env.get(name), f"Configure {name}")
    # Take the key out of the environment before starting any other program.
    private_key = env.pop("AUR_SSH_KEY")

    # Only this user can read a TemporaryDirectory. It is deleted even after a failure.
    with tempfile.TemporaryDirectory() as temporary:
        directory = Path(temporary)
        git_env = {**env, "GIT_SSH_COMMAND": ssh_command(private_key, directory)}
        repo = directory / "aur"
        run("git", "clone", "--branch", "master", "--single-branch", GIT_URL, repo, env=git_env)
        check_maintainer()
        push_recipe(repo, git_env)


if __name__ == "__main__":
    main()
