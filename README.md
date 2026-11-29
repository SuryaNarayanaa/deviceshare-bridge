# DeviceShare Bridge

Looking for the standalone Windows, Linux, and Android preview? See [DeviceShare standalone](standalone/README.md) for its single-download setup and limits.

DeviceShare Bridge is a Windows control panel that connects a Windows clipboard to a Wayland Linux desktop over SSH and can forward text to a paired Android phone through KDE Connect. It can also run a separate Syncthing profile for a shared folder. Put documents, photos, videos, and other files in that folder to sync them.

## Install

1. Download the Windows ZIP from [Releases](https://github.com/SuryaNarayanaa/deviceshare-bridge/releases), extract it, and open `DeviceShare.exe`. The executable is unsigned. The release includes a SHA-256 checksum.
2. Set up the features you want below. Leave unused relay fields blank.
3. Select **Save and start**. To keep the bridge running after future sign-ins, select **Start when I sign in to Windows** before saving. **Stop** ends the current session. Clear the sign-in checkbox to remove the startup entry.

Windows 10 or 11 with .NET Framework 4.8 and Windows PowerShell is required. The bridge runs in your interactive session. **Bridge running** means the worker has started. Use **Activity log** to check child-process launches and failures, and the peer apps to check connections.

## Clipboard

### Android over Wi-Fi or mobile data

1. Install [KDE Connect](https://kdeconnect.kde.org/download.html) on Windows and Android. Pair them and enable the clipboard plugin.
2. To use separate networks, join both devices to the same [Tailscale](https://tailscale.com/download) network. In the Android KDE Connect device list, open **Add devices by IP** and add Windows' Tailscale IP. Enable KDE Connect startup on Windows.
3. To forward Windows or Linux clipboard text to Android through the bridge, enter the phone's **KDE Connect device ID**. Run `kdeconnect-cli -l` on Windows to find it. The Microsoft Store edition also provides `kdeconnect-cli.exe` in its package's `bin` directory.

From Android, use **Send clipboard** in KDE Connect or its Quick Settings tile. Automatic sending with Gboard is experimental. KDE Connect's own implementation can use two broad Android permissions to detect clipboard changes. Only grant these if you want this behavior for KDE Connect. Connect your phone to an authorized ADB session and run:

```powershell
adb shell pm grant org.kde.kdeconnect_tp android.permission.READ_LOGS
adb shell appops set org.kde.kdeconnect_tp SYSTEM_ALERT_WINDOW allow
adb shell am force-stop org.kde.kdeconnect_tp
```

Open KDE Connect on the phone and approve **Allow one-time access** if Android prompts. Copy fresh text in a different app to test. Android may ask again after KDE Connect or the phone restarts. DeviceShare runs on Windows and cannot renew that approval.

To revert the optional permissions:

```powershell
adb shell pm revoke org.kde.kdeconnect_tp android.permission.READ_LOGS
adb shell appops set org.kde.kdeconnect_tp SYSTEM_ALERT_WINDOW default
```

[KDE Connect clipboard implementation](https://github.com/KDE/kdeconnect-android/blob/master/src/main/java/org/kde/kdeconnect/plugins/clipboard/ClipboardFloatingActivity.kt) · [Android log access](https://source.android.com/docs/core/tests/debug/understanding-logging)

### Android over local Wi-Fi with scrcpy

Install [Android platform-tools](https://developer.android.com/tools/releases/platform-tools) and [scrcpy](https://github.com/Genymobile/scrcpy) on Windows and put both on PATH. Set up [Wireless debugging](https://developer.android.com/tools/adb#connect-to-a-device-over-wi-fi), then use `adb shell getprop ro.serialno` with the device connected to find its hardware serial. Enter that serial in the optional scrcpy field. Leave it blank if you use only KDE Connect. This receiver is for Android-to-Windows text on trusted Wi-Fi.

### Linux clipboard over SSH

Use a Wayland desktop with a signed-in systemd user session, Bash, GNU base64, and `wl-clipboard`. Install Windows OpenSSH Client if needed. Set up key authentication, using a host or alias in your Windows SSH config. Verify and accept the Linux host key interactively, then confirm `ssh -o BatchMode=yes your-alias true` succeeds. Enter that alias in **Linux SSH destination**. Use the Linux machine's Tailscale address in your SSH config if it needs to work away from home.

Clipboard sync carries text. Devices can miss clips while offline, and a signed-in desktop session is required.

## Shared files

1. Install [Syncthing](https://syncthing.net/downloads/) on Windows and Linux and [Syncthing-Fork](https://github.com/researchxxl/syncthing-android) on Android. Put `syncthing.exe` on the Windows PATH.
2. Select **Run Syncthing for the shared folder**, save, and open **Sync settings**. This starts the bridge's own Windows Syncthing profile on loopback port 8384. Stop any other process using that port first, or keep that existing profile and configure the folder in it instead.
3. Add the other devices by their Syncthing device IDs and accept the pairings. Share a **Send & Receive** folder at `%USERPROFILE%\DeviceShare\Shared`. On the other devices choose a writable folder such as `~/DeviceShare/Shared` or Android's `Download/DeviceShare/Shared`.
4. On Android, allow the folder and enable **Run on mobile data** or **Run on metered Wi-Fi** in Syncthing-Fork's **Run Conditions** if you want those paths.

Put files in **Shared folder**. **Edits and deletions propagate** to peers. Syncthing can connect directly or use an encrypted relay across internet connections. Devices need an available path and must overlap online to exchange changes. See [Syncthing security and relays](https://docs.syncthing.net/users/security).

## Build from source

Run `powershell.exe -NoProfile -File .\build.ps1` on Windows. The build compiles the WinForms executable with the Windows .NET Framework C# compiler, embeds the bridge scripts, and writes the ZIP and checksum to `dist`. KDE Connect, Tailscale, Syncthing, and scrcpy are installed and licensed separately.

DeviceShare Bridge source is available under the [MIT License](LICENSE).
