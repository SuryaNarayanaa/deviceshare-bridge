# DeviceShare Windows and Android demo

Prepared 2026-11-29 for standalone release `v0.2.0-preview.1`, commit `9c7d2c4`. The Android app reports `0.2.0-preview`. Target runtime is about two minutes. The viewer should be able to install both packages, pair on a local network, send text both ways, and save a file on Android.

## Before recording

- Use a Windows x64 PC, an Android 8.0 or later device, and the same trusted Wi-Fi network on both. Avoid guest networks that isolate devices. Keep DeviceShare open at both ends during the test.
- Download `DeviceShare-windows-x64.exe` and `DeviceShare-android.apk` from the [pinned release](https://github.com/SuryaNarayanaa/deviceshare-bridge/releases/tag/v0.2.0-preview.1). Save [the sample file](deviceshare-demo.txt) on Windows.
- Create a disposable invite for the take. Cover its QR code and the entire invite field before exporting because both contain the session key. Hide notifications, personal downloads, and local addresses. Leave the session after recording.

## Storyboard and narration

| Time | What to show and do | Voiceover | On-screen text and checkpoint |
| --- | --- | --- | --- |
| 0:00–0:11 | Open the pinned GitHub release. Point to the Windows EXE and Android APK. | “This is the DeviceShare standalone preview. Download one package on each device and connect both devices to the same trusted Wi-Fi.” | `DeviceShare · v0.2.0-preview.1` |
| 0:11–0:28 | On Windows, run `DeviceShare-windows-x64.exe` from Downloads. If the firewall prompts, permit access on private networks. Keep the app running and show the DeviceShare tab that opens in the default browser. | “Run the Windows download. DeviceShare opens a local tab in your browser. If Windows asks, allow access on your private network.” | `Windows · Run the EXE` and show **Connect devices**. |
| 0:28–0:48 | On Android, open the downloaded APK from Downloads in the browser or Files app. If prompted, open Settings from the prompt, allow installs from that source, return and tap **Install**, then **Open**. Revoke the source permission after installation if you enabled it. | “Open the APK you downloaded from GitHub. If Android asks, allow installs for the app that opened the download. Then install and open DeviceShare.” | `Android · Install and open the APK` and show **Scan invite**. |
| 0:48–1:11 | On Windows, keep the populated **Relay address** and click **Create invite**. On Android, tap **Scan invite**, photograph the desktop QR code and confirm the photo. If the camera is unavailable, get the invite onto Android through a trusted channel, paste it into **Pairing invite**, and tap **Join session**. | “Create an invite on Windows. On Android, scan the QR code and confirm the photo. You can also paste the invite and tap Join session.” | `Pair on the same Wi-Fi`. Windows displays **Another device joined this session.** |
| 1:11–1:33 | Type `Hello from Windows` on Windows and click **Send text**. Show the exact message under **Received** on Android. Send `Hello from Android` back and show it under **Received** on Windows. | “Send a message from Windows. When it appears on Android, send a reply and check it on Windows.” | `Windows → Android` then `Android → Windows`. Keep both exact phrases legible. |
| 1:33–1:55 | On Windows, choose `deviceshare-demo.txt` in the file input and click **Send file**. On Android, tap **Save file**, choose Downloads in the system picker and confirm. If the picker is unavailable, look in **Downloads / DeviceShare**. Open the saved file. | “Choose the sample on Windows and send it. On Android, save the file and open it from Downloads. It should say ‘DeviceShare demo file.’” | `Windows → Android · File saved`. Show the filename and matching contents. |
| 1:55–2:03 | Show the two text receipts and the saved file. End the disposable session. | “That checks both directions for text and confirms the Android file save. Keep both apps open for transfers.” | `Text both ways · File saved on Android` |

If the relay address points to a VPN or virtual adapter, use the Windows Wi-Fi IPv4 address from `ipconfig`. Enter `http://<Windows-Wi-Fi-IPv4>:33457` in **Relay address** and create a fresh invite. The preview can select the first private IPv4 address it finds. If the desktop tab fails to open, visit `http://127.0.0.1:33458` on Windows while the executable is running. See the [setup guide](../../../README.md#connect).

## Assets and export

| Asset | Location or capture instructions |
| --- | --- |
| Windows and Android packages | [Pinned release and SHA256SUMS](https://github.com/SuryaNarayanaa/deviceshare-bridge/releases/tag/v0.2.0-preview.1) |
| Transfer fixture | [deviceshare-demo.txt](deviceshare-demo.txt) |
| Windows source footage | Capture the release download, executable launch, DeviceShare tab, invite creation, and received reply. Suggested filename `windows-setup-and-transfer.mp4`. |
| Android source footage | Capture APK installation, the first launch, pairing, text receipts, and the file save. Suggested filename `android-setup-and-transfer.mp4`. |
| Thumbnail | Use the Windows and Android receipt screens side by side with “DeviceShare on Windows and Android”. Exclude invite and relay details. |
| Narrated walkthrough | [demo.mp4](demo.mp4). The current cut uses Windows app captures and annotated Android instructions. The storyboard above includes shot placeholders for a live installation and physical-phone recording. |

## Verification checklist

- [ ] The packages match the checksums from the pinned release.
- [ ] The Windows EXE opens a local browser tab and the Android APK opens the native app.
- [ ] Android joins by scanning the QR code or pasting an invite. Windows reports that another device joined.
- [ ] Each device receives the exact text sent by the other.
- [ ] Android saves `deviceshare-demo.txt`. For a byte check, copy the received file back to Windows under a different filename and compare both files with `Get-FileHash -Algorithm SHA256`.
- [ ] Playback covers installation and the test on both platforms. Invites and personal details are hidden, and all captions and controls are readable.

## Recorded test evidence

On 2026-11-29, the local Windows x64 EXE and Android APK hashes matched the GitHub release digests. The Windows EXE served its local UI and the APK installed via ADB and opened in an Android API 36 emulator.

| Checkpoint | Observed result |
| --- | --- |
| Pairing | Android accepted a pasted invite. Windows displayed **Another device joined this session.** |
| Windows to Android | Android's UI reported `Hello from Windows` under **Received**. |
| Android to Windows | Windows displayed `Hello from Android` under **Received**. |
| File save | Tapping **Save file** wrote `Download/DeviceShare/deviceshare-demo.txt` on the emulator. Source and saved bytes matched. Both SHA-256 hashes were `1bf594d1be8271b63f919b5468b48145e23fc967cd942fc65366aacdddb3b155`. |

The run opened the Windows UI directly in Edge and installed Android via ADB. It leaves default browser auto-launch, the Windows firewall prompt, the Android sideload prompt, and physical-phone QR scanning for a live recording. Android emulator screenshots rendered black, so the walkthrough uses written Android steps and the verified checkpoints above.
