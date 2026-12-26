param(
    [string]$InputHelper,
    [switch]$ReviewBundle,
    [string]$Output = (Join-Path $PSScriptRoot '..')
)
$ErrorActionPreference = 'Stop'
if ($ReviewBundle -and $InputHelper) { throw 'Review builds require the pinned input helper source.' }
if ($ReviewBundle -and (Test-Path -LiteralPath $Output) -and (Get-ChildItem -LiteralPath $Output -Force)) {
    throw 'Select an empty output directory for a review build.'
}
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
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
[void][IO.Directory]::CreateDirectory($Output)

function Compile([string]$Compiler, [string[]]$Arguments) {
    & $Compiler @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Compiler failed with exit code $LASTEXITCODE." }
}

try {
    if ($env:GITHUB_ACTIONS) { Write-Host '::notice::Starting pinned input helper build' }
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
    if ($env:GITHUB_ACTIONS) { Write-Host '::notice::Input helper built. Starting native compiler' }
    # Wait for the compiler command, independently of any long-lived Visual Studio services.
    Push-Location -LiteralPath $native
    try {
        & "$env:SystemRoot\System32\cmd.exe" /d /c build.cmd
        if ($LASTEXITCODE -ne 0) { throw "Native build failed with exit code $LASTEXITCODE." }
    } finally { Pop-Location }
    if ($env:GITHUB_ACTIONS) { Write-Host '::notice::Native compiler finished. Building .NET programs' }
    Copy-Item -LiteralPath (Join-Path $native 'd3d9.dll') -Destination (Join-Path $payload 'TC5\Binaries\Win64\d3d9.dll')

    Compile $csc @('/nologo','/target:winexe','/optimize+',"/out:$payload\Play Time Crisis 5.exe","$root\Launcher.cs")
    Compile $csc @('/nologo','/target:winexe','/optimize+',"/out:$payload\TC5Crosshair.exe","$root\TC5Crosshair.cs","$root\Input\TC5CursorResponse.cs")
    Compile $csc @('/nologo','/target:winexe','/platform:x64','/optimize+',"/out:$payload\Input\TC5LocalInput.exe",
        '/main:TC5LocalCoop.Program','/reference:System.Web.Extensions.dll',"/reference:$dsCore","$root\Input\TC5LocalInput.cs",
        "$root\Input\TC5Gamepad.cs","$root\Input\TC5CursorResponse.cs","$root\Input\TC5Recoil.cs","$root\TC5Crosshair.cs")
    '@start "" "%~dp0Play Time Crisis 5.exe" --settings' | Set-Content -LiteralPath (Join-Path $payload 'Settings.bat') -Encoding ascii

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Add-Type -AssemblyName System.IO.Compression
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
    $checksums = @("$hash  $([IO.Path]::GetFileName($setup))")
    if ($ReviewBundle) {
        if ($env:GITHUB_ACTIONS) { Write-Host '::notice::Installer built. Packaging RecompLauncher' }
        # Both packages use the same newly compiled payload. Never import an earlier release.
        $versionLine = Select-String -LiteralPath "$root\tc5-update.ps1" -Pattern '^\$script:TC5Version = ''(\d+\.\d+\.\d+)''$'
        if (@($versionLine).Count -ne 1) { throw 'Expected one stable TC5 version.' }
        $version = $versionLine.Matches[0].Groups[1].Value
        $package = Join-Path $stage 'package'
        [void][IO.Directory]::CreateDirectory($package)
        Copy-Item -LiteralPath $payload -Destination "$package\runtime" -Recurse
        foreach ($file in 'Arcade.cs','tc5.ps1','recomplauncher.json') {
            Copy-Item -LiteralPath "$root\RecompLauncher\$file" -Destination $package
        }
        foreach ($file in 'installer\Build-InputHelper.ps1','installer\input-helper-edits.json','Input\TC5CursorResponse.cs') {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$package\$file"))
            Copy-Item -LiteralPath "$root\$file" -Destination "$package\$file"
        }
        Compile $csc @('/nologo','/target:exe','/platform:x64',"/out:$package\Arcade.exe","$package\Arcade.cs")
        @(
            "Time Crisis 5 v$version"
            'Use RecompLauncher on Windows x64. Choose your own folder containing TC5 and Data.'
            'Easy Setup downloads the pinned input helper source and builds it locally.'
            'Play starts the game directly. No game files are included.'
        ) | Set-Content -LiteralPath "$package\RecompLauncher-Readme.txt" -Encoding ascii
        $name = "Time-Crisis-5-RecompLauncher-Windows-x64-v$version.zip"
        $bundle = Join-Path $Output $name
        # Windows PowerShell 5.1 can write backslashes with CreateFromDirectory.
        $archive = [IO.Compression.ZipFile]::Open($bundle, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($item in Get-ChildItem -LiteralPath $package -File -Recurse) {
                $entry = $item.FullName.Substring($package.Length + 1).Replace('\','/')
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $item.FullName, $entry)
            }
        } finally { $archive.Dispose() }
        $digest = (Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash.ToLowerInvariant()
        "$digest  $name" | Set-Content -LiteralPath "$bundle.sha256" -Encoding ascii
        $checksums += "$digest  $name"
    }
    $checksums | Set-Content -LiteralPath (Join-Path $Output 'SHA256SUMS.txt') -Encoding ascii
} finally {
    $expectedRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    $resolved = (Resolve-Path -LiteralPath $stage).Path
    if ($resolved.StartsWith($expectedRoot, [StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $resolved) -match '^TC5LauncherBuild-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
