# DeviceShare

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
