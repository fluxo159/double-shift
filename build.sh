#!/bin/zsh
# ./build.sh            — собрать и установить себе в ~/Applications (и перезапустить)
# ./build.sh --test     — самопроверка без установки
# ./build.sh --release  — сборка для других людей: output/Double-Shift-<версия>.dmg и SHA256SUMS.txt
set -eu
cd "${0:A:h}"
version=1.0.1
build=3
app_name="Double Shift"
exe=DoubleShift
bundle_id=io.github.fluxo159.doubleshift
mode="${1:-install}"
case "$mode" in
  install|--test|--release) ;;
  *) echo "Неизвестный параметр: $mode. Можно: без параметров, --test или --release." >&2; exit 2 ;;
esac

stage=$(mktemp -d /tmp/doubleshift-build.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/$app_name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# Один файл для Apple Silicon и Intel, macOS 13 и новее
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -target "$arch-apple-macos13.0" Sources/*.swift \
    -o "$stage/$exe-$arch" -framework AppKit -framework Carbon -framework ServiceManagement
done
lipo -create "$stage/$exe-arm64" "$stage/$exe-x86_64" -output "$app/Contents/MacOS/$exe"

if [[ "$mode" == "--test" ]]; then
  "$app/Contents/MacOS/$exe" --selftest
  exit
fi
if [[ "$mode" == "--release" ]]; then
  # Выпуск только после успешной самопроверки
  "$app/Contents/MacOS/$exe" --selftest >/dev/null || { echo "Самопроверка не прошла — выпуск остановлен." >&2; exit 1; }
fi

# Иконка из Assets/AppIcon.png
iconset="$stage/AppIcon.iconset"
mkdir -p "$iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s Assets/AppIcon.png --out "$iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Assets/AppIcon.png --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

# Название по языку системы: «Двойной Shift» на русской, «Double Shift» на остальных
mkdir -p "$app/Contents/Resources/en.lproj" "$app/Contents/Resources/ru.lproj"
printf '"CFBundleDisplayName" = "Double Shift";\n"CFBundleName" = "Double Shift";\n' > "$app/Contents/Resources/en.lproj/InfoPlist.strings"
printf '"CFBundleDisplayName" = "Двойной Shift";\n"CFBundleName" = "Двойной Shift";\n' > "$app/Contents/Resources/ru.lproj/InfoPlist.strings"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$exe</string>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleName</key><string>$app_name</string>
<key>CFBundleDisplayName</key><string>$app_name</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
<key>LSHasLocalizedDisplayName</key><true/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>© 2026 fluxo159</string>
</dict></plist>
PLIST
xattr -cr "$app"

if [[ "$mode" == "--release" ]]; then
  # Для других: подпись ad hoc (бесплатно, без проверки Apple)
  codesign --force --deep --sign - "$app"
  mkdir -p output
  rm -rf "output/$app_name.app"
  ditto --norsrc --noextattr "$app" "output/$app_name.app"
  dmg="output/Double-Shift-$version.dmg"
  dmgroot="$stage/dmg"
  mkdir -p "$dmgroot"
  ditto --norsrc --noextattr "$app" "$dmgroot/$app_name.app"
  ln -s /Applications "$dmgroot/Applications"
  rm -f "$dmg"
  hdiutil create -quiet -volname "$app_name" -srcfolder "$dmgroot" -format UDZO -ov "$dmg"
  (cd output && shasum -a 256 "Double-Shift-$version.dmg" > SHA256SUMS.txt)
  echo "Готово: $dmg"
  cat output/SHA256SUMS.txt
  exit
fi

# Себе: постоянная локальная подпись, чтобы доступ не сбрасывался после пересборки
identity="${SIGN_IDENTITY:-Screen Translator Local}"
if security find-identity -p codesigning 2>/dev/null | grep -q "$identity"; then
  codesign --force --sign "$identity" "$app"
else
  codesign --force --sign - "$app"
  echo "Внимание: подпись ad hoc — после пересборки доступ придётся выдать заново."
fi
lsr=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
dest="${INSTALL_DIR:-$HOME/Applications}"
mkdir -p "$dest"
pkill -x "$exe" 2>/dev/null && sleep 1 || true
rm -rf "$dest/$app_name.app" "$dest/Двойной Shift.app" # старое имя 0.1.0
ditto --norsrc --noextattr "$app" "$dest/$app_name.app"
"$lsr" -u "$app" 2>/dev/null || true
"$lsr" -f "$dest/$app_name.app" 2>/dev/null || true
echo "Готово: $dest/$app_name.app"
open "$dest/$app_name.app"
