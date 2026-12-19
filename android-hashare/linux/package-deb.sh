#!/bin/bash
set -euo pipefail
bundle=$1
case "$2" in
  x64) arch=amd64; machine=62 ;;
  arm64) arch=arm64; machine=183 ;;
  *) exit 2 ;;
esac
output=$3
version=$(awk '/^version:/{print $2}' pubspec.yaml | tr -d '\r')
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
root=$tmp/pkg
app=$root/opt/hashare
mkdir -p "$app" "$root/DEBIAN" "$root/usr/share/applications" "$root/usr/share/pixmaps" "$root/usr/bin" "$root/usr/share/doc/hashare"
cp -a "$bundle/." "$app/"
for f in "$app/hashare" "$app"/lib/*.so; do
  test "$(od -An -tu2 -j18 -N2 "$f" | tr -d ' ')" = "$machine"
done
chmod 755 "$app/hashare"
ln -s /opt/hashare/hashare "$root/usr/bin/hashare"
install -m644 "$app/data/flutter_assets/assets/icon_light.png" "$root/usr/share/pixmaps/hashare.png"
install -m644 ../LICENSE "$root/usr/share/doc/hashare/copyright"
install -m644 ../NOTICE.md "$root/usr/share/doc/hashare/NOTICE.md"
cat > "$root/usr/share/applications/hashare.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=hAshare
Exec=/opt/hashare/hashare
Icon=hashare
Terminal=false
Categories=Network;FileTransfer;
EOF
cat > "$root/DEBIAN/control" <<EOF
Package: hashare
Version: $version
Architecture: $arch
Maintainer: Kepler16f <Kepler16f@users.noreply.github.com>
Section: net
Priority: optional
Installed-Size: $(du -sk "$root" | cut -f1)
Depends: libc6 (>= 2.38), libgtk-3-0t64, libglib2.0-0t64, libstdc++6, libgcc-s1, libgl1, libegl1, xdg-utils
Homepage: https://github.com/Kepler16f/HiShare
Description: hAshare local network file transfer
EOF
deb="$output/hashare_${version}_${arch}.deb"
dpkg-deb --root-owner-group -Zxz -z4 --build "$root" "$deb"
dpkg-deb -f "$deb" Package Version Architecture
dpkg-deb -x "$deb" "$tmp/check"
diff -qr "$app" "$tmp/check/opt/hashare"
test -x "$tmp/check/opt/hashare/hashare"
