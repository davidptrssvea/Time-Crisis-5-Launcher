param(
    [string]$InputHelper,
    [string]$Output = (Join-Path $PSScriptRoot '..')
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $framework 'csc.exe'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
if (-not $vs) { throw 'Install Visual Studio Build Tools with Desktop development with C++.' }
$vc = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$stage = Join-Path ([IO.Path]::GetTempPath()) ('TC5LauncherBuild-' + [Guid]::NewGuid().ToString('N'))
$native = Join-Path $stage 'native'
$payload = Join-Path $stage 'payload'
[void][IO.Directory]::CreateDirectory($native)
[void][IO.Directory]::CreateDirectory((Join-Path $payload 'Input'))
[void][IO.Directory]::CreateDirectory((Join-Path $payload 'TC5\Binaries\Win64'))
$Output = [IO.Path]::GetFullPath($Output)
[void][IO.Directory]::CreateDirectory($Output)

function Compile([string]$Compiler, [string[]]$Arguments) {
    & $Compiler @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Compiler failed with exit code $LASTEXITCODE." }
}

try {
    if ($InputHelper) {
        $helper = (Resolve-Path -LiteralPath $InputHelper).Path
    } else {
        $helper = Join-Path $stage 'input-helper'
        & (Join-Path $root 'installer\Build-InputHelper.ps1') -Output $helper
    }
    $dsCore = Join-Path $helper 'DsCore.dll'
    if (-not (Test-Path -LiteralPath $dsCore -PathType Leaf)) { throw 'InputHelper must contain DsCore.dll.' }
    foreach ($file in 'tc5-home.xaml','skyline.png','tc5-update.ps1','tc5-menu.xaml','tc5-menu.ps1','tc5-settings.ps1','tc5-local-coop.ps1','tc5-pause.ps1','openssl.cnf','README.md') {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $payload
    }
    foreach ($name in [IO.Directory]::GetFiles((Join-Path $root 'Input'))) {
        if ([IO.Path]::GetExtension($name) -in '.h','.cpp','.def') { Copy-Item -LiteralPath $name -Destination $native }
    }
    @"
@call "$vc" >nul
@if errorlevel 1 exit /b 1
@cl /nologo /LD /O2 /EHsc /std:c++17 /W4 TC5MouseCompat.cpp /link /DEF:TC5MouseCompat.def /OUT:d3d9.dll user32.lib gdi32.lib
"@ | Set-Content -LiteralPath (Join-Path $native 'build.cmd') -Encoding ascii
    $build = Start-Process cmd.exe -WorkingDirectory $native -WindowStyle Hidden -ArgumentList @('/d','/c','build.cmd') -RedirectStandardOutput (Join-Path $native 'build.log') -RedirectStandardError (Join-Path $native 'build-error.log') -PassThru
    $build.WaitForExit()
    if ($build.ExitCode -ne 0) { Get-Content (Join-Path $native 'build.log'),(Join-Path $native 'build-error.log'); throw 'Native compatibility module failed to build.' }
    Copy-Item -LiteralPath (Join-Path $native 'd3d9.dll') -Destination (Join-Path $payload 'TC5\Binaries\Win64\d3d9.dll')

    Compile $csc @('/nologo','/target:winexe','/optimize+',"/out:$payload\Play Time Crisis 5.exe","$root\Launcher.cs")
    Compile $csc @('/nologo','/target:winexe','/optimize+',"/out:$payload\TC5Crosshair.exe","$root\TC5Crosshair.cs","$root\Input\TC5CursorResponse.cs")
    Compile $csc @('/nologo','/target:winexe','/platform:x64','/optimize+',"/out:$payload\Input\TC5LocalInput.exe",
        '/main:TC5LocalCoop.Program','/reference:System.Web.Extensions.dll',"/reference:$dsCore","$root\Input\TC5LocalInput.cs",
        "$root\Input\TC5Gamepad.cs","$root\Input\TC5CursorResponse.cs","$root\Input\TC5Recoil.cs","$root\TC5Crosshair.cs")
    '@start "" "%~dp0Play Time Crisis 5.exe" --settings' | Set-Content -LiteralPath (Join-Path $payload 'Settings.bat') -Encoding ascii

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = Join-Path $stage 'payload.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($payload, $zip)
    $setup = Join-Path $Output 'Time-Crisis-5-Launcher-Setup.exe'
    Compile $csc @('/nologo','/target:winexe','/platform:x64','/optimize+',"/out:$setup",
        '/reference:System.IO.Compression.dll','/reference:System.IO.Compression.FileSystem.dll',
        "/resource:$zip,LauncherPayload",
        "/resource:$root\installer\Build-InputHelper.ps1,InputHelperBuildScript",
        "/resource:$root\installer\input-helper-edits.json,InputHelperEdits",
        "/resource:$root\Input\TC5CursorResponse.cs,InputHelperCursorResponse",
        "$root\installer\Setup.cs")
    $hash = (Get-FileHash -LiteralPath $setup).Hash.ToLowerInvariant()
    "$hash  $([IO.Path]::GetFileName($setup))" | Set-Content -LiteralPath (Join-Path $Output 'SHA256SUMS.txt') -Encoding ascii
} finally {
    $expectedRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    $resolved = (Resolve-Path -LiteralPath $stage).Path
    if ($resolved.StartsWith($expectedRoot, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $resolved) -match '^TC5LauncherBuild-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
