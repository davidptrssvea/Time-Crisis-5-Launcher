function Assert-TC5PauseBindings($settings) {
    $profiles = if ($settings.GameMode -eq 'LocalCoop') { @($settings.LocalPlayers.P1, $settings.LocalPlayers.P2) }
                elseif ($settings.AimMode -eq 'Gamepad') { @($settings.Gamepad) }
                else { @() }
    foreach ($profile in $profiles) {
        if ($profile.DevicePath -like 'XInput:*') {
            $conflict = Get-TC5PadBindingConflict $profile.GamepadBindings 'Pause' $settings.PauseButton
            if ($conflict) { throw "The pause button is also assigned to $conflict. Choose another button in Game & System or change the action's binding." }
        }
        if ($profile.Bindings -and $settings.PauseKey -in $profile.Bindings.Values) {
            throw 'The pause key is already assigned to a game action.'
        }
    }
    if ($settings.PauseKey -in $settings.Bindings.Values) { throw 'The pause key is already assigned to a game action.' }
}

function New-TC5PauseState($settings, $games, [IntPtr[]]$windows) {
    Initialize-TC5LocalInput
    $devices = if ($settings.GameMode -eq 'LocalCoop') {
        @($settings.LocalPlayers.P1.DevicePath, $settings.LocalPlayers.P2.DevicePath)
    } elseif ($settings.AimMode -eq 'Gamepad') {
        @($settings.Gamepad.DevicePath)
    }
    $slots = @($devices | ForEach-Object { [TC5LocalCoop.Gamepad]::Slot($_) } | Where-Object { $_ -ge 0 })
    if ($slots.Count -eq 0) { $slots = @(0..([TC5LocalCoop.Gamepad]::Slots - 1)) }
    @{
        Games = @($games)
        Windows = $windows
        Pids = @($games | ForEach-Object Id)
        Slots = $slots
        Key = [int]$script:TC5PauseKeys[$settings.PauseKey]
        Button = [int][Enum]::Parse([TC5LocalCoop.PadButton], $settings.PauseButton)
        CanFreeze = $settings.GameMode -in 'Solo','LocalCoop'
        Armed = $false
        Disabled = $false
    }
}

function Test-TC5PausePressed($state) {
    if ([TC5WindowActivation]::GetAsyncKeyState($state.Key) -band 0x8000) { return $true }
    foreach ($slot in $state.Slots) {
        if ([int][TC5LocalCoop.Gamepad]::ReadButtons($slot) -band $state.Button) { return $true }
    }
    return $false
}

function Set-TC5GamePause($state, [bool]$paused) {
    $confirmed = $true
    foreach ($target in $state.Windows) {
        $applied = [TC5WindowActivation]::SetSimulationPause($target, $paused)
        $confirmed = $confirmed -and $applied
        Write-TC5Log "Simulation pause ($paused) confirmed on window ${target}: $applied."
    }
    return $confirmed
}

function Invoke-TC5PausePoll($state) {
    if ($state.Disabled) { return }
    if ([TC5WindowActivation]::ForegroundPid() -notin $state.Pids) { $state.Armed = $false; return }
    if (-not (Test-TC5PausePressed $state)) { $state.Armed = $true; return }
    if (-not $state.Armed) { return }
    $state.Armed = $false
    $returnWindow = [TC5WindowActivation]::GetForegroundWindow()
    $state.ReturnWindow = $returnWindow
    [TC5WindowActivation]::AllowPauseMenuFocus($returnWindow, $PID)
    try {
        $state.SimulationPaused = $state.CanFreeze -and (Set-TC5GamePause $state $true)
        if ($state.CanFreeze -and -not $state.SimulationPaused) {
            [void](Set-TC5GamePause $state $false)
        }
        $state.MenuResult = 'Resume'
        $null = Show-TC5PauseMenu $state
    } finally {
        if ($state.MenuResult -eq 'Resume' -and [TC5WindowActivation]::IsWindow($returnWindow)) {
            $restored = [TC5WindowActivation]::RestorePauseGameFocus($returnWindow)
            Write-TC5Log "Game in foreground after Resume: $restored."
        }
        if ($state.CanFreeze) { [void](Set-TC5GamePause $state $false) }
    }
    return $state.MenuResult
}

function Show-TC5PauseMenu($state) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $window = [Windows.Window]::new()
    $window.Title = 'Time Crisis 5'
    $window.Width = 500
    $window.Height = 378
    $window.MinWidth = 390
    $window.MinHeight = 300
    $window.WindowStartupLocation = 'CenterScreen'
    $window.ResizeMode = 'NoResize'
    $window.Background = '#1C1D22'
    $window.Foreground = '#F4F4F5'
    $ownerHandle = [IntPtr]$state.ReturnWindow
    $menuInterop = [Windows.Interop.WindowInteropHelper]::new($window)
    if ([TC5WindowActivation]::IsWindow($ownerHandle)) {
        $menuInterop.Owner = $ownerHandle
        $window.WindowStartupLocation = 'CenterOwner'
        $window.ShowInTaskbar = $false
    }
    $pauseEditor = @{ Result = 'Resume'; Editing = $false }
    $panel = [Windows.Controls.StackPanel]::new()
    $panel.Margin = '24'
    $heading = [Windows.Controls.TextBlock]::new()
    $heading.Text = if (-not $state.CanFreeze) { 'LAN session' }
                    elseif ($state.SimulationPaused) { 'Paused' }
                    else { 'Game menu' }
    $heading.FontSize = 29
    $heading.FontWeight = 'Bold'
    $brand = [Windows.Markup.XamlReader]::Parse('<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Orientation="Horizontal" Margin="0,0,0,8"><StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,13,0"><Path Fill="#F03C2C" Margin="0,0,-6,0" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/><Path Fill="#FF6043" Margin="0,0,-6,0" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/><Path Fill="#FFAC83" Margin="0,0,-6,0" Data="M0,0 H8 L18,14 8,28 H0 L10,14 Z"/></StackPanel></StackPanel>')
    [void]$brand.Children.Add($heading)
    [void]$panel.Children.Add($brand)
    if (-not $state.SimulationPaused) {
        $hint = [Windows.Controls.TextBlock]::new()
        $hint.Text = if ($state.CanFreeze) { 'The game could not be paused.' }
                     else { 'The game continues on the linked cabinet.' }
        $hint.Margin = '0,5,0,4'
        [void]$panel.Children.Add($hint)
    }
    $actionTemplate = [Windows.Markup.XamlReader]::Parse(@'
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
    <Border x:Name="Surface" Background="{TemplateBinding Background}" BorderBrush="#535560"
            BorderThickness="1" CornerRadius="8">
        <ContentPresenter x:Name="MenuLabel" Margin="{TemplateBinding Padding}" HorizontalAlignment="Left"
                          VerticalAlignment="Center"/>
    </Border>
    <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="MenuLabel" Property="TextElement.Foreground" Value="#FF8869"/>
            <Setter TargetName="Surface" Property="Background" Value="#592C29"/>
            <Setter TargetName="Surface" Property="BorderBrush" Value="#FF8869"/>
            <Setter TargetName="Surface" Property="BorderThickness" Value="2"/>
        </Trigger>
        <Trigger Property="IsKeyboardFocusWithin" Value="True">
            <Setter TargetName="Surface" Property="Background" Value="#FF6043"/>
            <Setter TargetName="Surface" Property="BorderBrush" Value="#FFC2B5"/>
            <Setter TargetName="Surface" Property="BorderThickness" Value="2"/>
            <Setter TargetName="MenuLabel" Property="TextElement.Foreground" Value="#120D0D"/>
        </Trigger>
    </ControlTemplate.Triggers>
</ControlTemplate>
'@)
    $actions = foreach ($label in 'Resume', 'Settings', 'Quit game') {
        $button = [Windows.Controls.Button]::new()
        $button.Content = $label
        $button.HorizontalContentAlignment = 'Left'
        $button.Padding = '12,0,12,0'
        $button.Height = 54
        $button.FontSize = 20
        $button.FontWeight = 'SemiBold'
        $button.Template = $actionTemplate
        $button.Cursor = 'Hand'
        $button.Margin = '0,10,0,0'
        $button.Background = '#2B2D34'
        $button.Foreground = '#F4F4F5'
        [void]$panel.Children.Add($button)
        $button
    }
    $window.Content = $panel
    $pauseEditor.Menu = $panel
    $pauseEditor.Resume = $actions[0]
    $pauseEditor.MenuWidth = $window.Width
    $pauseEditor.MenuHeight = $window.Height

    function Resize-TC5PauseOverlay([double]$width, [double]$height) {
        $target = [Windows.PresentationSource]::FromVisual($window)
        $size = [TC5WindowActivation]::GameClientSize($ownerHandle)
        if ($target -and $size[0] -gt 0) {
            $client = $target.CompositionTarget.TransformFromDevice.Transform([Windows.Vector]::new($size[0], $size[1]))
            $width = [Math]::Min($width, $client.X - 24)
            $height = [Math]::Min($height, $client.Y - 24)
        }
        $window.Width = [Math]::Max($window.MinWidth, $width)
        $window.Height = [Math]::Max($window.MinHeight, $height)
        $window.UpdateLayout()
        [TC5WindowActivation]::CenterPauseMenu($menuInterop.Handle, $ownerHandle)
    }

    function Show-LauncherHome {
        Stop-DevicePicker
        Stop-BindingCapture
        $pauseEditor.Editing = $false
        $window.Content = $pauseEditor.Menu
        $window.ResizeMode = 'NoResize'
        Resize-TC5PauseOverlay $pauseEditor.MenuWidth $pauseEditor.MenuHeight
        Set-TC5MenuFocus $pauseEditor.Resume
    }

    . Initialize-TC5SettingsView
    $actions[0].Add_Click({ Write-TC5Log 'Resume selected in pause menu.'; $window.Close() })
    $actions[1].Add_Click({
        try {
            $pauseEditor.Editing = $true
            $window.ResizeMode = 'CanResizeWithGrip'
            $window.Content = $settingsView
            Resize-TC5PauseOverlay 920 740
            Set-TC5MenuFocus $settingsTabs.SelectedItem
        } catch { Show-TC5Error $_ }
    })
    $actions[2].Add_Click({ $pauseEditor.Result = 'Quit'; $window.Close() })
    $window.Add_Loaded({
        Resize-TC5PauseOverlay $pauseEditor.MenuWidth $pauseEditor.MenuHeight
        [void]$window.Activate()
        [void]$actions[0].Focus()
        [void][TC5WindowActivation]::ClipCursor([IntPtr]::Zero)
    })
    $nav = New-TC5MenuPadState
    $nav.KeyboardHeld = $true
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(35)
    $timer.Add_Tick({
        if (@($state.Games | Where-Object HasExited).Count) { $window.Close(); return }
        $pressed = Get-TC5MenuPadInput $window $nav
        if (-not $window.IsActive) { $nav.KeyboardHeld = $true; return }

        $held = ([TC5WindowActivation]::GetAsyncKeyState($state.Key) -band 0x8000) -ne 0
        $keyPressed = $held -and -not $nav.KeyboardHeld
        $nav.KeyboardHeld = $held
        if ($pauseEditor.Editing) {
            if ($pressed) { Invoke-TC5SettingsPadInput $pressed $nav }
        } elseif ($keyPressed -or ($pressed -band ([TC5LocalCoop.PadButton]::B -bor [TC5LocalCoop.PadButton]::Menu))) {
            $window.Close()
        } elseif ($pressed) {
            Invoke-TC5MenuPadButtons $pressed $actions
        }
    })
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $window.Add_Closing({
        if ($pauseEditor.Result -eq 'Resume') {
            # Hand off while this window still owns the foreground.
            [void][TC5WindowActivation]::RestorePauseGameFocus($ownerHandle)
        }
    })
    $window.Add_Closed({
        $timer.Stop()
        $frame.Continue = $false
        Write-TC5Log 'Pause menu closed.'
    })
    $timer.Start()
    try {
        $window.Show()
        if ($frame.Continue) { [Windows.Threading.Dispatcher]::PushFrame($frame) }
    } finally { $timer.Stop() }
    $state.MenuResult = $pauseEditor.Result
    Write-TC5Log "Pause menu action: $($state.MenuResult)."
}
