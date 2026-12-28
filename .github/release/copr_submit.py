"""Upload the SRPM to COPR and record the build ID.

Runs in the copr job when copr_plan.py output submit=true, after intent.json is saved as
an artifact. Reads COPR_LOGIN and COPR_TOKEN. Only this step has those secrets. Writes
receipt.json, which the next step saves.
"""
import json
from pathlib import Path
import re
import subprocess

from release_lib import copr
from release_lib.actions import env, report, require
from release_lib.candidate import CANDIDATE_DIR, sha256_file


def main():
    intent = json.loads(copr.INTENT.read_bytes())
    srpm = CANDIDATE_DIR / intent["file"]
    require(sha256_file(srpm) == intent["sha256"], "SRPM changed")
    options = Path("options.json")
    options.write_text(json.dumps({
        "ownername": intent["owner"],
        "projectname": intent["project"],
        "chroots": copr.TARGETS,
    }))

    # Give curl the credentials on stdin, not in its arguments or environment, which
    # other processes can read. They must not contain characters special to its config.
    login, token = env.pop("COPR_LOGIN"), env.pop("COPR_TOKEN")
    require(login and token, "Missing credentials")
    require(not re.search(r'[\s"\\]', login + token), "Bad credentials")
    response = subprocess.check_output([
        "curl", "-q", "-fsS", "--config", "-",
        "-F", f"json=@{options};type=application/json",
        "-F", f"pkgs=@{srpm};type=application/x-rpm",
        f"{copr.HOST}/api_3/build/create/upload",
    ], input=f'user = "{login}:{token}"\n'.encode())

    build_id = json.loads(response)["id"]
    require(type(build_id) is int and build_id > 0, "Ambiguous upload")
    copr.RECEIPT.write_text(json.dumps({"id": build_id, "intent": intent}))
    report(copr.build_url(intent, build_id))


if __name__ == "__main__":
    main()
