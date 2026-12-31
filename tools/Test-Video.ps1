$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\tc5-settings.ps1')
$script:TC5Root = Join-Path ([IO.Path]::GetTempPath()) ('TC5-Video-' + [guid]::NewGuid().ToString('N'))
$cfg = Join-Path $script:TC5Root 'TC5\TimeCrisisGame\Config'
$base = Join-Path $script:TC5Root 'TC5\Engine\Config'
$culture = [Threading.Thread]::CurrentThread.CurrentCulture
try {
    [void][IO.Directory]::CreateDirectory($cfg)
    [void][IO.Directory]::CreateDirectory($base)
    [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('sv-SE')
    $file = Join-Path $script:TC5Root 'tc5-config.json'
    '{"RenderScale":85}' | Set-Content $file -Encoding ASCII
    $s = Get-TC5Settings
    if ($s.RenderHeight -ne 0 -or (Get-TC5SceneScale $s) -ne 85) { throw 'Existing scale lost' }
    if (!$s.ProtectWide) { throw 'Ultrawide default' }
    foreach ($case in @(@(3440,1440,2560),@(2560,1080,1920),@(5120,1440,2560),
                         @(1920,1080,1920),@(1366,768,1366),@(640,480,640))) {
        $size = Get-TC5FullscreenSize $case[0] $case[1] $true
        if ($size -ne "$($case[2])x$($case[1])") { throw "Fullscreen $size" }
        $desktop = Get-TC5FullscreenSize $case[0] $case[1] $false
        if ($desktop -ne "$($case[0])x$($case[1])") { throw 'Original desktop' }
    }
    $s.KeyboardBindings.Credit = 'Five'
    $s.KeyboardBindings.Start = 'One'
    $s.KeyboardBindings.LeftPedal = 'A'
    $s.KeyboardBindings.RightPedal = 'D'
    try { Assert-TC5Keyboard $s; throw 'Missed conflict' }
    catch { if ($_.Exception.Message -notmatch 'A, D') { throw } }
    $s.KeyboardDirections = 'Up','Left','Down','Right'
    Assert-TC5Keyboard $s
    Save-TC5Settings $s -Deferred
    $s = Get-TC5Settings
    if (($s.KeyboardDirections -join ',') -ne 'Up,Left,Down,Right' -or
        ($s.KeyboardBindings.Credit,$s.KeyboardBindings.Start,$s.KeyboardBindings.LeftPedal,$s.KeyboardBindings.RightPedal -join ',') -ne 'Five,One,A,D') {
        throw 'Keyboard preferences'
    }
    foreach ($percent in 50,60,75,85,100) {
        $s.RenderScale = $percent
        Save-TC5Settings $s -Deferred
        if ((Get-TC5SceneScale (Get-TC5Settings)) -ne $percent) { throw "Scale $percent" }
    }
    foreach ($height in 540,720,900,1080,1440,2160) {
        $s.RenderHeight = $height
        Save-TC5Settings $s -Deferred
        $s = Get-TC5Settings
        foreach ($res in '640x480','960x540','1280x720','1920x1080','2560x1440','3840x2160') {
            $s.Resolution = $res
            $output = [int]$res.Split('x')[1]
            $pixels = $output * (Get-TC5SceneScale $s) / 100
            if ([Math]::Abs($pixels - [Math]::Min($height,$output)) -gt 0.001) { throw "$height at $res" }
        }
    }
    if (!$s.CutsceneCompatibility) { throw 'Compatibility default' }
    $s.DepthOfField = $false
    foreach ($case in @(
        @('1920x1080',720,100,'1280x720'),
        @('3840x2160',540,85,'960x540'),
        @('1280x720',0,50,'640x360'),
        @('1920x1080',0,60,'1152x648'),
        @('640x480',0,50,'640x480'),
        @('960x540',720,100,'960x540')
    )) {
        $s.Resolution = $case[0]
        $s.RenderHeight = $case[1]
        $s.RenderScale = $case[2]
        $frame = Resolve-TC5RenderSettings $s
        if (!$frame.DepthOfField -or $frame.Resolution -ne $case[3] -or (Get-TC5SceneScale $frame) -ne 100) {
            throw "Movie-safe frame $case"
        }
        if ($s.DepthOfField -or $s.Resolution -ne $case[0] -or $s.RenderHeight -ne $case[1] -or $s.RenderScale -ne $case[2]) {
            throw 'Launch overrides changed saved settings'
        }
    }
    $s.Resolution = '1920x1080'
    $s.RenderHeight = 720
    $s.DetailLevel = 'Low'
    '[Engine.PlayerInput]' | Set-Content "$base\BaseInput.ini","$cfg\DefaultInput.ini" -Encoding ASCII
    "[SystemSettings]`r`nResX=640`r`n[Other]`r`nKeep=1" |
        Set-Content "$cfg\DefaultSystemSettings.ini","$cfg\TimeCrisisSystemSettings.ini" -Encoding ASCII
    Set-TC5EngineSettings (Resolve-TC5RenderSettings $s) $script:TC5Root -Portable
    foreach ($name in 'DefaultSystemSettings.ini','TimeCrisisSystemSettings.ini') {
        $lines = Get-Content "$cfg\$name"
        foreach ($key in 'ResX=1280','ResY=720','ScreenPercentage=100.000000','DepthOfField=True','DetailMode=0') {
            if ($lines -notcontains $key) { throw "$name missing $key" }
        }
    }
    $s.CutsceneCompatibility = $false
    Set-TC5EngineSettings (Resolve-TC5RenderSettings $s) $script:TC5Root -Portable
    foreach ($name in 'DefaultSystemSettings.ini','TimeCrisisSystemSettings.ini') {
        $lines = Get-Content "$cfg\$name"
        foreach ($key in 'ResX=1920','ResY=1080','DepthOfField=False','ScreenPercentage=66.666667','UpscaleScreenPercentage=True','Keep=1') {
            if ($lines -notcontains $key) { throw "$name missing $key" }
        }
    }
    'PASS video preferences, scene scale, viewport bounds and UE3 configuration'
} finally {
    [Threading.Thread]::CurrentThread.CurrentCulture = $culture
    if ($script:TC5Root -match '[\\/]TC5-Video-[a-f0-9]{32}$' -and (Test-Path -LiteralPath $script:TC5Root)) {
        Remove-Item -LiteralPath $script:TC5Root -Recurse -Force
    }
}
