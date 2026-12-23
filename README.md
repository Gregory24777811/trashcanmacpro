# TrashCan OS — Lightweight Dual-Mode Wayland + Android OS for Late 2013 Mac Pro (`MacPro6,1`)

A lightweight, hardware-accelerated custom OS setup built on **Debian 13 (`trixie`, Linux 6.12 LTS)** targeting the maxed-out **Late 2013 Mac Pro (`MacPro6,1`, 12-core Xeon, 64 GB RAM, Dual AMD FirePro D700)**. It runs Android APKs via **Waydroid (GAPPS / Google Play Store + `libndk` ARM translation)** and ships **both**:

1. **Automated Provisioning & Bare-Metal Disk Installer** ([scripts/install.sh](scripts/install.sh), [scripts/install-to-disk.sh](scripts/install-to-disk.sh))
2. **Custom Bootable Hybrid ISO Builder** ([iso/build-iso.sh](iso/build-iso.sh), [iso/build-iso-windows.ps1](iso/build-iso-windows.ps1))

Reusable hardware profiles (`profiles/macpro61-d700.conf` and `profiles/generic-x86_64.conf`) keep Mac Pro quirks isolated so you can reuse the core OS on other x86_64 machines later without changes.

---

## Dual-Mode Architecture

| Mode | Stack | Experience |
| --- | --- | --- |
| **Desktop Mode** *(Default)* | `labwc` + `waybar` + `fuzzel` + `foot` + `thunar` + **Waydroid Multi-Window** | Full mouse-and-keyboard desktop (~200 MB host RAM overhead). Each Android APK opens in its own resizable window alongside native Linux apps. |
| **Dedicated Mode** *(Switchable)* | `cage` + **Waydroid Full-UI** | SteamOS-style pure fullscreen Android session selectable from the **LightDM** login screen (`Dedicated Android Mode`) or toggled from Desktop Mode via the taskbar `Android` button / `Super+A`. |

---

## Understanding Your Dual AMD FirePro D700 GPUs

Your `MacPro6,1` has **two AMD FirePro D700 (Tahiti XT / GCN 1.0)** GPUs:

- **Slot 2 (GPU B)** drives all **6 Thunderbolt 2 ports + HDMI**, so it natively handles **dual or multi-monitor setups** (spread high-resolution displays across separate Thunderbolt buses for stability).
- **Slot 1 (GPU A)** showing **"No Display Connected"** is completely normal—it has no physical display outputs routed to it and acts as a headless compute GPU.

What TrashCan OS configures automatically:
- Forces modern **`amdgpu`** (`radeon.si_support=0 amdgpu.si_support=1` + `/etc/modprobe.d/amdgpu-d700.conf`) instead of legacy `radeon` so Mesa + **RADV Vulkan** hardware acceleration works cleanly.
- Runs `trashcan-gpu-bind.service` before login and before `waydroid-container` to detect the display-connected D700, resolve its exact `/dev/dri/renderD*` node, and pin both `labwc`/`cage` (`WLR_DRM_DEVICES`) and Waydroid (`drm_device` + LXC `config_nodes`) to it.
- Note: **`amdgpu.dc=1` is intentionally omitted** because Display Core can cause black screens on Tahiti (GCN 1.0) hardware.
- Enables **`applesmc` + `mbpfan`** for quiet, safe thermal control of the Mac Pro's single central fan (auto-tuning RPM bounds from `sysfs` during install).

---

## Wireless / Remote Setup (`config/remote.env`)

You only need to sit in front of the Mac Pro for ~2 minutes to boot the USB installer once (hold the **Option** key at startup). After that, installation, Waydroid provisioning, and debugging can happen over Wi-Fi or Ethernet via SSH (`trashcanos.local`).

Before building the ISO or deploying:

```powershell
Copy-Item config\remote.env.example config\remote.env
```

Fill in `WIFI_SSID`, `WIFI_PSK`, `TARGET_PASSWORD`, and/or `SSH_PUBLIC_KEY` (keep `config/remote.env` local—it is gitignored).

---

## Path A: Bootable Custom ISO (Cloud Build via GitHub Actions — Recommended for Rufus)

If your Windows PC doesn't have WSL2/Docker virtualization enabled, push this repo to GitHub and let **GitHub Actions** ([.github/workflows/build-iso.yml](.github/workflows/build-iso.yml)) compile `trashcan-os-macpro61-amd64.iso` on a free Linux runner (~8–12 minutes):

1. Open the repo's **Releases** page (`latest-iso`) and download **`trashcan-os-macpro61-amd64.iso`** directly (also uploaded as a workflow artifact under **Actions**).
2. Flash it to your USB stick in **Rufus** using **DD Image mode** (GPT / UEFI).
3. Plug the USB into the Mac Pro, hold **Option (`⌥`)** at power-on, and select **`EFI Boot`**.
   - **Auto-login live desktop:** boots straight into **Desktop Mode** as user **`trashcan`** (password **`trashcan`**, passwordless `sudo`).
   - **Built-in Mac Pro Wi-Fi:** includes `broadcom-sta-dkms` (`wl`) for the BCM4360 (`14e4:43a0`) card—click the NetworkManager tray icon to join your Wi-Fi!
   - **Install to internal SSD:** click the gold **Install SSD** button on the bottom taskbar (or right-click the desktop → **Install TrashCan OS to SSD**), or SSH in (`ssh trashcan@trashcanos.local`) and run `sudo bash /opt/trashcan-os/scripts/install-to-disk.sh`.
4. After rebooting from the internal SSD, finish optional runtimes:
   ```bash
   sudo /usr/local/bin/trashcan-waydroid-setup
   sudo /usr/local/bin/trashcan-cylintlyne-setup
   sudo /usr/local/bin/trashcan-android-sdk-setup
   ```

### Local ISO Build (Optional — Linux / WSL2 / Docker)

1. **Build the ISO** on Windows (requires WSL2 Debian or Docker):
   ```powershell
   # If you don't have a WSL2 distro installed yet (run as Administrator once):
   wsl --install -d Debian

   # Build the ISO -> iso\out\trashcan-os-macpro61-amd64.iso
   .\iso\build-iso-windows.ps1
   ```
   *(On native Linux, run `sudo bash iso/build-iso.sh`.)*
2. **Flash to USB** with **Rufus** (DD mode) or **BalenaEtcher**.
3. **Boot the Mac Pro** holding **Option (`⌥`)** and select `EFI Boot`.
4. **SSH in remotely from Windows** (wired or Wi-Fi):
   ```powershell
   ssh trashcan@trashcanos.local
   ```
5. **Install to internal SSD** (Apple EFI-safe GRUB with `--removable` fallback):
   ```bash
   sudo bash /opt/trashcan-os/scripts/install-to-disk.sh
   # Pick your internal drive (e.g. /dev/sda or /dev/nvme0n1), then:
   sudo bash /opt/trashcan-os/scripts/install-to-disk.sh --target /dev/sda
   ```
6. Remove the USB, reboot, SSH back in, and finish optional runtime setups (Waydroid GAPPS + `libndk`, Cylintlyne 99 worker venv, and Android SDK):
   ```bash
   sudo /usr/local/bin/trashcan-waydroid-setup
   sudo /usr/local/bin/trashcan-cylintlyne-setup
   sudo /usr/local/bin/trashcan-android-sdk-setup
   ```

---

## Path B: Automated Provisioning Script (Over Fresh Debian 13)

1. Install **Debian 13 (`trixie`) netinst** on the Mac Pro (minimal system + **SSH server** checked).
2. From this Windows PC, deploy everything remotely in one command:
   ```powershell
   .\remote\deploy-remote.ps1 -HostName trashcanos.local -User trashcan
   ```
   *(Use `-Profile generic-x86_64` on non-Mac machines, `-ArmTranslator libhoudini` if a specific APK prefers Houdini, or `-SkipWaydroidInit` to defer downloading the Android image.)*
3. Reboot the Mac Pro: `ssh trashcan@trashcanos.local "sudo reboot"`.

---

## Remote Wireless Debugging

Pull a complete hardware/driver/Waydroid/journal diagnostic bundle back to `logs/remote-debug-<timestamp>.txt`:

```powershell
.\remote\debug-remote.ps1 -HostName trashcanos.local -User trashcan
```

---

## Everyday Controls & Shortcuts

- **`Super+D`** or taskbar **`Apps`**: Launch Linux & Android apps (`fuzzel`)
- **`Super+Return`**: Terminal (`foot`)
- **`Super+E`**: File manager (`thunar`)
- **`Super+A`** or taskbar **`Android`**: Toggle Waydroid Fullscreen / Multi-Window (right-click taskbar button to sideload an APK)
- **`Super+P`** or taskbar **`Displays`**: Monitor layout (`nwg-displays` or `wlr-randr`)
- **`Print`**: Area screenshot saved to `~/screenshot-*.png`
- **Switch Desktop ↔ Dedicated Mode**: Click **`Session`** on the taskbar (or logout) and pick `trashcan-session-desktop` or `trashcan-session-dedicated` at the login screen.

### One-Time Google Play Certification (GAPPS)

1. Launch Android once and wait ~30 seconds for Google Play Services to initialize.
2. Run `trashcan-play-cert`.
3. Paste the printed GSF **Android ID** into `https://www.google.com/android/uncertified`.
4. Restart the Waydroid session (or reboot) and wait a few minutes before signing in to Google Play.

---

## Cylintlyne 99 LAN Render Worker (Port `7861`)

TrashCan OS includes **`ffmpeg`**, an isolated Linux `x86_64` Python ONNX Runtime venv (`flask`, `numpy`, `pillow`, `onnxruntime`, `scipy`, `requests`), and an auto-starting **`cylintlyne-worker.service`** bound to `0.0.0.0:7861`:

1. Set up the worker runtime on the Mac Pro (already run automatically by `scripts/install.sh` unless `--skip-cylintlyne-worker` is passed):
   ```bash
   sudo /usr/local/bin/trashcan-cylintlyne-setup
   ```
2. Upload your downloaded `Cylintlyne 99 - Mac Pro Render Worker` folder (`worker_node.py`, `backend/sd_turbo_onnx.py`, and `models/sd-turbo-onnx/`) from Windows in one command:
   ```powershell
   .\remote\sync-cylintlyne-worker.ps1 -WorkerDir "C:\path\to\Cylintlyne-Worker"
   ```
3. In Cylintlyne 99 Video Lab on your iMac, point the LAN worker URL to **`http://trashcanos.local:7861`**.

Check worker status and port `7861` reachability anytime with `trashcan-diag`.

---

## Build & Install Android APKs Directly on the Mac Pro Terminal

TrashCan OS installs **`default-jdk-headless`** (Java 21 on Debian 13 Trixie) and configures **`/opt/android-sdk`** (`cmdline-tools/latest`, `platform-tools`, `platforms;android-35`, `build-tools;35.0.0`) with global exports in `/etc/profile.d/trashcan-android-sdk.sh`:

1. Install the SDK toolchain (already run automatically by `scripts/install.sh` unless `--skip-android-sdk` is passed):
   ```bash
   sudo /usr/local/bin/trashcan-android-sdk-setup
   source /etc/profile.d/trashcan-android-sdk.sh
   ```
2. Build an APK directly on the Mac Pro and auto-install it straight into Waydroid (supports both custom `build_apk.sh` / `android/build_apk.sh` projects like Cylintlyne 99 and standard `./gradlew` Android projects):
   ```bash
   trashcan-build-apk /path/to/android-project
   # Optional: build without installing, or build release variant for Gradle projects
   trashcan-build-apk /path/to/android-project --no-install
   trashcan-build-apk /path/to/gradle-project --variant release
   ```

---

## Troubleshooting

- **Black screen on boot with dual D700s:** Press `e` at the GRUB menu, append `amdgpu.dc=0` (keeps hardware acceleration via legacy non-DC modesetting) or `nomodeset` (temporary recovery only) to the `linux` line, and boot. Verify `/lib/firmware/amdgpu/tahiti_*.bin` exists via `trashcan-diag`.
- **Android APK fails to launch or crashes:** Run `trashcan-diag` to verify `binder_linux` and `drm_device` binding; if a specific ARM game dislikes `libndk`, re-run `sudo /usr/local/bin/trashcan-waydroid-setup --arm-translator libhoudini`.
- **Check fan & temperatures:** Run `trashcan-diag` or `journalctl -u mbpfan -n 50`.
