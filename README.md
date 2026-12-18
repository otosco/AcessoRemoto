<p align="center"><a href="https://github.com/otosco/SunMoonDesk"><img src="docs/brand/banner.png" alt="SunMoonDesk - low-latency remote desktop between your PCs" width="100%"></a></p>

# SunMoonDesk

**English** · [Português](README.pt-BR.md) · [Español](README.es.md)

**Low-latency remote desktop between your PCs — Sunshine + Moonlight + Tailscale**

> Formerly called **Acesso Remoto**. It is the same project with a new name and look: if you already installed it, just run the new installer and it updates in place.

**[Download SunMoonDesk-Setup.exe](https://github.com/otosco/SunMoonDesk/releases/latest/download/SunMoonDesk-Setup.exe)** · [All releases](https://github.com/otosco/SunMoonDesk/releases)

Reach your Windows PCs from anywhere, with game-like smoothness and an AnyDesk-style login: **pick the PC, type the password, done.**

Free, no license, and no third-party server sitting in the middle of your picture. Under the hood it uses open-source programs:

| Component | Role |
|---|---|
| [Sunshine](https://github.com/LizardByte/Sunshine) | Streams this PC's screen (uses the graphics card: NVIDIA, AMD or Intel) |
| [Moonlight](https://moonlight-stream.org) | Shows the other PC's screen and sends mouse and keyboard |
| [Tailscale](https://tailscale.com) | Creates a private, encrypted network between your PCs, no router ports opened |
| [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) | Optional virtual monitor, to use a PC whose monitor is turned off |

### Why low latency

- **Hardware encoding on the host.** Sunshine uses the video encoder of the graphics card (**NVENC** on NVIDIA, **AMF** on AMD, **Quick Sync** on Intel), so each frame is compressed in a few milliseconds without loading the CPU.
- **Modern streaming.** Moonlight decodes in hardware too and can use **H.265 (HEVC)** or **AV1** when both PCs support them, at up to **120 FPS** and **4K**.
- **Direct connection.** Tailscale (WireGuard) tries to connect the two PCs **peer to peer**, so there is no intermediate server touching your video whenever a direct path is possible (otherwise it falls back to a relay, which is slower).

The program speaks **English, Portuguese (Brazil) and Spanish** and picks the language of your Windows automatically.

![Connect window](docs/img/en/conectar.png)

---

## Before you start

- Windows 10 or 11 (64-bit) with administrator permission.
- A free **Tailscale** account (you can sign in with Google, Microsoft or GitHub). **Use the same account on all your PCs.**

## 1. Install (on each PC)

1. Download **`SunMoonDesk-Setup.exe`** from the [latest release](https://github.com/otosco/SunMoonDesk/releases/latest) and double-click it.
2. Windows will ask for administrator permission: accept.
3. In the install window, leave **Virtual monitor** unchecked unless you will use the PC with its monitor turned off (it installs an extra driver, so it is an advanced option).
4. Click **Install** and watch the steps. When it asks, **sign in to Tailscale**: the browser opens by itself, and the window also shows the link.
5. Choose an **access password** for **this PC** (at least 6 characters). It is what you will type to get in from elsewhere.
6. The last screen shows **this PC's name and Tailscale IP** (with a **Copy** button). Write it down.

| Options | Progress |
|---|---|
| ![Install options](docs/img/en/instalador-opcoes.png) | ![Install progress](docs/img/en/instalador-progresso.png) |

| Access password | Done |
|---|---|
| ![Access password window](docs/img/en/senha.png) | ![Install finished](docs/img/en/instalador-final.png) |

> You can run the installer again without fear: it does not duplicate anything. Running it again is also how you **update** to a new version. To only change the password, use **Change access password** in the Connect window (see below).

### "Windows protected your PC" (SmartScreen)

The first time you run the `.exe`, Windows may show a blue **"Windows protected your PC"** screen. That happens because the file has no paid code-signing certificate (which costs hundreds of dollars a year), not because anything is wrong. To continue:

1. Click **More info**.
2. Click **Run anyway**.

If you want to be sure the file is the one published here, check its SHA-256 fingerprint. The release page shows the expected value. In PowerShell, in the folder where you downloaded it:

```powershell
Get-FileHash .\SunMoonDesk-Setup.exe -Algorithm SHA256
```

The `Hash` it prints must be identical to the SHA-256 in the release notes. If it is not, do not run the file.

## 2. Connect

1. Open **SunMoonDesk** (icon on the Desktop or in the Start menu; it opens the Connect window).
2. Pick the PC from the list (it shows which ones are online).
3. Type **that PC's access password** and keep **"Remember on this PC"** checked.
4. Click **Connect**. The other PC's screen opens.

The first time, it pairs by itself in a few seconds. After that, just pick the PC and click Connect.

**Shortcuts while connected (Moonlight):**

| Shortcut | What it does |
|---|---|
| `Ctrl + Alt + Shift + Q` | Disconnect |
| `Ctrl + Alt + Shift + Z` | Release mouse and keyboard |
| `Ctrl + Alt + Shift + X` | Toggle full screen / window |
| `Ctrl + Alt + Shift + S` | Show statistics (latency, FPS) |
| `Ctrl + Alt + Shift + D` | Minimize the stream window |
| `Ctrl + Alt + Shift + V` | Type this PC's clipboard text on the other PC (paste) |
| `Ctrl + Alt + Shift + M` | Toggle mouse mode (pointer capture or direct control) |
| `Ctrl + Alt + Shift + C` | Show/hide this PC's cursor in remote-desktop mouse mode |
| `Ctrl + Alt + Shift + L` | Lock/unlock the mouse to the video area (requires "Optimize mouse for remote desktop" in Moonlight settings) |

**Touch screens (touch laptop, phone, tablet):** in *trackpad* mode, swipe to move the cursor, 1-finger tap = click, hold 1 finger and tap another = right click, 2-finger drag = scroll. On phones, a 3-finger tap opens the keyboard.

Full official list: [Moonlight setup guide](https://github.com/moonlight-stream/moonlight-docs/wiki/Setup-Guide#keyboardmousegamepad-input-options).

### The "This PC" panel

At the bottom of the Connect window:

- **This PC**: its name and Tailscale IP, with a **Copy** button (copies `name (IP)`, handy to send to a friend).
- **Change access password**: asks for administrator permission and opens the password window. The password is applied and checked for you (takes up to about a minute and a half, because Sunshine restarts).
- **Pair phone / tablet**: shows this PC's IP (or another PC on your network) with a QR code and sends the PIN that the phone's Moonlight displayed (see "From a phone or tablet").
- **Update notice**: when a new version is published, a link appears at the bottom ("New version X available"). It only looks at GitHub's public release page; with no internet, nothing happens.

## 3. Use with friends or family

Each person installs on their own PCs, with their **own Tailscale account** and **own passwords**. PCs from different accounts cannot see each other. That is on purpose.

To let a friend reach **one** of your PCs:

1. Open [login.tailscale.com/admin/machines](https://login.tailscale.com/admin/machines).
2. On the PC you want to lend, click **⋯ → Share** and send the invite to your friend.
3. Your friend accepts, and your PC shows up in their Connect list.
4. Give them that PC's **access password**.

They see **only** that PC, not the rest of your network. To cut access, remove the share in the same place and change the access password.

## From a phone or tablet (iPhone or Android)

1. On the phone, install the **Tailscale** and **Moonlight** apps and sign in to Tailscale with the same account.
2. In Moonlight, tap **+**, type the PC's IP (`100.x.x.x`) and tap the PC that appears. Moonlight shows a **4-digit PIN**.
3. On the PC, open **Connect** and click **Pair phone / tablet**. The window shows the IP in large letters (with a **Copy** button and a QR code you can read with the camera), and lets you choose which PC the phone will access. Type the PIN and click **Pair**.

![Pair phone / tablet window](docs/img/en/parear-celular.png)

Done: on the phone, tap the PC to connect. You only do this once per device.

> Plan B, without the program: in the phone's browser open `https://<PC IP>:47990/pin`, sign in with user **`acesso`** and the access password, and type the PIN.

---

## Is it safe?

- **Two barriers.** To reach your PC, a person must be on your Tailscale network (only your devices and whoever you shared with) **and** know that PC's access password.
- **Nothing exposed to the internet.** No router ports are opened. The Sunshine panel only answers to the PC itself and the Tailscale network (a Windows Firewall rule enforces that).
- **Everything encrypted.** Tailscale builds an encrypted tunnel (WireGuard) straight between the PCs, and pairing uses certificates.
- **Password protected.** The password remembered by Connect is encrypted by Windows (DPAPI) and only opens under your user. No log records passwords.
- **This repository holds no data** about whoever installs: name, IP, account and password stay only on each person's PCs. The screenshots here use made-up names and IPs.

**Recommendations:** use an access password different from your Windows password, do not share your Tailscale account, and change the access password if someone should no longer get in.

---

## Common problems

| Symptom | What to do |
|---|---|
| The PC is not in the list | It must be on and signed in to Tailscale with the **same account** (or shared with you). Click **Refresh**. |
| "Wrong password" | Check the access password **of the other PC**. If forgotten, open Connect on that PC and use **Change access password**. |
| "I could not reach…" | The other PC is off, offline or has Tailscale disconnected (icon near the clock). |
| The PC shows as online but will not connect | Its Sunshine did not answer. On the other PC: run the SunMoonDesk installer again (it opens the firewall for Tailscale and restarts Sunshine). If it has an antivirus with its own firewall, allow Sunshine there. |
| The pairing request never shows up / "unexpected PC" (`Found unexpected PC`) | It happens when the other PC changed identity (for example Sunshine was reinstalled, or the password was changed with an old version) and Moonlight still keeps its old entry. From v1.3.2 on, **Connect fixes it by itself**: it detects this, removes only that PC from Moonlight's list and pairs again. Manual plan B: open Moonlight, right-click the PC and choose **Delete PC**; then connect again with Connect. |
| Choppy picture | In Moonlight, ⚙ → lower the **bitrate** (e.g. 10–20 Mbps) or the resolution. |
| Black screen with the monitor off | Run the installer again, tick **Virtual monitor** (advanced) and install. |
| Installer window does not appear | Run `Instalar.bat -SemJanela` (from the zip) to see the console version; the log is at `C:\ProgramData\AcessoRemoto\instalar.log`. |

**Logs (none contains passwords).** The data folders keep the old name `AcessoRemoto` on purpose, so installs made before the rename update in place:
- Installer: `C:\ProgramData\AcessoRemoto\instalar.log`
- Connect: `%LOCALAPPDATA%\AcessoRemoto\conectar.log`

## Uninstall

Open **Settings → Apps → Installed apps → SunMoonDesk → Uninstall**. A window lets you choose what to remove:

![Uninstaller](docs/img/en/desinstalador.png)

- **SunMoonDesk** (shortcuts, program folder, the panel firewall rule, remembered passwords): always.
- **Sunshine**, **Moonlight** and the **virtual monitor** (if installed): checked by default.
- **Tailscale**: **unchecked** by default, because removing it cuts remote access (and other programs of yours may use it).

It asks for confirmation before doing anything.

---

<details>
<summary>For people who want to tinker with the code</summary>

- `src/instalar.ps1`: installer with a window (winget, service, firewall, encoder by GPU, Tailscale, access password, shortcuts, "Apps" entry). Switches: `-SemJanela` (console), `-MonitorVirtual` / `-SemMonitorVirtual`, `-SenhaAcesso`, `-SoSenha`, `-Idioma pt|en|es`.
- `src/conectar.ps1`: the Connect window (Tailscale list, automatic pairing, Moonlight, "This PC" panel, update notice).
- `src/desinstalar.ps1`: the uninstaller registered in Windows Apps.
- `src/idioma.ps1`: translations (`T 'key'`; tables for pt, en, es). `src/comum.ps1`: shared helpers. `src/tema.ps1`: the visual theme (palette, drawn controls, header). `src/sunmoondesk.ico`: the icon (brand images in `docs/brand`). `src/versao.txt`: the single version number.
- `build.ps1`: builds `dist/SunMoonDesk-Setup.exe` (IExpress, built into Windows) and `dist/SunMoonDesk.zip`.
- `tools/testes.ps1`: tests (parse, language keys, pure functions, windows in demo mode, no real data in the screenshots; `-ComBuild` also builds and unpacks the exe). `tools/gerar-prints.ps1`: regenerates `docs/img` from the real windows with made-up data (`-Demo`).
- Releases: push a `vX.Y.Z` tag matching `src/versao.txt`; `.github/workflows/release.yml` builds the exe and publishes it with its SHA-256.

Only PowerShell 5.1 and tools that already ship with Windows; nothing to install to build.
</details>

## License

[MIT](LICENSE)
