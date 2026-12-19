# 🌌 QUANTUM DOCK 2 for Rainmeter

Introducing Quantum Dock 2 for Rainmeter: a rebuilt, highly customizable, lightweight dock for Windows PC with magnification, real app icons, running indicators and auto-hide.

![Windows](https://img.shields.io/badge/Windows-117DD1?style=for-the-badge&logo=windows) ![Rainmeter](https://img.shields.io/badge/Rainmeter-4.5%20or%20greater-009B72?style=for-the-badge&logo=Rainmeter) [![Downloads](https://img.shields.io/github/downloads/nitesh-prasad/Quantum-Dock/total?style=for-the-badge)](https://niteshprasad.gumroad.com/l/quantum-dock) 

![Quantum Dock](https://blogger.googleusercontent.com/img/a/AVvXsEh3GAvXppOA24ca1B6Nz8SHjI_yRp1DA59R77WEGYkNfcKHYmf_FYyK4yyQzUcut8eJh3EJVWAX9UwvZOvFGRoYEr6kTAHFWONNbBsvXzFOpR6t8snRF9-uEEEGkOLvEYvz8tal50OpolxhU2pQbABfIl68JdrcZbUnhJC0iV2HOKRsH_uJ70gmrd9V8w=s16000)

Best dock/launcher skin for Rainmeter. Lightweight with modern design. Highly customizable.

🌐 Official Product Page: <https://www.osbusters.net/2022/02/quantum-dock-rainmeter.html>

[![YouTube](https://img.shields.io/badge/osbusters-%23FF0000.svg?style=for-the-badge&logo=YouTube&logoColor=white)](https://www.youtube.com/osbusters) [![Twitter](https://img.shields.io/badge/osbustersblog-%231DA1F2.svg?style=for-the-badge&logo=Twitter&logoColor=white)](https://twitter.com/osbustersblog) [![Instagram](https://img.shields.io/badge/osbustersblog-%23E4405F.svg?style=for-the-badge&logo=Instagram&logoColor=white)](https://www.instagram.com/osbustersblog)

## Download

**Quantum Dock 2 (latest):** download the `.rmskin` file from the [Releases page](https://github.com/nitesh-prasad/Quantum-Dock/releases/latest) and double-click it to install.

[![Download](https://img.shields.io/badge/Free-DOWNLOAD-brightgreen?style=for-the-badge&logo=gumroad)](https://niteshprasad.gumroad.com/l/quantum-dock)

> **Looking for the original Quantum Dock (v1)?** It is still available: download it from the [v1.1 release](https://github.com/nitesh-prasad/Quantum-Dock/releases/tag/v1.1.0), or browse its code on the [`v1` branch](https://github.com/nitesh-prasad/Quantum-Dock/tree/v1).
> Quantum Dock 2 installs as a separate skin ("Quantum Dock 2"), so both versions can be installed side by side.

## Features of Quantum Dock 2

### New in Quantum Dock 2
- **Add apps in two clicks**: right-click the dock > *Add app...* and pick a program or shortcut
- **Real app icons**: taken straight from each program, so no image files are needed
- **Magnification**: icons grow smoothly under the cursor
- **App names on hover** and a **bounce on launch**
- **Running indicators**: a dot under apps that are open
- **Snap to any screen edge** (bottom, top, left, right) with optional **auto-hide**
- **Rounded, translucent background** with gradient and border; round all corners or each one separately
- **One simple app list** instead of hand-written skin code, kept safe across upgrades
- **Visual app manager**: reorder, rename and remove apps and change their icons in a window
- **Now playing**: album art, song and artist from Spotify, browsers and most other players, with a flowing wave progress bar and play/pause/next buttons

### Also
- Customize icon size, gaps, padding and icon angle
- Gradient/solid/transparent background with custom colors and opacity
- 60+ preloaded icons
- Settings panel: right-click the dock > *Settings...*

## Adding and editing apps

Right-click the dock and choose **Add app...** to add a program or shortcut (the dock keeps what a shortcut points to, so deleting the shortcut later does not affect the dock), or **Manage apps and icons...** to open the visual editor: drag apps to reorder them, rename or remove them, and change icons from a preset gallery or any image file.

Prefer editing by hand? **Edit app list file** opens the list. It is stored in Rainmeter's settings folder (`%APPDATA%\Rainmeter\QuantumDock2-Apps.ini`), so installing a new version never replaces your apps; `@Resources\Apps.ini` is only the starting list for new installs. Each item looks like this:

```ini
[Chrome]
Name=Google Chrome
Path=%PROGRAMFILES%\Google\Chrome\Application\chrome.exe
; Optional:
Icon=#@#Images\Internet\chrome.png
Args=--incognito
Process=chrome.exe
```

| Key | Meaning |
| --- | --- |
| `Name` | Label shown when hovering |
| `Path` | Program, shortcut, folder, website or shell command to open |
| `Icon` | Image to use. Leave it out to use the program's own icon (websites and shell commands need one) |
| `Args` | Extra arguments for the program |
| `Process` | Process name for the running dot. Defaults to the program's file name; `none` turns it off |
| `Type=Separator` | Draws a divider instead of an icon |

Items appear in the order listed. After editing the file, right-click the dock > **Refresh**.

### Some example paths

- Webpage: `https://www.google.com`
- Windows Settings: `ms-settings:`
- Control Panel: `Control`
- This PC: `Shell:::{20D04FE0-3AEA-1069-A2D8-08002B30309D}`
- Recycle Bin: `Shell:::{645FF040-5081-101B-9F08-00AA002F954E}`
- Downloads: `Shell:::{374DE290-123F-4565-9164-39C4925E467B}`
- Documents: `Shell:::{A8CDFF1C-4878-43be-B5FD-F8091C1C60D0}`

For more codes visit: <https://docs.rainmeter.net/tips/launching-windows-special-folders/>

---
### Developer Information
- **Developer :** Nitesh Prasad
- **Website :** <https://www.osbusters.net/>
- **DeviantArt :** <https://www.deviantart.com/nitesh-prasad>

---
### Credits
Special thanks to Baleg00 for [Material Taskbar](https://www.deviantart.com/baleg00/art/Material-Taskbar-1-0-675421086)

Special thanks to @Kaelri for [RainRGB](https://github.com/Kaelri/Enigma/tree/master/Skins/Enigma/@Resources/Addons/RainRGB)


## 📷 Screenshots

![Quantum Dock Screenshot 1](https://blogger.googleusercontent.com/img/a/AVvXsEgLHo5oFCuI9nniIl4ihVc7BiKy_vM7bvN5hH0SB3UyRK6JNDeGKAzrDxiOCNrpzS9vNQt_1bm3-tBNNxh6XP_p9s43QF-8iCWRtExTzhTYWE0VY3jXHmhjBVLzgMgEiZxgMkDsAHjoxQ5W4-vIQlt88CEOJoxnIfK0vOKJjRmjTXGHhS8CCftxr0sITQ=s16000)
![Quantum Dock Screenshot 2](https://blogger.googleusercontent.com/img/a/AVvXsEgmTLHteuuFx3Ju61AxmfwnHgEec2kgHoNJSi-u9fRiudiwP8K-Y1_62JJi_LiL_WgKL6Uf8Ftl_384kWFNa-HZ_VV7zOc2soPFaiE2FkHJCuKDgIAsZ4nzwFdPsiPFLgDjmfd6_Ug20NdW5LgD40inTLZ7tHltF7MmmahjJbFm7cJX3F1sAnAbPaiXkw=s16000)
![Quantum Dock Screenshot 3](https://blogger.googleusercontent.com/img/a/AVvXsEi-vkFMSdjyEeUAqneJ0mXsF2L3wpGgbfKjj7g7QBHPGXFkybg6JSdsybJSCrhIOEgDeJZ5H8w3HQB8YtvPbk2KnTTXuP-NtbDAzbh5czs7oXB6qjco856eThd1j7FKkdjUtjUCmslXfv3ye5FFiBclZoEeJdlsj6zuw2j6cvWRUbqMm-X1paECDdWVlw=s16000)
![Quantum Dock Screenshot 4](https://blogger.googleusercontent.com/img/a/AVvXsEj3blzJJbFVnxTKV5dGQRkh0eWY9eCoZiA--pMjXnbUqwqkMjbVT24ix4PmI_U3KHW2dG8OiWwlAzNnFLgOIrAlKxOSxjCqDz0UkBBgASHpnFIFb6GYH5rZdydS1i66hTR8C4zIJGl_QGE3B2m1NHmamNOX2AL0CGonkU-opWSZIrc7F2tk66oGbXtG-A=s16000)