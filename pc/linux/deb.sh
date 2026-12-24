#!/bin/sh
# Build the .deb: the app in /usr/lib/kotone, a `kotone` command, and a menu entry with
# its icon. Beside the app goes deb.txt, which has it tell you when a new version is out
# instead of updating itself (apt owns the files). A new .deb installs over the old one.
#
#   linux/deb.sh <binary> <version> <out dir>
#
# Needs dpkg-deb and dpkg-shlibdeps (dpkg-dev), which work out the libraries it depends on.
set -e

bin=$1
version=$2
out=$3
[ -f "$bin" ] && [ -n "$version" ] && [ -n "$out" ] || { echo "usage: $0 <binary> <version> <out dir>"; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd)

# A nightly is named after the version it leads up to (0.4.1-nightly.20261126): `~` puts
# it before that version and after the one before, as in the app's own updater. The
# file keeps the name copies before 0.4.1 look for, with `+` (0.4.1+nightly.20261126):
# dpkg and apt go by the Version inside.
debver=$(echo "$version" | sed 's/-nightly\./~nightly./')
filever=$(echo "$version" | sed 's/-nightly\./+nightly./')
case $(uname -m) in
    x86_64) arch=amd64 ;;
    aarch64) arch=arm64 ;;
    *) arch=$(uname -m) ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pkg=$work/pkg

install -Dm755 "$bin" "$pkg/usr/lib/kotone/kotone"
echo "Installed from the .deb. This file has Kotone tell you about new versions instead of updating itself." > "$pkg/usr/lib/kotone/deb.txt"
mkdir -p "$pkg/usr/bin"
ln -s ../lib/kotone/kotone "$pkg/usr/bin/kotone"
install -Dm644 "$root/linux/kotone.desktop" "$pkg/usr/share/applications/kotone.desktop"
install -Dm644 "$root/assets/icon/kotone.png" "$pkg/usr/share/icons/hicolor/256x256/apps/kotone.png"
install -Dm644 "$root/LICENSE" "$pkg/usr/share/doc/kotone/copyright"
install -Dm644 "$root/NOTICE" "$pkg/usr/share/doc/kotone/NOTICE"
install -Dm644 "$root/linux/LICENSE-openssl.txt" "$pkg/usr/share/doc/kotone/LICENSE-openssl.txt"
chmod 644 "$pkg/usr/lib/kotone/deb.txt"

# The libraries it links, at the versions it was built against. The tray's
# appindicator is loaded at run time, so it's added by hand. So are the window's
# libraries: GTK and WebKitGTK bring Wayland's, EGL and most of X11's, but not
# libxkbcommon-x11, without which the app can't open on X11. desktop-file-utils
# builds the MIME cache that `kotone://` links are found through. WebKitGTK plays
# sound through GStreamer's good plugins, without which sign-in freezes at Google's
# captcha (upstream #625); libwebkit2gtk-4.1-0 depends on them today, and so does the app.
mkdir -p "$work/debian"
printf 'Source: kotone\n\nPackage: kotone\nArchitecture: any\n' > "$work/debian/control"
shlibs=$(cd "$work" && dpkg-shlibdeps -O "$pkg/usr/lib/kotone/kotone" 2>/dev/null | sed -n 's/^shlibs:Depends=//p')
[ -n "$shlibs" ] || { echo "dpkg-shlibdeps found no libraries"; exit 1; }
depends="$shlibs, libayatana-appindicator3-1 | libappindicator3-1, libxkbcommon-x11-0, gstreamer1.0-plugins-good, desktop-file-utils"

# The package was named ytm-rs before: Conflicts and Replaces have this one take its place.
mkdir -p "$pkg/DEBIAN"
cat > "$pkg/DEBIAN/control" <<EOF
Package: kotone
Version: $debver
Architecture: $arch
Maintainer: Kotone <https://github.com/Hisame1119/kotone>
Installed-Size: $(du -sk "$pkg/usr" | cut -f1)
Depends: $depends
Replaces: ytm-rs
Conflicts: ytm-rs
Section: sound
Priority: optional
Homepage: https://github.com/Hisame1119/kotone
Description: Native YouTube Music client
 A fast, native YouTube Music client.
EOF

mkdir -p "$out"
deb="$out/kotone_${filever}_$arch.deb"
dpkg-deb --build --root-owner-group "$pkg" "$deb"
echo "Built $deb"
