# Launcher settings and runtime for the existing Windows game.
$script:TC5Root = $PSScriptRoot
$script:TC5GamePath = Join-Path $script:TC5Root 'TC5\Binaries\Win64\TimeCrisisGame-Win64-Shipping.exe'
$script:TC5LogPath = Join-Path $script:TC5Root 'Logs\latest-run.log'
$script:TC5GameHash = 'B2AC73E07C4A731EB50F4B09AA65269FF2642A3167FEC0455FCFD7EC46BBF173'
$script:TC5Choices = @{
    RedSpeed = @(100, 75, 50)
    RenderScale = @(50, 60, 75, 85, 100)
    RenderHeight = @(0, 540, 720, 900, 1080, 1440, 2160)
    Antialiasing = @('Off', 'MSAA2', 'MSAA4')
    Anisotropy = @(1, 2, 4, 8, 16)
    ShadowQuality = @('Off', 'Medium', 'High', 'Ultra')
    DetailLevel = @('Low', 'Medium', 'High', 'Ultra')
    AimMode = @('Cursor', 'RawDevice', 'LegacyRaw', 'Gamepad', 'Keyboard')
    GameMode = @('Solo', 'LocalCoop', 'LanHost', 'LanJoin')
    LocalLayout = @('SideBySide', 'FullscreenFit', 'FullscreenFill', 'SeparateDisplays')
    CrosshairMode = @('Off', 'Native', 'HD4K')
    CrosshairStyle = @('TacticalRed', 'ArcadeCyan', 'NeonGreen', 'WhiteDot')
    CrosshairSize = @('Small', 'Medium', 'Large')
    PlayerSide = @(1, 2)
    Difficulty = @('Arcade', 'VeryEasy', 'Easy', 'Normal', 'Hard', 'VeryHard')
    TextLanguage = @('INT', 'IND', 'ITA', 'KOR', 'POR', 'RUS', 'ESN', 'THA')
    VoiceLanguage = @('English(US)', 'Japanese')
}

$script:TC5PauseKeys = [ordered]@{ Escape = 27; Pause = 19; F9 = 120; F10 = 121; F12 = 123 }

$script:TC5Actions = [ordered]@{
    Fire       = @{ Default = 'LeftMouseButton'; Command = 'Fire'; Hold = $true }
    # The standalone shim routes this reserved exec to the title credit gate.
    LeftPedal  = @{ Default = 'T'; Command = 'DebugToggleOnline | StartPedalL | OnRelease StopPedalL'; Hold = $true }
    RightPedal = @{ Default = 'Y'; Command = 'DebugToggleOnline | StartPedalR | OnRelease StopPedalR'; Hold = $true }
    Weapon     = @{ Default = 'O'; Command = 'NextWeapon' }
    Credit     = @{ Default = 'Shift+T'; Command = 'DebugAddCredit' }
    Crosshair  = @{ Default = 'Shift+H'; Command = 'ToggleCrosshair' }
    Quit       = @{ Default = 'Ctrl+Q'; Command = 'quit' }
    Start      = @{ Default = 'One'; Command = 'DebugToggleOnline'; Hold = $true }
    Skip       = @{ Default = 'F6'; Command = 'SkipHeliTutorial 0 | GunButtonPressed'; Hold = $true }
}

$script:TC5GamepadButtons = [ordered]@{
    A = 'A'; B = 'B'; X = 'X'; Y = 'Y'
    LeftShoulder = 'LB'; RightShoulder = 'RB'; LeftTrigger = 'LT'; RightTrigger = 'RT'
    DPadUp = 'D-pad Up'; DPadDown = 'D-pad Down'; DPadLeft = 'D-pad Left'; DPadRight = 'D-pad Right'
    LeftStick = 'Left stick click'; RightStick = 'Right stick click'; Menu = 'Menu / Start'; View = 'View / Back'
}

function Get-TC5DefaultGamepad {
    [ordered]@{
        DevicePath = 'XInput:0'
        Sensitivity = 100
        GamepadStick = 'Both'
        PauseBindingVersion = 1
        GamepadBindings = [ordered]@{
            Fire = 'BothTriggers'; LeftPedal = 'LeftShoulder'; RightPedal = 'RightShoulder'; Weapon = 'X'
            Credit = 'DPadUp'; Crosshair = 'Y'; Quit = 'View'
        }
    }
}

function Get-TC5PadBindingConflict($Bindings, [string]$Action, [string]$Button) {
    foreach ($other in $Bindings.Keys) {
        if ($other -eq $Action) { continue }
        $assigned = $Bindings[$other]
        if ($assigned -eq $Button -or
            ($Button -eq 'BothTriggers' -and $assigned -in 'LeftTrigger','RightTrigger') -or
            ($assigned -eq 'BothTriggers' -and $Button -in 'LeftTrigger','RightTrigger')) {
            return $other
        }
    }
}

function Update-TC5LoadedGamepad($Profile, $Saved) {
    if ($Saved -isnot [PSCustomObject]) { return }
    $hasNewStickSetting = $Saved.GamepadStick -cin 'Both','Left','Right'
    if ($hasNewStickSetting) { $Profile.GamepadStick = $Saved.GamepadStick }
    elseif ($Saved.GamepadLeftStick -eq $true) { $Profile.GamepadStick = 'Left' }
    $sensitivity = 0
    if ([int]::TryParse([string]$Saved.Sensitivity, [ref]$sensitivity) -and $sensitivity -ge 50 -and $sensitivity -le 200) {
        $Profile.Sensitivity = $sensitivity
    }
    if ($Saved.GamepadBindings -isnot [PSCustomObject]) { return }
    $bindings = [ordered]@{}
    foreach ($action in $Profile.GamepadBindings.Keys) {
        $button = $Saved.GamepadBindings.PSObject.Properties[$action].Value
        if ($action -eq 'Credit' -and $button -eq 'Menu' -and -not $Saved.PSObject.Properties['PauseBindingVersion']) {
            $button = @('DPadUp','DPadDown','DPadLeft','DPadRight','A','B') | Where-Object {
                $_ -notin @($Saved.GamepadBindings.PSObject.Properties | Where-Object Name -ne 'Credit' | ForEach-Object Value)
            } | Select-Object -First 1
        }
        $valid = $button -cin $script:TC5GamepadButtons.Keys -or ($action -eq 'Fire' -and $button -ceq 'BothTriggers')
        $bindings[$action] = if ($valid) { $button } else { $Profile.GamepadBindings[$action] }
    }
    if (-not $hasNewStickSetting -and $bindings.Fire -eq 'RightTrigger' -and
        -not (Get-TC5PadBindingConflict $bindings 'Fire' 'BothTriggers')) { $bindings.Fire = 'BothTriggers' }
    foreach ($action in $bindings.Keys) {
        if (Get-TC5PadBindingConflict $bindings $action $bindings[$action]) { return }
    }
    $Profile.GamepadBindings = $bindings
    $Profile.PauseBindingVersion = 1
}

function Assert-TC5GamepadProfile($Profile) {
    if ($Profile.DevicePath -cnotmatch '^XInput:[0-3]$') { throw 'Choose an XInput gamepad in Settings.' }
    $bindings = $Profile.GamepadBindings
    if (-not $bindings -or @($bindings.Values | Sort-Object -Unique).Count -ne (Get-TC5DefaultGamepad).GamepadBindings.Count) {
        throw 'Assign a different gamepad button to each action.'
    }
    foreach ($action in (Get-TC5DefaultGamepad).GamepadBindings.Keys) {
        $button = $bindings[$action]
        $valid = $button -cin $script:TC5GamepadButtons.Keys -or ($action -eq 'Fire' -and $button -ceq 'BothTriggers')
        if (-not $valid) { throw "Invalid gamepad button for $action." }
        if (Get-TC5PadBindingConflict $bindings $action $button) { throw 'Assign a different gamepad button to each action.' }
    }
}

function Get-TC5RoutedBindings {
    [ordered]@{
        Fire = 'LeftMouseButton'; LeftPedal = 'T'; RightPedal = 'Y'; Weapon = 'O'
        Credit = 'B'; Crosshair = 'H'; Quit = 'Q'; Start = 'V'; Skip = 'J'
    }
}

function Get-TC5DefaultBindings {
    $bindings = [ordered]@{}
    foreach ($action in $script:TC5Actions.Keys) {
        $bindings[$action] = $script:TC5Actions[$action].Default
    }
    return $bindings
}

function Get-TC5KeyboardBindings {
    $controls = Get-TC5DefaultBindings
    $controls.Fire = 'SpaceBar'
    return $controls
}

function Assert-TC5Keyboard($settings) {
    $keys = @($settings.KeyboardDirections) + @($settings.KeyboardBindings.Values)
    $conflicts = @($settings.KeyboardDirections | Where-Object { $_ -in $settings.KeyboardBindings.Values })
    if ($conflicts.Count) {
        throw "Keyboard aim and actions share $($conflicts -join ', '). Choose different aim keys under Aim & Controls or click Use arrow keys."
    }
    if ($settings.KeyboardDirections.Count -ne 4 -or ($keys -match 'MouseButton') -or
        @($keys | Sort-Object -Unique).Count -ne $keys.Count) {
        throw 'Use distinct keyboard keys for aiming, shooting and all other controls.'
    }
}

function Get-TC5LocalDefaults([string]$Player) {
    $bindings = Get-TC5DefaultBindings
    if ($Player -eq 'P2') {
        $bindings.LeftPedal = 'J'
        $bindings.RightPedal = 'L'
        $bindings.Weapon = 'I'
        $bindings.Credit = 'P'
        $bindings.Start = 'Two'
        $bindings.Skip = 'F7'
        $bindings.Crosshair = 'Shift+K'
        $bindings.Quit = 'Ctrl+W'
    }
    $profile = Get-TC5DefaultGamepad
    $profile.DevicePath = ''
    $profile.TriggerToken = ''
    $profile.LeftPedalToken = ''
    $profile.RightPedalToken = ''
    $profile.AbsoluteToWindow = $false
    $profile.AimKeys = if ($Player -eq 'P2') { @('Up','Left','Down','Right') } else { @('W','A','S','D') }
    $profile.Bindings = $bindings
    return $profile
}

function Update-TC5LoadedBindings($Default, $Saved) {
    if ($Saved -isnot [PSCustomObject]) { return $Default }
    $loaded = [ordered]@{}
    foreach ($action in $script:TC5Actions.Keys) {
        $key = $Saved.PSObject.Properties[$action].Value
        if ($key -match '^(NumPad)?([0-9])$') {
            $key = $Matches[1] + @('Zero','One','Two','Three','Four','Five','Six','Seven','Eight','Nine')[[int]$Matches[2]]
        }
        if ($action -in 'Start','Skip' -and !$key -and $Default[$action] -in $loaded.Values) {
            $key = @('F2','F3','F4','F5','F6','F7','F11','Insert') | Where-Object { $_ -notin $loaded.Values } | Select-Object -First 1
        }
        $loaded[$action] = if ($key -is [string] -and (Test-TC5Binding $action $key)) { $key } else { $Default[$action] }
    }
    if (@($loaded.Values | Sort-Object -Unique).Count -eq $loaded.Count) { return $loaded }
    return $Default
}

function Test-TC5Binding([string]$Action, [string]$Binding) {
    if (-not $script:TC5Actions.Contains($Action) -or $Binding -match '(?:^|\+)F8$') { return $false }
    $keys = '[A-Z]|F(?:[1-9]|1[0-2])|(?:NumPad)?(?:Zero|One|Two|Three|Four|Five|Six|Seven|Eight|Nine)|Enter|SpaceBar|BackSpace|Tab|Up|Down|Left|Right|Insert|Delete|Home|End|PageUp|PageDown|LeftMouseButton|RightMouseButton|MiddleMouseButton|ThumbMouseButton2?'
    $modifiers = if ($script:TC5Actions[$Action].Hold) { '' } else { '(?:Ctrl\+)?(?:Alt\+)?(?:Shift\+)?' }
    return ($Binding -cmatch ('^' + $modifiers + '(?:' + $keys + ')$'))
}

function Get-TC5ConfigFile {
    Join-Path $script:TC5Root 'tc5-config.json'
}

function Get-TC5CoopAddress([string]$Text) {
    $address = $null
    $Text = $Text.Trim()
    if ($Text -match '^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$' -and
        [Net.IPAddress]::TryParse($Text, [ref]$address) -and $address.ToString() -ceq $Text) {
        $firstOctet = $address.GetAddressBytes()[0]
        if ($firstOctet -gt 0 -and $firstOctet -lt 224) { return $Text }
    }
    return ''
}

function Get-TC5PlayerArguments($settings) {
    switch ($settings.GameMode) {
        'LanHost' { return '-playside=1 -NetCoopHost=1' }
        'LanJoin' {
            $address = Get-TC5CoopAddress $settings.CoopHostAddress
            if (-not $address) { throw 'Enter the Player 1 IPv4 address in Game & System to join a LAN co-op game.' }
            return "-playside=2 -NetCoopHost=$address"
        }
        default { return "-playside=$($settings.PlayerSide)" }
    }
}

function Get-TC5Settings {
    $settings = [ordered]@{
        Resolution = '1920x1080'
        Fullscreen = $true
        VSync = $true
        FrameCap = 60
        LowLatency = $false
        Anisotropy = 16
        Antialiasing = 'Off'
        KeyboardBindings = Get-TC5KeyboardBindings
        KeyboardDirections = @('W','A','S','D')
        Bindings = Get-TC5DefaultBindings
        ShadowQuality = 'High'
        DetailLevel = 'High'
        RenderScale = 100
        RenderHeight = 0
        ProtectWide = $true
        CutsceneCompatibility = $true
        AmbientOcclusion = $true
        Bloom = $true
        DepthOfField = $true
        MotionBlur = $false
        AimMode = 'Cursor'
        RawAimPath = ''
        RawTrigger = ''
        RawWindow = $false
        Gamepad = Get-TC5DefaultGamepad
        MouseSensitivity = 100
        CrosshairMode = 'HD4K'
        CrosshairStyle = 'TacticalRed'
        CrosshairSize = 'Medium'
        PlayerSide = 1
        GameMode = 'Solo'
        LocalLayout = 'SideBySide'
        LocalBackground = ''
        LocalBezel = $false
        LocalAudioP1 = ''
        LocalAudioP2 = ''
        LocalDisplayP1 = ''
        LocalDisplayP2 = ''
        CoopHostAddress = ''
        LocalPlayers = [ordered]@{ P1 = Get-TC5LocalDefaults 'P1'; P2 = Get-TC5LocalDefaults 'P2' }
        Difficulty = 'Arcade'
        HardMode = $false
        AttractVolume = 100
        GameVolume = 100
        SindenBorder = $false
        SindenWidth = 2
        SindenContrast = $true
        HideAim = $false
        FreePlay = $false
        PracticeAmmo = $false
        PracticeLife = $false
        PracticeFull = $false
        RedSpeed = 100
        CoopSafeVideo = $false
        CrtStretch = $false
        RecoilOutput = $false
        AmmoOnlyRecoil = $false
        DirectStart = $false
        PauseKey = 'Escape'
        PauseButton = 'Menu'
        TextLanguage = 'INT'
        VoiceLanguage = 'English(US)'
    }
    $path = Get-TC5ConfigFile
    if (-not [IO.File]::Exists($path)) { return $settings }
    try {
        $saved = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Invalid settings file: $path. $($_.Exception.Message)"
    }
    if ($null -eq $saved -or $saved -isnot [PSCustomObject]) {
        throw "Invalid settings file: $path. Expected a JSON object."
    }

    foreach ($key in @($settings.Keys)) {
        $value = $saved.PSObject.Properties[$key].Value
        $default = $settings[$key]
        if ($null -eq $value) { continue }
        if ($key -eq 'FrameCap') {
            if ($value -isnot [array] -and "$value" -match '^(0|60|90|120|144)$') { $settings.FrameCap = [int]$value }
            continue
        }
        if ($key -eq 'KeyboardDirections') {
            if ($value -is [array] -and $value.Count -eq 4 -and !@($value | Where-Object { $_ -cnotmatch '^(?:[A-Z]|Up|Left|Down|Right|NumPad(?:One|Two|Three|Four|Five|Six|Seven|Eight|Nine|Zero))$' }).Count) {
                $settings.KeyboardDirections = @($value)
            }
        } elseif ($key -eq 'KeyboardBindings') {
            $settings.KeyboardBindings = Update-TC5LoadedBindings $default $value
        } elseif ($key -eq 'Bindings') {
            $settings.Bindings = Update-TC5LoadedBindings $default $value
        } elseif ($key -eq 'Gamepad') {
            if ($value.DevicePath -cmatch '^XInput:[0-3]$') { $default.DevicePath = $value.DevicePath }
            Update-TC5LoadedGamepad $default $value
        } elseif ($key -eq 'LocalPlayers') {
            foreach ($player in 'P1', 'P2') {
                $profile = $default[$player]
                $savedProfile = $value.PSObject.Properties[$player].Value
                if ($savedProfile -isnot [PSCustomObject]) { continue }
                if ($savedProfile.DevicePath -is [string]) { $profile.DevicePath = $savedProfile.DevicePath }
                if ($savedProfile.TriggerToken -is [string] -and $savedProfile.TriggerToken -match '^\d{1,3}:.{1,1024}$') {
                    $profile.TriggerToken = $savedProfile.TriggerToken
                }
                foreach ($token in 'LeftPedalToken','RightPedalToken') {
                    if ($savedProfile.$token -is [string] -and $savedProfile.$token -match '^\d{1,3}:.{1,1024}$') {
                        $profile[$token] = $savedProfile.$token
                    }
                }
                if ($savedProfile.AbsoluteToWindow -is [bool]) { $profile.AbsoluteToWindow = $savedProfile.AbsoluteToWindow }
                if ($savedProfile.AimKeys.Count -eq 4 -and !@($savedProfile.AimKeys | Where-Object { $_ -cnotmatch '^(?:[A-Z]|Up|Left|Down|Right|NumPad(?:One|Two|Three|Four|Five|Six|Seven|Eight|Nine|Zero))$' }).Count) {
                    $profile.AimKeys = @($savedProfile.AimKeys)
                }
                Update-TC5LoadedGamepad $profile $savedProfile
                $profile.Bindings = Update-TC5LoadedBindings $profile.Bindings $savedProfile.Bindings
            }
        } elseif ($key -eq 'Resolution') {
            if ($value -is [string] -and $value -match '^(?<width>[1-9][0-9]{2,3})x(?<height>[1-9][0-9]{2,3})$' -and
                [int]$Matches.width -ge 640 -and [int]$Matches.height -ge 480) {
                $settings[$key] = [string]$value
            }
        } elseif ($key -eq 'PauseKey') {
            if ($value -cin $script:TC5PauseKeys.Keys) { $settings[$key] = $value }
        } elseif ($key -eq 'PauseButton') {
            if ($value -cin $script:TC5GamepadButtons.Keys) { $settings[$key] = $value }
        } elseif ($key -eq 'SindenWidth') {
            if ("$value" -match '^[1-5]$') { $settings.SindenWidth = [int]$value }
        } elseif ($key -in 'AttractVolume','GameVolume') {
            $level = 0
            if ([int]::TryParse([string]$value, [ref]$level) -and $level -ge 0 -and $level -le 100) {
                $settings[$key] = $level
            }
        } elseif ($key -eq 'RawAimPath') {
            if ($value -is [string] -and $value.Length -le 1024) { $settings.RawAimPath = $value }
        } elseif ($key -eq 'RawTrigger') {
            if ($value -is [string] -and $value -match '^\d{1,3}:.{1,1024}$') { $settings.RawTrigger = $value }
        } elseif ($key -eq 'MouseSensitivity') {
            $parsed = 0
            if ([int]::TryParse([string]$value, [ref]$parsed) -and $parsed -ge 50 -and $parsed -le 200) {
                $settings[$key] = $parsed
            }
        } elseif ($key -in 'LocalDisplayP1','LocalDisplayP2','LocalBackground','LocalAudioP1','LocalAudioP2') {
            if ($value -is [string]) { $settings[$key] = $value }
        } elseif ($key -eq 'CoopHostAddress') {
            if ($value -is [string]) { $settings[$key] = Get-TC5CoopAddress $value }
        } elseif ($default -is [bool]) {
            $parsed = $false
            if ([bool]::TryParse([string]$value, [ref]$parsed)) { $settings[$key] = $parsed }
        } elseif ($script:TC5Choices[$key] -contains $value) {
            $settings[$key] = if ($default -is [int]) { [int]$value } else {
                $script:TC5Choices[$key] | Where-Object { $_ -eq $value } | Select-Object -First 1
            }
        }
    }

    # Adding Start or Skip must not steal an existing key from the other cabinet.
    $allKeys = @($settings.LocalPlayers.P1.Bindings.Values) + @($settings.LocalPlayers.P2.Bindings.Values)
    foreach ($side in 'P1','P2') {
        $map = $settings.LocalPlayers[$side].Bindings
        foreach ($extra in 'Start','Skip') {
        if (!$saved.LocalPlayers.$side.Bindings.$extra -and @($allKeys | Where-Object { $_ -eq $map[$extra] }).Count -gt 1) {
            $map[$extra] = @('F2','F3','F4','F5','F6','F7','F11','Insert','Home','End','PageUp','PageDown','NumPadOne','NumPadTwo','NumPadThree','NumPadFour') | Where-Object { $_ -notin $allKeys } | Select-Object -First 1
            $allKeys += $map[$extra]
        }
        }
    }
    if ($null -eq $saved.Anisotropy) {
        switch ($saved.Quality) {
            'Performance' { $settings.Anisotropy = 2 }
            'Balanced' { $settings.Anisotropy = 8 }
        }
    }
    return $settings
}

function Write-TC5File([string]$Path, [byte[]]$Bytes) {
    $target = [IO.FileInfo]::new($Path)
    $temp = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    $clearedReadOnly = $false
    try {
        $exists = $target.Exists
        $unchanged = $exists -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) -ceq
                     [Convert]::ToBase64String($Bytes)
        if (-not $unchanged) { [IO.File]::WriteAllBytes($temp, $Bytes) }
        if ($exists -and $target.IsReadOnly) {
            $target.IsReadOnly = $false
            $clearedReadOnly = $true
        }
        if ($unchanged) { return }
        if ($exists) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Path) }
    } catch {
        if ($clearedReadOnly -and [IO.File]::Exists($Path)) {
            try { $target.IsReadOnly = $true } catch {}
        }
        $cause = $_.Exception.GetBaseException()
        if ($cause -is [UnauthorizedAccessException]) {
            throw [IO.IOException]::new("Time Crisis 5 could not write '$Path'. Check that your Windows account has write access to this file and its folder.", $cause)
        }
        throw
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Remove-TC5GeneratedFile([string]$Path) {
    if ([IO.File]::Exists($Path)) { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
}

function Get-TC5WindowMode($settings) {
    if (-not $settings.Fullscreen) { return 'Windowed' }
    return 'Borderless'
}

function Enter-TC5Session {
    $gate = [Threading.Mutex]::new($false, 'Local\TimeCrisis5.Desktop')
    try {
        try { $acquired = $gate.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) { throw 'Time Crisis 5 is already starting or running.' }
        return $gate
    } catch {
        $gate.Dispose()
        throw
    }
}

function Exit-TC5Session($gate) {
    $gate.ReleaseMutex()
    $gate.Dispose()
}

function Assert-TC5NotRunning {
    $running = Get-Process -Name 'TimeCrisisGame-Win64-Shipping', 'DemulShooterX64', 'DemulShooter_GUI', 'TC5LocalInput' -ErrorAction SilentlyContinue
    if ($running) {
        $running | ForEach-Object { $_.Dispose() }
        throw 'Close the current game or DemulShooter session before continuing.'
    }
}

function Get-TC5MissingAimFiles {
    $dir = Join-Path $script:TC5Root 'Input'
    foreach ($name in 'DemulShooter_GUI.exe', 'DsCore.dll') {
        $file = [IO.FileInfo]::new((Join-Path $dir $name))
        if (!$file.Exists -or !$file.Length) { $name }
    }
}

function Get-TC5FullscreenSize([int]$Width, [int]$Height, [bool]$ProtectWide) {
    # Keep a small tolerance for displays such as 1366x768.
    if ($ProtectWide -and $Width -gt 1.8 * $Height) {
        $Width = 2 * [Math]::Round($Height * 8.0 / 9)
    }
    return '{0}x{1}' -f $Width, $Height
}

function Resolve-TC5DisplaySettings($Settings) {
    if ($Settings.GameMode -eq 'LocalCoop' -or -not $Settings.Fullscreen) { return $Settings }
    Initialize-TC5WindowActivation
    $pixels = [TC5WindowActivation]::DesktopPixels()
    # Use one physical size for UE3's settings and command line. Keep the
    # user's windowed size intact for the settings dialog and the next launch.
    $effective = [ordered]@{}
    foreach ($key in $Settings.Keys) { $effective[$key] = $Settings[$key] }
    $effective.Resolution = Get-TC5FullscreenSize $pixels[0] $pixels[1] $Settings.ProtectWide
    $effective.Pillarbox = $effective.Resolution -ne ('{0}x{1}' -f $pixels[0], $pixels[1])
    return $effective
}

function Update-IniSectionKeys {
    param(
        [string]$Content,
        [string]$SectionName,
        [System.Collections.Specialized.OrderedDictionary]$Keys
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($Content -split "\r?\n")) {
        $lines.Add($line)
    }

    $inSection = $false
    $sectionEndIndex = $lines.Count
    $foundKeys = @{}

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $trimmed = $lines[$i].Trim()
        if ($trimmed -match '^\[(.+)\]$') {
            if ($inSection) {
                $sectionEndIndex = $i
                break
            }
            if ($matches[1] -eq $SectionName) {
                $inSection = $true
            }
            continue
        }

        if ($inSection -and $trimmed -match '^([^=;\s]+)\s*=') {
            $k = $matches[1]
            if ($Keys.Contains($k)) {
                $lines[$i] = "$k=$($Keys[$k])"
                $foundKeys[$k] = $true
            }
        }
    }

    if ($inSection) {
        $insertPos = $sectionEndIndex
        while ($insertPos -gt 0 -and [string]::IsNullOrWhiteSpace($lines[$insertPos - 1])) {
            $insertPos--
        }
        foreach ($k in $Keys.Keys) {
            if (-not $foundKeys.ContainsKey($k)) {
                $lines.Insert($insertPos, "$k=$($Keys[$k])")
                $insertPos++
            }
        }
    }

    if (-not $inSection) {
        throw "Missing [$SectionName] section."
    }

    return ($lines -join "`r`n")
}

# Resolve the requested scale against each actual viewport at launch.
function Get-TC5SceneScale($Settings) {
    $target = [int]$Settings.RenderHeight
    if ($target -gt 0 -and $target -in $script:TC5Choices.RenderHeight) {
        $height = [int]$Settings.Resolution.Split('x')[1]
        return [Math]::Min(100.0, 100.0 * $target / $height)
    }
    return [double]$Settings.RenderScale
}

# UE3 can drop the movie layer with a partial scene viewport or disabled DOF.
# Apply only to the launch copy. Keep the requested output and preferences.
function Resolve-TC5RenderSettings($Settings) {
    if (!$Settings.CutsceneCompatibility) { return $Settings }
    $effective = [ordered]@{}
    foreach ($key in $Settings.Keys) { $effective[$key] = $Settings[$key] }
    $effective.DepthOfField = $true
    $width, $height = $Settings.Resolution.Split('x')
    $ratio = (Get-TC5SceneScale $Settings) / 100.0
    if ($ratio -lt 1) {
        # Keep a viable minimum frame on small CRT and split-screen views.
        $ratio = [Math]::Min(1.0, [Math]::Max($ratio, [Math]::Max(640.0 / $width, 360.0 / $height)))
        $w = 2 * [Math]::Round([int]$width * $ratio / 2)
        $h = 2 * [Math]::Round([int]$height * $ratio / 2)
        $effective.Resolution = "${w}x${h}"
    }
    $effective.RenderHeight = 0
    $effective.RenderScale = 100
    return $effective
}

function Set-TC5EngineSettings($settings, [string]$GameRoot = $script:TC5Root, [switch]$Portable) {
    $width, $height = $settings.Resolution.Split('x')
    $scaleF = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0:F6}", (Get-TC5SceneScale $settings))

    $dynShadows = 'True'
    $maxShadowRes = 1120
    $wholeShadowRes = 1344
    $shadowFilterBias = 0
    $branchingPCF = 'False'
    $hwShadowFilter = 'False'
    switch ($settings.ShadowQuality) {
        'Ultra'  { $maxShadowRes = 2048; $wholeShadowRes = 2048; $shadowFilterBias = 1 }
        'Medium' { $maxShadowRes = 512;  $wholeShadowRes = 512;  $shadowFilterBias = -1 }
        'Off'    { $dynShadows = 'False' }
    }

    $detailMode = 2
    $drawDistScale = '1.0'
    $skeletalLod = 0
    $particleLod = 0
    switch ($settings.DetailLevel) {
        'Ultra'  { $detailMode = 2; $drawDistScale = '1.5' }
        'Medium' { $detailMode = 1; $drawDistScale = '0.8'; $skeletalLod = 1; $particleLod = 1 }
        'Low'    { $detailMode = 0; $drawDistScale = '0.6'; $skeletalLod = 2; $particleLod = 2 }
    }

    $samples = switch ($settings.Antialiasing) {
        'MSAA2' { 2 }
        'MSAA4' { 4 }
        default { 1 }
    }

    $ueKeys = [ordered]@{
        'ResX'                                   = $width
        'ResY'                                   = $height
        'Fullscreen'                             = if ((Get-TC5WindowMode $settings) -eq 'Fullscreen') { 'True' } else { 'False' }
        'OneFrameThreadLag'                      = if ($settings.LowLatency) { 'False' } else { 'True' }
        'UseVsync'                               = if ($settings.VSync) { 'True' } else { 'False' }
        'ScreenPercentage'                       = $scaleF
        'UpscaleScreenPercentage'                = 'True'
        'MaxAnisotropy'                          = [int]$settings.Anisotropy
        'bAllowD3D9MSAA'                         = if ($samples -gt 1) { 'True' } else { 'False' }
        'MaxMultiSamples'                        = $samples
        'bAllowPostprocessMLAA'                  = 'False'
        'DynamicShadows'                         = $dynShadows
        'MaxShadowResolution'                    = $maxShadowRes
        'MaxWholeSceneDominantShadowResolution'  = $wholeShadowRes
        'ShadowFilterQualityBias'                = $shadowFilterBias
        'bEnableBranchingPCFShadows'             = $branchingPCF
        'bAllowHardwareShadowFiltering'          = $hwShadowFilter
        'DetailMode'                             = $detailMode
        'MaxDrawDistanceScale'                   = $drawDistScale
        'SkeletalMeshLODBias'                    = $skeletalLod
        'ParticleLODBias'                        = $particleLod
        'AmbientOcclusion'                       = if ($settings.AmbientOcclusion) { 'True' } else { 'False' }
        'Bloom'                                  = if ($settings.Bloom) { 'True' } else { 'False' }
        'bAllowLightShafts'                      = if ($settings.Bloom) { 'True' } else { 'False' }
        'DepthOfField'                           = if ($settings.DepthOfField) { 'True' } else { 'False' }
        'MotionBlur'                             = if ($settings.MotionBlur) { 'True' } else { 'False' }
    }


    $iniPath = Join-Path $GameRoot 'TC5\TimeCrisisGame\Config\DefaultSystemSettings.ini'
    $ini = Get-Item -LiteralPath $iniPath -ErrorAction Stop
    $stamp = $ini.LastWriteTimeUtc
    $original = [IO.File]::ReadAllText($iniPath)
    $updated = Update-IniSectionKeys -Content $original -SectionName 'SystemSettings' -Keys $ueKeys
    Write-TC5File $iniPath ([Text.Encoding]::ASCII.GetBytes($updated))
    # UE3's -NOINI path expects the original version timestamp.
    [IO.File]::SetLastWriteTimeUtc($iniPath, $stamp)
    $userConfigRoot = if ($Portable -or [IO.File]::Exists((Join-Path $GameRoot 'tc5-portable.flag'))) { Join-Path $GameRoot 'TC5\TimeCrisisGame\Config' } else {
        Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\UnrealEngine3\TimeCrisisGame\Config'
    }
    $userConfig = Join-Path $userConfigRoot 'TimeCrisisSystemSettings.ini'
    if ([IO.File]::Exists($userConfig)) {
        # The shipping engine treats a UTF-8 BOM as part of the first section name.
        # Decode byte for byte so unrelated INI content keeps its original encoding.
        $encoding = [Text.Encoding]::GetEncoding(28591)
        $bytes = [IO.File]::ReadAllBytes($userConfig)
        $offset = 0
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $offset = 3
        }
        $original = $encoding.GetString($bytes, $offset, $bytes.Length - $offset)
        $updated = Update-IniSectionKeys -Content $original -SectionName 'SystemSettings' -Keys $ueKeys
        Write-TC5File $userConfig ($encoding.GetBytes($updated))
    }
    $cap = if ("$($settings.FrameCap)" -match '^(0|60|90|120|144)$') { [int]$settings.FrameCap } else { 60 }
    $rateKeys = [ordered]@{
        'bSmoothFrameRate' = if ($cap) { 'True' } else { 'False' }
        'MaxSmoothedFrameRate' = if ($cap) { $cap } else { 144 }
    }
    $windowKeys = [ordered]@{
        'bUseVSync' = $ueKeys.UseVsync
        'bLockToVsync' = $ueKeys.UseVsync
        'bSmoothFrameRate' = $rateKeys.bSmoothFrameRate
        'MaxSmoothedFrameRate' = $rateKeys.MaxSmoothedFrameRate
        'bBorderWindow' = if ((Get-TC5WindowMode $settings) -eq 'Borderless') { 'False' } else { 'True' }
    }
    $engineConfigs = @(
        (Join-Path $GameRoot 'TC5\TimeCrisisGame\Config\DefaultEngine.ini'),
        (Join-Path $userConfigRoot 'TimeCrisisEngine.ini')
    )
    $encoding = [Text.Encoding]::GetEncoding(28591)
    foreach ($engineConfig in $engineConfigs) {
        if (-not [IO.File]::Exists($engineConfig)) { continue }
        $stamp = [IO.File]::GetLastWriteTimeUtc($engineConfig)
        $original = $encoding.GetString([IO.File]::ReadAllBytes($engineConfig))
        $updated = Update-IniSectionKeys -Content $original -SectionName 'SystemSettings' -Keys $windowKeys
        # DefaultEngine inherits this section from BaseEngine on a fresh install.
        if ($updated -notmatch '(?im)^\s*\[Engine\.Engine\]\s*$') {
            $updated += "`r`n[Engine.Engine]`r`n"
        }
        $updated = Update-IniSectionKeys -Content $updated -SectionName 'Engine.Engine' -Keys $rateKeys
        Write-TC5File $engineConfig ($encoding.GetBytes($updated))
        [IO.File]::SetLastWriteTimeUtc($engineConfig, $stamp)
    }


    Set-TC5InputBindings $settings.Bindings $userConfigRoot $GameRoot -HideAim:$settings.HideAim

    $gameConfigs = @(
        (Join-Path $GameRoot 'TC5\TimeCrisisGame\Config\DefaultGame.ini'),
        (Join-Path $GameRoot 'TC5\TimeCrisisGame\Config\TimeCrisisGame.ini'),
        (Join-Path $userConfigRoot 'TimeCrisisGame.ini')
    )
    $reticleKeys = [ordered]@{
        bDisplayGunCrosshairs = if (!$settings.HideAim -and $settings.CrosshairMode -eq 'Native') { 'True' } else { 'False' }
    }
    foreach ($gameConfig in ($gameConfigs | Select-Object -Unique)) {
        if (-not [IO.File]::Exists($gameConfig)) { continue }
        $stamp = [IO.File]::GetLastWriteTimeUtc($gameConfig)
        $original = $encoding.GetString([IO.File]::ReadAllBytes($gameConfig))
        $updated = Update-IniSectionKeys -Content $original -SectionName 'RailsShooterGame.RailsShooterPlayerWeaponGun' -Keys $reticleKeys
        if ($updated -cne $original) {
            Write-TC5File $gameConfig ($encoding.GetBytes($updated))
            [IO.File]::SetLastWriteTimeUtc($gameConfig, $stamp)
        }
    }
}

function Format-TC5InputEntry([string]$Binding, [string]$Command) {
    $parts = $Binding.Split('+')
    $entry = 'Bindings=(Name="{0}",Command="{1}"' -f $parts[-1], $Command
    if ($parts -contains 'Ctrl') { $entry += ',Control=True' }
    if ($parts -contains 'Alt') { $entry += ',Alt=True' }
    if ($parts -contains 'Shift') { $entry += ',Shift=True' }
    return "$entry)"
}

function Set-TC5InputBindings($Bindings, [string]$UserConfigRoot, [string]$GameRoot = $script:TC5Root, [switch]$HideAim) {
    if (-not $Bindings -or @($Bindings.Values | Sort-Object -Unique).Count -ne $script:TC5Actions.Count) {
        throw 'Each control needs a different binding.'
    }
    foreach ($action in $script:TC5Actions.Keys) {
        if (-not (Test-TC5Binding $action $Bindings[$action])) { throw "Invalid binding for $action." }
    }

    $baseInput = Join-Path $GameRoot 'TC5\Engine\Config\BaseInput.ini'
    $defaultInput = Join-Path $GameRoot 'TC5\TimeCrisisGame\Config\DefaultInput.ini'
    $userInput = Join-Path $UserConfigRoot 'TimeCrisisInput.ini'
    # Keep the other keys and bytes, including the game's Japanese comments.
    $encoding = [Text.Encoding]::GetEncoding(28591)
    $fire = Format-TC5InputEntry 'LeftMouseButton' 'Fire'
    $base = $encoding.GetString([IO.File]::ReadAllBytes($baseInput))
    $base = $base -replace ('(?m)^' + [Regex]::Escape($fire) + '(?=\r?$)'), ";$fire"

    $startMarker = '; BEGIN TC5 LAUNCHER BINDINGS'
    $endMarker = '; END TC5 LAUNCHER BINDINGS'
    $stockPause = [Regex]::Escape((Format-TC5InputEntry 'Up' 'DebugPauseButtonPressed'))
    $sectionPattern = '(?ms)(^\[Engine\.PlayerInput\][^\S\r\n]*\r?\n)(.*?)(?=^\[|\z)'
    $legacy = foreach ($action in $script:TC5Actions.Keys) {
        $definition = $script:TC5Actions[$action]
        [Regex]::Escape((Format-TC5InputEntry $definition.Default $definition.Command))
    }
    # Unreal looks up bindings from the end. A chord must take precedence over
    # the corresponding plain key, such as the stock Shift+T and T.
    $actions = $script:TC5Actions.Keys | Sort-Object { $Bindings[$_].Split('+').Length }
    $changes = [ordered]@{ $baseInput = $base }
    foreach ($path in @($defaultInput, $userInput)) {
        if (-not [IO.File]::Exists($path) -and $path -eq $userInput) { continue }
        $original = $encoding.GetString([IO.File]::ReadAllBytes($path))
        $newline = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
        $prefix = if ($path -eq $defaultInput) { '.' } else { '' }
        $entries = foreach ($action in $actions) {
            if ($HideAim -and $action -eq 'Crosshair') { continue }
            $prefix + (Format-TC5InputEntry $Bindings[$action] $script:TC5Actions[$action].Command)
        }
        $match = [Regex]::Match($original, $sectionPattern)
        if (-not $match.Success) { throw "Missing [Engine.PlayerInput] section in $path." }
        $body = $match.Groups[2].Value
        $body = $body -replace "^(?m)\.?$stockPause(?:\r?\n|\z)", ''
        $body = $body -replace "(?ms)^$startMarker\r?\n.*?^$endMarker(?:\r?\n|\z)", ''
        $body = $body -replace ('(?m)^\.?(' + ($legacy -join '|') + ')(?:\r?\n|\z)'), ''
        # Older user INIs may contain an unmarked ToggleCrosshair binding.
        # Comment it reversibly so it cannot turn the game sight back on.
        $body = $body -replace '(?m)^; TC5 HIDDEN SIGHT: ', ''
        if ($HideAim) {
            $body = $body -replace '(?im)^(?=\.?Bindings=\([^\r\n]*Command="ToggleCrosshair")', '; TC5 HIDDEN SIGHT: '
        }
        $block = (@($startMarker) + $entries + $endMarker) -join $newline
        $section = $match.Groups[1].Value + $body.TrimEnd("`r`n".ToCharArray()) +
                   $newline + $newline + $block + $newline + $newline
        $changes[$path] = $original.Remove($match.Index, $match.Length).Insert($match.Index, $section)
    }
    foreach ($path in $changes.Keys) {
        $stamp = [IO.File]::GetLastWriteTimeUtc($path)
        Write-TC5File $path ($encoding.GetBytes($changes[$path]))
        [IO.File]::SetLastWriteTimeUtc($path, $stamp)
    }
}

function Get-TC5FileSHA256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
        finally { $sha.Dispose() }
    } finally { $stream.Dispose() }
}

function Save-TC5Settings($settings, [switch]$Deferred) {
    if ($settings.GameMode -ne 'LocalCoop' -and $settings.AimMode -eq 'Keyboard') { Assert-TC5Keyboard $settings }
    Assert-TC5PauseBindings $settings
    if ($settings.GameMode -eq 'LocalCoop' -and $settings.LocalLayout -eq 'SeparateDisplays') {
        Initialize-TC5LocalInput
        [void][TC5LocalCoop.Desktop]::GetFullscreenBounds($settings.LocalDisplayP1, $settings.LocalDisplayP2)
    }
    if ($Deferred) {
        if ($settings.GameMode -eq 'LocalCoop') { Assert-TC5LocalProfiles $settings.LocalPlayers }
        elseif ($settings.AimMode -eq 'Gamepad') { Assert-TC5GamepadProfile $settings.Gamepad }
        [void](Get-TC5PlayerArguments $settings)
        $json = $settings | ConvertTo-Json -Depth 6
        Write-TC5File (Get-TC5ConfigFile) ([Text.Encoding]::UTF8.GetBytes($json + [Environment]::NewLine))
        return
    }
    $gate = Enter-TC5Session
    try {
        Assert-TC5NotRunning
        if ($settings.GameMode -eq 'LocalCoop') { Assert-TC5LocalProfiles $settings.LocalPlayers }
        else {
            if ($settings.AimMode -eq 'Gamepad') { Assert-TC5GamepadProfile $settings.Gamepad }
            [void](Get-TC5PlayerArguments $settings)
            Set-TC5EngineSettings (Resolve-TC5RenderSettings $settings)
        }
        $json = $settings | ConvertTo-Json -Depth 6
        Write-TC5File (Get-TC5ConfigFile) ([Text.Encoding]::UTF8.GetBytes($json + [Environment]::NewLine))
    } finally {
        Exit-TC5Session $gate
    }
}

function Write-TC5Log([string]$Message) {
    [IO.File]::AppendAllText($script:TC5LogPath, ('{0:yyyy-MM-dd HH:mm:ss}  {1}{2}' -f
        (Get-Date), $Message, [Environment]::NewLine))
}

function Close-TC5LauncherWindow($Window) {
    if (-not $Window) { return }
    $owner = $Window.Owner
    $Window.Close()
    if ($owner) { $owner.Close() }
}

function Initialize-TC5WindowActivation {
    if ('TC5WindowActivation' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class TC5WindowActivation
{
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(IntPtr window);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr window);

    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] public static extern bool ClipCursor(IntPtr rectangle);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, UIntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr GetProp(IntPtr window, string name);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr wParam,
        IntPtr lParam, uint flags, uint milliseconds, out UIntPtr result);

    public static void AllowPauseMenuFocus(IntPtr window, int launcherPid) {
        uint message = RegisterWindowMessage("TimeCrisis5.Pause.v1");
        UIntPtr result;
        if (message != 0 && window != IntPtr.Zero)
            SendMessageTimeout(window, message, new UIntPtr(2), new IntPtr(launcherPid), 2, 200, out result);
    }

    [DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr window, out Rect bounds);
    [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr window, out Rect bounds);
    [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; }

    public static bool SetSimulationPause(IntPtr window, bool paused) {
        uint message = RegisterWindowMessage("TimeCrisis5.Pause.v1");
        if (message == 0 || !IsWindow(window)) return false;
        UIntPtr result;
        IntPtr sent = SendMessageTimeout(window, message, new UIntPtr(paused ? 1u : 0u),
            IntPtr.Zero, 2, 1000, out result);
        return sent != IntPtr.Zero && (GetProp(window, "TimeCrisis5.PauseRequested.v1") != IntPtr.Zero) == paused;
    }

    public static bool RestorePauseGameFocus(IntPtr window) {
        if (!IsWindow(window)) return false;
        int pid;
        GetWindowThreadProcessId(window, out pid);
        AllowSetForegroundWindow(pid);
        if (IsShown(window) && GetForegroundWindow() != window) SetForegroundWindow(window);
        SendPauseWindowCommand(window, 3);
        return GetForegroundWindow() == window && IsShown(window);
    }

    private static void SendPauseWindowCommand(IntPtr window, uint command) {
        uint message = RegisterWindowMessage("TimeCrisis5.Pause.v1");
        UIntPtr result;
        if (message != 0)
            SendMessageTimeout(window, message, new UIntPtr(command), IntPtr.Zero, 2, 350, out result);
    }

    private static bool GameClientOnScreen(IntPtr window, out Rect bounds) {
        bounds = new Rect();
        Point origin = new Point();
        if (!GetClientRect(window, out bounds) || !ClientToScreen(window, ref origin)) return false;
        bounds.Left += origin.X;
        bounds.Right += origin.X;
        bounds.Top += origin.Y;
        bounds.Bottom += origin.Y;
        return bounds.Right > bounds.Left && bounds.Bottom > bounds.Top;
    }

    // EnumDisplaySettings reports physical pixels even to DPI-virtualized callers.
    [StructLayout(LayoutKind.Explicit, Size=220)]
    private struct DisplayMode {
        [FieldOffset(68)] public ushort Size;
        [FieldOffset(172)] public uint Width;
        [FieldOffset(176)] public uint Height;
    }
    [DllImport("user32.dll", EntryPoint="EnumDisplaySettingsW", ExactSpelling=true)]
    private static extern bool DisplaySettings(IntPtr device, int number, ref DisplayMode mode);
    public static int[] DesktopPixels() {
        var mode = new DisplayMode { Size=(ushort)Marshal.SizeOf(typeof(DisplayMode)) };
        if (!DisplaySettings(IntPtr.Zero, -1, ref mode) || mode.Width == 0 || mode.Height == 0)
            throw new InvalidOperationException("Could not read the desktop resolution. Try Windowed mode.");
        return new int[] { (int)mode.Width, (int)mode.Height };
    }

    public static int[] GameClientSize(IntPtr window) {
        Rect bounds;
        if (!GameClientOnScreen(window, out bounds)) return new int[] { 0, 0 };
        return new int[] { bounds.Right - bounds.Left, bounds.Bottom - bounds.Top };
    }

    public static void CenterPauseMenu(IntPtr menu, IntPtr game) {
        Rect bounds, popup;
        if (!GameClientOnScreen(game, out bounds) || !GetWindowRect(menu, out popup)) return;
        int width = popup.Right - popup.Left, height = popup.Bottom - popup.Top;
        int x = bounds.Left + (bounds.Right - bounds.Left - width) / 2;
        int y = bounds.Top + (bounds.Bottom - bounds.Top - height) / 2;
        var monitor = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
        if (GetMonitorInfo(MonitorFromWindow(game, 2), ref monitor)) {
            x = Math.Max(monitor.Work.Left, Math.Min(monitor.Work.Right - width, x));
            y = Math.Max(monitor.Work.Top, Math.Min(monitor.Work.Bottom - height, y));
        }
        SetWindowPos(menu, IntPtr.Zero, x, y, 0, 0, 0x15); // No activate, z-order change, or resize.
    }

    public static int ForegroundPid() {
        int pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid); return pid;
    }

    public static bool IsShown(IntPtr window)
    {
        return IsWindowVisible(window) && !IsIconic(window);
    }
}
'@
}

function Set-TC5BorderEnvironment($Start, $Settings) {
    $width = if ("$($Settings.SindenWidth)" -match '^[1-5]$') { [string]$Settings.SindenWidth } else { '2' }
    $Start.EnvironmentVariables['TC5_SINDEN_WIDTH'] = if ($Settings.SindenBorder) { $width } else { '0' }
    $Start.EnvironmentVariables['TC5_SINDEN_CONTRAST'] = if ($Settings.SindenContrast) { '1' } else { '0' }
}

function Set-TC5PracticeEnvironment($Start, $Settings) {
    foreach ($option in 'Ammo','Life','Full') {
        $key = 'TC5_PRACTICE_' + $option.ToUpperInvariant()
        $Start.EnvironmentVariables.Remove($key)
        if ($Settings.GameMode -in 'Solo','LocalCoop' -and $Settings["Practice$option"]) {
            $Start.EnvironmentVariables[$key] = '1'
        }
    }
    $Start.EnvironmentVariables.Remove('TC5_RED_SPEED')
    if ($Settings.GameMode -in 'Solo','LocalCoop' -and $Settings.RedSpeed -in 50,75) {
        $Start.EnvironmentVariables['TC5_RED_SPEED'] = [string]$Settings.RedSpeed
    }
}

function Set-TC5AudioEnvironment($Start, $Settings) {
    $Start.EnvironmentVariables['TC5_ATTRACT_VOLUME'] = [string]$Settings.AttractVolume
    $Start.EnvironmentVariables['TC5_GAME_VOLUME'] = [string]$Settings.GameVolume
}

function Get-TC5RawMouse([string]$Config, $Devices, [string]$Selected = '') {
    if ($Selected) {
        $gun = $Devices | Where-Object { $_.IsMouse -and $_.Path -eq $Selected } | Select-Object -First 1
        if (!$gun) { throw 'The selected Raw Input gun is unavailable. Reconnect it or select another device in Aim & Controls.' }
        return $gun
    }
    if (![IO.File]::Exists($Config)) { return }
    $ini = [IO.File]::ReadAllText($Config)
    if ($ini -notmatch '(?im)^\s*P1Mode\s*=\s*RAWINPUT\s*$') { return }
    if ($ini -notmatch '(?im)^\s*P1DeviceName\s*=\s*([^\r\n]+)') { return }
    $path = $Matches[1].Trim()
    $Devices | Where-Object { $_.IsMouse -and $_.Path -eq $path } | Select-Object -First 1
}

function Start-TC5Game($settings = (Get-TC5Settings), $LauncherWindow) {
    if ($settings.GameMode -eq 'LocalCoop') {
        Start-TC5LocalGame $settings $LauncherWindow
        return
    }
    $gate = Enter-TC5Session
    $game = $null
    $helper = $null
    $recoil = $null
    $inputProcess = $null
    $profileFile = $null
    $gamepad = $false
    $routed = $false
    $logReady = $false
    $restart = $false
    try {
        Assert-TC5NotRunning
        Assert-TC5PauseBindings $settings
        $playerArgs = Get-TC5PlayerArguments $settings
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:TC5LogPath))
        Write-TC5File $script:TC5LogPath ([byte[]]@())
        Remove-TC5GeneratedFile (Join-Path $script:TC5Root 'Logs\latest-display.log')
        Remove-TC5GeneratedFile (Join-Path $script:TC5Root 'Logs\latest-input.log')
        $hardModeLog = Join-Path $script:TC5Root 'Logs\latest-hard-mode.log'
        Remove-TC5GeneratedFile $hardModeLog
        $logReady = $true
        $windowMode = Get-TC5WindowMode $settings
        $gamepad = $settings.AimMode -eq 'Gamepad'
        $rawMouse = $null
        if ($settings.AimMode -eq 'RawDevice') {
            Initialize-TC5LocalInput
            $rawMouse = Get-TC5RawMouse (Join-Path $script:TC5Root 'Input\config.ini') ([TC5LocalCoop.Device]::Scan()) $settings.RawAimPath
            if ($rawMouse) { Write-TC5Log "Native Raw Input. Explicit device: $([bool]$settings.RawAimPath). Window mapping: $($settings.RawWindow). Paired trigger: $([bool]$settings.RawTrigger)." }
            else { Write-TC5Log 'No matching P1 Raw Input mouse. Using the legacy input helper.' }
        }
        $keyboard = $settings.AimMode -eq 'Keyboard'
        if ($keyboard) { Assert-TC5Keyboard $settings; Initialize-TC5LocalInput }
        $routed = $keyboard -or $gamepad -or $null -ne $rawMouse
        $useOverlay = !$settings.HideAim -and -not $routed -and $settings.CrosshairMode -eq 'HD4K'
        $sslCnf = Join-Path $script:TC5Root 'openssl.cnf'
        $crossExe = Join-Path $script:TC5Root 'TC5Crosshair.exe'
        $inputDir = Join-Path $script:TC5Root 'Input'
        $inputExe = Join-Path $inputDir 'DemulShooterX64.exe'
        $required = @($script:TC5GamePath, (Join-Path $inputDir 'DsCore.dll'), $sslCnf)
        if ($routed) { $required += Join-Path $inputDir 'TC5LocalInput.exe' }
        else { $required += @($inputExe, (Join-Path $inputDir 'config.ini')) }
        if ($useOverlay) { $required += $crossExe }
        $required += (Join-Path ([IO.Path]::GetDirectoryName($script:TC5GamePath)) 'd3d9.dll')
        foreach ($file in $required) {
            if (-not [IO.File]::Exists($file)) { throw "Missing file: $file" }
        }
        if ((Get-TC5FileSHA256 $script:TC5GamePath) -ne $script:TC5GameHash) {
            throw 'This game executable does not match the original build supported by the bundled input helper.'
        }

        Initialize-TC5WindowActivation
        $engineSettings = $settings
        if ($gamepad) {
            Assert-TC5GamepadProfile $settings.Gamepad
            Initialize-TC5LocalInput
            if ($settings.Gamepad.DevicePath -notin @([TC5LocalCoop.Device]::Scan() | ForEach-Object Path)) {
                throw 'The selected gamepad is disconnected. Connect it or change the device in Settings.'
            }
        }
        if ($routed) {
            $engineSettings = [ordered]@{}
            foreach ($key in $settings.Keys) { $engineSettings[$key] = $settings[$key] }
            $engineSettings.Bindings = Get-TC5RoutedBindings
        }
        $engineSettings = Resolve-TC5DisplaySettings $engineSettings
        $crt = $settings.CrtStretch -and $settings.Fullscreen -and $routed
        if ($crt) {
            $engineSettings.Resolution = '1280x720'
            $engineSettings.Fullscreen = $false
            $windowMode = 'Windowed'
        }
        $pillarbox = !$crt -and $settings.Fullscreen -and $engineSettings.Pillarbox
        $output = $engineSettings.Resolution
        $engineSettings = Resolve-TC5RenderSettings $engineSettings
        $scaled = $engineSettings.Resolution -ne $output
        Set-TC5EngineSettings $engineSettings
        $width, $height = $engineSettings.Resolution.Split('x')
        $displayArg = if ($windowMode -eq 'Fullscreen') { '-Fullscreen' } else { '-Windowed' }
        $start = [Diagnostics.ProcessStartInfo]::new($script:TC5GamePath)
        $voiceArg = '-VoiceLanguage="{0}"' -f $settings.VoiceLanguage
        $homeFlag = if ([IO.File]::Exists((Join-Path $script:TC5Root 'tc5-portable.flag'))) { '-NOHOMEDIR ' } else { '' }
        $start.Arguments = "${homeFlag}-NOINI -NOSPLASH -Language=$($settings.TextLanguage) $voiceArg $playerArgs $displayArg -ResX=$width -ResY=$height"
        $start.WorkingDirectory = [IO.Path]::GetDirectoryName($script:TC5GamePath)
        $start.UseShellExecute = $false
        $start.EnvironmentVariables['OPENSSL_CONF'] = $sslCnf
        $start.EnvironmentVariables['__COMPAT_LAYER'] = 'WIN8RTM HIGHDPIAWARE'
        $start.EnvironmentVariables['TC5_PILLARBOX'] = if ($pillarbox) { '1' } else { '0' }
        $start.EnvironmentVariables['TC5_PRESENT_SIZE'] = if (($scaled -or $pillarbox) -and !$crt) { "$($engineSettings.Resolution),$output" } else { '' }
        $start.EnvironmentVariables['TC5_CRT_AIM'] = if ($crt -or (($scaled -or $pillarbox) -and $routed)) { '1' } else { '0' }
        if ($crt -or (($scaled -or $pillarbox) -and $routed)) {
            $start.EnvironmentVariables['TC5_SPLIT_FILL'] = '1'
            $start.EnvironmentVariables['TC5_FILL_VIEWPORT'] = $engineSettings.Resolution
        }
        $start.EnvironmentVariables['TC5_MOUSE_COMPAT'] = if ($settings.AimMode -eq 'Cursor') { '1' } else { '0' }
        $start.EnvironmentVariables['TC5_GAMEPAD'] = if ($routed) { '1' } else { '0' }
        $start.EnvironmentVariables['TC5_PAUSE_KEY'] = [string]$script:TC5PauseKeys[$settings.PauseKey]
        Set-TC5BorderEnvironment $start $settings
        Set-TC5PracticeEnvironment $start $settings
        Set-TC5AudioEnvironment $start $settings
        $start.EnvironmentVariables['TC5_HIDE_AIM'] = if ($settings.HideAim) { '1' } else { '0' }
        $start.EnvironmentVariables['TC5_FREE_PLAY'] = if ($settings.FreePlay) { '1' } else { '0' }
        $start.EnvironmentVariables['TC5_SHOW_NORMAL'] = '1'
        $start.EnvironmentVariables['TC5_HARD_MODE'] = if ($settings.HardMode) { '1' } else { '0' }
        $difficulty = [Array]::IndexOf($script:TC5Choices.Difficulty, $settings.Difficulty) - 1
        $start.EnvironmentVariables['TC5_ARCADE_DIFFICULTY'] = [string]$difficulty
        if ($crt -or $settings.HardMode -or $difficulty -ge 0 -or $settings.FreePlay) { $start.EnvironmentVariables['TC5_HARD_MODE_LOG'] = $hardModeLog }
        $start.EnvironmentVariables['TC5_BORDERLESS'] = if ($windowMode -eq 'Borderless') { '1' } else { '0' }
        $mouseSensitivity = if ($settings.AimMode -eq 'Cursor') { [string]$settings.MouseSensitivity } else { '100' }
        $start.EnvironmentVariables['TC5_MOUSE_SENSITIVITY'] = $mouseSensitivity

        Write-TC5Log "Starting $($start.FileName) $($start.Arguments)"
        Write-TC5Log "Output $output, frame $($engineSettings.Resolution), scene scale $(Get-TC5SceneScale $engineSettings)%."
        Write-TC5Log "Display: $windowMode. Crosshair: $($settings.CrosshairMode). Aim: $($settings.AimMode). Anti-aliasing: $($settings.Antialiasing). Difficulty: $($settings.Difficulty). Ultimate: $($settings.HardMode)."
        Write-TC5Log "Text language: $($settings.TextLanguage). Voice language: $($settings.VoiceLanguage)."
        Write-TC5Log "Game mode: $($settings.GameMode). Mouse sensitivity: $mouseSensitivity%. Free Play: $($settings.FreePlay)."
        Write-TC5Log "Render: $($width)x$height. Cap: $($settings.FrameCap). Low latency: $($settings.LowLatency). Sinden: $($settings.SindenBorder). Side: $($playerArgs.Split(" ")[0])"
        if ($settings.RecoilOutput) { $recoil = Start-TC5RecoilOutput 1 $settings.AmmoOnlyRecoil }
        if (-not $routed) {
            $aim = [Diagnostics.ProcessStartInfo]::new($inputExe)
            $aim.Arguments = '-target=es3 -rom=tc5'
            if ($settings.AimMode -eq 'Cursor') { $aim.Arguments += ' -cursor' }
            $aim.WorkingDirectory = $inputDir
            $aim.UseShellExecute = $false
            $aim.CreateNoWindow = $true
            $aim.WindowStyle = 'Hidden'
            $aim.EnvironmentVariables['TC5_MOUSE_SENSITIVITY'] = $mouseSensitivity
            $inputProcess = [Diagnostics.Process]::Start($aim)
            if ($null -eq $inputProcess) { throw 'Windows did not start the input helper.' }
            Write-TC5Log "Input helper process ID: $($inputProcess.Id)."
        }
        $launchForeground = [TC5WindowActivation]::GetForegroundWindow()
        $game = [Diagnostics.Process]::Start($start)
        if ($null -eq $game) { throw 'Windows did not start the game process.' }
        Write-TC5Log "Game process ID: $($game.Id)."

        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        while (-not $game.HasExited) {
            $game.Refresh()
            if ($game.MainWindowHandle -ne [IntPtr]::Zero -and $game.MainWindowTitle -like 'TimeCrisis Game*') { break }
            if ($elapsed.Elapsed.TotalSeconds -ge 90) {
                throw 'The game process started, but no game window appeared within 90 seconds.'
            }
            Start-Sleep -Milliseconds 250
        }

        if ($game.HasExited) {
            throw ('The game closed before creating a game window (exit code 0x{0:X8}).' -f $game.ExitCode)
        }

        Write-TC5Log "Game window available after $([Math]::Round($elapsed.Elapsed.TotalSeconds, 1)) s."

        $gameWindow = $game.MainWindowHandle
        if ($recoil) { Connect-TC5RecoilOutput $recoil @($game) }
        if ($routed) {
            $profile = [ordered]@{}
            foreach ($key in $settings.Gamepad.Keys) { $profile[$key] = $settings.Gamepad[$key] }
            if ($rawMouse) {
                $profile.DevicePath = $rawMouse.Path
                $profile.Sensitivity = $settings.MouseSensitivity
                $profile.AbsoluteToWindow = $settings.RawWindow
                $profile.TriggerToken = $settings.RawTrigger
            }
            $profile.Bindings = $settings.Bindings
            if ($keyboard) {
                $profile.DevicePath = 'Keyboard:1'
                $profile.AimKeys = $settings.KeyboardDirections
                $profile.Sensitivity = $settings.MouseSensitivity
                $profile.Bindings = $settings.KeyboardBindings
            }
            $profile.SightMode = if ($settings.HideAim) { 'Off' } else { $settings.CrosshairMode }
            $profile.SightStyle = $settings.CrosshairStyle
            $profile.SightSize = $settings.CrosshairSize
            $profileFile = Join-Path $script:TC5Root 'Logs\gamepad-session.json'
            $routerError = Join-Path $script:TC5Root 'Logs\latest-gamepad-error.log'
            $inputProcess = Start-TC5InputRouter @($gameWindow) @($profile) $profileFile $routerError
            $timer = [Diagnostics.Stopwatch]::StartNew()
            while (-not [TC5LocalCoop.Desktop]::IsCabinetReady($gameWindow)) {
                if ($inputProcess.HasExited -or $game.HasExited) { throw "Input router startup stopped. Check $routerError." }
                if ($timer.Elapsed.TotalSeconds -ge 15) { throw 'Input router did not attach to the game window.' }
                Start-Sleep -Milliseconds 100
            }
            if ($crt) {
                [TC5LocalCoop.Desktop]::StretchToDesktop($gameWindow)
                Write-TC5Log 'CRT stretch to primary desktop enabled.'
            }
            $kind = if ($keyboard) { 'Keyboard' } elseif ($rawMouse) { 'Raw Input mouse' } else { 'Gamepad' }
            Write-TC5Log "$kind attached. Single input source. Sensitivity: $($profile.Sensitivity)%."
        }
        $visible = [TC5WindowActivation]::IsShown($gameWindow)
        $foreground = [TC5WindowActivation]::GetForegroundWindow()
        # The native startup normally activates the game. Only try the fallback
        # while the original launch window still owns the foreground.
        if ($visible -and $foreground -ne $gameWindow -and $foreground -eq $launchForeground) {
            [void][TC5WindowActivation]::SetForegroundWindow($gameWindow)
            for ($attempt = 0; $attempt -lt 10; $attempt++) {
                if ([TC5WindowActivation]::GetForegroundWindow() -eq $gameWindow -or $game.HasExited) { break }
                Start-Sleep -Milliseconds 50
            }
        }
        Close-TC5LauncherWindow $LauncherWindow
        $visible = [TC5WindowActivation]::IsShown($gameWindow)
        $active = $visible -and [TC5WindowActivation]::GetForegroundWindow() -eq $gameWindow
        Write-TC5Log "Game window visible: $visible. Game window in foreground: $active."

        if ($useOverlay) {
            $cross = [Diagnostics.ProcessStartInfo]::new($crossExe)
            $cross.WorkingDirectory = $script:TC5Root
            $cross.UseShellExecute = $false
            $cross.Arguments = "--pid=$($game.Id) --overlay=1 --style=$($settings.CrosshairStyle) --size=$($settings.CrosshairSize)"
            $cross.EnvironmentVariables['TC5_MOUSE_SENSITIVITY'] = $mouseSensitivity
            $helper = [Diagnostics.Process]::Start($cross)
            if ($null -eq $helper) { throw 'Windows did not start the display helper.' }
            Write-TC5Log "Display helper process ID: $($helper.Id)."
        }

        $pauseState = New-TC5PauseState $settings @($game) @($gameWindow)
        $closing = $false
        while (-not $game.WaitForExit(25)) {
            $action = Invoke-TC5PausePoll $pauseState
            if ($action -in 'Quit','Restart') {
                $closing = $true
                $restart = $action -eq 'Restart'
                if (-not $game.HasExited) { [void]$game.CloseMainWindow() }
                $pauseState.Disabled = $true
            }
            if ($inputProcess.HasExited) {
                if ($routed -and $inputProcess.ExitCode -eq 0 -and -not [TC5WindowActivation]::IsWindow($gameWindow)) {
                    if (-not $game.WaitForExit(10000)) {
                        Write-TC5Log 'The game window closed, but the game process did not exit. Ending the remaining process.'
                        $game.Kill()
                        $game.WaitForExit()
                        return
                    }
                    break
                }
                throw "The input helper closed while the game was running. Check the aim device in Settings."
            }
            if ($helper -and $helper.HasExited) {
                if ($helper.ExitCode -ne 0 -or ($useOverlay -and !$closing)) {
                    Write-TC5Log "Display helper stopped while the game was running (exit code $($helper.ExitCode))."
                }
                $helper.Dispose()
                $helper = $null
            }
        }
        Write-TC5Log ('Game exited with code 0x{0:X8}.' -f $game.ExitCode)
        if ($game.ExitCode -ne 0) {
            throw ('The game closed with exit code 0x{0:X8}.' -f $game.ExitCode)
        }
    } catch {
        if ($logReady) { Write-TC5Log $_.Exception.Message }
        throw
    } finally {
        if ($recoil) { $recoil.Dispose() }
        if ($routed -and $game -and -not $game.HasExited) {
            [void]$game.CloseMainWindow()
            if (-not $game.WaitForExit(3500)) { $game.Kill(); $game.WaitForExit() }
        }
        if ($inputProcess) {
            try { if (-not $inputProcess.WaitForExit(1000)) { $inputProcess.Kill() } }
            catch [InvalidOperationException] { }
            finally { $inputProcess.Dispose() }
        }
        if ($helper) { $helper.Dispose() }
        if ($game) { $game.Dispose() }
        if ($profileFile) { Remove-TC5GeneratedFile $profileFile }
        Exit-TC5Session $gate
    }
    if ($restart) { Start-TC5Game (Get-TC5Settings) }
}

. (Join-Path $PSScriptRoot 'tc5-local-coop.ps1')
. (Join-Path $PSScriptRoot 'tc5-pause.ps1')
