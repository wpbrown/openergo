"""The GitHub Actions side of a step: environment, failure, outputs and the run summary."""
import os

env = os.environ


def require(condition, message):
    """Fail the step with a message unless the condition holds."""
    if not condition:
        raise SystemExit(message)


def set_outputs(**values):
    """Set step outputs, which later steps read as steps.<id>.outputs.<name>."""
    with open(env["GITHUB_OUTPUT"], "a") as stream:
        for name, value in values.items():
            print(f"{name}={value}", file=stream)


def report(message):
    """Print to the log and to the summary page of the workflow run."""
    print(message, flush=True)
    with open(env["GITHUB_STEP_SUMMARY"], "a") as stream:
        print(message, file=stream)
