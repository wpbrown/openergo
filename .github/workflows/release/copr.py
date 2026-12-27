"""Journal each non-idempotent upload in this run's immutable Actions artifacts."""
import json
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.request import urlopen

from release import (PUBLIC, digest, download, env, layout, output, pages,
                     report, require)

HOST = "https://copr.fedorainfracloud.org"
TARGETS = ["fedora-44-x86_64", "fedora-45-x86_64"]
INTENT = Path("intent.json")
RECEIPT = Path("receipt.json")


def get(path):
    with urlopen(f"{HOST}/api_3/{path}", timeout=30) as response:
        return json.load(response)


def status(intent, build_id):
    require(type(build_id) is int and build_id > 0, "Invalid build ID")
    build = get(f"build/{build_id}")
    require(build["id"] == build_id and build["ownername"] == intent["owner"]
            and build["projectname"] == intent["project"]
            and sorted(build["chroots"]) == TARGETS, "Different COPR build")
    package = build["source_package"]
    if package["version"]:
        require(package["name"] == "openergo" and
                package["version"] in (intent["version"], intent["version"] + ".fc44"),
                "Wrong COPR source NVR")
    state = build["state"]
    if state in ("succeeded", "failed"):
        require(package["version"], "Missing source NVR")
    if state == "succeeded":
        for target in TARGETS:
            result = get(f"build-chroot?build_id={build_id}&chrootname={target}")
            require(result["name"] == target and result["state"] == "succeeded", f"Unverified {target}")
    return state


def plan(m):
    name = layout(m)["srpm"][0]
    owner = env["COPR_OWNER"]
    require(re.fullmatch("[a-zA-Z0-9_-]+", owner), "Configure COPR owner")
    intent = dict(owner=owner, project=m["copr"], version=m["package"] + "-1",
                  file=name, sha256=m["files"][name], manifest=env["EXPECTED"])
    INTENT.write_text(json.dumps(intent))
    run = f'actions/runs/{m["run"]}'
    history = {a["name"]: a["id"] for page in pages(run + "/artifacts") for a in page["artifacts"]}
    # Check job history too. A deleted journal must never permit a second upload.
    for attempt in reversed(range(1, int(env["GITHUB_RUN_ATTEMPT"]))):
        jobs = [job for page in pages(f"{run}/attempts/{attempt}/jobs") for job in page["jobs"]]
        started = any(step["name"] == "Submit SRPM" and step["conclusion"] != "skipped"
                      for job in jobs if job["name"] == "copr" for step in job["steps"])
        if not started and f"intent-{attempt}" not in history:
            continue
        key = f"receipt-{attempt}"
        require(key in history and f"intent-{attempt}" in history,
                "Ambiguous COPR upload. Inspect the previous attempt before proceeding.")
        download(history[f"intent-{attempt}"], [INTENT.name], PUBLIC)
        require(json.loads((PUBLIC / INTENT).read_bytes()) == intent, "Different upload intent")
        download(history[key], [RECEIPT.name], PUBLIC)
        receipt = json.loads((PUBLIC / RECEIPT).read_bytes())
        require(receipt["intent"] == intent, "Different COPR submission")
        if status(intent, receipt["id"]) != "failed":
            RECEIPT.write_text(json.dumps(receipt))
            output(submit="false")
            return
        break
    output(submit="true")


def link(intent, build_id):
    return f'{HOST}/coprs/{intent["owner"]}/{intent["project"]}/build/{build_id}/'


def submit():
    intent = json.loads(INTENT.read_bytes())
    path = PUBLIC / intent["file"]
    require(digest(path) == intent["sha256"], "SRPM changed")
    data = dict(ownername=intent["owner"], projectname=intent["project"], chroots=TARGETS)
    Path("options.json").write_text(json.dumps(data))
    login, token = env.pop("COPR_LOGIN"), env.pop("COPR_TOKEN")
    require(login and token and not re.search(r'[\s"\\]', login + token), "Bad credentials")
    response = subprocess.check_output([
        "curl", "-q", "-fsS", "--config", "-", "-F", "json=@options.json;type=application/json",
        "-F", f"pkgs=@{path};type=application/x-rpm", HOST + "/api_3/build/create/upload"
    ], input=f'user = "{login}:{token}"\n'.encode())
    build_id = json.loads(response)["id"]
    require(type(build_id) is int and build_id > 0, "Ambiguous upload")
    RECEIPT.write_text(json.dumps(dict(id=build_id, intent=intent)))
    report(link(intent, build_id))


def watch():
    receipt = json.loads(RECEIPT.read_bytes())
    intent, build_id = receipt["intent"], receipt["id"]
    report(link(intent, build_id))
    while True:
        state = status(intent, build_id)
        print(state, flush=True)
        if state == "succeeded":
            report("Verified successful Fedora 44 and 45 x86_64 builds.")
            return
        require(state in ("pending", "starting", "running", "waiting", "importing", "forked",
                          "waiting_for_buildroot", "preparing"), f"Stopped on COPR state {state}")
        time.sleep(30)


if __name__ == "__main__":
    if sys.argv[1] == "plan":
        plan(json.loads((PUBLIC / "manifest.json").read_bytes()))
    elif sys.argv[1] == "submit":
        submit()
    else:
        watch()
