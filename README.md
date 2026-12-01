# DeviceShare

## Send files between Windows and Omarchy

The desktop integration streams files over SSH with no DeviceShare file size limit.
It queues a local copy of each selected file, then retries when the peer comes
back online. The Windows background worker starts at sign-in and handles both
directions. Received files go to `Downloads/DeviceShare` on either machine.

1. Confirm that Windows can connect to Omarchy using an SSH key. Run
   `ssh t3-omarchy true` once from PowerShell and verify the host key if
   prompted. The background worker requires a trusted host and a key available
   without a prompt.
2. On Omarchy, with Python 3 installed, run `bash desktop/install-omarchy.sh`
   from this checkout. If you have the checkout only on Windows, copy the
   `desktop` folder first with `scp -r .\desktop t3-omarchy:~/`.
3. On Windows, with Python 3 installed, run `.\desktop\install-windows.ps1`
   from PowerShell. Pass `-SshAlias your-alias` if your SSH alias differs.
   For an alternate route to the same trusted machine, pass
   `-SshHostName` and `-SshHostKeyAlias` to select the address and the
   existing known-hosts entry.

Select one or more local files, then right-click:

- **Windows Explorer** → **Show more options** if needed → **Send to** → **Omarchy**.
- **Omarchy (Nautilus)** → **Scripts** → **Send to Windows**.

Keep Windows awake and signed in for delivery. Queued files survive a restart.
Any regular file type works. Filenames incompatible with Windows are adjusted,
and name collisions get a suffix. Files are staged in the destination directory
before they appear, which requires a filesystem that supports hard links
(such as NTFS, ext4, or Btrfs). The Windows worker logs connection errors to
`%LOCALAPPDATA%\DeviceShare\Desktop\worker.log`.

## Standalone browser preview

DeviceShare transfers text and files up to 8 MiB between Windows and Android. Windows runs from a single EXE and opens the interface in your default browser. Android installs from a single APK and shows the same interface inside the app.

## Demo video

The narrated walkthrough shows Windows setup and walks through Android installation, pairing, and transfers for the standalone preview. [Download the video](marketing/assets/deviceshare/demo.mp4) or see the [storyboard and recorded test results](marketing/assets/deviceshare/DEMO.md).

## Connect

1. Launch DeviceShare on Windows and open the Android app on the same Wi-Fi network.
2. On Windows, select **Create invite**. On Android, select **Scan invite** or paste the invite into **Pairing invite** and select **Join session**.
3. Send text or a file. Use **Received** to copy text or save the file on the other device.

Keep DeviceShare open while transferring. If the invite uses the wrong network adapter, set **Relay address** to the Windows computer's reachable address with port 33457, for example `http://192.168.0.12:33457`, and create a new invite. Share the invite only with intended recipients because it contains the session's encryption key.

To connect across networks, you can run the Windows EXE with `-relay-only -listen 127.0.0.1:33457` behind an HTTPS reverse proxy. Forward `/mailbox/`, allow request bodies up to 12 MiB, and set request and connection limits. Enter the HTTPS origin as **Relay address** before creating an invite. The relay holds encrypted transfers in memory for up to ten minutes.

## Build from source

Install Go 1.26 and run this from the repo root on Windows.

```powershell
.\build.ps1
```

For Android, also install a JDK with `javac` and `jar` on PATH, Android SDK platform 36, and Build Tools 36.0.0. Set `DEVICESHARE_ANDROID_KEY_PASSWORD` in the build environment and run the same script with your signing keystore. The default key alias is `deviceshare`. Use `-KeyAlias` if yours differs.

```powershell
.\build.ps1 -Sdk 'C:\Android\Sdk' -KeyStore 'C:\keys\deviceshare.p12'
```

The build writes `dist/DeviceShare-windows-x64.exe` and, when a keystore is supplied, `dist/DeviceShare-android.apk`. The APK supports Android 8.0 and later. Reuse the same signing key to install updates over an existing copy.

The packages bundle their interface and dependency licenses. See the [MIT license](LICENSE) for the DeviceShare source.
