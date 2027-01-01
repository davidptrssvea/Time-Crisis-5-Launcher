# Time Crisis 5 Launcher for Windows

**Time Crisis 5 Launcher is a standalone Windows launcher and compatibility layer for the arcade game Time Crisis 5.** It reimplements the arcade cabinet's input handling for PC light guns, mice, and gamepads. You can play solo, in local co-op, or over a LAN.

The launcher runs the original 64-bit Windows arcade executable. You need your own game files. The package includes no game files and requires neither JConfig nor TeknoParrot.

## Verifying Windows downloads

Microsoft Defender SmartScreen may warn about a new or unsigned build. Download from [this project's Releases](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/releases). In PowerShell, run `Get-FileHash .\YOUR-FILE -Algorithm SHA256` with the actual filename and compare it with the matching SHA-256 entry. If it differs, do not run the file.

For files with a GitHub build attestation, use `gh attestation verify .\YOUR-FILE -R davidptrssvea/Time-Crisis-5-Launcher` and check the reported workflow and revision. Older releases may have checksums only. Neither check is a Windows publisher signature or a guarantee of safety.

## v1.0.34 · Update and installer checks

- **Check for updates** reads GitHub release information first. The prompt shows the download size and asks for confirmation before fetching the installer.
- The launcher verifies the selected edition, file size and SHA-256. It checks the file again before starting setup and keeps it locked against changes during installation.
- Setup checks the pinned DemulShooter ZIP and extracts it from the same open file. The launcher, setup and updater use a process-scoped RemoteSigned policy for Windows PowerShell. No permanent policy change is required. Managed systems may still block unsigned scripts.
- If security software blocks a file, keep it blocked. Share the public release version, filename, SHA-256, product name and detection label. Please keep personal logs and game files private.

## v1.0.33 · Light gun setup and ultrawide fullscreen

- Choose a Raw Input mouse or light gun in **Aim & Controls** during solo or LAN play. **Pair trigger** can use a separate mouse or keyboard interface. Use **Save & Restart** from pause to apply changes.
- **Keep 16:9 on ultrawide displays** draws solid black sides and asks Windows to keep the taskbar behind the focused game. The playable image and gun coordinates stay centered.

## v1.0.32 · Ultrawide displays and local co-op

- **Display & Graphics → Keep 16:9 on ultrawide displays** is on by default for solo and LAN fullscreen. A 3440 × 1440 monitor gets a centered 2560 × 1440 game with black side bars. Turn it off for the previous full-width view. CRT stretch takes priority. Uncheck **Start in fullscreen** to change the window size.
- In **Game & System**, choose local co-op and **Fullscreen Split-Screen (Fit)** to enable **Arcade bezel and center divider**. The frame surrounds each view and works with a custom background. On small views the bezel uses a 720p source unless a lower render limit or Compatibility video applies.
- On separate displays, the client, menus and gun coordinates now follow their respective sizes. Test the center and corners on both guns after changing layouts.
- For double kicks, enable **Ammo-only recoil (P1 and P2)** alongside TCP outputs. Only a drop of one round on the same weapon triggers a pulse. Unlimited ammo or missing HUD updates can result in missed kicks. The default pairs HUD and counter events.
- **Aim & Controls → Keyboard → Use arrow keys** frees A and D for the pedals. The Raw Input setup page names missing helper files.
- **Check for updates** is also available on the launcher's Settings screen. If a frontend starts the game directly, open **Play Time Crisis 5.exe** separately. Hold left Shift to bypass direct start.

## v1.0.31 · Mini PC graphics and cutscenes

Open **Settings → Display & Graphics** and click **Low Spec / Mini PC**, then save and start the game. This sets a 720p limit for the 3D scene, a 60 FPS cap, low detail and 2× texture filtering. It turns off MSAA, shadows and Low Latency. Your monitor, window size and controls stay as configured.

- **3D resolution limit** works in fullscreen and windowed mode. Pick 540p, 720p, 900p, 1080p, 1440p or 2160p. A 720p limit on a 1920 × 1080 screen requests a 1280 × 720 scene. Smaller views stay at their native size.
- Choose **Use percentage below** for 50%, 60%, 75%, 85% or 100% of each dimension. Previous percentage settings carry over. Local co-op uses each player's own view. **Compatibility video** takes priority when enabled.
- **Cutscene compatibility** is on by default. It keeps Depth of Field active and lets Direct3D scale the complete frame, including the HUD, with a minimum scaled size of 640 × 360. This avoids two settings that could leave only the subtitles visible. Turn it off to use UE3 scene-only scaling and your saved Depth of Field preference.
- Includes the CRT aim and small split-screen Fill fixes from the previews.

## v1.0.30 · Launcher startup and device setup

This version fixes the startup error "Unable to find type [Windows.Input.Keyboard]". If the launcher will not open, run **Time-Crisis-5-Launcher-Setup.exe** in your existing game folder.

The home button now reads **Check for updates**. Hover over it to see the installed version. **Configure aim device** now names missing input helper files and explains how to restore them.

## v1.0.29 · Windowed launcher and settings artwork

The launcher and settings now share a centered, regular window. You can bring other apps in front of it. Your in-game display mode stays independent.

Use **Artwork** on the home screen to change the launcher background. You can also choose and reset a separate settings image. Restoring the default artwork keeps your gameplay settings.

This release follows the stable launcher channel. Experimental recoil controls remain in the separate beta.

Use the stable updater or run **Time-Crisis-5-Launcher-Setup.exe**.

Game files are not included.

## v1.0.28 · Launcher artwork

Choose **Artwork** on the launcher home screen to use your own background. You can restore the built-in image without changing your game settings.

Use the stable updater or run **Time-Crisis-5-Launcher-Setup.exe**. This stable release does not include the experimental recoil controls from beta.1.

Game files are not included.

## Support the project

Enjoying Time Crisis 5? If you'd like to help me keep testing cabinet setups and improving the launcher, you can [buy me a coffee on Ko-fi](https://ko-fi.com/sveakungen). Contributions are optional. Thanks for playing and sharing your feedback!

## Portable installation

Run the Windows setup and select **Portable installation** to skip creating shortcuts. Choose a writable folder and move the entire folder with the game closed. Keep **tc5-portable.flag** in the game folder. Solo play now uses the local engine configuration in portable mode, matching local co-op. Setup detects an existing portable marker when reinstalling.

## Arcade launcher

Choose **Game mode** for solo, local co-op or LAN. **Two players** and **LAN play** open the relevant settings. Select **Save** or **Save & Play** to apply your changes.

The quick guide shows default bindings. During play, open the pause menu to check your controls and settings.

## HOTR and TCP outputs in v1.0.27

With **Recoil, reload and ammo outputs (TCP)** enabled, the launcher starts the TCP server before the game and input helper. It waits up to three seconds for a receiver and accepts later connections too. Rapid fire uses finer polling, targets 30 ms per pulse with at least 30 ms between pulses, and drops stale queued shots after a stall.

For testing, open Hook of the Reaper (HOTR) before starting the game. Use one receiver application at a time. The tester in [issue #18](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/issues/18) confirmed recoil on both guns with the preview. Automatic fire can still feel uneven. Depending on your profile, you may also feel vibrations at startup, on reload or when switching weapons.

Check **Logs/latest-outputs.log** after exiting. It records relative times, connection events and counts per player. **sent** counts pulses written to at least one TCP client. The log cannot confirm physical recoil or COM port settings. The next session with outputs enabled replaces this local log.

## Light gun recoil in v1.0.24

If the game spends a round but the shot counter stays flat, the launcher now sends recoil using the ammo change. Each player is tracked independently. You can also [test both guns before launching](#light-gun-recoil-reload-and-ammo).

## Keyboard and co-op video in v1.0.23

**Solo** — Select **Aim & Controls → Keyboard**. Use WASD to aim, Space to shoot and T / Y for the pedals. Rebind the directions and buttons below the selector. Keyboard bindings are saved separately from the mouse profile. Fullscreen CRT stretch is available with keyboard aim.

**Local co-op** — Small desktops now use a 720p source per player. Only routed trigger events reach the game while the input router is active. Aim follows the Direct3D surface when the driver changes its size. Duplicate monitor interface paths fall back to Windows display names. If you previously saved duplicate monitors, refresh the list and reselect the displays.

**Compatibility video** — For black blocks near the right edge, try the new 960 × 540 profile. It disables motion blur. Cutscene compatibility keeps depth of field on. The per-player logs in Logs/latest-hard-mode-p1.log and Logs/latest-hard-mode-p2.log show Direct3D surface sizes.

## Cabinet controls and practice in v1.0.22

**Local co-op** — Under **Aim & Controls**, choose P1 and select **Shared keyboard 1**, then choose P2 and **Shared keyboard 2**. Set a distinct Shoot key for each player, or pair triggers. Aim starts with WASD and the arrow keys. You can remap all four directions. Give each player unique keys for the pedals, weapon, credit, Start and Skip. Skip defaults to F6 / F7 and asks the game to skip supported sequences. Some tutorials require you to perform an action.

**USB pedals** — Use **Pair Left pedal** and **Pair Right pedal** for separate mouse or keyboard interfaces. **Reset pedals** restores the ordinary bindings. Use a single ordinary key or mouse button in your device software. Windows shortcuts can switch focus before the game sees them.

**Video** — Side by side now covers the desktop behind both games with black. Fill can use desktops as small as 640 pixels wide. On separate displays the launcher keeps the 16:9 render size independent of each window. If black blocks appear, try **Game & System → Compatibility video**. Both players render at 960 × 540 with MSAA, ambient occlusion, shadows and bloom turned off. This is a troubleshooting option.

**CRT** — Set the Windows desktop to the desired supported resolution first. For solo or LAN with a matched Raw Input mouse, keyboard or gamepad, turn on fullscreen and **CRT stretch to desktop**. This stretches a 720p image to the primary desktop, including 640 × 480, 800 × 480 and 800 × 600. For local co-op use **Fullscreen Split-Screen (Fill)**. The launcher leaves monitor timings unchanged.

**Practice** — Under **Game & System** select infinite ammo, player damage protection, full magazines when weapons spawn, or 75% / 50% standard red shot speed. All are optional and off by default. Change settings from the pause menu with **Save & Restart**. These options apply to solo and local co-op only. Full magazines do not bypass story weapon locks. Scripted failures, special attacks and time limits may still apply.

## Updates and controls in v1.0.21

- Choose **Check for updates** on the launcher home screen. It checks GitHub for the latest stable release. Confirm to download the installer, verify it against the GitHub asset digest, update the current folder and restart. Setup needs internet access to prepare the input helper. With Direct Start enabled, open **Settings.bat** and return to the home screen.
- **Start (no coin)** is separate from **Credit / Start**. Start defaults to **1** for solo and local P1 and **2** for local P2. If a previous profile already uses the key, check the assigned alternative under **Aim & Controls**. With Free Play off, add credit before starting. Pedals still work.
- In solo or LAN, select **Raw input device (light gun)** and choose the gun from the list. **Refresh** rescans connected devices. A saved gun must be connected at launch. **Automatic** keeps the existing P1 configuration and falls back to the legacy helper if no Raw Input mouse matches.
- Leave **Gun calibrated to the game window** off for desktop calibration. Enable it when the gun maps its full absolute range to the playable image. This setting has no effect on relative mice.
- If the sight moves but the trigger does not fire, select the gun explicitly, choose **Pair trigger** and pull it once. **Use Fire binding** clears the override. Changing the selected gun also clears the paired trigger. The router filters saturated Sinden bottom-right samples while keeping button events.
- For troubleshooting, quit normally and check `Logs/latest-run.log`. Routed sessions also write `Logs/latest-routing.log` with client size, absolute input count, ignored corner samples and button totals per input slot. Solo uses input slot P1 on either game side.

## Installation

1. Download and run [Time-Crisis-5-Launcher-Setup.exe](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/releases/latest/download/Time-Crisis-5-Launcher-Setup.exe).
2. Browse to your existing folder containing `TC5` and `Data` or drop it into **Game files**. You can also select the inner `TC5` folder. No separate BIOS is needed. Confirm the displayed install location and click **Install**. Setup checks the game version and automatically downloads and prepares the input helper. This step requires an internet connection.
3. Click **Launch**, use **Time Crisis 5** in the Windows Start menu, or open **Play Time Crisis 5.exe** in the game folder. The desktop shortcut is optional. Setup backs up any launcher files it replaces in `Backups`.

[v1.0.3](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/releases/tag/v1.0.3) fixes the “Access to the path is denied” launch error caused by read-only configuration files.

Find release notes, source archives, and SHA-256 checksums on the [latest release page](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/releases/latest).

## Features

### Launcher and graphics

- **Settings** is built into the launcher. **Play Arcade** starts the game with your saved settings, and **Save & Play** saves your changes and launches the game. Use a screenshot from your own installation as the launcher background by placing it at `LauncherAssets/stage-one.jpg`.
- Windowed and fullscreen play at up to **4K**, with borderless fullscreen when using the vector crosshair. The game window takes focus at launch.
- Choose **60** (default), **90**, **120**, **144 FPS** or **Unlimited** (experimental) under **Settings > Display & Graphics > Frame rate limit**. Both local players use the same limit. VSync and driver settings can cap the actual frame rate. Try 120 FPS with Low Latency enabled on a high-refresh display. If co-op stutters, lower the cap or render scale. Movies retain their original frame rate.
- Enable **Low Latency** under **Settings > Display & Graphics** to keep the Unreal Engine 3 render thread closer to gameplay. This can make shots appear sooner. It is off by default. If frame pacing suffers, turn it off or lower your render scale. VSync stays independent.
- Adjust 3D render scale, VSync, anisotropic filtering up to 16×, MSAA 2× or 4×, shadow quality, world and model detail, SSAO, bloom and light shafts, depth of field, and motion blur.
- Compatibility fixes for the black 3D scene in Stage 1, Direct3D 9 fullscreen startup, aiming and selecting options in the arcade menus, and exiting the game.

### Controls and aiming

- Use a Windows mouse, a Raw Input light gun such as Sinden, or an XInput controller. Remap keyboard, mouse, and controller buttons and adjust mouse or stick sensitivity.
- Aim with the left stick, right stick, or both. By default, **RT** and **LT** both fire, while **LB** and **RB** operate the left and right pedals. Hold a pedal to step out of cover, then release it to take cover and reload.
- In **Aim & Controls**, check **Hide cursor and crosshairs during play** to hide the mouse pointer and sights for both players. Save settings to keep this choice across launches. Uncheck it to restore your previous styles.
- Choose a 4K vector crosshair with adjustable style and size, the original game crosshair, or no crosshair. Press **F8** to toggle the vector crosshair.
- Navigate the launcher, Settings, and the pause menu with a controller. The focused option is clearly highlighted.
- Optional TCP outputs for recoil, reload and ammo, with independent signals for each player in local co-op.

### Game modes, difficulty, and languages

- Use **Solo Character** to play as Luke O’Neil or Marc Godart.
- **Local co-op** runs both games on one PC, side by side, in **Fullscreen Split-Screen (Fit)** with optional cabinet artwork, **Fullscreen Split-Screen (Fill)** for edge-to-edge play, or on separate displays. Each player has their own mouse, light gun, or controller, with separate bindings, sensitivity, and a color-coded crosshair. Identify an input device by pressing one of its buttons. Light guns can use either full-screen or per-window calibration.
- **LAN co-op** lets two PCs play together as host and guest on the same local network.
- **Free Play** lets you start and continue without credits. Either pedal can start the game from the title screen. **Direct Start (cabinet)** launches straight into the game using your saved settings. Run **Settings.bat** to reopen Settings.
- Choose from five arcade difficulty levels from **Very Easy** to **Very Hard**, or use **Arcade default**. Settings shows how each level affects the chance of red shots and the speed of homing missiles. The **Ultimate** option works with any difficulty and lets yellow shots aimed at you cost a life while you are out of cover.
- **Independent volume controls** for Attract Mode and gameplay. Mute the demo while keeping full sound in the stages.
- Choose text and voice languages separately. Text is available in English, Indonesian, Italian, Korean, Portuguese, Russian, Spanish, and Thai. Voice audio is available in US English and Japanese.

### Pause menu

- Open the overlay with **Esc**, **Menu / Start**, or a button of your choice. **Resume**, **Settings**, and **Quit game** appear over the game window.
- Solo and local co-op pause while either the menu or Settings is open. Linked LAN sessions keep running. **Resume** continues the game and restores focus. **Save** saves changes for the next launch, and **Save & Restart** returns to the title screen with the new settings.

## Player guide

### Pause controls and settings

Press **Esc** on the keyboard or **Menu / Start** on a connected controller. Both bindings can be changed under **Game & System**. The pause menu lets you resume, open **Settings**, or quit the game. **Save** saves changes for the next launch. **Save & Restart** restarts the game from the title screen. A linked LAN session keeps running while the menu is open.

### Playing the game

Double-click **Play Time Crisis 5.exe**. On the home screen, choose **Play Arcade** to play with your saved settings. Open **Settings** in the launcher to change graphics, audio, controls, game mode, and language. **Back** returns to the home screen. **Save** applies your changes and **Save & Play** saves them and starts the game. **Settings.bat** opens the launcher directly to Settings. The `--no-launcher` argument starts the game directly.

Borderless fullscreen uses the desktop resolution. Lower **3D resolution limit** or **3D Render Scale** to reduce GPU load. Turn off fullscreen to use your saved window resolution. Display changes apply the next time you start the game. **Anti-Aliasing** offers Off, MSAA 2×, and MSAA 4×.

### Cabinet setup

Under **Settings → Game & System**, **Free Play** lets you start and continue without credits. When **Push Pedals to Start** appears, press either pedal to start. When Free Play is disabled, add a credit first. The default credit binding is **Shift+T** or **D-pad Up** on a controller.

With **Direct Start (cabinet)** enabled, **Play Time Crisis 5.exe** opens the arcade game directly using your saved settings. To change this setting, open **Settings.bat** or launch with `--settings`.

### Difficulty

Choose one of the arcade’s five levels under **Difficulty**. **Arcade default** uses the game’s own setting. The launcher shows how each level scales the chance of red shots and the speed of homing missiles relative to Normal.

| Difficulty | Chance of red shots | Homing missile speed |
| --- | ---: | ---: |
| Very Easy | 0.5× | 0.8× |
| Easy | 0.75× | 0.9× |
| Normal | 1× | 1× |
| Hard | 1.5× | 1.1× |
| Very Hard | 2× | 1.2× |

Some scripted attacks use their own rules for red shots.

With **Ultimate** enabled, standard yellow shots aimed at you can cost a life while you are out of cover. Ultimate works with any difficulty level.

### Languages

Under **Settings → Game & System → Audio**, set **Attract Mode** and **Gameplay** independently from 0% (mute) to 100% (original volume). Both default to 100%. Attract Mode covers the demo and title screen. Gameplay takes over at mode selection, including stage selection. For a silent cabinet between games, set Attract Mode to 0% and leave Gameplay at 100%. Both players share these volume levels. In local co-op you can choose a separate **P1 audio output** and **P2 audio output**, such as HDMI for P1 and a USB headset for P2. Both start on Windows default. A missing output falls back to the default device. Changes take effect on the next launch and leave the Windows volume mixer untouched.

Under **Game & System**, choose **Text language** and **Voice language** independently. Text options are English, Indonesian, Italian, Korean, Portuguese, Russian, Spanish, and Thai. Voice audio is available in US English and Japanese. Changes apply the next time you start the game.

### Keyboard, mouse, and light gun

Use **Key Bindings** to remap keys and mouse buttons. Hold either pedal to step out of cover. Release it to take cover and reload.

| Action | Default control |
| --- | --- |
| Aim and fire | Move the mouse and press the left mouse button |
| Left and right pedals | T and Y |
| Change weapon | O |
| Add credit | Shift+T |
| Toggle vector crosshair | F8 |
| Toggle original game crosshair | Shift+H |
| Pause menu | Esc |
| Quit | Ctrl+Q, Alt+F4, or the pause menu |

For Sinden light guns, enable **Settings → Aim & Controls → Sinden Border**. Set the white border to 1–5% of each view’s shorter side (default 2%). Optional black edges separate adjacent borders. Solo uses one border. Local co-op draws one per player in all split-screen layouts and on separate displays. The border covers the edge of the picture without moving the sights. Turn off other border overlays to avoid double borders. Save and restart the game to apply changes.

For a standard mouse, select **Windows mouse**. For a light gun, select **Raw input device (light gun)** and choose the device directly. To edit a legacy profile, close the game and open **Configure aim device** from the launcher in Automatic or legacy mode. The launcher sets the player side in the Windows game engine. The game engine manages its own save files.

**Mouse sensitivity** can be set between 50 and 200 percent per PC. At 100 percent, the crosshair follows the Windows pointer. Higher values move the crosshair faster near the center, while lower values give you finer control. You can still aim all the way to the edges of the screen.

### Light gun recoil, reload and ammo

Enable **Recoil, reload and ammo outputs (TCP)** under **Settings → Aim & Controls**, then start the game. Existing recoil settings carry over automatically. Connect Hook of the Reaper to `127.0.0.1:8000` using MAME-style TCP output with the game ID `tc5`. Use the Player 1 signals for solo or LAN on each PC. Local co-op provides both sets of signals.

**Test before playing**

1. Open **Settings → Aim & Controls** and click **Start test**. Use only one output app at a time. The test works even if gameplay outputs are off.
2. Wait for **Connected**, then press **Test P1** and **Test P2** separately. Each button sends a recoil pulse and deducts one round from a simulated magazine for that player. The test can activate a physical gun.
3. **Shot sent** confirms TCP output. Check that the correct gun reacts. Click **Stop test** when done. Leaving the tab or starting the game also ends the test. Enable the TCP checkbox and save to use outputs in the game.

If only P1 responds, check which profile your app loaded. HOTR lists two files named `tc5.txt`. For local co-op use **Time Crisis 5: Decompiled** from [Miscellaneous](https://hotr.6bolt.com/pmwiki.php/GameFiles/Miscellaneous) with two players. Check [Player Assignment](https://hotr.6bolt.com/pmwiki.php/Tutorial/PlayerAssignment) and the [Gun4IR COM ports](https://hotr.6bolt.com/pmwiki.php/Tutorial/Gun4IR). If both counters move but the guns stay silent, close any other software using the same ports.

| Hook of the Reaper command | Player 1 | Player 2 | When it updates |
| --- | --- | --- | --- |
| `Recoil` | `P1_CtmRecoil` | `P2_CtmRecoil` | The shot counter advances or the same weapon spends one round. |
| `Reload` | `P1_Reload` | `P2_Reload` | The ammo count rises after spending ammo with the same weapon. |
| `Display_Ammo` | `P1_Ammo` | `P2_Ammo` | The client connects or the current ammo count changes. |

The recoil and reload signals pulse for about 30 ms. The ammo signal carries the current count, including zero. To avoid duplicate feedback, use `Display_Ammo` for the counter when the separate recoil and reload signals are mapped. [Hook of the Reaper setup](https://hotr.6bolt.com/pmwiki.php/Tutorial/Tutorial) · [Command reference](https://hotr.6bolt.com/pmwiki.php/GameFiles/Commands)

If another output server is using port 8000, the game can still start and the launcher records the conflict in `Logs/latest-run.log`.

### Controller

Choose **Settings → Aim & Controls → Aim input → Gamepad (XInput)** for solo or LAN play. Xbox controllers and other controllers that Windows exposes through XInput are supported. In local co-op, select the controller as the **Aim device** for the relevant player. Each player can customize button bindings, stick choice, and sensitivity.

| Action | Default control |
| --- | --- |
| Aim | Both sticks |
| Fire | RT or LT |
| Left and right pedals | LB and RB |
| Change weapon / skip | X |
| Add credit | D-pad Up |
| Pause menu | Menu / Start |
| Toggle vector crosshair | Hold Y |
| Quit | View / Back |

Use the D-pad or left stick to navigate the launcher and pause menu. Press **A** to select and **B** to go back. In **Settings**, use **LB/RB** to switch tabs and left or right to adjust lists and sliders. During the arcade demo, press D-pad Up to add a credit, then press either pedal when prompted on the title screen. Aim and select with RT or LT. Move either stick to show the vector crosshair again. Release the pedal to take cover and reload.

### Two players over LAN

1. On the first PC, select **Game & System → Game mode → LAN co-op — Host (Player 1)** and start the game.
2. On the second PC, select **LAN co-op — Join (Player 2)**, enter the first PC’s local IPv4 address, and start the game.
3. Add credits on both PCs and choose **2-Player Co-op** in the game.

The host accepts the connection on TCP port 3742. Each PC uses its own control and mouse sensitivity settings.

### Two players on the same PC

1. Select **Game & System → Game mode → Local co-op**.
   - If the sights move independently but both triggers fire for one player, go to **Aim & Controls**, select P1, click **Pair trigger** and pull P1's trigger. Repeat for P2 and save. This overrides the normal Fire binding without changing aim. Choose **Use Fire binding** to undo it. Pairing supports mouse buttons and keyboard keys reported by Raw Input. If both guns send the same button through one virtual device, configure different buttons or keys in the gun software first.
2. Choose a **Local co-op layout**.
   - **Side by side** places both games in the desktop work area.
   - **Fullscreen Split-Screen (Fit)** centers both 16:9 views on the primary display and covers the desktop. Click **Background...** to choose a local PNG, JPEG or BMP. One image spans the screen behind both players. It is centered and cropped to fit, so keep important details near the top and bottom. Click **Save** to remember the path. **Remove** restores black bars and keeps your file. Missing or unreadable images also give black bars.
   - **Fullscreen Split-Screen (Fill)** stretches each complete game view to fill its half of the primary screen. On a 16:9 monitor the picture looks taller. Choose **Fit** to keep the original proportions.
   - **Fullscreen on separate displays** fills one monitor per player. Press **Win + P** and choose **Extend** in Windows, then choose a different display for each player. Use **Refresh displays** after connecting a monitor.
3. Under **Aim & Controls**, configure **Player 1** and **Player 2** in turn. Assign each player a mouse, light gun, or controller and customize their sensitivity and bindings. **Identify by button press** selects the device whose button you press.
4. Choose **Save & Play**. Add a credit and select **2-Player Co-op** on both sides.

By default, Player 1 uses **T/Y** for the pedals and **Shift+T** for credit. Player 2 uses **J/L** and **P**. Both players can use the same button on separate mice or different keys on a shared keyboard.

Absolute-position light guns can use full-screen calibration. Enable **Light gun is calibrated to its own game window** if the device has already been calibrated for that window. Player 1 has a red crosshair and Player 2 has a cyan crosshair. Quit from either game window to close both.

The launcher uses a portable Time Crisis 5 variant of [DemulShooter v17.10](https://github.com/argonlefou/DemulShooter/releases/tag/v17.10) for aiming. If something goes wrong, `Logs/latest-run.log` shows which processes launched. `Logs/latest-input.log` records whether the input helper connected to the game. When the vector crosshair is enabled, `Logs/latest-display.log` records the size of the game window.

## Input helper

Setup downloads the source code for [DemulShooter v17.10](https://github.com/argonlefou/DemulShooter/releases/tag/v17.10), verifies its SHA-256 checksum, and builds the Time Crisis 5 variant locally using the .NET Framework tools included with Windows. If setup fails, check `Logs/latest-setup.log`.

For a separate development build, run the same script from the source directory in PowerShell.

```powershell
.\installer\Build-InputHelper.ps1 -Output "C:\TC5-Input"
```

The script downloads and verifies the published source, applies the Time Crisis 5 changes locally, and writes the input helper to the selected folder. Use `-SourceZip` to supply a local copy of the published source ZIP.

## Build the installer

Install Visual Studio Build Tools with **Desktop development with C++**. The build script prepares the input helper automatically.

```powershell
.\Build.ps1 -Output ".\dist"
```

Use `-InputHelper "C:\TC5-Input"` to reuse an existing development build of the input helper. The build produces the installer and its SHA-256 checksum. Published versions are available under [Releases](https://github.com/davidptrssvea/Time-Crisis-5-Launcher/releases).
