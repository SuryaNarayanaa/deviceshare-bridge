# DeviceShare standalone preview

DeviceShare shares text and files between Android, Windows, and Linux without KDE Connect, Tailscale, Syncthing, or scrcpy. The desktop and Android packages use the same interface. Desktop packages open it in the default browser on the local machine. Android shows it inside the app.

Download the package for your device from [the preview release](https://github.com/SuryaNarayanaa/deviceshare-bridge/releases/tag/v0.2.0-preview.1). Open the Windows executable, extract and run `deviceshare` on Linux, or open the APK on Android.

## Connect

1. Run DeviceShare on a desktop. Leave its window open. Allow incoming connections on a trusted local network if the desktop firewall asks.
2. Select **Create invite** on the desktop. On Android, select **Scan invite** and point the camera at the QR code. You can also copy the invite and paste it into DeviceShare on another device before selecting **Join session**.
3. Send text or a file up to 8 MiB. The other device can copy received text or save the file.

Invites contain the encryption key. Give an invite only to devices you want in the session. A fresh invite creates a separate session. Keep the app open to receive. The preview is a transfer inbox with a ten-minute relay window. It has no background clipboard monitoring or folder mirroring.

The desktop shows the first private IPv4 address it finds. If it chose a VPN or virtual adapter, enter the desktop's reachable Wi-Fi or Ethernet address with port 33457, for example `http://192.168.0.12:33457`.

The Android APK is signed for sideloading. Android may ask you to allow APK installs from the app that opened it. iOS is outside this preview.

## Separate networks

This preview includes relay server mode. There is no default hosted relay. Run the Linux or Windows binary on a reachable host:

```sh
./deviceshare -relay-only -listen 127.0.0.1:33457
```

Put it behind an HTTPS reverse proxy. Forward the `/mailbox/` path, allow request bodies up to 12 MiB, and apply request and connection limits before making it public. Enter the resulting HTTPS origin in **Relay address**, then create an invite normally. You can prefill the desktop address by launching with `-relay https://relay.example`.

Each device encrypts payloads with AES-256-GCM using the invite key. The relay sees timing, room identifiers, and ciphertext sizes and temporarily holds encrypted payloads in memory. The preview server has a shared 64 MiB queue and does not persist data or guarantee delivery after a restart. Anyone who has the invite can send and read transfers for that session.

## Build

Go 1.26 and Python 3 build the desktop packages from Windows:

```powershell
powershell -NoProfile -File .\standalone\build.ps1
```

For Android, use a JDK, SDK platform 36, build tools 36.0.0, and a signing keystore. Set `DEVICESHARE_ANDROID_KEY_PASSWORD` in the build environment, then pass `-Sdk` and `-KeyStore` to the same script. The build writes executables, Linux archives, the APK if signed, and checksums under `dist/standalone`.

The build bundles [go-qrcode](https://github.com/skip2/go-qrcode) for desktop invites and [ZXing Core](https://github.com/zxing/zxing) for Android scanning. Their licenses ship with the app. Neither library needs a separate installation.
