# Release scripts

These scripts choose the version of a release, validate it and publish it. They run
only as steps of [`release.yml`](../workflows/release.yml), use only Python's standard
library, and leave building to the Bash scripts in [`packaging`](../../packaging/README.md).

A release is started by hand, for the `rc` or `stable` channel. Release candidates
become GitHub prereleases and go to the COPR project `openergo-preview`. Stable
releases become the latest GitHub release and go to COPR `openergo` and the AUR.

## Jobs

```
prepare ─┬─ deb ──────────────────────┐
         ├─ arch ─────────────────────┼─ validate ══ github ══╦══ copr
         └─ srpm ── fedora-44, -45 ───┘                       ╚══ aur (stable only)
```

Jobs after `══` wait for the owner's approval in the `release` environment. Earlier jobs
have only a read-only GitHub token. They cannot write to the repository and have no
publishing credentials.

| Job | Script | Reads | Writes |
| --- | --- | --- | --- |
| prepare | `prepare.py` | `Cargo.toml`, Git tags, workflow inputs | Outputs: tag and package versions |
| deb, arch, srpm, fedora | `fetch_artifact.py` | An earlier job's artifact | `target/package/sources/` |
| validate | `validate.py` | Artifacts of all build jobs | `manifest.json` and its digest |
| github | `publish_github.py` | Manifest, sources, DEB, SRPM | Tag and GitHub release |
| copr, aur | `check_public_asset.py` | Manifest, SRPM or recipe, public release | `candidate/` |
| copr | `copr_plan.py` | Artifacts and jobs of earlier attempts | `intent.json`, and `receipt.json` if an earlier upload still counts |
| copr | `copr_submit.py` | `intent.json`, SRPM | COPR build, `receipt.json` |
| copr | `copr_watch.py` | `receipt.json` | Nothing. Waits for the build |
| aur | `publish_aur.py` | Recipe in `candidate/` | Commit in the AUR repository |

Each job runs on a fresh machine, so files move between jobs only as workflow
artifacts. Code shared by the scripts is in `release_lib/`.

## The manifest

`validate.py` writes `manifest.json`, which lists the versions, destinations and
SHA-256 of every file from the build jobs. The validate job passes the manifest's own
digest to the publishing jobs. Each one downloads the manifest again, checks that digest,
and checks its files against the manifest.

GitHub's `release` environment approves a job, not a digest. The owner's private release
tool covers that gap. Before approving, it checks the manifest against the digest from
the validate job and shows it to the owner.

The `.sha256` files on GitHub are generated at publication and are not in the manifest.

The version keys are `base` (0.4.0), `package` (0.4.0~rc2) and `arch` (0.4.0rc2). The
workflow calls the same values `VERSION`, `NATIVE_VERSION` and `ARCH_VERSION`.

## Retries

Re-run only the failed publishing job, with "Re-run" on that job in the same workflow
run. This keeps the original manifest and files. Every publisher first looks at what is
already public and continues from there. If a COPR upload may or may not have happened,
`copr_plan.py` stops, and someone has to check COPR by hand.

Starting a new workflow run is not a retry. It builds new files, and the protection
against uploading to COPR twice only covers the attempts of one run.

## Names that must not change

These names are looked up by the scripts, or by the owner's private release tool:

- the workflow path `.github/workflows/release.yml` and its inputs `channel`, `revision`
  and `pkgrel`
- the jobs `prepare`, `deb`, `arch`, `srpm`, `fedora-44`, `fedora-45`, `validate`,
  `github`, `copr` and `aur`
- the steps `Submit SRPM` and `Manifest <sha256>`
- the artifacts `manifest-<sha256>`, `intent-<attempt>` and `receipt-<attempt>`
- the environment `release`
- the keys in `manifest.json`, `intent.json` and `receipt.json`
