# Windows PowerShell, offline. All release and package data here is synthetic.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../tc5-update.ps1"
function Expect-Rejection([scriptblock]$Test, [string]$Expected) {
    try { & $Test } catch {
        if ($_.Exception.Message -notlike $Expected) { throw }
        return
    }
    throw "Expected rejection matching $Expected"
}
function New-TestRelease {
    [pscustomobject]@{
        tag_name='v1.2.3'; draft=$false; prerelease=$false
        assets=@([pscustomobject]@{
            name=$script:TC5Setup; state='uploaded'; size=24000L
            browser_download_url="https://github.com/$script:TC5Repo/releases/download/v1.2.3/$script:TC5Setup"
            digest='sha256:' + ('a' * 64)
        })
    }
}
$info = Get-TC5UpdateInfo (New-TestRelease) '1.2.2'
if (!$info -or $info.Path -or $info.Version -ne '1.2.3' -or $info.Size -ne 24000 -or $info.Hash -ne ('a' * 64)) { throw 'Release details' }
if (Get-TC5UpdateInfo (New-TestRelease) '1.2.3') { throw 'Same version' }
if (Get-TC5UpdateInfo (New-TestRelease) '1.3.0') { throw 'Older version' }
foreach ($change in @(
    { $release.draft=$true }, { $release.prerelease=$true }, { $release.tag_name='v2.0-beta' },
    { $release.assets+= $release.assets[0] }, { $release.assets=@() },
    { $asset.name='Other.exe' }, { $asset.browser_download_url='https://example.org/Other.exe' },
    { $asset.size=0 }, { $asset.size=33MB }, { $asset.digest='missing' }, { $asset.state='new' }
)) {
    $release=New-TestRelease
    $asset=$release.assets[0]
    & $change
    Expect-Rejection { Get-TC5UpdateInfo $release '1.2.2' } '*release*'
}
Assert-TC5AssetRedirect 'https://release-assets.githubusercontent.com/test'
foreach ($location in 'https://example.org/file','http://release-assets.githubusercontent.com/file','https://objects.githubusercontent.com:8090/file','/relative') {
    Expect-Rejection { Assert-TC5AssetRedirect $location } 'Unexpected GitHub asset redirect.'
}
$stream = [IO.MemoryStream]::new([Text.Encoding]::ASCII.GetBytes('abc'))
try {
    Assert-TC5Package $stream 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    $stream.Position = 0
    Expect-Rejection { Assert-TC5Package $stream ('a' * 64) } 'Installer checksum mismatch.'
} finally { $stream.Dispose() }
$archive=[IO.Path]::GetTempFileName()
try {
    Expect-Rejection { & "$PSScriptRoot/../installer/Build-InputHelper.ps1" -Output "$archive.out" -SourceZip $archive } 'Use the original GitHub v17.10 source ZIP.'
} finally { Remove-Item -LiteralPath $archive }
'PASS release selection, asset size, edition, redirects, checksums and helper archive rejection'
