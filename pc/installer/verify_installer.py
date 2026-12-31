#!/usr/bin/env python3
"""Check the PC installer and the Linux packaging without building them.

    python pc/installer/verify_installer.py [--inno-dir "C:/Program Files (x86)/Inno Setup 6"]

With --inno-dir, every offered language's message file is also compared with the
compiler's own Default.isl. On Linux, linux/install.sh is run in a throwaway home.
Standard library only.
"""

import argparse
import os
import pathlib
import re
import stat
import struct
import subprocess
import sys
import tempfile

PC = pathlib.Path(__file__).resolve().parents[1]
INSTALLER = PC / "installer"
LINUX = PC / "linux"
NOTE_KEYS = ("UsageNotesCaption", "UsageNotesDescription", "UsageNotesSub", "UsageNotesBody")
FALLBACK_LOCALES = {"hi-IN", "id-ID", "ro-RO"}
LANGUAGE_COUNT = 20
ICO_BITMAPS = (16, 20, 24, 32, 48)
ICO_PNGS = (64, 128, 256)

errors: list[str] = []


def check(ok: object, message: str) -> None:
    if not ok:
        errors.append(message)


def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8-sig")


def messages(path: pathlib.Path) -> dict[str, str]:
    """The entries of [Messages] and [CustomMessages] in an .isl or .iss file."""
    found: dict[str, str] = {}
    section = ""
    for line in read(path).splitlines():
        text = line.strip()
        if text.startswith("["):
            section = text.lower()
        elif section in ("[messages]", "[custommessages]") and "=" in text and text[0] not in ";#":
            key, value = text.split("=", 1)
            check(key not in found, f"{path.name}: {key} is there twice")
            found[key] = value
    found.pop("TranslatorNote", None)
    return found


def languages(iss: str) -> dict[str, str]:
    return dict(re.findall(r'^Name: "(\w+)"; MessagesFile: "([^"]+)"$', iss, re.M))


def check_script(iss: str) -> None:
    for line in (
        "AppId={{9A6E4D12-5C8B-4E73-A10F-3B8E2C6D1A09}",
        "PrivilegesRequired=lowest",
        "PrivilegesRequiredOverridesAllowed=dialog",
        r"LicenseFile=..\LICENSE",
        r"SetupIconFile=..\assets\icon\kotone.ico",
        r"UninstallDisplayIcon={app}\{#AppExe}",
        "WizardStyle=modern dynamic",
        'Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"',
        r'Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon',
        r'Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"',
        r'Type: filesandordirs; Name: "{userappdata}\kotone\data\updates"',
        r'Type: files; Name: "{userprograms}\{#AppName}\{#AppName}.lnk"',
        r'Type: dirifempty; Name: "{userprograms}\{#AppName}"',
        r'Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent',
    ):
        check(line in iss.splitlines(), f"kotone.iss: missing line: {line}")
    for name in ("README.md", "LICENSE", "NOTICE"):
        check(f'Source: "..\\{name}"; DestDir: "{{app}}"' in iss, f"kotone.iss: {name} is not installed")
    for key in ("", r"\DefaultIcon", r"\shell\open\command"):
        check(f'Subkey: "Software\\Classes\\kotone{key}"' in iss, f"kotone.iss: kotone:// key {key or 'root'} is missing")
    check("CreateOutputMsgMemoPage(wpWelcome," in iss, "kotone.iss: the usage notes page is not before the license")
    build = read(PC / "build.rs")
    check("icon.ico" not in iss + build, "the old icon.ico is still referenced")
    check(build.count("assets/icon/kotone.ico") == 2, "build.rs: kotone.ico is not embedded and watched")
    for name in re.findall(r"^Wizard\w*ImageFile\w*=(.+)$", iss, re.M):
        check((INSTALLER / name.replace("\\", "/")).is_file(), f"kotone.iss: {name} does not exist")


def check_versions(iss: str) -> None:
    """The exe's file version, the app and the installer must agree (#353).

    A local build without YTM_VERSION takes Cargo.toml's version (build.rs),
    CI sets YTM_VERSION from the workflow's WINDOWS_VERSION, and the installer
    defaults to kotone.iss's AppVersion, so all three have to match.
    """
    cargo = re.search(r'^version\s*=\s*"([^"]+)"', read(PC / "Cargo.toml"), re.M)
    check(cargo, "Cargo.toml: no package version")
    if not cargo:
        return
    version = cargo.group(1)
    iss_version = re.search(r'#define AppVersion "([^"]+)"', iss)
    check(
        iss_version and iss_version.group(1) == version,
        f"kotone.iss: default AppVersion is not Cargo.toml's {version}",
    )
    workflow = PC.parent / ".github" / "workflows" / "ios-build.yml"
    if workflow.is_file():
        windows = re.search(r"^\s*WINDOWS_VERSION:\s*'([^']+)'", read(workflow), re.M)
        check(
            windows and windows.group(1) == version,
            f"ios-build.yml: WINDOWS_VERSION is not Cargo.toml's {version}",
        )


def check_texts(offered: dict[str, str]) -> None:
    check(len(offered) == LANGUAGE_COUNT, f"kotone.iss offers {len(offered)} languages, not {LANGUAGE_COUNT}")
    check(next(iter(offered), "") == "en", "kotone.iss: English, the fallback, is not first")
    path = INSTALLER / "messages.iss"
    check(path.read_bytes().startswith(b"\xef\xbb\xbf"), "messages.iss: no UTF-8 BOM")
    texts = messages(path)
    wanted = {f"{lang}.{key}" for lang in offered for key in (*NOTE_KEYS, "WindowsVersionNotSupported")}
    check(texts.keys() == wanted, f"messages.iss: missing or unknown: {sorted(texts.keys() ^ wanted)}")
    for key, value in texts.items():
        check(value.strip() and not re.search(r"TODO|FIXME|\?\?|\ufffd", value), f"messages.iss: {key} is blank or a placeholder")
        name = key.split(".")[1]
        if name == "UsageNotesBody":
            for part in ("YouTube Music", "Google", "GNU General Public License v3.0", "grapedjuice/ytm-rs", "{#IssuesUrl}"):
                check(part in value, f"messages.iss: {key} does not mention {part}")
        if name == "WindowsVersionNotSupported":
            check("{#X64Setup}" in value and "-arm64" in value, f"messages.iss: {key} does not name the other download")
        if not key.startswith("en."):
            check(value != texts.get(f"en.{name}"), f"messages.iss: {key} is still English")


def check_message_files(offered: dict[str, str], inno: pathlib.Path | None) -> None:
    bundled = {}
    for source in offered.values():
        if not source.startswith("compiler:"):
            path = INSTALLER / source.replace("\\", "/")
            check(path.read_bytes().startswith(b"\xef\xbb\xbf"), f"{path.name}: no UTF-8 BOM")
            bundled[path.name] = messages(path)
    everything = set().union(*bundled.values())
    for name, found in bundled.items():
        check(found.keys() == everything, f"{name}: missing {sorted(everything - found.keys())}")
    if inno is None:
        return
    default = messages(inno / "Default.isl")
    for lang, source in offered.items():
        path = inno / source[9:].replace("\\", "/") if source.startswith("compiler:") else INSTALLER / source.replace("\\", "/")
        found = messages(path)
        missing = [key for key, value in default.items() if value and not found.get(key, "").strip()]
        check(not missing, f"{lang} ({path.name}): missing or blank: {missing}")


def check_locales(offered: dict[str, str]) -> None:
    rows = re.findall(r"^\| `([\w-]+)` \| `(\w+)` \|", read(INSTALLER / "README.md"), re.M)
    table = dict(rows)
    locales = {p.name for p in (PC / "locales").iterdir() if p.is_dir()}
    check(len(rows) == len(table) and table.keys() == locales, f"README.md: locale table is off: {sorted(table.keys() ^ locales)}")
    check(set(table.values()) == offered.keys(), "README.md: the table and kotone.iss offer different languages")
    check({loc for loc, lang in table.items() if lang == "en"} == FALLBACK_LOCALES | {"en-US"}, "README.md: unexpected fallback")


def png_info(data: bytes) -> tuple[int, int, int]:
    check(data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG")
    width, height, _, color = struct.unpack(">IIBB", data[16:26])
    return width, height, color


def check_images() -> None:
    icons = PC / "assets" / "icon"
    for path, size in (
        (INSTALLER / "assets/wizard-banner-light.png", (328, 628)),
        (INSTALLER / "assets/wizard-banner-dark.png", (328, 628)),
        (INSTALLER / "assets/wizard-small.png", (128, 128)),
        (icons / "kotone.png", (256, 256)),
    ):
        width, height, color = png_info(path.read_bytes())
        check((width, height) == size, f"{path.name}: {width}x{height}, not {size}")
        check(color == 6 or "banner" in path.name, f"{path.name}: not transparent")
    data = (icons / "kotone.ico").read_bytes()
    check(data != (icons / "icon.ico").read_bytes(), "kotone.ico is the old icon")
    kinds = {}
    for i in range(struct.unpack("<HHH", data[:6])[2]):
        width, _, _, _, _, bits, length, offset = struct.unpack("<BBBBHHII", data[6 + 16 * i : 22 + 16 * i])
        size, image = width or 256, data[offset : offset + length]
        check(len(image) == length and bits == 32, f"kotone.ico: broken {size} px entry")
        kinds[size] = "png" if image[:4] == b"\x89PNG" else "bitmap"
    check(kinds == dict.fromkeys(ICO_BITMAPS, "bitmap") | dict.fromkeys(ICO_PNGS, "png"), f"kotone.ico: entries are {kinds}")


def check_linux() -> None:
    check(not (LINUX / "ytm-rs.desktop").exists(), "linux/ytm-rs.desktop is still there")
    desktop = read(LINUX / "kotone.desktop").splitlines()
    for line in ("Name=Kotone", "Exec=kotone %u", "Icon=kotone", "StartupWMClass=kotone", "MimeType=x-scheme-handler/kotone;"):
        check(line in desktop, f"kotone.desktop: missing {line}")
    # The old name may only be left where the old package or copy is replaced.
    allowed = re.compile(r"named ytm-rs|^(Obsoletes|Conflicts|Replaces): ytm-rs$|^(replaces|conflicts)=\('ytm-rs'\)$")
    for path in [*sorted(LINUX.iterdir()), PC / "flake.nix"]:
        text = read(path)
        if path.name == "install.sh":
            start, end = text.index("# Where this script put the app when it was named"), text.index("\nrefresh() {")
            text = text[:start] + text[end:]
        for line in text.splitlines():
            old = re.search(r"ytm-rs|yt music|grapedjuice|icon/icon\.png", line, re.I)
            check(not old or allowed.search(line.strip()), f"{path.name}: old name: {line.strip()}")
    for name, lines in {
        "rpm.sh": ("Name: kotone", "Obsoletes: ytm-rs", "Conflicts: ytm-rs"),
        "deb.sh": ("Package: kotone", "Replaces: ytm-rs", "Conflicts: ytm-rs"),
        "arch.sh": ("pkgname=kotone", "replaces=('ytm-rs')", "conflicts=('ytm-rs')"),
    }.items():
        found = read(LINUX / name).splitlines()
        for line in lines:
            check(line in found, f"{name}: missing {line}")
    for name, marker in {"rpm.sh": "rpm", "deb.sh": "deb", "arch.sh": "pacman", "appimage.sh": "appimage"}.items():
        text = read(LINUX / name)
        check(f"/usr/lib/kotone/{marker}.txt" in text and "/usr/lib/kotone/kotone" in text, f"{name}: {marker}.txt is not beside the app")
    check('> "$lib/install.txt"' in read(LINUX / "install.sh"), "install.sh: install.txt is not beside the app")


def write(path: pathlib.Path, text: str = "x", mode: int = 0o644) -> pathlib.Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    path.chmod(mode)
    return path


def run_install(own_files: bool) -> None:
    """Install over an old-named copy in a throwaway home, then uninstall.

    With own_files, the user has files of their own in the places being cleaned.
    """
    with tempfile.TemporaryDirectory() as tmp:
        root = pathlib.Path(tmp)
        home, stubs, download = root / "home", root / "stubs", root / "download"
        data, config, lib, commands = home / "data", home / "config", home / ".local/lib", home / ".local/bin"
        # Nothing may reach the real system: package managers and sudo do nothing here.
        for name in ("sudo", "apt-get", "dnf", "pacman", "zypper", "rpm-ostree", "curl"):
            write(stubs / name, "#!/bin/sh\nexit 0\n", 0o755)
        write(download / "kotone", "#!/bin/sh\n", 0o755)
        for name in ("install.sh", "kotone.desktop"):
            write(download / name, read(LINUX / name), 0o755)
        write(download / "kotone.png")

        old = [
            write(lib / "ytm-rs/ytm-rs", mode=0o755),
            write(lib / "ytm-rs/install.txt"),
            write(data / "applications/ytm-rs.desktop"),
            write(data / "icons/hicolor/256x256/apps/ytm-rs.png"),
            write(config / "autostart/ytm-rs.desktop", f"Exec={lib}/ytm-rs/ytm-rs --autostart\n"),
        ]
        kept = [write(data / "kotone/settings.json"), write(data / "ytm-rs/settings.json")]
        commands.mkdir(parents=True)
        if own_files:
            kept.append(write(lib / "ytm-rs/data/settings.json"))
            kept.append(write(lib / "ytm-rs/notes.txt"))
            kept.append(write(commands / "ytm-rs", "#!/bin/sh\n", 0o755))
        else:
            old.append(lib / "ytm-rs")
            (commands / "ytm-rs").symlink_to(lib / "ytm-rs/ytm-rs")
            old.append(commands / "ytm-rs")

        env = {"HOME": str(home), "XDG_DATA_HOME": str(data), "XDG_CONFIG_HOME": str(config), "PATH": f"{stubs}:{os.environ['PATH']}"}
        case = f"install.sh (own_files={own_files})"

        def run(*args: str) -> None:
            result = subprocess.run(["sh", str(download / "install.sh"), *args], env=env, capture_output=True, text=True)
            check(result.returncode == 0, f"{case} {args}: exit {result.returncode}: {result.stderr}")

        run()
        new = [lib / "kotone/kotone", lib / "kotone/install.txt", data / "applications/kotone.desktop", data / "icons/hicolor/256x256/apps/kotone.png"]
        for path in new:
            check(path.is_file(), f"{case}: {path.name} was not installed")
        check((lib / "kotone/kotone").stat().st_mode & stat.S_IXUSR, f"{case}: the app can't be run")
        check(os.path.realpath(commands / "kotone") == os.path.realpath(lib / "kotone/kotone"), f"{case}: no kotone command")
        check(f"Exec={lib}/kotone/kotone %u" in read(data / "applications/kotone.desktop"), f"{case}: the menu entry starts something else")
        for path in old:
            check(not os.path.lexists(path), f"{case}: left behind: {path.relative_to(home)}")
        write(config / "autostart/kotone.desktop")
        if own_files:
            kept.append(write(lib / "kotone/notes.txt"))
        else:
            new.append(lib / "kotone")
        run("--uninstall")
        for path in [*new, commands / "kotone", config / "autostart/kotone.desktop"]:
            check(not os.path.lexists(path), f"{case}: uninstall left {path.relative_to(home)}")
        for path in kept:
            check(path.is_file(), f"{case}: deleted {path.relative_to(home)}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--inno-dir", type=pathlib.Path, help="Inno Setup's folder, to compare the message files with")
    args = parser.parse_args()
    iss = read(INSTALLER / "kotone.iss")
    offered = languages(iss)
    check_script(iss)
    check_versions(iss)
    check_texts(offered)
    check_message_files(offered, args.inno_dir)
    check_locales(offered)
    check_images()
    check_linux()
    sandboxed = sys.platform == "linux"
    if sandboxed:
        run_install(own_files=False)
        run_install(own_files=True)
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if errors:
        return 1
    skipped = [] if args.inno_dir else ["message files against Default.isl"]
    skipped += [] if sandboxed else ["install.sh run (Linux only)"]
    print(f"Installer and packaging checks passed ({len(offered)} languages)." + (f" Skipped: {', '.join(skipped)}." if skipped else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
