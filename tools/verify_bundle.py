"""Verify TC5 review artifacts without extracting or executing them. Python 3.10+."""
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = set("""tc5-home.xaml skyline.png tc5-update.ps1 tc5-menu.xaml tc5-menu.ps1
tc5-settings.ps1 tc5-local-coop.ps1 tc5-pause.ps1 openssl.cnf README.md""".split())
BINARIES = {
    "Arcade.exe", "runtime/Play Time Crisis 5.exe", "runtime/TC5Crosshair.exe",
    "runtime/Input/TC5LocalInput.exe", "runtime/TC5/Binaries/Win64/d3d9.dll",
}
SOURCES = {"runtime/" + name: ROOT / name for name in RUNTIME}
for name in ("Arcade.cs", "tc5.ps1", "recomplauncher.json"):
    SOURCES[name] = ROOT / "RecompLauncher" / name
for name in ("installer/Build-InputHelper.ps1", "installer/input-helper-edits.json",
             "Input/TC5CursorResponse.cs"):
    SOURCES[name] = ROOT / name
FILES = set(SOURCES) | BINARIES | {"runtime/Settings.bat", "RecompLauncher-Readme.txt"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def members(data, expected, windows=False):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        names = [e.orig_filename.replace("\\", "/") if windows else e.orig_filename for e in entries]
        require(len(names) == len(expected) and set(names) == expected, "Unexpected, missing or duplicate ZIP entry")
        require(sum(e.file_size for e in entries) < 32 * 1024**2, "Unexpected payload size")
        result = {}
        for name, entry in zip(names, entries):
            require(not (entry.flag_bits & 1) and (entry.external_attr >> 28) != 10, "Encrypted or linked entry")
            blob = archive.read(entry)
            require(bool(blob) and blob.startswith(b"MZ") == (name in BINARIES or
                    (windows and "runtime/" + name in BINARIES)), "Unexpected file type for " + name)
            result[name] = blob
        return result


def verify(folder):
    version, = re.findall(r"(?m)^\$script:TC5Version = '(\d+\.\d+\.\d+)'$",
                           (ROOT / "tc5-update.ps1").read_text(encoding="utf-8-sig"))
    bundle = f"Time-Crisis-5-RecompLauncher-Windows-x64-v{version}.zip"
    setup = "Time-Crisis-5-Launcher-Setup.exe"
    require({p.name for p in folder.iterdir()} ==
            {bundle, bundle + ".sha256", setup, "SHA256SUMS.txt"}, "Use a fresh build directory")
    installer = (folder / setup).read_bytes()
    package = (folder / bundle).read_bytes()
    hashes = {setup: digest(installer), bundle: digest(package)}
    expected = [sha + "  " + name for name, sha in hashes.items()]
    require((folder / "SHA256SUMS.txt").read_text().splitlines() == expected, "Invalid release checksums")
    require((folder / (bundle + ".sha256")).read_text().splitlines() == expected[1:], "Invalid ZIP checksum")
    files = members(package, FILES)
    for name, source in SOURCES.items():
        require(files[name] == source.read_bytes(), "Source mismatch for " + name)
    require(files["runtime/Settings.bat"].splitlines() ==
            [b'@start "" "%~dp0Play Time Crisis 5.exe" --settings'], "Unexpected settings command")
    require(files["RecompLauncher-Readme.txt"].splitlines()[0] ==
            f"Time Crisis 5 v{version}".encode(), "README version mismatch")
    manifest = json.loads(files["recomplauncher.json"])
    for mode, arg in [("prepare", "--prepare"), ("start", "--play")]:
        step = manifest[mode]
        require(step["program"] == ["Arcade.exe"] and step["args"] == [arg], "Unexpected entry point")
    require(installer.startswith(b"MZ"), "Invalid installer")
    payload = installer[installer.index(b"PK\x03\x04"):installer.rindex(b"PK\x05\x06") + 22]
    runtime = {name.removeprefix("runtime/"): data for name, data in files.items() if name.startswith("runtime/")}
    require(members(payload, set(runtime), windows=True) == runtime, "Installer and ZIP disagree")
    return {"version": version, "artifacts": hashes,
            "entries": {name: digest(files[name]) for name in sorted(files)}}


if __name__ == "__main__":
    report = verify(Path(sys.argv[1]))
    report["revision"] = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    report["modified_checkout"] = bool(subprocess.check_output(["git", "status", "--porcelain"], cwd=ROOT))
    print(json.dumps(report, indent=2))
