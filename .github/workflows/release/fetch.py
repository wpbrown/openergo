"""Stage the exact upstream artifact for a build job."""
from pathlib import Path
import sys
from release import digest, download, env, layout, metadata

group = sys.argv[1]
files = layout(metadata(env["TAG"]))[group]
out = Path("target/package/sources")
out.mkdir(parents=True)
download(env["ARTIFACT"], files, out)
for name in files:
    (out / (name + ".sha256")).write_text(f"{digest(out / name)}  {name}\n")
