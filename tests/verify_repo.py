"""Automated verification suite for TrashCan OS repository."""

from __future__ import annotations

import configparser
import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

EXPECTED_FILES = [
    ".gitignore",
    ".gitattributes",
    ".github/workflows/build-iso.yml",
    "README.md",
    "config/remote.env.example",
    "profiles/macpro61-d700.conf",
    "profiles/generic-x86_64.conf",
    "overlay/etc/modprobe.d/amdgpu-d700.conf",
    "overlay/etc/modprobe.d/binder-linux.conf",
    "overlay/etc/modprobe.d/broadcom-blacklist.conf",
    "overlay/etc/modules-load.d/trashcan-os.conf",
    "overlay/etc/mbpfan.conf",
    "overlay/etc/ssh/sshd_config.d/00-trashcan.conf",
    "overlay/etc/ssh/authorized_keys_trashcan",
    "overlay/etc/skel/.ssh/authorized_keys",
    "overlay/etc/lightdm/lightdm.conf.d/50-trashcan-os.conf",
    "overlay/etc/lightdm/lightdm-gtk-greeter.conf",
    "overlay/usr/share/wayland-sessions/trashcan-desktop.desktop",
    "overlay/usr/share/wayland-sessions/trashcan-dedicated.desktop",
    "overlay/etc/systemd/system/trashcan-gpu-bind.service",
    "overlay/etc/systemd/system/trashcan-ssh-ready.service",
    "overlay/etc/systemd/system/trashcan-firstboot-wifi.service",
    "overlay/etc/systemd/system/cylintlyne-worker.service",
    "overlay/etc/profile.d/trashcan-android-sdk.sh",
    "overlay/etc/skel/.config/labwc/rc.xml",
    "overlay/etc/skel/.config/labwc/autostart",
    "overlay/etc/skel/.config/labwc/menu.xml",
    "overlay/etc/skel/.config/waybar/config",
    "overlay/etc/skel/.config/waybar/style.css",
    "overlay/etc/skel/.config/fuzzel/fuzzel.ini",
    "overlay/usr/share/applications/trashcan-dedicated-mode.desktop",
    "overlay/usr/share/applications/trashcan-install-apk.desktop",
    "overlay/usr/share/applications/trashcan-diagnostics.desktop",
    "overlay/usr/share/applications/trashcan-install-ssd.desktop",
    "overlay/usr/local/bin/trashcan-gpu-bind",
    "overlay/usr/local/bin/trashcan-ssh-ready",
    "overlay/usr/local/bin/trashcan-session-desktop",
    "overlay/usr/local/bin/trashcan-session-dedicated",
    "overlay/usr/local/bin/trashcan-waydroid-fullui",
    "overlay/usr/local/bin/trashcan-android-mode",
    "overlay/usr/local/bin/trashcan-play-cert",
    "overlay/usr/local/bin/trashcan-diag",
    "overlay/usr/local/bin/trashcan-firstboot-wifi",
    "overlay/usr/local/bin/trashcan-waydroid-setup",
    "overlay/usr/local/bin/trashcan-cylintlyne-run",
    "overlay/usr/local/bin/trashcan-cylintlyne-setup",
    "overlay/usr/local/bin/trashcan-android-sdk-setup",
    "overlay/usr/local/bin/trashcan-build-apk",
    "scripts/install.sh",
    "scripts/setup-waydroid.sh",
    "scripts/setup-cylintlyne-worker.sh",
    "scripts/setup-android-sdk.sh",
    "scripts/install-to-disk.sh",
    "iso/Dockerfile",
    "iso/build-iso.sh",
    "iso/build-iso-windows.ps1",
    "remote/deploy-remote.ps1",
    "remote/deploy-remote.sh",
    "remote/debug-remote.ps1",
    "remote/sync-cylintlyne-worker.ps1",
]

LF_EXTENSIONS = {
    ".sh",
    ".conf",
    ".cfg",
    ".toml",
    ".xml",
    ".css",
    ".ini",
    ".service",
    ".desktop",
    ".list",
    ".yml",
}

LF_EXACT = {
    "overlay/etc/skel/.config/labwc/autostart",
    "overlay/etc/skel/.config/waybar/config",
    "overlay/etc/ssh/authorized_keys_trashcan",
    "overlay/etc/skel/.ssh/authorized_keys",
    "iso/Dockerfile",
}


def fail(errors: list[str], msg: str) -> None:
    print(f"[FAIL] {msg}")
    errors.append(msg)


def check_files(errors: list[str]) -> None:
    for rel in EXPECTED_FILES:
        path = ROOT / rel
        if not path.is_file():
            fail(errors, f"Missing expected file: {rel}")


def check_lf_line_endings(errors: list[str]) -> None:
    checked = 0
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(ROOT).as_posix()
        is_bin_helper = rel.startswith("overlay/usr/local/bin/")
        if path.suffix in LF_EXTENSIONS or rel in LF_EXACT or is_bin_helper:
            data = path.read_bytes()
            checked += 1
            if b"\r" in data:
                fail(errors, f"CRLF detected in Linux file: {rel}")
    print(f"[OK] Checked LF line endings on {checked} Linux files")


def check_syntax(errors: list[str]) -> None:
    # XML
    for rel in ("overlay/etc/skel/.config/labwc/rc.xml", "overlay/etc/skel/.config/labwc/menu.xml"):
        try:
            ET.parse(ROOT / rel)
        except ET.ParseError as exc:
            fail(errors, f"Invalid XML in {rel}: {exc}")

    # JSON
    try:
        json.loads((ROOT / "overlay/etc/skel/.config/waybar/config").read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        fail(errors, f"Invalid JSON in waybar/config: {exc}")

    # INI-style configs (.conf, .ini, .service, .desktop)
    ini_files = [
        "overlay/etc/mbpfan.conf",
        "overlay/etc/lightdm/lightdm.conf.d/50-trashcan-os.conf",
        "overlay/etc/lightdm/lightdm-gtk-greeter.conf",
        "overlay/usr/share/wayland-sessions/trashcan-desktop.desktop",
        "overlay/usr/share/wayland-sessions/trashcan-dedicated.desktop",
        "overlay/etc/skel/.config/fuzzel/fuzzel.ini",
        "overlay/etc/systemd/system/trashcan-gpu-bind.service",
        "overlay/etc/systemd/system/trashcan-ssh-ready.service",
        "overlay/etc/systemd/system/trashcan-firstboot-wifi.service",
        "overlay/etc/systemd/system/cylintlyne-worker.service",
        "overlay/usr/share/applications/trashcan-dedicated-mode.desktop",
        "overlay/usr/share/applications/trashcan-install-apk.desktop",
        "overlay/usr/share/applications/trashcan-diagnostics.desktop",
        "overlay/usr/share/applications/trashcan-install-ssd.desktop",
    ]
    for rel in ini_files:
        # systemd unit files permit repeated directives (e.g., multiple EnvironmentFile= entries)
        parser = configparser.ConfigParser(interpolation=None, strict=not rel.endswith(".service"))
        parser.optionxform = str
        try:
            with (ROOT / rel).open("r", encoding="utf-8") as fh:
                parser.read_file(fh)
        except configparser.Error as exc:
            fail(errors, f"Invalid INI in {rel}: {exc}")

    print("[OK] Parsed XML, TOML, JSON, and INI config files")


def check_cross_references(errors: list[str]) -> None:
    ref_sources = [
        ROOT / "overlay/usr/share/wayland-sessions/trashcan-desktop.desktop",
        ROOT / "overlay/usr/share/wayland-sessions/trashcan-dedicated.desktop",
        ROOT / "overlay/etc/systemd/system/trashcan-gpu-bind.service",
        ROOT / "overlay/etc/systemd/system/trashcan-ssh-ready.service",
        ROOT / "overlay/etc/systemd/system/trashcan-firstboot-wifi.service",
        ROOT / "overlay/etc/systemd/system/cylintlyne-worker.service",
        ROOT / "overlay/etc/skel/.config/labwc/rc.xml",
        ROOT / "overlay/etc/skel/.config/labwc/menu.xml",
        ROOT / "overlay/etc/skel/.config/labwc/autostart",
        ROOT / "overlay/etc/skel/.config/waybar/config",
        ROOT / "overlay/usr/share/applications/trashcan-dedicated-mode.desktop",
        ROOT / "overlay/usr/share/applications/trashcan-install-apk.desktop",
        ROOT / "overlay/usr/share/applications/trashcan-diagnostics.desktop",
        ROOT / "overlay/usr/share/applications/trashcan-install-ssd.desktop",
    ]
    pattern = re.compile(r"/usr/local/bin/(trashcan-[a-z0-9-]+)")
    refs: set[str] = set()
    for src in ref_sources:
        text = src.read_text(encoding="utf-8")
        for match in pattern.findall(text):
            refs.add(match)
            target = ROOT / "overlay/usr/local/bin" / match
            if not target.is_file():
                fail(errors, f"Missing /usr/local/bin/{match} referenced from {src.relative_to(ROOT).as_posix()}")
    print(f"[OK] Verified {len(refs)} unique /usr/local/bin/trashcan-* cross-references")


def check_gitignore(errors: list[str]) -> None:
    text = (ROOT / ".gitignore").read_text(encoding="utf-8")
    for pattern in ("config/remote.env", "iso/out/*.iso"):
        if pattern not in text:
            fail(errors, f".gitignore missing pattern: {pattern}")
    print("[OK] Verified .gitignore secret and ISO exclusions")


def check_powershell_ast(errors: list[str]) -> None:
    ps_files = [
        ROOT / "iso/build-iso-windows.ps1",
        ROOT / "remote/deploy-remote.ps1",
        ROOT / "remote/debug-remote.ps1",
        ROOT / "remote/sync-cylintlyne-worker.ps1",
    ]
    for psf in ps_files:
        cmd = (
            "$tokens = $null; $errs = $null; "
            f"[void][System.Management.Automation.Language.Parser]::ParseFile('{psf}', [ref]$tokens, [ref]$errs); "
            "if ($errs.Count -gt 0) { $errs | ForEach-Object { Write-Output $_.ToString() }; exit 1 }"
        )
        res = subprocess.run(
            ["powershell", "-NoProfile", "-Command", cmd],
            capture_output=True,
            text=True,
            timeout=15,
        )
        if res.returncode != 0:
            fail(errors, f"PowerShell syntax error in {psf.relative_to(ROOT).as_posix()}: {res.stdout.strip()} {res.stderr.strip()}")
    print(f"[OK] Validated PowerShell AST for {len(ps_files)} scripts")


def check_bash_syntax(errors: list[str]) -> None:
    sh_files = [
        *(ROOT / "overlay/usr/local/bin").iterdir(),
        ROOT / "overlay/etc/profile.d/trashcan-android-sdk.sh",
        ROOT / "scripts/install.sh",
        ROOT / "scripts/setup-waydroid.sh",
        ROOT / "scripts/setup-cylintlyne-worker.sh",
        ROOT / "scripts/setup-android-sdk.sh",
        ROOT / "scripts/install-to-disk.sh",
        ROOT / "iso/build-iso.sh",
        ROOT / "remote/deploy-remote.sh",
    ]
    # Test if bash is available directly without blocking on missing WSL distros
    bash_exe = None
    for candidate in ("bash",):
        probe = subprocess.run(
            ["powershell", "-NoProfile", "-Command", f"(Get-Command {candidate} -ErrorAction SilentlyContinue).Source"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        found = probe.stdout.strip()
        if found:
            bash_exe = found
            break

    if not bash_exe:
        print("[SKIP] bash not installed on Windows host; skipping bash -n check")
        return

    # On Windows, System32\bash.exe is a WSL shim that fails fast when no distro exists
    test_run = subprocess.run([bash_exe, "-c", "echo ok"], capture_output=True, text=True, timeout=10)
    if test_run.returncode != 0:
        print("[SKIP] No WSL Linux distro installed yet; skipping bash -n check")
        return

    for shf in sh_files:
        res = subprocess.run([bash_exe, "-n", str(shf)], capture_output=True, text=True, timeout=10)
        if res.returncode != 0:
            fail(errors, f"bash -n failed on {shf.relative_to(ROOT).as_posix()}: {res.stderr.strip()}")
    print(f"[OK] Validated bash -n syntax for {len(sh_files)} shell scripts")


def check_workflow_and_livebuild(errors: list[str]) -> None:
    wf_path = ROOT / ".github/workflows/build-iso.yml"
    wf_text = wf_path.read_text(encoding="utf-8")
    try:
        import yaml  # type: ignore

        data = yaml.safe_load(wf_text)
        if not isinstance(data, dict) or "jobs" not in data or "build-iso" not in data["jobs"]:
            fail(errors, "Invalid GitHub Actions workflow structure in .github/workflows/build-iso.yml")
    except ImportError:
        for required in ("name:", "workflow_dispatch:", "runs-on: ubuntu-latest", "actions/upload-artifact@v4", "gh release upload"):
            if required not in wf_text:
                fail(errors, f"Workflow missing expected token: {required}")

    build_iso_text = (ROOT / "iso/build-iso.sh").read_text(encoding="utf-8")
    if "--architectures amd64" not in build_iso_text:
        fail(errors, "iso/build-iso.sh must pass '--architectures amd64' (plural)")
    if re.search(r"--architecture\s+amd64", build_iso_text):
        fail(errors, "iso/build-iso.sh still contains singular '--architecture amd64'")
    if '--bootloaders "grub-pc,grub-efi"' not in build_iso_text:
        fail(errors, "iso/build-iso.sh should pass '--bootloaders \"grub-pc,grub-efi\"'")
    for required in ("nottyautologin", "libpam-systemd", "lightdm", "dbus-user-session", "seatd", "sshd -t"):
        if required not in build_iso_text:
            fail(errors, f"iso/build-iso.sh missing required live desktop token: {required}")
    print("[OK] Validated GitHub Actions workflow and live-build flags")


def main() -> int:
    errors: list[str] = []
    check_files(errors)
    check_lf_line_endings(errors)
    check_syntax(errors)
    check_cross_references(errors)
    check_gitignore(errors)
    check_workflow_and_livebuild(errors)
    check_powershell_ast(errors)
    check_bash_syntax(errors)

    if errors:
        print(f"\nVerification failed with {len(errors)} error(s).")
        return 1
    print("\nALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
