#!/bin/sh
# Build the .rpm (Fedora, openSUSE and their derivatives): the app in /usr/lib/kotone, a
# `kotone` command, and a menu entry with its icon. Beside the app goes rpm.txt, which has
# it tell you when a new version is out instead of updating itself (dnf or zypper owns
# the files). A new .rpm installs over the old one.
#
#   linux/rpm.sh <binary> <version> <out dir>
#
# Needs rpmbuild (rpm-build), which works out the libraries it depends on. The release
# runs it in fedora:latest.
set -e

bin=$1
version=$2
out=$3
[ -f "$bin" ] && [ -n "$version" ] && [ -n "$out" ] || { echo "usage: $0 <binary> <version> <out dir>"; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)
bin=$(cd "$(dirname "$bin")" && pwd)/$(basename "$bin")
mkdir -p "$out"
out=$(cd "$out" && pwd)

# A nightly is named after the version it leads up to (0.4.1-nightly.20261126): `~` puts
# it before that version and after the one before, as in the app's own updater. The file
# is named as the Arch package's is (0.4.1.nightly.20261126), without the `~`.
rpmver=$(echo "$version" | sed 's/-nightly\./~nightly./')
filever=$(echo "$version" | tr - .)
arch=$(uname -m)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pkg=$work/pkg

install -Dm755 "$bin" "$pkg/usr/lib/kotone/kotone"
echo "Installed from the .rpm. This file has Kotone tell you about new versions instead of updating itself." > "$pkg/usr/lib/kotone/rpm.txt"
chmod 644 "$pkg/usr/lib/kotone/rpm.txt"
mkdir -p "$pkg/usr/bin"
ln -s ../lib/kotone/kotone "$pkg/usr/bin/kotone"
install -Dm644 "$root/linux/kotone.desktop" "$pkg/usr/share/applications/kotone.desktop"
install -Dm644 "$root/assets/icon/kotone.png" "$pkg/usr/share/icons/hicolor/256x256/apps/kotone.png"
install -Dm644 "$root/LICENSE" "$pkg/usr/share/licenses/kotone/LICENSE"
install -Dm644 "$root/NOTICE" "$pkg/usr/share/licenses/kotone/NOTICE"
install -Dm644 "$root/linux/LICENSE-openssl.txt" "$pkg/usr/share/licenses/kotone/LICENSE-openssl.txt"

# rpmbuild finds the libraries it links by their file names, which every rpm distribution
# provides under those names. The tray's appindicator is loaded at run time, so it's
# added by hand, Ayatana's or the older one; the Suggests has dnf and zypper pick
# Ayatana's when neither is there yet. The window's libraries (Wayland's, X11's keyboard
# one, EGL) are loaded at run time too: GTK brings most of them, but not
# libxkbcommon-x11, without which the app can't open on X11. desktop-file-utils builds
# the MIME cache that `kotone://` links are found through. WebKitGTK plays sound through
# GStreamer's good plugins, without which sign-in freezes at Google's captcha (upstream #625);
# WebKitGTK only recommends them, which dnf and zypper skip when set to, so they're
# required here, by Fedora's name or openSUSE's, for the app's architecture (a 32-bit
# copy, Steam's or Wine's, doesn't do). The binary is shipped as built: no
# debug package, and none of rpmbuild's stripping or other changes to it. There's no
# %changelog, so the build time isn't taken from it. The package was named ytm-rs before:
# Obsoletes, for every version of it, has an upgrade remove that one.
cat > "$work/kotone.spec" <<EOF
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none
%global source_date_epoch_from_changelog 0

Name: kotone
Version: $rpmver
Release: 1
Summary: Native YouTube Music client
License: GPL-3.0-only
URL: https://github.com/Hisame1119/kotone
Obsoletes: ytm-rs
Conflicts: ytm-rs
Requires: (libayatana-appindicator3.so.1()(64bit) or libappindicator3.so.1()(64bit))
Suggests: libayatana-appindicator3.so.1()(64bit)
Requires: libxkbcommon.so.0()(64bit) libxkbcommon-x11.so.0()(64bit) libwayland-client.so.0()(64bit) libwayland-egl.so.1()(64bit) libEGL.so.1()(64bit)
Requires: (gstreamer1-plugins-good%{_isa} or gstreamer-plugins-good%{_isa})
Requires: desktop-file-utils

%description
A fast, native YouTube Music client.

%install
cp -a "$pkg/." %{buildroot}/

%files
/usr/lib/kotone
/usr/bin/kotone
/usr/share/applications/kotone.desktop
/usr/share/icons/hicolor/256x256/apps/kotone.png
%license /usr/share/licenses/kotone
EOF

rpmbuild -bb --quiet --define "_topdir $work/rpmbuild" "$work/kotone.spec"
rpm="$out/kotone-$filever-1.$arch.rpm"
cp "$work"/rpmbuild/RPMS/"$arch"/*.rpm "$rpm"
echo "Built $rpm"
