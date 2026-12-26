# Review the Windows release

Use the manual **TC5 release review** workflow on a reviewed commit, or run these commands from a fresh checkout with Python 3.10+ and the Windows build tools installed. The output folder must be empty.

```powershell
.\Build.ps1 -ReviewBundle -Output .\dist
python -I .\tools\verify_bundle.py .\dist
```

The review build compiles all five Windows binaries from source, including the adapter in `RecompLauncher/`. It verifies the upstream input helper source archive by SHA-256 before building it. The installer and the RecompLauncher ZIP share one freshly compiled runtime. During Easy Setup the adapter builds the input helper from that same pinned source using the user's own game directory as input.

The verifier checks both checksum files, the exact file list, the adapter manifest, files copied from source, and the complete embedded runtime against the ZIP. It reads the packages without running their contents. Its report records the revision and hashes. Compiler timestamps and module IDs can change between builds.

The workflow only prepares review artifacts. Before publishing, scan each exact file separately, investigate any detections, and record the report links alongside their SHA-256 hashes. Keep unresolved files out of distribution. Publish the reviewed bytes without rebuilding. A successful build or an antivirus scan alone cannot establish that a file is safe.
