$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\tc5-local-coop.ps1')
foreach ($request in 960,1280) {
    foreach ($half in 20..59) {
        $size = Get-TC5FillWidth ($half * 16) $request
        if ($size % 16 -or $size -lt 608 -or $size -gt $request -or
            ($size + 32) -gt ($half * 32)) { throw "Invalid size $size for $half and $request" }
        if ($request + 32 -le ($half * 32) -and $size -ne $request) { throw "Unnecessary downscale" }
    }
    if ((Get-TC5FillWidth 320 $request) -ne 608) { throw '640x480 regression' }
}
'PASS: split Fill render widths, normal and safe video'
