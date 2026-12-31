function Copy-TC5CabinetFiles([string]$Target, [string]$Source, [string[]]$Extensions) {
    $destination = Join-Path $Target $Source
    $origin = Join-Path $script:TC5Root $Source
    [void][IO.Directory]::CreateDirectory($destination)
    foreach ($file in Get-ChildItem -LiteralPath $origin -File) {
        if ($file.Extension -notin $Extensions) { continue }
        $copy = Join-Path $destination $file.Name
        if ([IO.File]::Exists($copy)) {
            $existing = [IO.FileInfo]::new($copy)
            if ($existing.IsReadOnly) { $existing.IsReadOnly = $false }
            if ($existing.Length -eq $file.Length -and $existing.LastWriteTimeUtc -eq $file.LastWriteTimeUtc) { continue }
        }
        [IO.File]::Copy($file.FullName, $copy, $true)
        [IO.FileInfo]::new($copy).IsReadOnly = $false
    }
}

function New-TC5LocalCabinet([string]$Cabinet, $Settings) {
    foreach ($folder in 'SV', 'TC5\Engine', 'TC5\TimeCrisisGame') {
        [void][IO.Directory]::CreateDirectory((Join-Path $Cabinet $folder))
    }
    foreach ($folder in 'Data', 'TC5\Engine\Localization', 'TC5\Engine\Shaders',
        'TC5\TimeCrisisGame\CookedPC', 'TC5\TimeCrisisGame\Localization', 'TC5\TimeCrisisGame\Movies', 'TC5\TimeCrisisGame\Splash') {
        $source = Join-Path $script:TC5Root $folder
        $target = Join-Path $Cabinet $folder
        $item = Get-Item -LiteralPath $target -ErrorAction SilentlyContinue
        if (-not $item) {
            [void](New-Item -ItemType Junction -Path $target -Target $source)
        } elseif ($item.LinkType -ne 'Junction' -or $item.Target -ne $source) {
            throw "The co-op game folder points to another installation. Check $target."
        }
    }
    Copy-TC5CabinetFiles $Cabinet '.' @('.dll', '.pem', '.xml', '.cnf')
    Copy-TC5CabinetFiles $Cabinet 'TC5\Binaries\Win64' @('.dll', '.exe', '.config')
    Copy-TC5CabinetFiles $Cabinet 'TC5\Engine\Config' @('.ini')
    Copy-TC5CabinetFiles $Cabinet 'TC5\TimeCrisisGame\Config' @('.ini')
    Copy-TC5CabinetFiles $Cabinet 'TC5\TimeCrisisGame' @('.txt')
    $privateSettings = [ordered]@{}
    foreach ($key in $Settings.Keys) { $privateSettings[$key] = $Settings[$key] }
    $privateSettings.Fullscreen = $false
    $privateSettings.CrosshairMode = 'HD4K'
    $privateSettings.Bindings = Get-TC5RoutedBindings
    Set-TC5EngineSettings $privateSettings $Cabinet -Portable
}
function Initialize-TC5LocalInput {
    if ('TC5LocalCoop.Device' -as [type]) { return }
    Add-Type -LiteralPath (Join-Path $script:TC5Root 'Input\DsCore.dll')
    [void][Reflection.Assembly]::LoadFrom((Join-Path $script:TC5Root 'Input\TC5LocalInput.exe'))
}

function Start-TC5RecoilOutput([int]$Players, [bool]$AmmoOnly = $false) {
    $output = $null
    try {
        Initialize-TC5LocalInput
        $log = Join-Path (Split-Path -Parent $script:TC5LogPath) 'latest-outputs.log'
        $output = [TC5LocalCoop.RecoilOutput]::StartSession($Players, $log, $AmmoOnly)
        Write-TC5Log 'Recoil output listening on 127.0.0.1:8000 before game launch.'
        $output.PrepareLaunch()
        return $output
    } catch {
        if ($output) { $output.Dispose() }
        Write-TC5Log "Recoil output unavailable: $($_.Exception.GetBaseException().Message)"
    }
}

function Connect-TC5RecoilOutput($OutputServer, [Diagnostics.Process[]]$Games) {
    try {
        $OutputServer.Attach($Games)
        Write-TC5Log "Recoil output attached. TCP clients: $($OutputServer.ConnectedClients)."
    } catch {
        $OutputServer.Dispose()
        Write-TC5Log "Recoil output unavailable: $($_.Exception.GetBaseException().Message)"
    }
}

function Assert-TC5LocalProfiles($Players, [switch]$ForLaunch) {
    if ($Players.P1.TriggerToken -and $Players.P1.TriggerToken -eq $Players.P2.TriggerToken) {
        throw 'Both players have the same trigger. Pair each gun separately or clear the override.'
    }
    $keyboard = @{}
    $pairs = @(foreach ($side in 'P1','P2') {
        foreach ($token in 'LeftPedalToken','RightPedalToken','TriggerToken') {
            if ($Players[$side][$token]) { $Players[$side][$token] }
        }
    }
    )
    if (@($pairs | Sort-Object -Unique).Count -ne $pairs.Count) { throw 'Each paired pedal and trigger needs its own device button.' }
    $selected = @{}
    foreach ($side in 'P1', 'P2') {
        $profile = $Players[$side]
        if (-not $profile -or @($profile.Bindings.Values | Sort-Object -Unique).Count -ne $script:TC5Actions.Count) {
            throw "$side needs a different binding for every control."
        }
        foreach ($action in $script:TC5Actions.Keys) {
            $binding = $profile.Bindings[$action]
            if (-not (Test-TC5Binding $action $binding)) { throw "Invalid binding for $side $action." }
            if ($binding -match 'MouseButton2?$') { continue }
            if ($keyboard.ContainsKey($binding)) { throw "The keyboard binding $binding is shared. Choose a different key for $side $action." }
            $keyboard[$binding] = $side
        }
        if ($profile.DevicePath -like 'Keyboard:*') {
            if (!$profile.TriggerToken -and $profile.Bindings.Fire -match 'MouseButton') {
                throw "Assign a keyboard Shoot key or pair a trigger for $side."
            }
            foreach ($key in $profile.AimKeys) {
                if (!$key -or $keyboard.ContainsKey($key)) { throw "$side needs a unique aim key for each direction. Check $key." }
                $keyboard[$key] = $side
            }
        }
        if ($profile.DevicePath) {
            if ($profile.DevicePath -like 'XInput:*') { Assert-TC5GamepadProfile $profile }
            if ($selected.ContainsKey($profile.DevicePath)) { throw 'Choose a different aim device for each player.' }
            $selected[$profile.DevicePath] = $side
        } elseif ($ForLaunch) { throw "Choose an aim device for $side under Aim & Controls." }
    }
    if ($ForLaunch) {
        Initialize-TC5LocalInput
        $available = @([TC5LocalCoop.Device]::Scan() | ForEach-Object Path)
        foreach ($device in $selected.Keys) {
            if ($device -notin $available) { throw "The aim device for $($selected[$device]) is disconnected. Choose an available device in Settings." }
        }
    }
}

function Start-TC5InputRouter([IntPtr[]]$Windows, [object[]]$Profiles, [string]$ProfileFile, [string]$ErrorPath,
                              [bool]$FullscreenFit = $false, [string]$Background = '', [bool]$FullscreenFill = $false, [bool]$Bezel = $false) {
    $routerPath = Join-Path $script:TC5Root 'Input\TC5LocalInput.exe'
    Remove-TC5GeneratedFile $ErrorPath
    Write-TC5File $ProfileFile ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Profiles -Depth 4)))
    $start = [Diagnostics.ProcessStartInfo]::new($routerPath)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.EnvironmentVariables['TC5_SPLIT_FILL'] = if ($FullscreenFill) { '1' } else { '0' }
    $start.EnvironmentVariables['TC5_SPLIT_FIT'] = if ($FullscreenFit) { '1' } else { '0' }
    $start.EnvironmentVariables['TC5_BEZEL'] = if ($FullscreenFit -and $Bezel) { '1' } else { '0' }
    $start.EnvironmentVariables.Remove('TC5_SPLIT_BACKGROUND')
    if ($FullscreenFit -and $Background -match '^[A-Za-z]:[\\/].+\.(png|jpe?g|bmp)$' -and [IO.File]::Exists($Background)) {
        $start.EnvironmentVariables['TC5_SPLIT_BACKGROUND'] = $Background
    }
    $start.WorkingDirectory = Split-Path -Parent $routerPath
    $second = if ($Windows.Count -eq 2) { $Windows[1].ToInt64() } else { 0 }
    $start.Arguments = '{0} {1} "{2}" "{3}"' -f $Windows[0].ToInt64(),$second,$ProfileFile,$ErrorPath
    $router = [Diagnostics.Process]::Start($start)
    if (-not $router) { throw 'Windows did not start the input router.' }
    return $router
}

function Wait-TC5CabinetWindow($Game) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $Game.Refresh()
        if ($Game.HasExited) { throw ('A co-op cabinet exited with code 0x{0:X8}.' -f $Game.ExitCode) }
        if ($Game.MainWindowHandle -ne [IntPtr]::Zero -and $Game.MainWindowTitle -like 'TimeCrisis Game*') {
            return $Game.MainWindowHandle
        }
        Start-Sleep -Milliseconds 100
    } while ($timer.Elapsed.TotalSeconds -lt 60)
    throw 'A co-op cabinet did not create its game window.'
}

# GetCabinetBounds(true) gives half of the physical desktop rounded down
# to 16 pixels. Leave space for the framed UE3 startup window so Windows
# does not shrink the backbuffer while the gun still uses the requested size.
function Get-TC5FillWidth([int]$HalfWidth, [int]$RequestedWidth) {
    return [Math]::Min($RequestedWidth, 2 * $HalfWidth - 32)
}

function Start-TC5LocalGame($Settings, $LauncherWindow) {
    $gate = Enter-TC5Session
    $restart = $false
    $games = [Collections.Generic.List[Diagnostics.Process]]::new()
    $router = $null
    $recoil = $null
    $logReady = $false
    $profileFile = $null
    try {
        Assert-TC5NotRunning
        Assert-TC5PauseBindings $Settings
        Assert-TC5LocalProfiles $Settings.LocalPlayers -ForLaunch
        $gameDir = Split-Path -Parent $script:TC5GamePath
        $shimPath = Join-Path $gameDir 'd3d9.dll'
        if (-not [IO.File]::Exists($shimPath)) { throw "Missing file: $shimPath" }
        if ((Get-TC5FileSHA256 $script:TC5GamePath) -ne $script:TC5GameHash) { throw 'This game executable does not support local co-op.' }
        Initialize-TC5WindowActivation
        $launchForeground = [TC5WindowActivation]::GetForegroundWindow()
        $separate = $Settings.LocalLayout -eq 'SeparateDisplays'
        $fill = $Settings.LocalLayout -eq 'FullscreenFill'
        $fit = $Settings.LocalLayout -eq 'FullscreenFit'
        $profiles = @($Settings.LocalPlayers.P1, $Settings.LocalPlayers.P2)
        if ($separate) {
            $layout = [TC5LocalCoop.Desktop]::GetFullscreenBounds($Settings.LocalDisplayP1, $Settings.LocalDisplayP2)
            # Monitor IDs are only passed to the input router for fullscreen sessions.
            $profiles = foreach ($side in 1, 2) {
                $profile = [ordered]@{ DisplayId = $Settings["LocalDisplayP$side"] }
                $player = $Settings.LocalPlayers["P$side"]
                foreach ($key in $player.Keys) { $profile[$key] = $player[$key] }
                $profile
            }
        } else {
            $layout = [TC5LocalCoop.Desktop]::GetCabinetBounds(($fit -or $fill), ($fit -and $Settings.LocalBezel))
        }
        if ($Settings.HideAim) {
            $profiles = foreach ($player in $profiles) {
                $profile = [ordered]@{}
                foreach ($key in $player.Keys) { $profile[$key] = $player[$key] }
                $profile.SightMode = 'Off'
                $profile
            }
        }
        $cabinetSettings = [ordered]@{}
        foreach ($key in $Settings.Keys) { $cabinetSettings[$key] = $Settings[$key] }

        $logDir = Split-Path -Parent $script:TC5LogPath
        [void][IO.Directory]::CreateDirectory($logDir)
        Write-TC5File $script:TC5LogPath ([byte[]]@())
        $logReady = $true
        $routerError = Join-Path $logDir 'latest-local-input-error.log'
        Remove-TC5GeneratedFile $routerError
        $localRoot = Join-Path $script:TC5Root 'LocalCoop'
        $profileFile = Join-Path $localRoot 'session-input.json'
        $windows = @()
        if ($Settings.RecoilOutput) { $recoil = Start-TC5RecoilOutput 2 $Settings.AmmoOnlyRecoil }

        foreach ($side in 1, 2) {
            $bounds = $layout[$side - 1]
            $width = $bounds.Width
            $height = $bounds.Height
            # Keep UE3 and routed shots in the same fixed 16:9 coordinates.
            # Only D3D presentation stretches the image to the monitor.
            $smallScreen = $width -lt 960 -or ($fit -and $Settings.LocalBezel -and $height -lt 720)
            if ($smallScreen -and !$Settings.CoopSafeVideo) {
                $width = 1280
                $height = 720
            } elseif ($Settings.CoopSafeVideo) {
                $width = 960
                $height = 540
                $cabinetSettings.MotionBlur = $false
                $cabinetSettings.DepthOfField = $false
                $cabinetSettings.Antialiasing = 'Off'
                $cabinetSettings.AmbientOcclusion = $false
                $cabinetSettings.RenderScale = 100
                $cabinetSettings.RenderHeight = 0
                $cabinetSettings.Bloom = $false
                $cabinetSettings.ShadowQuality = 'Off'
            } elseif ($separate) {
                $width = [Math]::Max(640, [Math]::Min($width - ($width % 16), [int][Math]::Floor($height / 9) * 16))
                $height = [int]($width * 9 / 16)
            }
            if ($smallScreen -and $fill) {
                $width = Get-TC5FillWidth $bounds.Width $width
                $height = [int]($width * 9 / 16)
            }
            $cabinetSettings.Resolution = "${width}x${height}"
            $cabinet = Join-Path $localRoot "Player$side"
            $render = Resolve-TC5RenderSettings $cabinetSettings
            $scaled = $render.Resolution -ne $cabinetSettings.Resolution
            $width, $height = $render.Resolution.Split('x')
            New-TC5LocalCabinet $cabinet $render
            $working = Join-Path $cabinet 'TC5\Binaries\Win64'
            $exe = Join-Path $working ([IO.Path]::GetFileName($script:TC5GamePath))
            $start = [Diagnostics.ProcessStartInfo]::new($exe)
            $start.UseShellExecute = $false
            $start.WorkingDirectory = $working
            $net = if ($side -eq 1) { '1' } else { '127.0.0.1' }
            $start.Arguments = '-NOHOMEDIR -NOINI -NOSPLASH -Windowed -Language={0} -VoiceLanguage="{1}" -ResX={2} -ResY={3} -playside={4} -NetCoopHost={5}' -f $Settings.TextLanguage,$Settings.VoiceLanguage,$width,$height,$side,$net
            $start.EnvironmentVariables['OPENSSL_CONF'] = Join-Path $cabinet 'openssl.cnf'
            $start.EnvironmentVariables['__COMPAT_LAYER'] = 'WIN8RTM HIGHDPIAWARE'
            $start.EnvironmentVariables['TC5_LOCAL_COOP'] = '1'
            $stretch = $scaled -or $smallScreen -or $fill -or $separate -or $Settings.CoopSafeVideo
            # A stretched window can have three different coordinate spaces:
            # client pixels, UI back buffer and the live shot limits.
            $start.EnvironmentVariables['TC5_CRT_AIM'] = if ($stretch) { '1' } else { '0' }
            $start.EnvironmentVariables['TC5_SPLIT_FILL'] = if ($stretch) { '1' } else { '0' }
            if ($stretch) { $start.EnvironmentVariables['TC5_FILL_VIEWPORT'] = $render.Resolution }
            if ($separate) {
                $start.EnvironmentVariables['TC5_DISPLAY_RECT'] = "$($bounds.X),$($bounds.Y),$($bounds.Width),$($bounds.Height)"
            }
            $start.EnvironmentVariables['TC5_PAUSE_KEY'] = [string]$script:TC5PauseKeys[$settings.PauseKey]
            Set-TC5BorderEnvironment $start $Settings
            Set-TC5PracticeEnvironment $start $Settings
            Set-TC5AudioEnvironment $start $Settings
            $start.EnvironmentVariables['TC5_AUDIO_DEVICE'] = [string]$Settings["LocalAudioP$side"]
            $start.EnvironmentVariables['TC5_HIDE_AIM'] = if ($Settings.HideAim) { '1' } else { '0' }
            $start.EnvironmentVariables['TC5_FREE_PLAY'] = if ($Settings.FreePlay) { '1' } else { '0' }
            $start.EnvironmentVariables['TC5_BORDERLESS'] = '0'
            $start.EnvironmentVariables['TC5_MOUSE_COMPAT'] = '0'
            $start.EnvironmentVariables['TC5_HARD_MODE'] = if ($Settings.HardMode) { '1' } else { '0' }
            $start.EnvironmentVariables['TC5_ARCADE_DIFFICULTY'] = [string]([Array]::IndexOf($script:TC5Choices.Difficulty, $Settings.Difficulty) - 1)
            $start.EnvironmentVariables['TC5_HARD_MODE_LOG'] = Join-Path $logDir "latest-hard-mode-p$side.log"
            Remove-TC5GeneratedFile $start.EnvironmentVariables['TC5_HARD_MODE_LOG']
            $game = [Diagnostics.Process]::Start($start)
            if (-not $game) { throw "Windows did not start Player $side." }
            $games.Add($game)
            $window = Wait-TC5CabinetWindow $game
            $windows += $window
            Write-TC5Log "Local co-op P$side started with PID $($game.Id). Window $bounds. Render $($render.Resolution). Scene scale $(Get-TC5SceneScale $render)%. Safe video: $($Settings.CoopSafeVideo)."
        }

        if ($recoil) { Connect-TC5RecoilOutput $recoil ($games.ToArray()) }
        $router = Start-TC5InputRouter $windows $profiles $profileFile $routerError $fit $Settings.LocalBackground $fill $Settings.LocalBezel

        $timer = [Diagnostics.Stopwatch]::StartNew()
        while (-not [TC5LocalCoop.Desktop]::CabinetsReady($windows[0], $windows[1])) {
            if ($router.HasExited -or $games[0].HasExited -or $games[1].HasExited) {
                throw "Local co-op stopped during startup. Check $routerError for input errors."
            }
            if ($timer.Elapsed.TotalSeconds -ge 60) { throw 'The local co-op controls did not attach to both game windows.' }
            Start-Sleep -Milliseconds 100
        }
        if ([TC5WindowActivation]::GetForegroundWindow() -eq $launchForeground) {
            if ($fit -or $fill) {
                # Direct Start may have no visible launcher to transfer focus from.
                [void][TC5WindowActivation]::RestorePauseGameFocus($windows[0])
            } else {
                [void][TC5WindowActivation]::SetForegroundWindow($windows[0])
            }
        }
        Close-TC5LauncherWindow $LauncherWindow
        Write-TC5Log "Local co-op ready. Layout $($Settings.LocalLayout). Free Play: $($Settings.FreePlay). Difficulty: $($Settings.Difficulty). Ultimate: $($Settings.HardMode)."
        $pauseState = New-TC5PauseState $Settings $games.ToArray() $windows
        while (-not ($games[0].HasExited -or $games[1].HasExited)) {
            $action = Invoke-TC5PausePoll $pauseState
            if ($action -in 'Quit','Restart') {
                $restart = $action -eq 'Restart'
                foreach ($game in $games) {
                    if (-not $game.HasExited) { [void]$game.CloseMainWindow() }
                }
                $pauseState.Disabled = $true
            }
            if (-not $router.WaitForExit(25)) { continue }
            if ($router.ExitCode -ne 0) { throw "Local co-op input stopped. Check $routerError." }
            break
        }
        Write-TC5Log 'Local co-op session closed.'
    } catch {
        if ($logReady) { Write-TC5Log $_.Exception.Message }
        throw
    } finally {
        try {
            if ($recoil) { $recoil.Dispose() }
            foreach ($game in $games) {
                if (-not $game.HasExited) { [void]$game.CloseMainWindow() }
            }
            foreach ($game in $games) {
                if (-not $game.WaitForExit(20000)) { $game.Kill(); $game.WaitForExit() }
                $game.Dispose()
            }
            if ($router) {
                if (-not $router.WaitForExit(1500)) { $router.Kill(); $router.WaitForExit() }
                $router.Dispose()
            }
            if ($profileFile) { Remove-TC5GeneratedFile $profileFile }
        } finally { Exit-TC5Session $gate }
    }
    if ($restart) { Start-TC5Game (Get-TC5Settings) }
}
