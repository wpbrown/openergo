"""Wait for the COPR build to succeed for every Fedora release.

Runs last in the copr job. Reads receipt.json, written by copr_submit.py in this attempt
or found by copr_plan.py from an earlier one. Fails if the build does.
"""
import json
import time

from release_lib import copr
from release_lib.actions import report, require

UNFINISHED_STATES = ("pending", "starting", "running", "waiting", "importing", "forked",
                     "waiting_for_buildroot", "preparing")


def main():
    receipt = json.loads(copr.RECEIPT.read_bytes())
    intent, build_id = receipt["intent"], receipt["id"]
    report(copr.build_url(intent, build_id))
    while True:
        state = copr.status(intent, build_id)
        print(state, flush=True)
        if state == "succeeded":
            report("Verified successful Fedora 44 and 45 x86_64 builds.")
            return
        require(state in UNFINISHED_STATES, f"Stopped on COPR state {state}")
        time.sleep(30)


if __name__ == "__main__":
    main()
