"""Build the alternate edition from this release's verified standard package."""
import base64, hashlib, io, json, os, re, shutil, struct, subprocess, sys
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

HERE = Path(__file__).resolve().parent
def check(ok, message):
    if not ok:
        raise ValueError(message)

def sha(b):
    return hashlib.sha256(b).hexdigest()

def patch_code(data, name):
    text = data.decode("utf-8-sig").replace("\r\n", "\n")
    for before, after in json.loads((HERE / (name + ".json")).read_text("utf-8")):
        check(text.count(before) == 1, "Review artwork layout changes in " + name)
        text = text.replace(before, after, 1)
    if name != "launcher" or "AIRPORT_PNG" in text:
        compile(text, name, "exec")
    return text.encode()

def repack(source, changes):
    check(set(changes) <= set(source.namelist()), "Missing program file")
    buf = io.BytesIO()
    with ZipFile(buf, "w", ZIP_DEFLATED, compresslevel=5) as z:
        for n in source.namelist():
            z.writestr(n, changes[n] if n in changes else source.read(n))
    with ZipFile(buf) as z:
        check(z.namelist() == source.namelist() and not z.testzip(), "Invalid payload")
        for n in z.namelist():
            check(z.read(n) == (changes[n] if n in changes else source.read(n)), n)
    return buf.getvalue()

def run(*args):
    subprocess.run(args, check=True, timeout=300)

def resources(exe, folder):
    run("powershell.exe", "-NoProfile", "-NonInteractive", "-File", HERE/"resources.ps1", exe, folder)

def csc(output, *options, console=False):
    compiler = Path(os.environ["SystemRoot"])/"Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    run(compiler, "/nologo", "/target:" + ("exe" if console else "winexe"), "/platform:x64",
        "/optimize+", "/codepage:65001", "/out:"+str(output), "/r:System.Web.Extensions.dll", *options)

def build(exe, repo, tag):
    work = exe.parent
    resources(exe, work)
    src = repo/"installer"
    out = work/("No-Artwork-"+exe.name)
    options = ["/r:System.IO.Compression.dll", "/r:System.IO.Compression.FileSystem.dll", src/"Setup.cs"]
    from no_artwork import build as convert
    keys = ["LauncherPayload","InputHelperBuildScript","InputHelperEdits","InputHelperCursorResponse"]
    path = work/"LauncherPayload"
    convert(path).replace(path)
    options.extend("/resource:"+str(work/n)+","+n for n in keys)
    csc(out, *options)
    extracted = work/"check"
    extracted.mkdir(exist_ok=True)
    resources(out, extracted)
    for n in keys:
        check((extracted/n).read_bytes() == (work/n).read_bytes(), "Embedded resource mismatch " + n)

if __name__ == "__main__":
    build(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3])
    print("Verified No-Artwork package")

