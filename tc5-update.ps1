param([int]$WaitFor = 0, [string]$Package, [string]$Digest)
$script:TC5Version = '1.0.31-preview.2'

function Get-TC5Update([version]$Installed = ($script:TC5Version -replace "-preview[.][0-9]+$", "")) {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $repo = 'davidptrssvea/Time-Crisis-5-Launcher'
    $release = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -UserAgent 'TC5-Launcher' -TimeoutSec 20
    if ($release.prerelease -or $release.draft -or $release.tag_name -cnotmatch '^v(\d+\.\d+\.\d+)$') {
        throw 'Unexpected release metadata.'
    }
    $version = $Matches[1]
    if ([version]$version -lt $Installed -or
        ([version]$version -eq $Installed -and $script:TC5Version -notlike "$version-preview.*")) { return }
    $file = 'Time-Crisis-5-Launcher-Setup.exe'
    $url = "https://github.com/$repo/releases/download/v$version/$file"
    $assets = @($release.assets | Where-Object { $_.name -ceq $file -and $_.browser_download_url -ceq $url })
    if ($assets.Count -ne 1 -or $assets[0].digest -notmatch '^sha256:([a-f0-9]{64})$') {
        throw 'The latest stable release has no verifiable installer yet. Please try again later.'
    }
    $hash = $Matches[1]
    $path = Join-Path ([IO.Path]::GetTempPath()) ("TC5Setup-" + [guid]::NewGuid().ToString('N') + '.exe')
    try {
        Invoke-WebRequest $url -UseBasicParsing -OutFile $path -TimeoutSec 90 -UserAgent 'TC5-Launcher'
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hash) { throw 'Installer checksum mismatch.' }
        [pscustomobject]@{Version=$version;Path=$path;Hash=$hash}
    } catch {
        [IO.File]::Delete($path)
        throw
    }
}

if ($WaitFor) {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName PresentationFramework
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Package)) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($Package) -notmatch '^TC5Setup-[a-f0-9]{32}\.exe$') { throw 'Unexpected installer path.' }
    try {
        $owner = Get-Process -Id $WaitFor -ErrorAction SilentlyContinue
        if ($owner -and !$owner.WaitForExit(30000)) { throw 'Close your launcher before updating.' }
        if ($Digest -notmatch '^[a-f0-9]{64}$' -or (Get-FileHash -LiteralPath $Package).Hash -ne $Digest) { throw 'Installer checksum mismatch.' }
        $setup = Start-Process -FilePath $Package -ArgumentList @('--install', ('"'+$PSScriptRoot+'"')) -WindowStyle Hidden -Wait -PassThru
        if ($setup.ExitCode) { throw 'Setup failed. Close all game windows, check your connection and try again. See Logs\latest-setup.log.' }
        Start-Process -FilePath (Join-Path $PSScriptRoot 'Play Time Crisis 5.exe') -WorkingDirectory $PSScriptRoot
    } catch {
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Time Crisis 5 update')
    } finally { [IO.File]::Delete($Package) }
}
