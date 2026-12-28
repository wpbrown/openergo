"""Decide whether to upload the SRPM to COPR, so that a re-run does not repeat an upload.

Runs in the copr job after check_public_asset.py. Reads COPR_OWNER, MANIFEST_SHA256
and GH_TOKEN. Always writes intent.json. Outputs submit=true if no earlier attempt of
this run uploaded the SRPM, or if COPR confirms that the earlier build failed or was
canceled. Otherwise writes that attempt's receipt.json and outputs submit=false.
"""
from datetime import datetime
import json
import re

from release_lib import copr, github
from release_lib.actions import env, require, set_outputs
from release_lib.candidate import CANDIDATE_DIR, candidate_files


def upload_jobs(run_path, attempt):
    """Return the copr jobs that GitHub lists for an attempt and that started the upload step.

    This finds the copr job and its "Submit SRPM" step by name. Keep both names in
    step with release.yml, or a retry could upload a second time.
    """
    return [job for page in github.pages(f"{run_path}/attempts/{attempt}/jobs")
            for job in page["jobs"]
            if job["name"] == "copr"
            and any(step["name"] == "Submit SRPM" and step["conclusion"] != "skipped"
                    for step in job["steps"])]


def carried_over(jobs, run_path, attempt):
    """Return whether the jobs all ran in an even earlier attempt.

    When only some jobs are re-run, GitHub also lists the others under the new attempt,
    with their old steps and times. If the times are unclear, assume that the jobs ran
    in this attempt.
    """
    attempt_started = github.api(f"{run_path}/attempts/{attempt}").get("run_started_at")
    try:
        return all(datetime.fromisoformat(job.get("started_at"))
                   < datetime.fromisoformat(attempt_started) for job in jobs)
    except (TypeError, ValueError):
        return False


def load_receipt(artifacts, attempt, intent):
    """Return an earlier attempt's receipt, after checking it was the same upload."""
    github.download_artifact(artifacts[f"intent-{attempt}"], [copr.INTENT.name], CANDIDATE_DIR)
    earlier_intent = json.loads((CANDIDATE_DIR / copr.INTENT).read_bytes())
    require(earlier_intent == intent, "Different upload intent")

    github.download_artifact(artifacts[f"receipt-{attempt}"], [copr.RECEIPT.name], CANDIDATE_DIR)
    receipt = json.loads((CANDIDATE_DIR / copr.RECEIPT).read_bytes())
    require(receipt["intent"] == intent, "Different COPR submission")
    return receipt


def plan(manifest):
    owner = env["COPR_OWNER"]
    require(re.fullmatch("[a-zA-Z0-9_-]+", owner), "Configure COPR owner")
    srpm = candidate_files(manifest)["srpm"][0]
    intent = {
        "owner": owner,
        "project": manifest["copr"],
        "version": f'{manifest["package"]}-1',
        "file": srpm,
        "sha256": manifest["files"][srpm],
        "manifest": env["MANIFEST_SHA256"],
    }
    copr.INTENT.write_text(json.dumps(intent))

    run_path = f'actions/runs/{manifest["run"]}'
    artifacts = {artifact["name"]: artifact["id"]
                 for page in github.pages(f"{run_path}/artifacts")
                 for artifact in page["artifacts"]}

    # Look for the most recent attempt that got as far as uploading.
    ambiguous = "Ambiguous COPR upload. Inspect the previous attempt before proceeding."
    found_carried_over = False
    for attempt in reversed(range(1, int(env["GITHUB_RUN_ATTEMPT"]))):
        has_intent = f"intent-{attempt}" in artifacts
        has_receipt = f"receipt-{attempt}" in artifacts
        if not has_intent and not has_receipt:
            # Check the job history too, because artifacts can be deleted.
            jobs = upload_jobs(run_path, attempt)
            if not jobs:
                continue
            if carried_over(jobs, run_path, attempt):
                found_carried_over = True
                continue
        require(has_intent and has_receipt, ambiguous)
        receipt = load_receipt(artifacts, attempt, intent)
        if copr.status(intent, receipt["id"]) not in ("failed", "canceled"):
            copr.RECEIPT.write_text(json.dumps(receipt))
            set_outputs(submit="false")
            return
        # COPR will not complete that build, so uploading again is safe.
        break
    else:
        # A job that was carried over must have run in one of the attempts.
        require(not found_carried_over, ambiguous)
    set_outputs(submit="true")


if __name__ == "__main__":
    plan(json.loads((CANDIDATE_DIR / "manifest.json").read_bytes()))
