"""What the three COPR steps share: build status and the files that record an upload.

COPR gives every upload a new build, so uploading twice must be avoided. The copr job
therefore keeps a journal in the workflow run's artifacts, which cannot be edited:

  intent.json   what is about to be uploaded, saved before the upload
  receipt.json  the intent and the COPR build ID, saved after the upload

An intent without a receipt means that an upload may or may not have happened.
"""
from http.client import HTTPException
import json
from pathlib import Path
from time import sleep
from urllib.error import HTTPError
from urllib.request import urlopen

from .actions import require

HOST = "https://copr.fedorainfracloud.org"
TARGETS = ["fedora-44-x86_64", "fedora-45-x86_64"]
INTENT = Path("intent.json")
RECEIPT = Path("receipt.json")
RETRY_DELAYS = (5, 10, 20, 40, 80)


def get(path):
    """Read from the COPR API, retrying network errors, HTTP 429 and HTTP 5xx."""
    for delay in (*RETRY_DELAYS, None):
        try:
            with urlopen(f"{HOST}/api_3/{path}", timeout=30) as response:
                return json.load(response)
        # OSError covers connection errors and timeouts, and HTTPError is one too.
        except (OSError, HTTPException) as error:
            permanent = isinstance(error, HTTPError) and error.code != 429 and error.code < 500
            if permanent or delay is None:
                raise
            print(f"COPR request failed, retrying in {delay} seconds: {error}", flush=True)
        sleep(delay)


def build_url(intent, build_id):
    return f'{HOST}/coprs/{intent["owner"]}/{intent["project"]}/build/{build_id}/'


def status(intent, build_id):
    """Return a build's COPR state, after checking that it is the build we intended."""
    require(type(build_id) is int and build_id > 0, "Invalid build ID")
    build = get(f"build/{build_id}")
    require(build["id"] == build_id, "Different COPR build")
    require(build["ownername"] == intent["owner"], "Different COPR owner")
    require(build["projectname"] == intent["project"], "Different COPR project")
    require(sorted(build["chroots"]) == TARGETS, "Different COPR targets")

    # COPR only knows the package name and version once it has imported the SRPM. A build
    # can fail or be canceled before that.
    state = build["state"]
    package = build["source_package"]
    if state == "succeeded":
        require(package["version"], "Missing source NVR")
    if package["name"] or package["version"]:
        require(package["name"] == "openergo", "Wrong COPR source name")
    if package["version"]:
        # COPR may report the version with or without the SRPM's dist tag.
        versions = (intent["version"], intent["version"] + ".fc44")
        require(package["version"] in versions, "Wrong COPR source version")

    # Do not rely on the overall state alone. Every target must have succeeded.
    if state == "succeeded":
        for target in TARGETS:
            result = get(f"build-chroot?build_id={build_id}&chrootname={target}")
            require(result["name"] == target, f"Unexpected result for {target}")
            require(result["state"] == "succeeded", f"Unverified {target}")
    return state
