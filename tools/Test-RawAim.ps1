# Run in a clean Windows PowerShell process. Pass the extracted launcher
# directory to exercise its compiled input router without a game or gun.
param([string]$Runtime)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../tc5-settings.ps1"
$devices = @(
    [pscustomobject]@{ IsMouse = $true; Path = 'desktop' }
    [pscustomobject]@{ IsMouse = $true; Path = 'gun' }
    [pscustomobject]@{ IsMouse = $false; Path = 'pad' }
)
$config = [IO.Path]::GetTempFileName()
try {
    Set-Content -LiteralPath $config -Encoding ASCII -Value @('P1Mode=RAWINPUT','P1DeviceName=desktop')
    if ((Get-TC5RawMouse $config $devices).Path -ne 'desktop') { throw 'Existing P1 selection' }
    if ((Get-TC5RawMouse $config $devices 'GUN').Path -ne 'gun') { throw 'Explicit selection' }
    foreach ($invalid in 'pad','disconnected') {
        try { Get-TC5RawMouse $config $devices $invalid; throw 'Unexpected fallback' }
        catch { if ($_.Exception.Message -notlike '*gun is unavailable*') { throw } }
    }
} finally { Remove-Item -LiteralPath $config }
if ((Get-TC5RawMouse $config $devices 'gun').Path -ne 'gun') { throw 'Direct mode needs config' }
'PASS automatic, explicit, missing, non-mouse and disconnected devices'
if (!$Runtime) { return }

$script:TC5Root = $Runtime
Initialize-TC5LocalInput
Add-Type -AssemblyName System.Drawing
$assembly = [TC5LocalCoop.PlayerProfile].Assembly
$cab = $assembly.GetType('TC5LocalCoop.Cabinet')
$router = $assembly.GetType('TC5LocalCoop.Router')
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
function New-TestCabinet([string]$Token) {
    $profile = [TC5LocalCoop.PlayerProfile]::new()
    $profile.DevicePath = 'gun'
    $profile.TriggerToken = $Token
    $profile.Bindings = [Collections.Generic.Dictionary[string,string]]::new()
    foreach ($pair in (Get-TC5RoutedBindings).GetEnumerator()) {
        $profile.Bindings.Add($pair.Key,$pair.Value)
    }
    $cab.GetConstructors($flags)[0].Invoke(@([IntPtr]::Zero,$profile,[uint32]0))
}
# Seed synthetic device handles without registering a system Raw Input sink.
foreach ($count in 1,2) {
    $players = [Array]::CreateInstance($cab,$count)
    $paths = [Collections.Generic.Dictionary[IntPtr,string]]::new()
    for ($i=0; $i -lt $count; $i++) {
        $players[$i] = New-TestCabinet "1:trigger$i"
        $paths.Add([IntPtr]($i+10),"trigger$i")
    }
    $paths.Add([IntPtr]90,'other')
    $instance = [Runtime.Serialization.FormatterServices]::GetUninitializedObject($router)
    $router.GetField('paths',$flags).SetValue($instance,$paths)
    $router.GetField('cabinets',$flags).SetValue($instance,$players)
    $route = $router.GetMethod('RouteTrigger',$flags)
    if ($route.Invoke($instance,@([IntPtr]90,1,$true))) { throw 'Other device fired' }
    for ($i=0; $i -lt $count; $i++) {
        foreach ($down in $true,$true,$false) {
            if (!$route.Invoke($instance,@([IntPtr]($i+10),1,$down))) { throw 'Button lost' }
        }
        for ($j=0; $j -lt $count; $j++) {
            if ($cab.GetField('TriggerPresses',$flags).GetValue($players[$j]) -ne [int]($j -le $i)) {
                throw 'Duplicate, missing or misrouted shot'
            }
        }
    }
    "PASS $count player trigger routing and held trigger"
}
$bounds = [Drawing.Rectangle]::new(440,0,2560,1440)
$desktop = [Drawing.Rectangle]::new(0,0,3440,1440)
$player = $players[0]
$cab.GetField('Bounds',$flags).SetValue($player,$bounds)
foreach ($window in $true,$false) {
    $cab.GetField('Profile',$flags).GetValue($player).AbsoluteToWindow = $window
    foreach ($x in 440,1000,1720,2999) {
        $normalized = if ($window) { ($x-440)/2559 } else { $x/3439 }
        $cab.GetMethod('PointAt',$flags).Invoke($player,@([int]($normalized*65535),32768,$desktop,$false))
        $point = $cab.GetProperty('SightPosition',$flags).GetValue($player,$null)
        if ($point.X -ne $x -or $point.Y -ne 720) { throw "Mapping error at $x" }
    }
}
'PASS window and desktop calibration at 3440x1440'
