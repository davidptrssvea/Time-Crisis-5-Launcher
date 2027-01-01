"""Build the RecompLauncher ZIP from the standard setup resources extracted by edition.py."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import os
import re
import subprocess
import sys

source = Path(__file__).resolve().parent
work, output = (Path(arg).resolve() for arg in sys.argv[1:])
compiler = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
subprocess.run([compiler, "/nologo", "/target:exe", "/platform:x64", "/optimize+",
                "/out:" + str(work / "Arcade.exe"), source / "Arcade.cs"], check=True)

# edition.py replaces LauncherPayload with the alternate edition. Read the
# standard installer separately so the bundle retains the standard artwork.
resources = work / "standard-resources"
resources.mkdir(exist_ok=True)
subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-File",
                source.parent / ".github/no-artwork/resources.ps1",
                work / "Time-Crisis-5-Launcher-Setup.exe", resources], check=True)

files = {name: (source / name).read_bytes() for name in ("Arcade.cs", "tc5.ps1", "recomplauncher.json")}
files["Arcade.exe"] = (work / "Arcade.exe").read_bytes()
for resource, name in [
    ("InputHelperBuildScript", "installer/Build-InputHelper.ps1"),
    ("InputHelperEdits", "installer/input-helper-edits.json"),
    ("InputHelperCursorResponse", "Input/TC5CursorResponse.cs"),
]:
    files[name] = (resources / resource).read_bytes()
with ZipFile(resources / "LauncherPayload") as payload:
    for entry in payload.infolist():
        name = entry.filename.replace("\\", "/")
        if entry.is_dir():
            continue
        if name.startswith("/") or ":" in name or ".." in name.split("/") or "runtime/" + name in files:
            raise ValueError("Invalid runtime path")
        files["runtime/" + name] = payload.read(entry)

update = files["runtime/tc5-update.ps1"].decode("utf-8-sig")
version = re.search(r"\$script:TC5Version = '(\d+\.\d+\.\d+)'", update).group(1)
if os.getenv("GITHUB_REF_TYPE") == "tag" and os.environ["GITHUB_REF_NAME"] != "v" + version:
    raise ValueError("Tag does not match the launcher version")
readme = "RecompLauncher-Readme.txt"
files[readme] = (source / readme).read_bytes().replace(b"@VERSION@", version.encode("ascii"))
archive = output / ("Time-Crisis-5-RecompLauncher-Windows-x64-v" + version + ".zip")
with ZipFile(archive, "w", ZIP_DEFLATED) as bundle:
    for name in sorted(files):
        bundle.writestr(name, files[name])
with ZipFile(archive) as check:
    if check.testzip() or any(check.read(name) != data for name, data in files.items()):
        raise ValueError("Bundle verification failed")
print("Verified", archive.name)
