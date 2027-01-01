param([int]$WaitFor = 0, [string]$Package, [string]$Digest)
$script:TC5Version = '1.0.34'
$script:TC5Repo = 'davidptrssvea/Time-Crisis-5-Launcher'
$script:TC5Setup = 'Time-Crisis-5-Launcher-Setup.exe'

function Get-TC5UpdateInfo($Release, [version]$Installed) {
    if ($Release.prerelease -isnot [bool] -or $Release.prerelease -or
        $Release.draft -isnot [bool] -or $Release.draft -or
        $Release.tag_name -isnot [string] -or $Release.tag_name -cnotmatch '\Av([0-9]+\.[0-9]+\.[0-9]+)\z') {
        throw 'Unexpected release metadata.'
    }
    $version = $Matches[1]
    if ([version]$version -le $Installed) { return }
    $url = "https://github.com/$script:TC5Repo/releases/download/v$version/$script:TC5Setup"
    $assets = @($Release.assets | Where-Object { $_.name -ceq $script:TC5Setup })
    $asset = $assets[0]
    if ($assets.Count -ne 1 -or $asset.state -cne 'uploaded' -or
        $asset.browser_download_url -isnot [string] -or $asset.browser_download_url -cne $url -or
        ($asset.size -isnot [int] -and $asset.size -isnot [long]) -or $asset.size -lt 1 -or $asset.size -gt 32MB -or
        $asset.digest -isnot [string] -or $asset.digest -cnotmatch '\Asha256:([a-f0-9]{64})\z') {
        throw 'The latest stable release has no verifiable installer yet. Please try again later.'
    }
    [pscustomobject]@{Version=$version; Url=$url; Hash=$Matches[1]; Size=[long]$asset.size}
}

# Checking for updates reads metadata only. The launcher asks before downloading.
function Get-TC5Update([version]$Installed = $script:TC5Version) {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $previous = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $release = Invoke-RestMethod "https://api.github.com/repos/$script:TC5Repo/releases/latest" -UserAgent 'TC5-Launcher' -MaximumRedirection 0 -TimeoutSec 20
        Get-TC5UpdateInfo $release $Installed
    } finally { [Net.ServicePointManager]::SecurityProtocol = $previous }
}

function Assert-TC5AssetRedirect([uri]$Location) {
    if (!$Location -or !$Location.IsAbsoluteUri -or $Location.Scheme -ne 'https' -or
        !$Location.IsDefaultPort -or $Location.UserInfo -or
        $Location.IdnHost -notin 'release-assets.githubusercontent.com','objects.githubusercontent.com') {
        throw 'Unexpected GitHub asset redirect.'
    }
}

function Assert-TC5Package([IO.Stream]$Stream, [string]$Hash) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        if ($Hash -notmatch '\A[a-f0-9]{64}\z' -or [BitConverter]::ToString($sha.ComputeHash($Stream)).Replace('-','') -ne $Hash) {
            throw 'Installer checksum mismatch.'
        }
    } finally { $sha.Dispose() }
}

function Receive-TC5Update($Info) {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName System.Net.Http
    $address = "https://github.com/$script:TC5Repo/releases/download/v$($Info.Version)/$script:TC5Setup"
    if ($Info.Url -cne $address -or $Info.Version -cnotmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z' -or
        $Info.Size -lt 1 -or $Info.Size -gt 32MB) { throw 'Invalid installer details.' }
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $client = [Net.Http.HttpClient]::new($handler)
    $response = $null
    $previous = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $client.Timeout = [TimeSpan]::FromSeconds(90)
        $client.DefaultRequestHeaders.UserAgent.ParseAdd('TC5-Launcher')
        $client.MaxResponseContentBufferSize = $Info.Size
        $response = $client.GetAsync($address).GetAwaiter().GetResult()
        if ([int]$response.StatusCode -in 301,302,303,307,308) {
            $location = $response.Headers.Location
            Assert-TC5AssetRedirect $location
            $response.Dispose()
            $response = $client.GetAsync($location).GetAwaiter().GetResult()
        }
        if ([int]$response.StatusCode -ne 200) { throw 'Installer download failed.' }
        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        if ($bytes.LongLength -ne $Info.Size) { throw 'Unexpected installer size.' }
        $buffer = [IO.MemoryStream]::new($bytes, $false)
        try { Assert-TC5Package $buffer $Info.Hash } finally { $buffer.Dispose() }
    } finally {
        if ($response) { $response.Dispose() }
        $client.Dispose()
        [Net.ServicePointManager]::SecurityProtocol = $previous
    }
    [pscustomobject]@{Bytes=$bytes; Hash=$Info.Hash; Version=$Info.Version}
}

function Write-TC5Package($Info) {
    $bytes = $Info.Bytes
    $path = Join-Path ([IO.Path]::GetTempPath()) ("TC5Setup-" + [guid]::NewGuid().ToString('N') + '.exe')
    $file = [IO.File]::Open($path, 'CreateNew', 'Write', 'None')
    try {
        try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
        [pscustomobject]@{Path=$path; Hash=$Info.Hash; Version=$Info.Version}
    } catch { [IO.File]::Delete($path); throw }
}

if ($WaitFor) {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName PresentationFramework
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Package)) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($Package) -notmatch '^TC5Setup-[a-f0-9]{32}\.exe$') { throw 'Unexpected installer path.' }
    try {
        $owner = Get-Process -Id $WaitFor -ErrorAction SilentlyContinue
        if ($owner -and !$owner.WaitForExit(30000)) { throw 'Close your launcher before updating.' }
        # Keep the verified file open without write or delete sharing through launch.
        $locked = [IO.File]::Open($Package, 'Open', 'Read', 'Read')
        try {
            Assert-TC5Package $locked $Digest
            $setup = Start-Process -FilePath $Package -ArgumentList @('--install', ('"'+$PSScriptRoot+'"')) -WindowStyle Hidden -Wait -PassThru
        } finally { $locked.Dispose() }
        if ($setup.ExitCode) { throw 'Setup failed. Close all game windows, check your connection and try again. See Logs\latest-setup.log.' }
        Start-Process -FilePath (Join-Path $PSScriptRoot 'Play Time Crisis 5.exe') -WorkingDirectory $PSScriptRoot
    } catch {
        [void][Windows.MessageBox]::Show($_.Exception.Message, 'Time Crisis 5 update')
    } finally { [IO.File]::Delete($Package) }
}
