param(
    [ValidateSet('Menu', 'Settings', 'Play')]
    [string]$StartMode = 'Menu'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'tc5-settings.ps1')
. (Join-Path $PSScriptRoot 'tc5-update.ps1')

function Show-TC5Error($errorRecord) {
    Add-Type -AssemblyName PresentationFramework
    $details = $errorRecord.Exception.Message
    $logPath = Join-Path $PSScriptRoot 'Logs\latest-error.log'
    try {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($logPath))
        $logText = "{0:o}`r`n{1}`r`n{2}" -f (Get-Date), $errorRecord, $errorRecord.ScriptStackTrace
        Write-TC5File $logPath ([Text.Encoding]::UTF8.GetBytes($logText))
        $details += "`r`n`r`nLog: $logPath"
    } catch {
        $details += "`r`n`r`nCould not write the error log. $($_.Exception.Message)"
    }
    [void][System.Windows.MessageBox]::Show($details, 'Time Crisis 5', 'OK', 'Error')
}

function Read-TC5MenuPadButtons {
    $buttons = 0
    for ($slot = 0; $slot -lt [TC5LocalCoop.Gamepad]::Slots; $slot++) {
        $buttons = $buttons -bor [int][TC5LocalCoop.Gamepad]::ReadMenuButtons($slot)
    }
    return $buttons
}

function New-TC5MenuPadState {
    @{ Armed = $false; Buttons = 0; Direction = 0; RepeatAt = 0L; Combo = $null; ComboIndex = -1 }
}

function Get-TC5MenuPadInput($window, $navigation) {
    if (-not $window.IsActive) { $navigation.Armed = $false; return 0 }
    $buttons = (Read-TC5MenuPadButtons) -band 0x331F
    $pressed = $buttons -band (-bnot $navigation.Buttons)
    $navigation.Buttons = $buttons
    if (-not $navigation.Armed) {
        $navigation.Armed = $buttons -eq 0
        $navigation.Direction = 0
        return 0
    }
    $direction = $buttons -band 0x000F
    $now = [long]([Diagnostics.Stopwatch]::GetTimestamp() * 1000.0 / [Diagnostics.Stopwatch]::Frequency)
    if ($direction -ne $navigation.Direction) {
        $navigation.Direction = $direction
        $navigation.RepeatAt = $now + 380
    } elseif ($direction -and $now -ge $navigation.RepeatAt) {
        $pressed = $pressed -bor $direction
        $navigation.RepeatAt = $now + 105
    }
    return $pressed
}

function Set-TC5MenuFocus([Windows.FrameworkElement]$control) {
    if (-not $control) { return }
    $focus = [Action]({
        if ($control.IsVisible -and $control.IsEnabled) { [void]$control.Focus() }
    }.GetNewClosure())
    [void]$control.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded, $focus)
}

function Invoke-TC5MenuPadButtons([int]$pressed, [object[]]$buttons) {
    $focused = [Windows.Input.Keyboard]::FocusedElement
    $index = [Array]::IndexOf($buttons, $focused)
    if ($index -lt 0) { $index = 0 }
    if ($pressed -band [TC5LocalCoop.PadButton]::DPadUp) {
        [void]$buttons[(($index + $buttons.Count - 1) % $buttons.Count)].Focus()
    } elseif ($pressed -band [TC5LocalCoop.PadButton]::DPadDown) {
        [void]$buttons[(($index + 1) % $buttons.Count)].Focus()
    } elseif (($pressed -band [TC5LocalCoop.PadButton]::A) -and $buttons[$index].IsEnabled) {
        $buttons[$index].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }
}

function Get-TC5SettingsPadTargets([Windows.DependencyObject]$root) {
    if (-not $root) { return }
    if ($root -is [Windows.FrameworkElement] -and (-not $root.IsVisible -or -not $root.IsEnabled)) { return }
    if ($root -is [Windows.Controls.Primitives.ButtonBase] -or $root -is [Windows.Controls.ListBox] -or $root -is [Windows.Controls.ComboBox] -or
        $root -is [Windows.Controls.Slider] -or $root -is [Windows.Controls.TextBox]) {
        if ($root.Focusable) { $root }
        return
    }
    foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($root)) {
        if ($child -is [Windows.DependencyObject]) { Get-TC5SettingsPadTargets $child }
    }
}

function Invoke-TC5SettingsPadInput([int]$pressed, $navigation) {
    if ($localEditor.Picker) { return }
    $back = $pressed -band [TC5LocalCoop.PadButton]::B
    if ($bindingState.Active) {
        if ($back) { Stop-BindingCapture }
        return
    }

    $focus = [Windows.Input.Keyboard]::FocusedElement
    if ($focus -is [Windows.Controls.ListBoxItem]) { $focus = [Windows.Controls.ItemsControl]::ItemsControlFromItemContainer($focus) }
    $up = $pressed -band [TC5LocalCoop.PadButton]::DPadUp
    $down = $pressed -band [TC5LocalCoop.PadButton]::DPadDown
    $left = $pressed -band [TC5LocalCoop.PadButton]::DPadLeft
    $right = $pressed -band [TC5LocalCoop.PadButton]::DPadRight
    $accept = $pressed -band [TC5LocalCoop.PadButton]::A
    $combo = $navigation.Combo
    if ($combo -and $combo.IsDropDownOpen) {
        if ($back -or $accept) {
            if ($back) { $combo.SelectedIndex = $navigation.ComboIndex }
            $combo.IsDropDownOpen = $false
            [void]$combo.Focus()
        } elseif ($up -or $down) {
            $step = if ($up) { -1 } else { 1 }
            $combo.SelectedIndex = [Math]::Max(0, [Math]::Min($combo.Items.Count - 1, $combo.SelectedIndex + $step))
            if ($combo.SelectedItem -is [Windows.FrameworkElement]) { $combo.SelectedItem.BringIntoView() }
        }
        return
    }
    $navigation.Combo = $null
    if ($back) { Show-LauncherHome; return }
    $previousTab = $pressed -band [TC5LocalCoop.PadButton]::LeftShoulder
    $nextTab = $pressed -band [TC5LocalCoop.PadButton]::RightShoulder
    if ($previousTab -or $nextTab -or (($left -or $right) -and $focus -is [Windows.Controls.TabItem])) {
        $change = if ($previousTab -or ($left -and -not $nextTab)) { -1 } else { 1 }
        $count = $settingsTabs.Items.Count
        $settingsTabs.SelectedIndex = ($settingsTabs.SelectedIndex + $count + $change) % $count
        [void]$settingsTabs.SelectedItem.Focus()
        return
    }
    if ($focus -isnot [Windows.FrameworkElement] -or -not $settingsView.IsKeyboardFocusWithin) {
        [void]$settingsTabs.SelectedItem.Focus()
        $focus = [Windows.Input.Keyboard]::FocusedElement
    }

    if (($left -or $right) -and $focus -is [Windows.Controls.Slider]) {
        $change = if ($left) { -$focus.SmallChange } else { $focus.SmallChange }
        $focus.Value = [Math]::Max($focus.Minimum,[Math]::Min($focus.Maximum,$focus.Value + $change))
    } elseif (($left -or $right) -and ($focus -is [Windows.Controls.ComboBox] -or $focus -is [Windows.Controls.ListBox])) {
        $step = if ($left) { -1 } else { 1 }
        $focus.SelectedIndex = [Math]::Max(0, [Math]::Min($focus.Items.Count - 1, $focus.SelectedIndex + $step))
        if ($focus -is [Windows.Controls.ListBox]) { [void]$focus.SelectedItem.Focus() }
    } elseif ($accept -and $focus -is [Windows.Controls.ComboBox] -and $focus.Items.Count) {
        $navigation.Combo = $focus
        $navigation.ComboIndex = $focus.SelectedIndex
        $focus.IsDropDownOpen = $true
    } elseif ($accept -and $focus -is [Windows.Controls.Primitives.ToggleButton]) {
        $focus.IsChecked = -not $focus.IsChecked
    } elseif ($accept -and $focus -is [Windows.Controls.Primitives.ButtonBase] -and $focus.IsEnabled) {
        $focus.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    } elseif ($up -or $down -or ($accept -and $focus -is [Windows.Controls.TabItem])) {
        $targets = @(
            $settingsTabs.SelectedItem
            Get-TC5SettingsPadTargets $settingsTabs.SelectedContent
            $btnCancel, $settingsUpdate, $btnSave, $btnPlay | Where-Object { $_.IsEnabled -and $_.IsVisible }
        )
        $index = [Array]::IndexOf($targets, $focus)
        if ($index -lt 0) { $index = 0 }
        $step = if ($up) { -1 } else { 1 }
        $target = $targets[($index + $targets.Count + $step) % $targets.Count]
        if ($target.Focus()) { $target.BringIntoView() }
    }
}

function Initialize-TC5SettingsView {
    $xamlPath = Join-Path $PSScriptRoot 'tc5-menu.xaml'
    [xml]$xaml = Get-Content -LiteralPath $xamlPath -Raw -Encoding UTF8
    $reader = [Xml.XmlNodeReader]::new($xaml)
    try { $settingsView = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }

    # Get Controls
    $cmbRes = $settingsView.FindName('CmbResolution')
    $cmbRenderScale = $settingsView.FindName('CmbRenderScale')
    $cmbRenderHeight = $settingsView.FindName('CmbRenderHeight')
    $chkFullscreen = $settingsView.FindName('ChkFullscreen')
    $cmbFrameCap = $settingsView.FindName('CmbFrameCap')
    $chkVSync = $settingsView.FindName('ChkVSync')
    $chkLowLatency = $settingsView.FindName('ChkLowLatency')
    $cmbAF = $settingsView.FindName('CmbAnisotropy')
    $cmbAA = $settingsView.FindName('CmbAntialiasing')
    $cmbShadows = $settingsView.FindName('CmbShadows')
    $cmbDetail = $settingsView.FindName('CmbDetail')
    $chkAO = $settingsView.FindName('ChkAO')
    $chkBloom = $settingsView.FindName('ChkBloom')
    $movieSafe = $settingsView.FindName('MovieSafe')
    $chkDoF = $settingsView.FindName('ChkDoF')
    $chkMotionBlur = $settingsView.FindName('ChkMotionBlur')
    $cmbAimMode = $settingsView.FindName('CmbAimMode')
    $mouseSensitivity = $settingsView.FindName('MouseSensitivity')
    $mouseSensitivityPanel = $settingsView.FindName('MouseSensitivityPanel')
    $chkHideAim = $settingsView.FindName('ChkHideAim')
    $cmbCrosshairMode = $settingsView.FindName('CmbCrosshairMode')
    $cmbCrosshairStyle = $settingsView.FindName('CmbCrosshairStyle')
    $cmbCrosshairSize = $settingsView.FindName('CmbCrosshairSize')
    $cmbPlayerSide = $settingsView.FindName('CmbPlayerSide')
    $cmbGameMode = $settingsView.FindName('CmbGameMode')
    $cmbLocalLayout = $settingsView.FindName('CmbLocalLayout')
    $displayP1 = $settingsView.FindName('CmbDisplayP1')
    $displayP2 = $settingsView.FindName('CmbDisplayP2')
    $displayStatus = $settingsView.FindName('DisplayStatus')
    $coopHostPanel = $settingsView.FindName('CoopHostPanel')
    $coopHostAddress = $settingsView.FindName('CoopHostAddress')
    $playerSidePanel = $settingsView.FindName('PlayerSidePanel')
    $cmbLocalPlayer = $settingsView.FindName('CmbLocalPlayer')
    $cmbLocalDevice = $settingsView.FindName('CmbLocalDevice')
    $localSensitivity = $settingsView.FindName('LocalSensitivity')
    $localSensitivityLabel = $settingsView.FindName('LocalSensitivityLabel')
    $aimBoxes = foreach ($direction in 'Up','Left','Down','Right') {
        $box = $settingsView.FindName("Aim$direction")
        $box.ItemsSource = @('Up','Left','Down','Right') + @(65..90 | ForEach-Object { [string][char]$_ }) + @('NumPadOne','NumPadTwo','NumPadThree','NumPadFour','NumPadFive','NumPadSix','NumPadSeven','NumPadEight','NumPadNine','NumPadZero')
        $box
    }
    $chkAbsoluteToWindow = $settingsView.FindName('ChkAbsoluteToWindow')
    $deviceStatus = $settingsView.FindName('LocalDeviceStatus')
    $pairTrigger = $settingsView.FindName('PairTrigger')
    $clearTrigger = $settingsView.FindName('ClearTrigger')
    $identifyButton = $settingsView.FindName('BtnIdentifyDevice')
    $chkHardMode = $settingsView.FindName('ChkHardMode')
    $attractVolume = $settingsView.FindName('AttractVolume')
    $gameVolume = $settingsView.FindName('GameVolume')
    $chkFreePlay = $settingsView.FindName('ChkFreePlay')
    $chkRecoilOutput = $settingsView.FindName('ChkRecoilOutput')
    $testPanel = $settingsView.FindName('RecoilTestPanel')
    $testToggle = $settingsView.FindName('BtnRecoilTest')
    $testP1 = $settingsView.FindName('BtnRecoilP1')
    $testP2 = $settingsView.FindName('BtnRecoilP2')
    $testStatus = $settingsView.FindName('RecoilTestStatus')
    $recoilTest = @{ Server = $null; Timer = [Windows.Threading.DispatcherTimer]::new() }
    $recoilTest.Timer.Interval = [TimeSpan]::FromMilliseconds(150)

    function Stop-RecoilTest {
        $recoilTest.Timer.Stop()
        if ($recoilTest.Server) {
            $recoilTest.Server.Dispose()
            $recoilTest.Server = $null
        }
        $testP1.IsEnabled = $testP2.IsEnabled = $false
        $testToggle.Content = 'Start test'
        $testStatus.Text = 'Test stopped. Enable TCP outputs above for gameplay.'
    }

    function Update-RecoilTest {
        $server = $recoilTest.Server
        if (!$server) { return }
        $testP1.IsEnabled = $testP2.IsEnabled = $server.TestReady
        $testStatus.Text = if (!$server.ConnectedClients) {
            'Waiting for an output app on 127.0.0.1:8000. Start HOTR or Output Hooker.'
        } elseif ($server.ConnectedClients -gt 1) {
            'Multiple apps connected. Use just one to avoid duplicate recoil.'
        } elseif ($server.LastTestPlayer) {
            "P$($server.LastTestPlayer) shot sent. Check the gun for recoil."
        } else {
            'Connected. Each player button sends one shot and can activate recoil.'
        }
        if ($server.ConnectedClients -gt 1) { $testP1.IsEnabled = $testP2.IsEnabled = $false }
    }

    if ($pauseEditor) {
        $testPanel.Visibility = 'Collapsed'
    } else {
        $recoilTest.Timer.Add_Tick({ Update-RecoilTest })
        $testToggle.Add_Click({
            if ($recoilTest.Server) { Stop-RecoilTest; return }
            try {
                Initialize-TC5LocalInput
                $recoilTest.Server = [TC5LocalCoop.RecoilOutput]::StartTest()
                $testToggle.Content = 'Stop test'
                $recoilTest.Timer.Start()
                Update-RecoilTest
            } catch {
                Stop-RecoilTest
                $failure = $_.Exception.GetBaseException()
                $testStatus.Text = if ($failure -is [Net.Sockets.SocketException]) {
                    'Cannot open TCP port 8000. Close any running game or other output server and retry.'
                } else { $failure.Message }
            }
        })
        foreach ($playerButton in $testP1,$testP2) {
            $playerButton.Add_Click({
                param($sender, $eventArgs)
                if ($recoilTest.Server) {
                    [void]$recoilTest.Server.TryTest([int]$sender.Tag)
                    Update-RecoilTest
                }
            })
        }
        $testPanel.Add_IsVisibleChanged({ if (!$testPanel.IsVisible -and $recoilTest.Server) { Stop-RecoilTest } })
        $window.Add_Closed({ Stop-RecoilTest })
    }
    $chkDirectStart = $settingsView.FindName('ChkDirectStart')
    $cmbDifficulty = $settingsView.FindName('CmbDifficulty')
    $cmbTextLanguage = $settingsView.FindName('CmbTextLanguage')
    $cmbVoiceLanguage = $settingsView.FindName('CmbVoiceLanguage')
    $settingsTabs = $settingsView.FindName('SettingsTabs')
    $btnCancel = $settingsView.FindName('BtnCancel')
    $btnSave = $settingsView.FindName('BtnSave')
    $btnPlay = $settingsView.FindName('BtnPlay')
    $status = $settingsView.FindName('StatusText')
    $settingsUpdate = $settingsView.FindName('SettingsUpdate')
    if ($pauseEditor) { $settingsUpdate.Visibility = 'Collapsed' }
    else {
        $settingsUpdate.ToolTip = "Installed version: v$script:TC5Version"
        $settingsUpdate.Add_Click({
            Stop-RecoilTest
            $update.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $update))
        })
    }
    $settingsView.FindName('LocalBezel').IsChecked = $settings.LocalBezel
    $btnAimDevice = $settingsView.FindName('BtnAimDevice')

    function Set-ComboByTag($combo, $tagVal) {
        foreach ($item in $combo.Items) {
            if ("$($item.Tag)" -eq "$tagVal") {
                $combo.SelectedItem = $item
                return
            }
        }
        if ($combo.Items.Count -gt 0) { $combo.SelectedIndex = 0 }
    }

    function Get-ComboTag($combo) {
        if ($combo.SelectedItem) {
            return "$($combo.SelectedItem.Tag)"
        }
        return ''
    }

    # Load current settings
    $settings = Get-TC5Settings
    $pauseKeyChoice = $settingsView.FindName('PauseKeyChoice')
    $pauseButtonChoice = $settingsView.FindName('PauseButtonChoice')
    foreach ($key in $script:TC5PauseKeys.Keys) {
        $item = [Windows.Controls.ComboBoxItem]::new()
        $item.Tag = $key
        $item.Content = if ($key -eq 'Escape') { 'Esc' } else { $key }
        [void]$pauseKeyChoice.Items.Add($item)
    }
    foreach ($button in $script:TC5GamepadButtons.Keys) {
        $item = [Windows.Controls.ComboBoxItem]::new()
        $item.Tag = $button
        $item.Content = $script:TC5GamepadButtons[$button]
        [void]$pauseButtonChoice.Items.Add($item)
    }
    Set-ComboByTag $pauseKeyChoice $settings.PauseKey
    Set-ComboByTag $pauseButtonChoice $settings.PauseButton

    if ($settings.Resolution -notin @($cmbRes.Items | ForEach-Object Tag)) {
        $custom = [Windows.Controls.ComboBoxItem]::new()
        $custom.Tag = $settings.Resolution
        $custom.Content = $settings.Resolution -replace 'x', ' x '
        [void]$cmbRes.Items.Add($custom)
    }
    Set-ComboByTag $cmbRes $settings.Resolution
    Set-ComboByTag $cmbRenderScale "$($settings.RenderScale)"
    Set-ComboByTag $cmbRenderHeight "$($settings.RenderHeight)"
    $chkFullscreen.IsChecked = $settings.Fullscreen
    Set-ComboByTag $cmbFrameCap "$($settings.FrameCap)"
    $chkVSync.IsChecked = $settings.VSync
    $chkLowLatency.IsChecked = $settings.LowLatency
    Set-ComboByTag $cmbAF "$($settings.Anisotropy)"
    Set-ComboByTag $cmbAA $settings.Antialiasing
    Set-ComboByTag $cmbShadows $settings.ShadowQuality
    Set-ComboByTag $cmbDetail $settings.DetailLevel
    $chkAO.IsChecked = $settings.AmbientOcclusion
    $chkBloom.IsChecked = $settings.Bloom
    $settingsView.FindName('ProtectWide').IsChecked = $settings.ProtectWide
    $movieSafe.IsChecked = $settings.CutsceneCompatibility
    $chkDoF.Tag = $settings.DepthOfField
    $chkDoF.IsChecked = $movieSafe.IsChecked -or $settings.DepthOfField
    $chkDoF.IsEnabled = !$movieSafe.IsChecked
    $movieSafe.Add_Checked({
        $chkDoF.Tag = $chkDoF.IsChecked
        $chkDoF.IsChecked = $true
        $chkDoF.IsEnabled = $false
    })
    $movieSafe.Add_Unchecked({
        $chkDoF.IsEnabled = $true
        $chkDoF.IsChecked = [bool]$chkDoF.Tag
    })
    $chkMotionBlur.IsChecked = $settings.MotionBlur
    Set-ComboByTag $cmbAimMode $settings.AimMode
    $soloBoxes = foreach ($direction in 'Up','Left','Down','Right') {
        $box = $settingsView.FindName("Solo$direction")
        $box.ItemsSource = $aimBoxes[0].ItemsSource
        $box
    }
    for ($i=0; $i -lt 4; $i++) { $soloBoxes[$i].SelectedItem = $settings.KeyboardDirections[$i] }
    $settingsView.FindName('ArrowAim').Add_Click({
        $directions = 'Up','Left','Down','Right'
        for ($i=0; $i -lt 4; $i++) { $soloBoxes[$i].SelectedItem = $directions[$i] }
    })
    $mouseSensitivity.Value = $settings.MouseSensitivity
    $chkSinden = $settingsView.FindName('ChkSinden')
    $sindenOptions = $settingsView.FindName('SindenOptions')
    $cmbSindenWidth = $settingsView.FindName('CmbSindenWidth')
    $chkSindenContrast = $settingsView.FindName('ChkSindenContrast')
    $chkSinden.IsChecked = $settings.SindenBorder
    $sindenOptions.IsEnabled = [bool]$chkSinden.IsChecked
    $chkSinden.Add_Click({ $sindenOptions.IsEnabled = [bool]$chkSinden.IsChecked })
    Set-ComboByTag $cmbSindenWidth "$($settings.SindenWidth)"
    $chkSindenContrast.IsChecked = $settings.SindenContrast
    $chkHideAim.IsChecked = $settings.HideAim
    Set-ComboByTag $cmbCrosshairMode $settings.CrosshairMode
    Set-ComboByTag $cmbCrosshairStyle $settings.CrosshairStyle
    Set-ComboByTag $cmbCrosshairSize $settings.CrosshairSize
    Set-ComboByTag $cmbPlayerSide "$($settings.PlayerSide)"
    Set-ComboByTag $cmbGameMode $settings.GameMode
    Set-ComboByTag $cmbLocalLayout $settings.LocalLayout
    $coopHostAddress.Text = $settings.CoopHostAddress
    $chkHardMode.IsChecked = $settings.HardMode
    $attractVolume.Value = $settings.AttractVolume
    $gameVolume.Value = $settings.GameVolume
    Initialize-TC5LocalInput
    $outputs = @()
    try { $outputs = @([TC5LocalCoop.AudioOutput]::Scan()) }
    catch { Write-TC5Log "Cannot list audio devices. $($_.Exception.Message)" }
    foreach ($side in 1,2) {
        $combo = $settingsView.FindName("AudioP$side")
        $selected = $settings["LocalAudioP$side"]
        $audioOptions = @([pscustomobject]@{ Label='Windows default'; Id='' }) + $outputs
        if ($selected -and $selected -notin @($outputs | ForEach-Object Id)) {
            $audioOptions += [pscustomobject]@{ Label='Disconnected (using default)'; Id=$selected }
        }
        foreach ($output in $audioOptions) {
            $item = [Windows.Controls.ComboBoxItem]::new()
            $item.Content = $output.Label
            $item.ToolTip = $output.Label
            $item.Tag = $output.Id
            [void]$combo.Items.Add($item)
        }
        Set-ComboByTag $combo $selected
    }
    foreach ($key in 'PracticeAmmo','PracticeLife','PracticeFull','CoopSafeVideo','CrtStretch') {
        $settingsView.FindName($key).IsChecked = $settings[$key]
    }
    Set-ComboByTag ($settingsView.FindName('RedSpeed')) "$($settings.RedSpeed)"
    $chkFreePlay.IsChecked = $settings.FreePlay
    $chkRecoilOutput.IsChecked = $settings.RecoilOutput
    $settingsView.FindName('AmmoOnlyRecoil').IsChecked = $settings.AmmoOnlyRecoil
    $chkDirectStart.IsChecked = $settings.DirectStart
    Set-ComboByTag $cmbDifficulty $settings.Difficulty
    Set-ComboByTag $cmbTextLanguage $settings.TextLanguage
    Set-ComboByTag $cmbVoiceLanguage $settings.VoiceLanguage

    $bindingButtons = [ordered]@{}
    $bindingState = @{ Values = $settings.Bindings; Solo = $settings.Bindings; Active = $null }
    $localEditor = @{ Key = ''; Players = $settings.LocalPlayers; Devices = @(); Picker = $null; Started = [DateTime]::MinValue; Updating = $false }
    $padState = @{ Profile = $null; Updating = $false }
    $padPanel = $settingsView.FindName('GamepadPanel')
    $soloPadPanel = $settingsView.FindName('SoloGamepadPanel')
    $padDevice = $settingsView.FindName('GamepadDevice')
    $padStick = $settingsView.FindName('GamepadStick')
    $padSensitivity = $settingsView.FindName('GamepadSensitivity')
    $padStatus = $settingsView.FindName('GamepadBindingStatus')
    $padRows = $settingsView.FindName('GamepadBindingRows')
    $padChoices = [ordered]@{}
    $padLabels = [ordered]@{
        Fire = 'Fire'; LeftPedal = 'Left pedal'; RightPedal = 'Right pedal'; Weapon = 'Weapon / Skip'
        Credit = 'Credit / Start'; Crosshair = 'Toggle crosshair'; Quit = 'Quit game'
    }

    foreach ($action in $padLabels.Keys) {
        $field = [Windows.Controls.StackPanel]::new()
        $field.Margin = [Windows.Thickness]::new(0,0,10,0)
        $label = [Windows.Controls.TextBlock]::new()
        $label.Text = $padLabels[$action]
        [void]$field.Children.Add($label)
        $fieldChoice = [Windows.Controls.ComboBox]::new()
        $fieldChoice.Tag = $action
        [Windows.Automation.AutomationProperties]::SetName($fieldChoice, "Gamepad $($label.Text)")
        if ($action -eq 'Fire') {
            $item = [Windows.Controls.ComboBoxItem]::new()
            $item.Content = 'RT or LT'
            $item.Tag = 'BothTriggers'
            [void]$fieldChoice.Items.Add($item)
        }
        foreach ($key in $script:TC5GamepadButtons.Keys) {
            $item = [Windows.Controls.ComboBoxItem]::new()
            $item.Content = $script:TC5GamepadButtons[$key]
            $item.Tag = $key
            [void]$fieldChoice.Items.Add($item)
        }
        $padChoices[$action] = $fieldChoice
        [void]$field.Children.Add($fieldChoice)
        [void]$padRows.Children.Add($field)
        $fieldChoice.Add_SelectionChanged({
            param($sender, $eventArgs)
            if ($padState.Updating -or -not $padState.Profile) { return }
            $action = $sender.Tag
            $binding = Get-ComboTag $sender
            $bindings = $padState.Profile.GamepadBindings
            $other = Get-TC5PadBindingConflict $bindings $action $binding
            if ($other) {
                $padState.Updating = $true
                try { Set-ComboByTag $sender $bindings[$action] } finally { $padState.Updating = $false }
                $padStatus.Text = "This choice shares a button with $($padLabels[$other])."
                $padStatus.Visibility = 'Visible'
                return
            }
            if ($binding) { $bindings[$action] = $binding }
            $padStatus.Visibility = 'Collapsed'
        })
    }

    function Refresh-GamepadChoices {
        Initialize-TC5LocalInput
        $connected = @([TC5LocalCoop.Device]::Scan() | ForEach-Object Path)
        $padDevice.Items.Clear()
        for ($slot = 0; $slot -lt 4; $slot++) {
            $item = [Windows.Controls.ComboBoxItem]::new()
            $item.Tag = "XInput:$slot"
            $item.Content = if ($item.Tag -in $connected) { "Gamepad $($slot + 1)" } else { "Gamepad $($slot + 1) (disconnected)" }
            [void]$padDevice.Items.Add($item)
        }
        Set-ComboByTag $padDevice $settings.Gamepad.DevicePath
    }

    function Update-GamepadPanel {
        $localPad = $localEditor.Key -and (Get-ComboTag $cmbLocalDevice) -like 'XInput:*'
        $soloPad = -not $localEditor.Key -and (Get-ComboTag $cmbAimMode) -eq 'Gamepad'
        $localSensitivityLabel.Text = if ($localPad) { 'Stick sensitivity' } else { 'Mouse sensitivity' }
        $useKeys = $localEditor.Key -and (Get-ComboTag $cmbLocalDevice) -like 'Keyboard:*'
        $settingsView.FindName('KeyboardDirections').Visibility = if ($useKeys) { 'Visible' } else { 'Collapsed' }
        $chkAbsoluteToWindow.Visibility = if ($localPad -or $useKeys) { 'Collapsed' } else { 'Visible' }
        $padPanel.Visibility = if ($localPad -or $soloPad) { 'Visible' } else { 'Collapsed' }
        $soloPadPanel.Visibility = if ($soloPad) { 'Visible' } else { 'Collapsed' }
        $padState.Profile = if ($localPad) { $localEditor.Players[$localEditor.Key] } elseif ($soloPad) { $settings.Gamepad } else { $null }
        if (-not $padState.Profile) { return }
        $padState.Updating = $true
        try {
            if ($soloPad) {
                if ($padDevice.Items.Count -eq 0) { Refresh-GamepadChoices }
                $padSensitivity.Value = $settings.Gamepad.Sensitivity
            }
            Set-ComboByTag $padStick $padState.Profile.GamepadStick
            foreach ($action in $padChoices.Keys) { Set-ComboByTag $padChoices[$action] $padState.Profile.GamepadBindings[$action] }
            $padStatus.Visibility = 'Collapsed'
        } finally { $padState.Updating = $false }
    }

    $padDevice.Add_SelectionChanged({
        if (-not $padState.Updating -and $padDevice.SelectedItem) { $settings.Gamepad.DevicePath = Get-ComboTag $padDevice }
    })
    $padStick.Add_SelectionChanged({
        if (-not $padState.Updating -and $padState.Profile) { $padState.Profile.GamepadStick = Get-ComboTag $padStick }
    })
    $padSensitivity.Add_ValueChanged({
        if (-not $padState.Updating) { $settings.Gamepad.Sensitivity = [int]$padSensitivity.Value }
    })
    $settingsView.FindName('RefreshGamepads').Add_Click({
        $padState.Updating = $true
        try { Refresh-GamepadChoices } catch { Show-TC5Error $_ } finally { $padState.Updating = $false }
    })
    $pickerTimer = [Windows.Threading.DispatcherTimer]::new()
    $pickerTimer.Interval = [TimeSpan]::FromMilliseconds(100)
    $bindingHint = $settingsView.FindName('BindingHint')
    $mouseNames = @{
        LeftMouseButton = 'Left mouse'
        RightMouseButton = 'Right mouse'
        MiddleMouseButton = 'Middle mouse'
        ThumbMouseButton = 'Mouse 4'
        ThumbMouseButton2 = 'Mouse 5'
    }
    $mouseKeys = @{
        Left = 'LeftMouseButton'; Right = 'RightMouseButton'; Middle = 'MiddleMouseButton'
        XButton1 = 'ThumbMouseButton'; XButton2 = 'ThumbMouseButton2'
    }
    $digits = @('Zero', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine')

    function Format-BindingLabel([string]$Binding) {
        $parts = $Binding.Split('+')
        $key = $parts[-1]
        if ($mouseNames.ContainsKey($key)) { $parts[-1] = $mouseNames[$key] }
        elseif ($key -eq 'SpaceBar') { $parts[-1] = 'Space' }
        else {
            $pad = $key.StartsWith('NumPad')
            $digit = [Array]::IndexOf($digits, ($key -replace '^NumPad', ''))
            if ($digit -ge 0) { $parts[-1] = if ($pad) { "Num $digit" } else { "$digit" } }
        }
        return ($parts -join ' + ')
    }

    function Update-BindingButtons {
        foreach ($action in $bindingButtons.Keys) {
            $bindingButtons[$action].Content = if ($bindingState.Active -eq $action) {
                'Press a key…'
            } else { Format-BindingLabel $bindingState.Values[$action] }
        }
    }

    function Stop-BindingCapture([string]$Message = 'Select a binding to change it.') {
        $bindingState.Active = $null
        Update-BindingButtons
        $bindingHint.Text = $Message
    }

    function Store-LocalControls {
        if (-not $localEditor.Key) { return }
        $profile = $localEditor.Players[$localEditor.Key]
        $profile.DevicePath = Get-ComboTag $cmbLocalDevice
        $profile.Sensitivity = [int]$localSensitivity.Value
        $profile.AimKeys = @($aimBoxes | ForEach-Object { $_.SelectedItem })
        $profile.AbsoluteToWindow = [bool]$chkAbsoluteToWindow.IsChecked
        $profile.Bindings = $bindingState.Values
    }

    function Set-LocalDeviceChoices([string]$Selected) {
        $localEditor.Updating = $true
        try {
            $cmbLocalDevice.Items.Clear()
            $placeholder = [Windows.Controls.ComboBoxItem]::new()
            $placeholder.Content = 'Select a device'
            $placeholder.Tag = ''
            [void]$cmbLocalDevice.Items.Add($placeholder)
            $hasXInput = @($localEditor.Devices | Where-Object Path -Like 'XInput:*').Count -gt 0
            foreach ($device in $localEditor.Devices) {
                if ($hasXInput -and $device.IsXInputMirror -and $device.Path -ne $Selected) { continue }
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Content = $device.Label
                $item.Tag = $device.Path
                [void]$cmbLocalDevice.Items.Add($item)
            }
            if ($Selected -and $Selected -notin @($localEditor.Devices | ForEach-Object Path)) {
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Content = 'Previously selected device (unavailable)'
                $item.Tag = $Selected
                [void]$cmbLocalDevice.Items.Add($item)
            }
            Set-ComboByTag $cmbLocalDevice $Selected
        } finally { $localEditor.Updating = $false }
        Update-GamepadPanel
    }

    function Show-LocalPlayer([string]$Player) {
        Stop-DevicePicker
        Store-LocalControls
        $localEditor.Key = $Player
        if ($Player) {
            $profile = $localEditor.Players[$Player]
            $bindingState.Values = $profile.Bindings
            $localSensitivity.Value = $profile.Sensitivity
            for ($i=0; $i -lt 4; $i++) { $aimBoxes[$i].SelectedItem = $profile.AimKeys[$i] }
            $chkAbsoluteToWindow.IsChecked = $profile.AbsoluteToWindow
            Set-LocalDeviceChoices $profile.DevicePath
            Update-TriggerButtons
        } else {
            $bindingState.Values = $bindingState.Solo
            Update-GamepadPanel
        }
        Stop-BindingCapture
    }

    function Refresh-LocalDevices {
        Initialize-TC5LocalInput
        $localEditor.Devices = @([TC5LocalCoop.Device]::Scan())
    }

    $rawCombo = $settingsView.FindName('RawAimDevice')
    $rawWindow = $settingsView.FindName('RawWindow')
    $rawWindow.IsChecked = $settings.RawWindow
    $rawStatus = $settingsView.FindName('RawStatus')
    $rawPair = $settingsView.FindName('PairRaw')
    $rawClear = $settingsView.FindName('ClearRaw')
    $rawRefresh = $settingsView.FindName('RefreshRaw')
    $rawState = @{ Path = $settings.RawAimPath; Trigger = $settings.RawTrigger; Updating = $false }

    function Update-RawChoices {
        $rawState.Updating = $true
        try {
            $rawCombo.Items.Clear()
            $default = [Windows.Controls.ComboBoxItem]::new()
            $default.Content = 'Automatic (P1 from Input/config.ini)'
            $default.Tag = ''
            [void]$rawCombo.Items.Add($default)
            $mice = @()
            try {
                Initialize-TC5LocalInput
                $mice = @([TC5LocalCoop.Device]::Scan() | Where-Object IsMouse)
            } catch { $rawStatus.Text = 'Could not list devices. Check the input helper and refresh.' }
            foreach ($device in $mice) {
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Tag = $device.Path
                $item.Content = $device.Label
                [void]$rawCombo.Items.Add($item)
            }
            if ($rawState.Path -and $rawState.Path -notin @($mice | ForEach-Object Path)) {
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Tag = $rawState.Path
                $item.Content = 'Saved gun (unavailable)'
                [void]$rawCombo.Items.Add($item)
            }
            Set-ComboByTag $rawCombo $rawState.Path
        } finally { $rawState.Updating = $false }
        Update-TriggerButtons
    }

    $rawRefresh.Add_Click({ $rawStatus.Text = ''; Update-RawChoices })
    $rawCombo.Add_SelectionChanged({
        if ($rawState.Updating -or !$rawCombo.SelectedItem) { return }
        $rawState.Path = Get-ComboTag $rawCombo
        $rawState.Trigger = ''
        $rawStatus.Text = ''
        Update-TriggerButtons
        Update-ControlState
    })
    $rawClear.Add_Click({
        $rawState.Trigger = ''
        $rawStatus.Text = 'Using the normal Fire binding.'
        Update-TriggerButtons
    })

    function Update-TriggerButtons {
        $rawCombo.IsEnabled = $rawRefresh.IsEnabled = !$localEditor.Picker
        $rawPair.IsEnabled = $rawState.Path -and !$localEditor.Picker
        $rawPair.Content = if ($rawState.Trigger) { 'Re-pair trigger' } else { 'Pair trigger' }
        $rawClear.IsEnabled = $rawState.Trigger -and !$localEditor.Picker
        $paired = $localEditor.Key -and $localEditor.Players[$localEditor.Key].TriggerToken
        $pairTrigger.Content = if ($paired) { 'Re-pair trigger' } else { 'Pair trigger' }
        foreach ($side in 'Left','Right') {
            $pair = $settingsView.FindName("Pair$side")
            $pair.IsEnabled = !$localEditor.Picker
            $pair.Content = if ($localEditor.Key -and $localEditor.Players[$localEditor.Key][$pair.Tag]) { "Re-pair $side" } else { "Pair $side pedal" }
        }
        $settingsView.FindName('ClearPedals').IsEnabled = !$localEditor.Picker
        $pairTrigger.IsEnabled = !$localEditor.Picker
        $clearTrigger.IsEnabled = $paired -and !$localEditor.Picker
    }
    $settingsView.FindName('ClearPedals').Add_Click({
        $localEditor.Players[$localEditor.Key].LeftPedalToken = ''
        $localEditor.Players[$localEditor.Key].RightPedalToken = ''
        Update-TriggerButtons
        $deviceStatus.Text = 'Using the normal pedal bindings.'
    })
    $pairTrigger.Tag = 'TriggerToken'
    $pairAction = {
        param($sender, $eventArgs)
        $localEditor.PairTarget = [string]$sender.Tag
        try {
            Stop-BindingCapture
            $localEditor.Picker = [TC5LocalCoop.DevicePicker]::new($true)
            $localEditor.Started = [DateTime]::UtcNow
            $identifyButton.IsEnabled = $false
            Update-TriggerButtons
            if ($localEditor.PairTarget -eq 'RawTrigger') {
                $rawStatus.Text = 'Pull the trigger now. Mouse buttons and keyboard keys are supported. Esc cancels.'
            } else {
                $deviceStatus.Text = "Press the $($localEditor.Key) button to pair now. Mouse buttons and keyboard keys supported. Esc cancels."
            }
            $pickerTimer.Start()
        } catch { Stop-DevicePicker; Show-TC5Error $_ }
    }
    $rawPair.Tag = 'RawTrigger'
    $rawPair.Add_Click($pairAction)
    $pairTrigger.Add_Click($pairAction)
    $settingsView.FindName('PairLeft').Add_Click($pairAction)
    $settingsView.FindName('PairRight').Add_Click($pairAction)
    $clearTrigger.Add_Click({
        $localEditor.Players[$localEditor.Key].TriggerToken = ''
        Update-TriggerButtons
        $deviceStatus.Text = 'Using the normal Fire binding.'
    })

    function Stop-DevicePicker([string]$Message = '') {
        $pickerTimer.Stop()
        if ($localEditor.Picker) {
            $localEditor.Picker.Dispose()
            $localEditor.Picker = $null
        }
        $identifyButton.IsEnabled = $true
        Update-TriggerButtons
        if ($localEditor.PairTarget -eq 'RawTrigger') { $rawStatus.Text = $Message }
        else { $deviceStatus.Text = $Message }
        $localEditor.PairTarget = ''
    }

    $identifyButton.Add_Click({
        try {
            Stop-BindingCapture
            Refresh-LocalDevices
            $localEditor.Picker = [TC5LocalCoop.DevicePicker]::new()
            $localEditor.Started = [DateTime]::UtcNow
            $identifyButton.IsEnabled = $false
            Update-TriggerButtons
            $deviceStatus.Text = 'Press a button on the mouse, light gun or gamepad for this player. Esc cancels.'
            $pickerTimer.Start()
        } catch { Show-TC5Error $_ }
    })
    $pickerTimer.Add_Tick({
        if (-not $localEditor.Picker) { return }
        $chosen = $localEditor.Picker.ReadSelection()
        if ($chosen -and $localEditor.Picker.TriggerOnly) {
            if ($localEditor.PairTarget -eq 'RawTrigger') {
                $rawState.Trigger = $chosen
                Stop-DevicePicker 'Trigger paired. Save to apply.'
                return
            }
            $other = if ($localEditor.Key -eq 'P1') { 'P2' } else { 'P1' }
            $inUse = foreach ($side in $other,$localEditor.Key) {
                foreach ($field in 'TriggerToken','LeftPedalToken','RightPedalToken') {
                    if (($side -ne $localEditor.Key -or $field -ne $localEditor.PairTarget) -and $localEditor.Players[$side][$field] -eq $chosen) { $true }
                }
            }
            if ($inUse) {
                Stop-DevicePicker "That button is already paired. Use a different device or button."
            } else {
                $localEditor.Players[$localEditor.Key][$localEditor.PairTarget] = $chosen
                Stop-DevicePicker "Button paired with $($localEditor.Key). Save to apply."
            }
        } elseif ($chosen) {
            Refresh-LocalDevices
            Set-LocalDeviceChoices $chosen
            Stop-DevicePicker 'Device selected.'
        } elseif (([DateTime]::UtcNow - $localEditor.Started).TotalSeconds -ge 10) {
            Stop-DevicePicker 'No device detected. Try again or select it from the list.'
        }
    })
    $window.Add_Closed({ Stop-DevicePicker })

    function Set-CapturedBinding([string]$Key) {
        $action = $bindingState.Active
        $held = [Windows.Input.Keyboard]::Modifiers
        $prefix = ''
        if ($held -band [Windows.Input.ModifierKeys]::Control) { $prefix += 'Ctrl+' }
        if ($held -band [Windows.Input.ModifierKeys]::Alt) { $prefix += 'Alt+' }
        if ($held -band [Windows.Input.ModifierKeys]::Shift) { $prefix += 'Shift+' }
        $binding = $prefix + $Key
        if ($Key -eq 'F8') {
            $bindingHint.Text = 'F8 is reserved for the vector crosshair. Try another key.'
            return
        }
        if ($prefix -and $script:TC5Actions[$action].Hold) {
            $bindingHint.Text = 'Use a single key or button for shooting and pedals.'
            return
        }
        if (($held -band [Windows.Input.ModifierKeys]::Windows) -or -not (Test-TC5Binding $action $binding)) {
            $bindingHint.Text = 'That key cannot be assigned. Try another key or button.'
            return
        }
        foreach ($other in $bindingState.Values.Keys) {
            if ($other -ne $action -and $bindingState.Values[$other] -eq $binding) {
                $bindingHint.Text = 'That binding is already in use. Try another key or button.'
                return
            }
        }
        $bindingState.Values[$action] = $binding
        Stop-BindingCapture 'Binding changed. Save to apply it.'
    }

    foreach ($action in $script:TC5Actions.Keys) {
        $button = $settingsView.FindName("Bind$action")
        $bindingButtons[$action] = $button
        $button.Add_Click({
            param($sender, $eventArgs)
            $bindingState.Active = [string]$sender.Tag
            [void]$sender.Focus()
            Update-BindingButtons
            $bindingHint.Text = 'Press a key or click this button with the mouse button to assign. Esc cancels.'
        })
        $button.Add_PreviewMouseDown({
            param($sender, $eventArgs)
            if ($bindingState.Active -eq [string]$sender.Tag) {
                $eventArgs.Handled = $true
                Set-CapturedBinding $mouseKeys[[string]$eventArgs.ChangedButton]
            }
        })
        $button.Add_LostKeyboardFocus({
            param($sender, $eventArgs)
            if ($bindingState.Active -eq [string]$sender.Tag) { Stop-BindingCapture }
        })
    }
    $settingsView.Add_PreviewMouseDown({
        param($sender, $eventArgs)
        if ($localEditor.Picker -and $localEditor.Picker.TriggerOnly) { $eventArgs.Handled = $true }
    })
    $settingsView.Add_PreviewKeyDown({
        param($sender, $eventArgs)
        if ($localEditor.Picker -and $eventArgs.Key -eq 'Escape') {
            $eventArgs.Handled = $true
            Stop-DevicePicker 'Device selection cancelled.'
            return
        }
        if ($localEditor.Picker -and $localEditor.Picker.TriggerOnly) { $eventArgs.Handled = $true; return }
        if (-not $bindingState.Active) {
            $focused = [Windows.Input.Keyboard]::FocusedElement
            if ($eventArgs.Key -eq 'Escape' -and $btnCancel.IsEnabled -and
                -not ($focused -is [Windows.Controls.ComboBox] -and $focused.IsDropDownOpen)) {
                $eventArgs.Handled = $true
                Show-LauncherHome
            }
            return
        }
        $eventArgs.Handled = $true
        if ($eventArgs.IsRepeat) { return }
        $key = if ($eventArgs.Key -eq 'System') { [string]$eventArgs.SystemKey } else { [string]$eventArgs.Key }
        if ($key -eq 'Escape') { Stop-BindingCapture; return }
        if ($key -match '^(Left|Right)(Shift|Ctrl|Alt)$|^[LR]Win$') { return }
        switch -Regex ($key) {
            '^D([0-9])$' { $key = $digits[[int]$Matches[1]]; break }
            '^NumPad([0-9])$' { $key = 'NumPad' + $digits[[int]$Matches[1]]; break }
            '^Return$' { $key = 'Enter'; break }
            '^Space$' { $key = 'SpaceBar'; break }
            '^Back$' { $key = 'BackSpace'; break }
            '^Prior$' { $key = 'PageUp'; break }
            '^Next$' { $key = 'PageDown'; break }
        }
        Set-CapturedBinding $key
    })
    $settingsView.FindName('BtnResetBindings').Add_Click({
        if ($localEditor.Key) { $bindingState.Values = (Get-TC5LocalDefaults $localEditor.Key).Bindings }
        elseif ((Get-ComboTag $cmbAimMode) -eq 'Keyboard') {
            $settings.KeyboardBindings = Get-TC5KeyboardBindings
            $bindingState.Values = $settings.KeyboardBindings
            for ($i=0; $i -lt 4; $i++) { $soloBoxes[$i].SelectedItem = @('W','A','S','D')[$i] }
        } else {
            $bindingState.Solo = Get-TC5DefaultBindings
            $bindingState.Values = $bindingState.Solo
        }
        Stop-BindingCapture 'Default bindings restored. Save to apply them.'
    })
    $cmbLocalPlayer.SelectedIndex = 0
    $cmbLocalPlayer.Add_SelectionChanged({
        if ((Get-ComboTag $cmbGameMode) -eq 'LocalCoop') { Show-LocalPlayer (Get-ComboTag $cmbLocalPlayer) }
    })
    $cmbLocalDevice.Add_SelectionChanged({
        if ($localEditor.Key -and -not $localEditor.Updating) { Update-GamepadPanel }
    })
    $settingsView.FindName('BtnRefreshDevices').Add_Click({
        try {
            Stop-DevicePicker
            Store-LocalControls
            Refresh-LocalDevices
            Set-LocalDeviceChoices $localEditor.Players[$localEditor.Key].DevicePath
        } catch { Show-TC5Error $_ }
    })
    Update-BindingButtons

    function Update-DisplayStatus {
        $first = Get-ComboTag $displayP1
        $second = Get-ComboTag $displayP2
        $displayStatus.Foreground = '#FF8869'
        if ($displayList.Connected.Count -lt 2) {
            $displayStatus.Text = 'Connect two displays and choose Extend in Windows (Win + P), then refresh displays.'
        } elseif ($first -notin $displayList.Connected -or $second -notin $displayList.Connected) {
            $displayStatus.Text = 'A saved display is unavailable. Choose a connected display for each player.'
        } elseif ($first -eq $second) {
            $displayStatus.Text = 'Choose a different display for each player.'
        } else {
            $displayStatus.Foreground = '#A1A1AA'
            $displayStatus.Text = 'Each game fills its display at the current Windows resolution.'
        }
    }

    function Refresh-LocalDisplays {
        Initialize-TC5LocalInput
        $displays = @([TC5LocalCoop.Desktop]::GetDisplays())
        $displayList.Connected = @($displays | ForEach-Object Id)
        foreach ($combo in $displayP1, $displayP2) {
            $selected = Get-ComboTag $combo
            if (-not $selected) {
                $selected = if ($combo -eq $displayP1) { $settings.LocalDisplayP1 } else { $settings.LocalDisplayP2 }
            }
            $combo.Items.Clear()
            foreach ($display in $displays) {
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Content = $display.Label
                $item.Tag = $display.Id
                [void]$combo.Items.Add($item)
            }
            if ($selected -and $selected -notin $displayList.Connected) {
                $item = [Windows.Controls.ComboBoxItem]::new()
                $item.Content = 'Saved display (disconnected)'
                $item.Tag = $selected
                [void]$combo.Items.Add($item)
            }
            if ($selected) { Set-ComboByTag $combo $selected }
            elseif ($combo -eq $displayP1) { $combo.SelectedIndex = 0 }
            else {
                $combo.SelectedItem = $combo.Items | Where-Object { $_.Tag -ne (Get-ComboTag $displayP1) } | Select-Object -First 1
            }
        }
        Update-DisplayStatus
    }

    $backgroundStatus = $settingsView.FindName('BackgroundStatus')
    $removeBackground = $settingsView.FindName('BtnRemoveBackground')
    function Update-BackgroundStatus {
        $path = $settings.LocalBackground
        $removeBackground.IsEnabled = [bool]$path
        $backgroundStatus.Text = if (-not $path) { 'Black (default)' }
            elseif ($path -match '^[A-Za-z]:[\\/].+\.(png|jpe?g|bmp)$' -and [IO.File]::Exists($path)) { [IO.Path]::GetFileName($path) }
            else { 'Image unavailable' }
    }
    $settingsView.FindName('BtnBackground').Add_Click({
        $dialog = [Microsoft.Win32.OpenFileDialog]::new()
        $dialog.Title = 'Choose a split-screen background'
        $dialog.Filter = 'Images (*.png, *.jpg, *.jpeg, *.bmp)|*.png;*.jpg;*.jpeg;*.bmp'
        if ($dialog.ShowDialog($window)) {
            if ($dialog.FileName -notmatch '^[A-Za-z]:[\\/].+\.(png|jpe?g|bmp)$') {
                $backgroundStatus.Text = 'Choose a local PNG, JPEG or BMP'
                return
            }
            $settings.LocalBackground = $dialog.FileName
            Update-BackgroundStatus
        }
    })
    $removeBackground.Add_Click({
        $settings.LocalBackground = ''
        Update-BackgroundStatus
    })
    Update-BackgroundStatus

    function Update-LocalLayout {
        $fit = (Get-ComboTag $cmbLocalLayout) -eq 'FullscreenFit'
        $settingsView.FindName('LocalBackgroundPanel').Visibility = if ($fit) { 'Visible' } else { 'Collapsed' }
        $separate = (Get-ComboTag $cmbLocalLayout) -eq 'SeparateDisplays'
        $settingsView.FindName('LocalDisplaysPanel').Visibility = if ($separate) { 'Visible' } else { 'Collapsed' }
        if ($separate) { Refresh-LocalDisplays }
    }

    $displayList = @{ Connected = @() }
    $displayP1.Add_SelectionChanged({ Update-DisplayStatus })
    $displayP2.Add_SelectionChanged({ Update-DisplayStatus })
    $settingsView.FindName('BtnRefreshDisplays').Add_Click({ Refresh-LocalDisplays })
    $cmbLocalLayout.Add_SelectionChanged({ Update-LocalLayout })
    Update-LocalLayout

    function Collect-Settings {
        Store-LocalControls
        if ((Get-ComboTag $cmbLocalLayout) -eq 'SeparateDisplays') {
            $settings.LocalDisplayP1 = Get-ComboTag $displayP1
            $settings.LocalDisplayP2 = Get-ComboTag $displayP2
        }
        return [ordered]@{
            Resolution       = Get-ComboTag $cmbRes
            Fullscreen       = [bool]$chkFullscreen.IsChecked
            FrameCap         = [int](Get-ComboTag $cmbFrameCap)
            VSync            = [bool]$chkVSync.IsChecked
            LowLatency       = [bool]$chkLowLatency.IsChecked
            Anisotropy       = [int](Get-ComboTag $cmbAF)
            Antialiasing     = Get-ComboTag $cmbAA
            KeyboardDirections = @($soloBoxes | ForEach-Object { $_.SelectedItem })
            KeyboardBindings = $settings.KeyboardBindings
            Bindings         = $bindingState.Solo
            ShadowQuality    = Get-ComboTag $cmbShadows
            DetailLevel      = Get-ComboTag $cmbDetail
            RenderScale      = [int](Get-ComboTag $cmbRenderScale)
            RenderHeight     = [int](Get-ComboTag $cmbRenderHeight)
            AmbientOcclusion = [bool]$chkAO.IsChecked
            Bloom            = [bool]$chkBloom.IsChecked
            ProtectWide      = [bool]$settingsView.FindName('ProtectWide').IsChecked
            CutsceneCompatibility = [bool]$movieSafe.IsChecked
            DepthOfField     = if ($movieSafe.IsChecked) { [bool]$chkDoF.Tag } else { [bool]$chkDoF.IsChecked }
            MotionBlur       = [bool]$chkMotionBlur.IsChecked
            AimMode           = Get-ComboTag $cmbAimMode
            RawAimPath        = $rawState.Path
            RawTrigger        = $rawState.Trigger
            RawWindow         = [bool]$rawWindow.IsChecked
            Gamepad           = $settings.Gamepad
            MouseSensitivity  = [int]$mouseSensitivity.Value
            SindenBorder     = [bool]$chkSinden.IsChecked
            SindenWidth      = [int](Get-ComboTag $cmbSindenWidth)
            SindenContrast   = [bool]$chkSindenContrast.IsChecked
            HideAim          = [bool]$chkHideAim.IsChecked
            CrosshairMode    = Get-ComboTag $cmbCrosshairMode
            CrosshairStyle   = Get-ComboTag $cmbCrosshairStyle
            CrosshairSize    = Get-ComboTag $cmbCrosshairSize
            PlayerSide       = [int](Get-ComboTag $cmbPlayerSide)
            GameMode         = Get-ComboTag $cmbGameMode
            LocalLayout      = Get-ComboTag $cmbLocalLayout
            LocalBackground  = $settings.LocalBackground
            LocalBezel       = [bool]$settingsView.FindName('LocalBezel').IsChecked
            LocalAudioP1     = Get-ComboTag ($settingsView.FindName('AudioP1'))
            LocalAudioP2     = Get-ComboTag ($settingsView.FindName('AudioP2'))
            LocalDisplayP1   = $settings.LocalDisplayP1
            LocalDisplayP2   = $settings.LocalDisplayP2
            CoopHostAddress  = $coopHostAddress.Text.Trim()
            LocalPlayers     = $localEditor.Players
            Difficulty       = Get-ComboTag $cmbDifficulty
            HardMode         = [bool]$chkHardMode.IsChecked
            AttractVolume    = [int]$attractVolume.Value
            GameVolume       = [int]$gameVolume.Value
            PracticeAmmo     = [bool]$settingsView.FindName('PracticeAmmo').IsChecked
            PracticeLife     = [bool]$settingsView.FindName('PracticeLife').IsChecked
            PracticeFull     = [bool]$settingsView.FindName('PracticeFull').IsChecked
            CrtStretch       = [bool]$settingsView.FindName('CrtStretch').IsChecked
            CoopSafeVideo    = [bool]$settingsView.FindName('CoopSafeVideo').IsChecked
            RedSpeed         = [int](Get-ComboTag ($settingsView.FindName('RedSpeed')))
            FreePlay         = [bool]$chkFreePlay.IsChecked
            RecoilOutput     = [bool]$chkRecoilOutput.IsChecked
            AmmoOnlyRecoil   = [bool]$settingsView.FindName('AmmoOnlyRecoil').IsChecked
            DirectStart      = [bool]$chkDirectStart.IsChecked
            PauseKey         = Get-ComboTag $pauseKeyChoice
            PauseButton      = Get-ComboTag $pauseButtonChoice
            TextLanguage     = Get-ComboTag $cmbTextLanguage
            VoiceLanguage    = Get-ComboTag $cmbVoiceLanguage
        }
    }

    if ($pauseEditor) {
        $btnPlay.Content = 'Save & Restart'
        $status.Text = 'Settings apply on the next launch.'
    }
    $btnSave.IsDefault = $StartMode -eq 'Settings' -or [bool]$pauseEditor
    $btnPlay.IsDefault = $StartMode -ne 'Settings'
    $btnCancel.Add_Click({ Show-LauncherHome })

    function Update-ControlState {
        $cmbCrosshairMode.IsEnabled = -not $chkHideAim.IsChecked
        $vectorEnabled = $cmbCrosshairMode.IsEnabled -and (Get-ComboTag $cmbCrosshairMode) -eq 'HD4K'
        $cmbCrosshairStyle.IsEnabled = $vectorEnabled
        $cmbCrosshairSize.IsEnabled = $vectorEnabled
        $aimMode = Get-ComboTag $cmbAimMode
        $rawDevice = $aimMode -in 'RawDevice','LegacyRaw'
        $gameMode = Get-ComboTag $cmbGameMode
        $localMode = $gameMode -eq 'LocalCoop'
        Update-RenderControls
        $settingsView.FindName('ProtectWide').IsEnabled = !$localMode -and $chkFullscreen.IsChecked
        $cmbRes.IsEnabled = -not $localMode -and -not $chkFullscreen.IsChecked
        $settingsView.FindName('CrtStretch').IsEnabled = !$localMode -and $chkFullscreen.IsChecked -and $aimMode -in 'RawDevice','Gamepad','Keyboard'
        foreach ($opt in 'PracticeAmmo','PracticeLife','PracticeFull','RedSpeed') {
            $settingsView.FindName($opt).IsEnabled = $gameMode -in 'Solo','LocalCoop'
        }
        $chkFullscreen.IsEnabled = -not $localMode
        $settingsView.FindName('FullscreenHint').Text = if ($localMode) {
            'Choose the local co-op layout and displays under Game & System.'
        } elseif ($chkFullscreen.IsChecked) {
            'Window resolution is saved for windowed mode. Use the render limit above in fullscreen.'
        } else { 'Windowed mode uses the selected resolution.' }
        $settingsView.FindName('SoloAimPanel').Visibility = if ($localMode) { 'Collapsed' } else { 'Visible' }
        $settingsView.FindName('LocalAimPanel').Visibility = if ($localMode) { 'Visible' } else { 'Collapsed' }
        $settingsView.FindName('LocalLayoutPanel').Visibility = if ($localMode) { 'Visible' } else { 'Collapsed' }
        $native = !$localMode -and $aimMode -eq 'RawDevice'
        if (!$native -and $localEditor.PairTarget -eq 'RawTrigger') { Stop-DevicePicker }
        $settingsView.FindName('RawAimPanel').Visibility = if ($native) { 'Visible' } else { 'Collapsed' }
        if ($native -and !$rawCombo.Items.Count) { Update-RawChoices }
        # The external configuration tool requires an idle game session.
        $external = !$localMode -and $rawDevice -and (!$native -or !$rawState.Path)
        $btnAimDevice.IsEnabled = $external -and !$pauseEditor
        $aimHint = $settingsView.FindName('AimSetupHint')
        $aimHint.Visibility = 'Collapsed'
        if ($external -and !$pauseEditor) {
            $missing = @(Get-TC5MissingAimFiles)
            if ($missing.Count) {
                $aimHint.Text = "Missing or empty in Input: $($missing -join ', '). Rerun Setup in your game folder to restore the helper."
                $aimHint.Visibility = 'Visible'
            }
        }
        $btnAimDevice.Visibility = if ($btnAimDevice.IsEnabled) { 'Visible' } else { 'Collapsed' }
        $settingsView.FindName('SoloKeys').Visibility = if ($aimMode -eq 'Keyboard') { 'Visible' } else { 'Collapsed' }
        $mouseSensitivityPanel.Visibility = if ($aimMode -in 'Cursor','Keyboard') { 'Visible' } else { 'Collapsed' }
        $rawHint = $settingsView.FindName('RawTriggerHint')
        $rawHint.Text = if (!$native) { 'Configure the legacy helper from the launcher with the game closed.' }
            elseif (!$rawState.Path) { 'Select your gun above to pair its trigger directly. Automatic uses the existing P1 configuration.' }
            else { 'Use the Fire binding or pair a trigger from a separate mouse or keyboard interface.' }
        $rawHint.Visibility = if ($rawDevice -and -not $localMode) { 'Visible' } else { 'Collapsed' }
        $coopHostPanel.Visibility = if ($gameMode -eq 'LanJoin') { 'Visible' } else { 'Collapsed' }
        $playerSidePanel.Visibility = if ($gameMode -eq 'Solo') { 'Visible' } else { 'Collapsed' }
        if ($localMode -and -not $localEditor.Key) {
            Refresh-LocalDevices
            Show-LocalPlayer (Get-ComboTag $cmbLocalPlayer)
        } elseif (-not $localMode -and $localEditor.Key) { Show-LocalPlayer '' }
        if (!$localMode) {
            $bindingState.Values = if ($aimMode -eq 'Keyboard') { $settings.KeyboardBindings } else { $bindingState.Solo }
            Update-BindingButtons
        }
        Update-GamepadPanel
    }
    function Update-RenderControls {
        $safe = (Get-ComboTag $cmbGameMode) -eq 'LocalCoop' -and $settingsView.FindName('CoopSafeVideo').IsChecked
        $settingsView.FindName('ScaleHint').Text = if ($safe) {
            'Local Compatibility video sets its own resolution.'
        } elseif ((Get-ComboTag $cmbRenderHeight) -ne '0') {
            'Percentage controls are available when the limit is off.'
        } else { '3D Render Scale:' }
        $cmbRenderHeight.IsEnabled = !$safe
        $cmbRenderScale.IsEnabled = !$safe -and (Get-ComboTag $cmbRenderHeight) -eq '0'
        $cmbRenderScale.Opacity = if ($cmbRenderScale.IsEnabled) { 1.0 } else { 0.45 }
    }
    $cmbRenderHeight.Add_SelectionChanged({ Update-RenderControls })
    $settingsView.FindName('CoopSafeVideo').Add_Checked({ Update-RenderControls })
    $settingsView.FindName('CoopSafeVideo').Add_Unchecked({ Update-RenderControls })
    $settingsView.FindName('MiniPcPreset').Add_Click({
        Set-ComboByTag $cmbRenderHeight '720'
        Set-ComboByTag $cmbRenderScale '100'
        Set-ComboByTag $cmbFrameCap '60'
        Set-ComboByTag $cmbAF '2'
        Set-ComboByTag $cmbAA 'Off'
        Set-ComboByTag $cmbShadows 'Off'
        Set-ComboByTag $cmbDetail 'Low'
        $movieSafe.IsChecked = $true
        foreach ($effect in $chkAO,$chkBloom,$chkMotionBlur,$chkLowLatency) { $effect.IsChecked = $false }
        Update-RenderControls
    })
    $chkFullscreen.Add_Checked({ Update-ControlState })
    $chkFullscreen.Add_Unchecked({ Update-ControlState })
    $cmbAimMode.Add_SelectionChanged({ Update-ControlState })
    $chkHideAim.Add_Click({ Update-ControlState })
    $cmbCrosshairMode.Add_SelectionChanged({ Update-ControlState })
    $cmbGameMode.Add_SelectionChanged({
        try { Update-ControlState }
        catch { Show-TC5Error $_ }
    })
    Update-ControlState

    $btnAimDevice.Add_Click({
        try {
            Assert-TC5NotRunning
            $inputDir = Join-Path $PSScriptRoot 'Input'
            $missing = @(Get-TC5MissingAimFiles)
            if ($missing.Count) {
                throw "Cannot configure the aim device. Missing or empty in Input: $($missing -join ', ').`r`nRun Time-Crisis-5-Launcher-Setup.exe again in this game folder to rebuild the input helper."
            }
            $inputConfig = [IO.FileInfo]::new((Join-Path $inputDir 'config.ini'))
            if ($inputConfig.Exists -and $inputConfig.IsReadOnly) { $inputConfig.IsReadOnly = $false }
            Start-Process -FilePath (Join-Path $inputDir 'DemulShooter_GUI.exe') -WorkingDirectory $inputDir | Out-Null
        } catch { Show-TC5Error $_ }
    })

    $btnSave.Add_Click({
        try {
            Save-TC5Settings (Collect-Settings) -Deferred:([bool]$pauseEditor)
            $status.Text = if ($pauseEditor) { 'Saved for the next launch.' } else { 'Settings saved.' }
        } catch { Show-TC5Error $_ }
    })

    $btnPlay.Add_Click({
        try {
            $launchSettings = Collect-Settings
            Save-TC5Settings $launchSettings -Deferred:([bool]$pauseEditor)
            if ($pauseEditor) {
                $pauseEditor.Result = 'Restart'
                $window.Close()
                return
            }
            Stop-RecoilTest
            $status.Text = 'Starting Time Crisis 5…'
            $btnPlay.IsEnabled = $false
            $btnSave.IsEnabled = $false
            $btnCancel.IsEnabled = $false
            Stop-DevicePicker
            Stop-BindingCapture
            # Keep the launcher active until the game can receive focus.
            [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
                if (-not $settingsView.IsVisible) { return }
                try { Start-TC5Game (Get-TC5Settings) $window }
                catch {
                    $status.Text = 'The game could not start.'
                    Show-TC5Error $_
                } finally {
                    if ($window.IsVisible) {
                        $btnPlay.IsEnabled = $true
                        $btnSave.IsEnabled = $true
                        $btnCancel.IsEnabled = $true
                    }
                }
            })
        } catch { Show-TC5Error $_ }
    })

}

function Show-TC5Home {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    [xml]$xaml = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'tc5-home.xaml') -Raw -Encoding UTF8
    $reader = [Xml.XmlNodeReader]::new($xaml)
    try { $window = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }
    # Keep launcher geometry independent of the game's display mode.
    $desk = [Windows.SystemParameters]::WorkArea
    $fit = [Math]::Min(1.0, [Math]::Min(($desk.Width - 48) / 1080, ($desk.Height - 84) / 694))
    $window.WindowStyle = 'SingleBorderWindow'
    $window.WindowState = 'Normal'
    $window.ResizeMode = 'CanMinimize'
    $window.Topmost = $false
    $window.MinWidth = $window.MinHeight = 0
    $window.ClearValue([Windows.Window]::LeftProperty)
    $window.ClearValue([Windows.Window]::TopProperty)
    $window.WindowStartupLocation = 'CenterScreen'
    $window.Content.Width = [Math]::Floor(1080 * $fit)
    $window.Content.Height = [Math]::Floor(694 * $fit)
    $window.SizeToContent = 'WidthAndHeight'
    $window.Background = '#0E0F1D'
    # Native Windows caption and system menu, including when artwork is hidden.
    try {
        if(!('LauncherUI.ArcadeCaption' -as [type])){
            Add-Type -Name ArcadeCaption -Namespace LauncherUI -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("dwmapi.dll")]
public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int bytes);
'@
        }
        $window.Add_SourceInitialized({
            param($sender,$eventArgs)
            $handle=[Windows.Interop.WindowInteropHelper]::new($sender).Handle
            $dark=1
            [void][LauncherUI.ArcadeCaption]::DwmSetWindowAttribute($handle,20,[ref]$dark,4)
        })
    } catch { Write-Verbose $_.Exception.Message }
    $photo = Join-Path $PSScriptRoot 'skyline.png'
    if ([IO.File]::Exists($photo)) {
        $image = [Windows.Media.Imaging.BitmapImage]::new()
        $image.BeginInit()
        $image.UriSource = [uri]$photo
        $image.CacheOption = 'OnLoad'
        $image.EndInit()
        $image.Freeze()
        $window.FindName('BackgroundShot').Source = $image
    }
    # The optional launcher override is independent of the installed resources.
    $shot=$window.FindName('BackgroundShot')
    $dir=if($env:SVEA_ARTWORK){$env:SVEA_ARTWORK}else{Join-Path $env:LOCALAPPDATA 'Sveakungen Arcade\Artwork\tc5'}
    $backdrop=$window.FindName('Backdrop')
    if(!$backdrop){$backdrop=[Windows.Controls.Border]::new()}
    $pictures=[Collections.Generic.List[Windows.Controls.Image]]::new()
    $original=$shot.Source
    $oldBrush=if($backdrop){$backdrop.Background}
    if($env:SVEA_HIDE_DEFAULTS -eq '1'){$original=$null;$oldBrush=$null}
    $reload={
        $override=$null
        $shot.Source=$original
        if($backdrop){$backdrop.Background=$oldBrush}
        foreach($key in @('launcher','settings')){
            $custom=Join-Path $dir ($key+'.png')
            if(![IO.File]::Exists($custom)){continue}
            try {
                $bmp=[Windows.Media.Imaging.BitmapImage]::new()
                $bmp.BeginInit()
                $bmp.CreateOptions='IgnoreImageCache'
                $bmp.CacheOption='OnLoad'
                $bmp.UriSource=[Uri]::new($custom)
                $bmp.EndInit()
                $bmp.Freeze()
                if($key -eq 'launcher'){$shot.Source=$bmp}
                elseif($backdrop){
                    $fill=[Windows.Media.ImageBrush]::new($bmp)
                    $fill.Stretch='UniformToFill'
                    $backdrop.Background=$fill
                    $override=$bmp
                }
            }catch{Write-Verbose $_.Exception.Message}
        }
        foreach($picture in $pictures){$picture.Source=if($override){$override}else{$shot.Source}}
    }.GetNewClosure()
    & $reload
    $artButton=[Windows.Controls.Button]::new()
    $artButton.Content='Artwork'
    $artButton.HorizontalAlignment='Right'
    $artButton.VerticalAlignment='Top'
    $artButton.Margin='0,14,16,0'
    $artButton.Width=112
    $artButton.Height=38
    $artButton.Background='#ED151822'
    $artButton.Foreground='White'
    $artButton.BorderBrush='#687180'
    $artButton.FontSize=15
    $artMenu=[Windows.Controls.ContextMenu]::new()
    $artMenu.PlacementTarget=$artButton
    $artMenu.Placement='Bottom'
    $artKeys=@('launcher')
    if($backdrop){$artKeys+='settings'}
    foreach($slot in $artKeys){
        foreach($remove in @($false,$true)){
            $item=[Windows.Controls.MenuItem]::new()
            $item.Header=if($remove){"Reset $slot image"}else{"Choose $slot image..."}
            $item.Add_Click({
                try{
                    $dest=Join-Path $dir ($slot+'.png')
                    if($remove){
                        if([IO.File]::Exists($dest)){[IO.File]::Delete($dest)}
                    }else{
                        $picker=[Microsoft.Win32.OpenFileDialog]::new()
                        $picker.Filter='Pictures|*.png;*.jpg;*.jpeg;*.bmp'
                        if(!$picker.ShowDialog($window)){return}
                        $photo=[Windows.Media.Imaging.BitmapImage]::new()
                        $photo.BeginInit()
                        $photo.CacheOption='OnLoad'
                        $photo.CreateOptions='IgnoreImageCache'
                        $photo.UriSource=[Uri]::new($picker.FileName)
                        $photo.EndInit()
                        $encoder=[Windows.Media.Imaging.PngBitmapEncoder]::new()
                        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($photo))
                        [void][IO.Directory]::CreateDirectory($dir)
                        $temp=$dest+'.'+[guid]::NewGuid().ToString('N')
                        try{
                            $fs=[IO.File]::Create($temp)
                            try{$encoder.Save($fs)}finally{$fs.Dispose()}
                            if([IO.File]::Exists($dest)){[IO.File]::Replace($temp,$dest,$temp+'.bak');[IO.File]::Delete($temp+'.bak')}
                            else{[IO.File]::Move($temp,$dest)}
                        }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
                    }
                    & $reload
                }catch{[void][Windows.MessageBox]::Show($_.Exception.Message,'Artwork')}
            }.GetNewClosure())
            [void]$artMenu.Items.Add($item)
        }
    }
    $artButton.ContextMenu=$artMenu
    $artButton.Add_Click({
        $artMenu.IsOpen=$true
    }.GetNewClosure())
    $resetArt=[Windows.Controls.Button]::new()
    $resetArt.Content='Reset art'
    $resetArt.Add_Click({
        $artMenu.Items[1].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.MenuItem]::ClickEvent))
    }.GetNewClosure())
    $row=$window.FindName('ArtActions')
    foreach($choice in $artButton,$resetArt){
        $choice.Style=$window.FindResource('Action')
        $choice.Width=132
        $choice.Height=32
        $choice.Margin='0,0,10,0'
        $choice.FontSize=14
        $choice.Foreground='#DED5FA'
        $choice.Background='#201F36'
        $choice.BorderBrush='#494463'
        [void]$row.Children.Add($choice)
    }

    $homeContent = $window.FindName('HomeContent')
    $settingsHost = $window.FindName('SettingsHost')
    $play = $window.FindName('HomePlay')
    $options = $window.FindName('HomeSettings')
    $window.FindName('CoffeeLink').Add_Click({
        try {
            $link = [Diagnostics.ProcessStartInfo]::new('https://ko-fi.com/sveakungen')
            $link.UseShellExecute = $true
            [void][Diagnostics.Process]::Start($link)
        } catch { [void][Windows.MessageBox]::Show('Could not open Ko-fi in your browser.', 'Ko-fi') }
    })
    $quit = $window.FindName('HomeQuit')
    $mode = $window.FindName('HomeMode')
    $homeStatus = $window.FindName('HomeStatus')
    $update = $window.FindName('HomeUpdate')
    $update.ToolTip = "Installed version: v$script:TC5Version"
    $localButton = $window.FindName('HomeLocal')
    $lanButton = $window.FindName('HomeLan')
    $gameButton = $window.FindName('HomeGame')
    $helpButton = $window.FindName('HomeHelp')
    $controlsButton = $window.FindName('HomeControls')
    $actions = @($play, $localButton, $lanButton, $gameButton, $options, $controlsButton, $helpButton, $update, $quit)
    $check = @{ Worker=$null; Pending=$null; Downloading=$false }
    $poll = [Windows.Threading.DispatcherTimer]::new()
    $poll.Interval = [TimeSpan]::FromMilliseconds(150)
    $update.Add_Click({
        if ($check.Worker) { return }
        $check.Status = if ($settingsHost.IsVisible) { $status } else { $homeStatus }
        $check.Downloading = $false
        $check.Status.Text = 'Checking for updates...'
        $check.Worker = [PowerShell]::Create()
        [void]$check.Worker.AddScript('param($file) . $file; Get-TC5Update').AddArgument((Join-Path $PSScriptRoot 'tc5-update.ps1'))
        $check.Pending = $check.Worker.BeginInvoke()
        $btnPlay.IsEnabled = $btnSave.IsEnabled = $btnCancel.IsEnabled = $settingsUpdate.IsEnabled = $false
        $play.IsEnabled = $options.IsEnabled = $update.IsEnabled = $false
        $poll.Start()
    })
    $poll.Add_Tick({
        if (!$check.Pending.IsCompleted) { return }
        $poll.Stop()
        $download = $null
        try {
            $result = $check.Worker.EndInvoke($check.Pending)
            if ($check.Worker.HadErrors) { throw $check.Worker.Streams.Error[0] }
            if (!$result.Count) { $check.Status.Text = "v$script:TC5Version is up to date."; return }
            if (!$check.Downloading) {
                $info = $result[0]
                $size = '{0:N1}' -f ($info.Size / 1MB)
                $prompt = "Download and install v$($info.Version) ($size MB) from GitHub? Setup builds the input helper from verified source and restarts the launcher. Saved settings are kept. Unsaved changes will be lost."
                if ([Windows.MessageBox]::Show($window,$prompt,'Time Crisis 5 update','YesNo','Question','No') -ne 'Yes') {
                    $check.Status.Text = 'Update cancelled.'
                    return
                }
                $check.Status.Text = 'Downloading and verifying the installer...'
                $check.Worker.Commands.Clear()
                [void]$check.Worker.AddScript('param($file,$info) . $file; Receive-TC5Update $info').AddArgument((Join-Path $PSScriptRoot 'tc5-update.ps1')).AddArgument($info)
                $check.Pending = $check.Worker.BeginInvoke()
                $check.Downloading = $true
                $poll.Start()
                return
            }
            $download = Write-TC5Package $result[0]
            $scriptFile = Join-Path $PSScriptRoot 'tc5-update.ps1'
            $argsLine = '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -STA -File "{0}" -WaitFor {1} -Package "{2}" -Digest {3}' -f $scriptFile,$PID,$download.Path,$download.Hash
            Start-Process -FilePath "$PSHOME\powershell.exe" -WindowStyle Hidden -ArgumentList $argsLine -ErrorAction Stop
            $download = $null
            $window.Close()
        } catch {
            $check.Status.Text = if ($check.Downloading) { 'Update failed. Check the release and try again.' } else { 'Update check failed. Please retry.' }
        } finally {
            if (!$poll.IsEnabled) {
                $check.Worker.Dispose()
                $check.Worker = $null
                $btnPlay.IsEnabled = $btnSave.IsEnabled = $btnCancel.IsEnabled = $settingsUpdate.IsEnabled = $true
                $play.IsEnabled = $options.IsEnabled = $update.IsEnabled = $true
                if ($download) { [IO.File]::Delete($download.Path) }
            }
        }
    })
    $window.Add_Closed({
        $poll.Stop()
        if ($check.Worker -and !$check.Pending.IsCompleted) { $check.Worker.Stop() }
    })

    function Update-HomeMode {
        $saved = Get-TC5Settings
        $label = switch ($saved.GameMode) {
            LocalCoop { 'Local co-op' }
            LanHost { 'LAN co-op - Host' }
            LanJoin { 'LAN co-op - Join' }
            default { if ($saved.PlayerSide -eq 1) { "Solo - Luke O’Neil" } else { 'Solo - Marc Godart' } }
        }
        $difficulty = if ($saved.HardMode) { 'Ultimate' } elseif ($saved.Difficulty -eq 'VeryHard') { 'Very Hard' }
                      elseif ($saved.Difficulty -eq 'VeryEasy') { 'Very Easy' } else { $saved.Difficulty }
        $mode.Text = $label
        $network = $saved.GameMode -in 'LanHost','LanJoin'
        $window.FindName('HomeType').Text = if ($network) { 'NETWORK PLAY' } else { 'LOCAL PLAY' }
        $display = if ($saved.GameMode -eq 'LocalCoop') { 'Local co-op' }
                   elseif ($saved.Fullscreen) {
                       try { (Resolve-TC5DisplaySettings $saved).Resolution } catch { 'Fullscreen' }
                   }
                   else { $saved.Resolution }
        $window.FindName('HomeDisplay').Text = "$display     /     $difficulty     /     $($saved.AimMode)"
        $window.FindName('PauseLabel').Text = if ($saved.PauseKey -eq 'Escape') { 'Esc' } else { $saved.PauseKey }
        $localButton.Content = if ($saved.GameMode -eq 'Solo') { 'Two players' } else { 'Solo play' }
        $play.Content = switch ($saved.GameMode) {
            LocalCoop { '▷   Start local co-op' }
            LanHost { '▷   Host LAN game' }
            LanJoin { '▷   Join LAN game' }
            default { '▷   Start solo' }
        }
        $window.FindName('HomeHint').Text = if ($network) { "Check the link settings on both PCs.`nStart the host before joining." }
            elseif ($saved.FreePlay) { "Free Play is on. Press a pedal to start.`nRelease the pedal to reload." }
            else { "Press Shift + T to insert a credit.`nPress a pedal to start." }
    }

    $play.Add_Click({
        $play.IsEnabled = $false
        $options.IsEnabled = $false
        $homeStatus.Text = 'Starting Time Crisis 5…'
        [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
            if (-not $window.IsVisible) { return }
            try { Start-TC5Game (Get-TC5Settings) $window }
            catch { $homeStatus.Text = 'The game could not start.'; Show-TC5Error $_ }
            finally {
                if ($window.IsVisible) {
                    $options.IsEnabled = $true
                    $play.IsEnabled = $true
                    [void]$play.Focus()
                }
            }
        })
    })
    # Keep both views' event handlers alive in the one window's scope.
    . Initialize-TC5SettingsView
    # Reuse the game's live settings controls and navigation.
    $views=@(
        @{Title='Settings'}
    )
    foreach($view in $views){
        $skin=[Windows.Markup.XamlReader]::Parse(@'
<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#0B0C18" TextElement.FontFamily="Segoe UI" TextElement.Foreground="White">
 <Grid.Resources>
  <Style x:Key="Command" TargetType="Button">
   <Setter Property="Background" Value="#292743"/><Setter Property="Foreground" Value="White"/>
   <Setter Property="FontFamily" Value="Segoe UI Semibold"/><Setter Property="FontSize" Value="16"/>
   <Setter Property="Template"><Setter.Value>
    <ControlTemplate TargetType="Button">
     <Border x:Name="Frame" CornerRadius="7" Background="{TemplateBinding Background}" BorderBrush="#41434D" BorderThickness="1" Padding="8,0">
      <Viewbox StretchDirection="DownOnly"><ContentPresenter RecognizesAccessKey="True"/></Viewbox>
     </Border>
     <ControlTemplate.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Frame" Property="BorderBrush" Value="#FFAC83"/></Trigger>
      <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Frame" Property="BorderBrush" Value="#FFAC83"/><Setter TargetName="Frame" Property="BorderThickness" Value="2"/></Trigger>
      <Trigger Property="IsPressed" Value="True"><Setter Property="Opacity" Value=".72"/></Trigger>
      <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger>
     </ControlTemplate.Triggers>
    </ControlTemplate>
   </Setter.Value></Setter>
  </Style>
 </Grid.Resources>
 <Viewbox>
  <Canvas Width="1080" Height="694">
   <Border Width="1080" Height="73" Background="#0E0F1D" BorderBrush="#34324C" BorderThickness="0,0,0,1"/>
   <StackPanel Canvas.Left="31" Canvas.Top="22" Orientation="Horizontal">
    <Path Fill="#F03C2C" Margin="0,0,-6,0" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/>
    <Path Fill="#FF6043" Margin="0,0,-6,0" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/>
    <Path Fill="#FFAC83" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/>
   </StackPanel>
   <TextBlock Canvas.Left="86" Canvas.Top="15" Text="TC5" FontFamily="Segoe UI Black" FontSize="18" Foreground="White"/>
   <TextBlock Canvas.Left="87" Canvas.Top="40" Text="A R C A D E" FontSize="11" Foreground="#FF6043"/>
   <Border Canvas.Left="228" Width="123" Height="73" BorderBrush="#FF6043" BorderThickness="0,0,0,3">
    <TextBlock Text="Settings" VerticalAlignment="Center" HorizontalAlignment="Center" FontFamily="Segoe UI Semibold" FontSize="17" Foreground="#FF6043"/>
   </Border>
   <Button x:Name="PickPicture" Canvas.Left="758" Canvas.Top="16" Width="150" Height="41" Content="Settings art" Style="{StaticResource Command}"/>
   <Button x:Name="ResetPicture" Canvas.Left="919" Canvas.Top="16" Width="129" Height="41" Content="Reset art" Style="{StaticResource Command}"/>
   <StackPanel x:Name="Rail" Canvas.Left="32" Canvas.Top="95" Width="274">
    <Grid Height="145" Background="#20212A" ClipToBounds="True">
     <Image x:Name="Picture" Stretch="UniformToFill"/>
     <Border><Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#00101114" Offset="0.2"/><GradientStop Color="#FA101114" Offset="1"/></LinearGradientBrush></Border.Background></Border>
     <TextBlock Text="Time Crisis 5" Foreground="White" FontFamily="Segoe UI Black" FontSize="18" Margin="13,0,6,14" VerticalAlignment="Bottom"/>
    </Grid>
    <TextBlock Text="ARCADE   /   SETTINGS" Foreground="#FF6043" FontSize="12" FontWeight="SemiBold" Margin="0,20,0,12"/>
    <StackPanel x:Name="Links"/>
    <Viewbox x:Name="Tools" Width="274" MaxHeight="298" StretchDirection="DownOnly" Margin="0,8,0,0"/>
    <TextBlock x:Name="Feedback" TextWrapping="Wrap" Foreground="#CBD1E0" FontSize="14" Margin="0,12,0,0"/>
   </StackPanel>
   <Border x:Name="Card" Canvas.Left="330" Canvas.Top="95" Width="718" Height="511" CornerRadius="12" Background="#191A2B" BorderBrush="#383944" BorderThickness="1" Padding="22,16">
    <DockPanel>
     <TextBlock x:Name="Heading" DockPanel.Dock="Top" FontFamily="Segoe UI Semibold" FontSize="25" Foreground="White" Margin="0,0,0,14"/>
     <Grid x:Name="Body"/>
    </DockPanel>
   </Border>
   <Border x:Name="Divider" Canvas.Left="32" Canvas.Top="622" Width="1016" Height="1" Background="#383944"/>
   <StackPanel x:Name="Commands" Canvas.Left="32" Canvas.Top="637" Orientation="Horizontal"/>
  </Canvas>
 </Viewbox>
</Grid>
'@)
        [void]$pictures.Add($skin.FindName('Picture'))
        $skin.FindName('PickPicture').Add_Click({
            $artMenu.Items[2].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.MenuItem]::ClickEvent))
        }.GetNewClosure())
        $skin.FindName('ResetPicture').Add_Click({
            $artMenu.Items[3].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.MenuItem]::ClickEvent))
        }.GetNewClosure())
        $body=$skin.FindName('Body')
        $card=$skin.FindName('Card')
        $heading=$skin.FindName('Heading')
        $heading.Text=$view.Title
        $heading.Visibility='Collapsed'
        $skin.FindName('Divider').Visibility='Collapsed'
        $card.Visibility='Collapsed'
        $card.Padding='0'
        $settingsView.Background='Transparent'
        $settingsView.Child.Margin='0,0,0,10'
        $settingsTabs.Template=[Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate TargetType="TabControl" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
 <Grid KeyboardNavigation.TabNavigation="Local">
  <StackPanel IsItemsHost="True" Width="274" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="0,190,0,0"/>
  <ContentPresenter x:Name="PART_SelectedContentHost" ContentSource="SelectedContent" Margin="298,0,0,0"/>
 </Grid>
</ControlTemplate>
'@)
        $tabSkin=[Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate TargetType="TabItem" xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
 <Border x:Name="Tab" Height="52" CornerRadius="7" Margin="0,0,0,9" Background="#292743" BorderThickness="1" BorderBrush="#41434D">
  <TextBlock x:Name="Label" Foreground="#FEFDFA" Text="{TemplateBinding Header}" VerticalAlignment="Center" Margin="16,0" FontFamily="Segoe UI Semibold" FontSize="16"/>
 </Border>
 <ControlTemplate.Triggers>
  <Trigger Property="IsSelected" Value="True"><Setter TargetName="Tab" Property="Background" Value="#FF6043"/><Setter TargetName="Label" Property="Foreground" Value="#101114"/></Trigger>
  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Tab" Property="BorderBrush" Value="#FFAC83"/></Trigger>
  <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Tab" Property="BorderBrush" Value="White"/></Trigger>
 </ControlTemplate.Triggers>
</ControlTemplate>
'@)
        foreach($tab in $settingsTabs.Items){$tab.Template=$tabSkin;$tab.Margin='0';$tab.Height=61}
        $settingsView.Width=1016
        $settingsView.Height=575
        [Windows.Controls.Canvas]::SetLeft($settingsView,32)
        [Windows.Controls.Canvas]::SetTop($settingsView,95)
        [void]$card.Parent.Children.Add($settingsView)
        $settingsHost.Content=$skin
    }
    & $reload

    function Show-LauncherSettings {
        $homeContent.Visibility = 'Collapsed'
        $settingsHost.Visibility = 'Visible'
        Set-TC5MenuFocus $settingsTabs.SelectedItem
    }

    function Show-LauncherHome {
        if (-not $btnCancel.IsEnabled) { return }
        Stop-DevicePicker
        Stop-BindingCapture
        Stop-RecoilTest
        Update-HomeMode
        $settingsHost.Visibility = 'Collapsed'
        $homeContent.Visibility = 'Visible'
        Set-TC5MenuFocus $options
    }

    function Open-HomeTab([int]$index, [string]$preset) {
        if (-not $options.IsEnabled) { return }
        Show-LauncherSettings
        $settingsTabs.SelectedIndex = $index
        if ($index -eq 2) {
            if ($preset) { Set-ComboByTag $cmbGameMode $preset }
            $settingsView.UpdateLayout()
            $cmbGameMode.BringIntoView()
            Set-TC5MenuFocus $cmbGameMode
        } else { Set-TC5MenuFocus $settingsTabs.SelectedItem }
    }
    $window.FindName('HomeTab').Add_Click({ [void]$play.Focus() })
    $window.FindName('ModeCard').Add_Click({ Open-HomeTab 2 })
    $gameButton.Add_Click({ Open-HomeTab 2 })
    $localButton.Add_Click({
        if ((Get-TC5Settings).GameMode -eq 'Solo') { Open-HomeTab 2 'LocalCoop' }
        else { Open-HomeTab 2 'Solo' }
    })
    $lanButton.Add_Click({
        $role = if ((Get-TC5Settings).GameMode -eq 'LanJoin') { 'LanJoin' } else { 'LanHost' }
        Open-HomeTab 2 $role
    })
    $controlsButton.Add_Click({ Open-HomeTab 1 })
    $helpButton.Add_Click({
        [void][Windows.MessageBox]::Show($window, "Start uses your saved mode. Choose Game mode for solo, local co-op or LAN, then Save or Save & Play.`n`nHold T or Y to leave cover. Release to reload. Use View controls to change the default bindings.", 'Time Crisis 5  /  Quick guide')
    })
    $options.Add_Click({ Open-HomeTab 0 })
    $quit.Add_Click({ $window.Close() })
    $window.Add_Loaded({
        if ($StartMode -eq 'Settings') { Show-LauncherSettings }
        else { [void]$play.Focus() }
    })

    Initialize-TC5LocalInput
    $nav = New-TC5MenuPadState
    $navTimer = [Windows.Threading.DispatcherTimer]::new()
    $navTimer.Interval = [TimeSpan]::FromMilliseconds(35)
    $navTimer.Add_Tick({
        if (-not $play.IsEnabled -or -not $btnCancel.IsEnabled) { $nav.Armed = $false; return }
        $pressed = Get-TC5MenuPadInput $window $nav
        if (-not $pressed) { return }
        if ($settingsHost.IsVisible) {
            Invoke-TC5SettingsPadInput $pressed $nav
        } else {
            Invoke-TC5MenuPadButtons $pressed $actions
        }
    })
    $window.Add_Closed({ $navTimer.Stop() })
    Update-HomeMode
    $navTimer.Start()
    [void]($window.ShowDialog())
}

try {
    Add-Type -AssemblyName PresentationCore
    if ($StartMode -eq 'Play') { Start-TC5Game }
    elseif ($StartMode -eq 'Menu' -and $env:SVEA_LAUNCH_MODE -ne 'menu' -and ![Windows.Input.Keyboard]::IsKeyDown([Windows.Input.Key]::LeftShift) -and (Get-TC5Settings).DirectStart) { Start-TC5Game }
    else { Show-TC5Home }
} catch {
    Show-TC5Error $_
    exit 1
}
