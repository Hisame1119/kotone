#!/usr/bin/env bash
# Build the Arch package inside archlinux:latest, with the checkout mounted at /src:
# the app in /usr/lib/kotone, a `kotone` command, and a menu entry with its icon. Beside
# the app goes pacman.txt, which has it tell you when a new version is out instead of
# updating itself (pacman owns the files). A new package installs over the old one.
#
#   bash linux/arch.sh <release-version>
set -euo pipefail

version="${1:?usage: bash linux/arch.sh <version>}"
# pkgver can't have a hyphen. A nightly is named after the version it leads up to
# (0.4.1-nightly.20261126): as 0.4.1nightly.20261126, with nothing between the version
# and "nightly", pacman puts it before 0.4.1 and after the one before, as in the app's
# own updater (a letter straight after the last number sorts before the end, as in
# 1.0rc1; after a dot it would sort after). The file keeps the name copies before
# 0.4.1 look for (kotone-0.4.1.nightly.20261126-1-x86_64.pkg.tar.zst): pacman goes by
# the version inside.
pkg_version="${version/-nightly./nightly.}"
file_version="${version//-/.}"

if [[ ! "$pkg_version" =~ ^[0-9][0-9A-Za-z.+_]*$ ]]; then
  echo "Invalid Arch package version: $pkg_version" >&2
  exit 1
fi

pacman -Syu --noconfirm --needed \
  base-devel git rust pkgconf clang cmake nasm \
  perl alsa-lib gtk3 webkit2gtk-4.1 \
  libayatana-appindicator dbus zstd

# makepkg refuses to run as root. Use the checkout's UID so its build
# products and Cargo cache remain writeable on the mounted workspace.
repo_uid="$(stat -c %u /src)"
useradd -m -u "$repo_uid" builder

runuser -u builder -- cargo build --release --locked

mkdir -p _archpkg out
cat > _archpkg/PKGBUILD <<'PKGBUILD'
pkgname=kotone
pkgver=0.0.0
pkgrel=1
pkgdesc='Native YouTube Music client'
arch=('x86_64')
url='https://github.com/Hisame1119/kotone'
license=('GPL-3.0-only' 'Apache-2.0')
# The libraries it links. The tray's appindicator is loaded at run time, and so are the
# window's libraries: GTK brings Wayland's, EGL and most of X11's, but not
# libxkbcommon-x11, without which the app can't open on X11 (webkit2gtk-4.1's
# GStreamer plugins happen to bring it today).
# OpenSSL is built into the app (upstream #496), so it doesn't depend on the system's (upstream #331).
# desktop-file-utils builds the MIME cache that `kotone://` links are found through.
# WebKitGTK plays sound through GStreamer, and webkit2gtk-4.1 only suggests its good
# plugins: without them, sign-in freezes at Google's captcha (upstream #625).
depends=('alsa-lib' 'gtk3' 'webkit2gtk-4.1' 'gst-plugins-good' 'libayatana-appindicator' 'libxkbcommon-x11' 'dbus' 'desktop-file-utils')
# The package was named ytm-rs before: pacman offers this one in its place.
replaces=('ytm-rs')
conflicts=('ytm-rs')
options=('!debug')

package() {
  install -Dm755 /src/target/release/kotone \
    "$pkgdir/usr/lib/kotone/kotone"
  echo "Installed from the Arch package. This file has Kotone tell you about new versions instead of updating itself." \
    > "$pkgdir/usr/lib/kotone/pacman.txt"
  chmod 644 "$pkgdir/usr/lib/kotone/pacman.txt"
  install -d "$pkgdir/usr/bin"
  ln -s ../lib/kotone/kotone "$pkgdir/usr/bin/kotone"

  install -Dm644 /src/linux/kotone.desktop \
    "$pkgdir/usr/share/applications/kotone.desktop"
  install -Dm644 /src/assets/icon/kotone.png \
    "$pkgdir/usr/share/icons/hicolor/256x256/apps/kotone.png"
  install -Dm644 /src/LICENSE \
    "$pkgdir/usr/share/licenses/kotone/LICENSE"
  install -Dm644 /src/NOTICE \
    "$pkgdir/usr/share/licenses/kotone/NOTICE"
  install -Dm644 /src/linux/LICENSE-openssl.txt \
    "$pkgdir/usr/share/licenses/kotone/LICENSE-openssl.txt"
}
PKGBUILD

sed -i "s/^pkgver=.*/pkgver=$pkg_version/" _archpkg/PKGBUILD
chown -R builder:builder _archpkg
runuser -u builder -- bash -c \
  'cd /src/_archpkg && makepkg --force --noconfirm --nodeps'

pkg="kotone-$file_version-1-x86_64.pkg.tar.zst"
built="kotone-$pkg_version-1-x86_64.pkg.tar.zst"
cp "_archpkg/$built" "out/$pkg"
ls -lh "out/$pkg"
