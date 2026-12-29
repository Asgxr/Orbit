#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root="$HOME/Desktop/Orbit"
mkdir -p "$root"
app="$root/Orbit.app"
installed="$app"
if [[ ! -e "$app" && -d "$HOME/Applications/Orbit.app" ]]; then installed="$HOME/Applications/Orbit.app"; fi
identity="${ORBIT_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2}')}"
[[ ${#identity} == 40 && "$identity" != *[^A-Fa-f0-9]* ]] || { echo "Нужен один сертификат Apple Development. Укажите отпечаток в ORBIT_SIGN_ID."; exit 1; }
dir=$(mktemp -d "$root/.orbit-build.XXXXXXXX")
trap 'rm -rf -- "$dir"' EXIT
bundle="$dir/Orbit.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Helpers"
cp Info.plist "$contents/"
mkdir -p "$contents/Resources"
cp Orbit.icns "$contents/Resources/"
swiftc -module-cache-path "$TMPDIR/OrbitModules" -O main.swift Documents.swift Layout.swift RussianOCR.swift Office.swift WindowControl.swift Sorter.swift -o "$contents/MacOS/Orbit"
office="${ORBIT_OFFICE:-/Applications/LibreOffice.app}"
if [[ ! -x "$office/Contents/MacOS/soffice" ]]; then
    office="$HOME/.cache/codex-runtimes/codex-primary-runtime/dependencies/native/libreoffice-headless/libreoffice/LibreOfficeDev.app"
fi
[[ -x "$office/Contents/MacOS/soffice" ]] || { echo "Укажите путь к LibreOffice.app в ORBIT_OFFICE"; exit 1; }
ditto "$office" "$contents/Helpers/Office.app"
codesign --force --deep --sign - "$contents/Helpers/Office.app"
codesign --force --timestamp=none --sign "$identity" --entitlements sandbox.plist "$bundle"
codesign --verify --strict "$bundle"
codesign --verify -R='identifier "local.asger.Orbit" and anchor apple generic' "$bundle"
if [[ -d "$installed" ]]; then
    rule=$(codesign -dr - "$installed" 2>&1 | sed -n 's/^.*designated => //p')
    [[ -n "$rule" ]] || exit 1
    if [[ "$rule" == cdhash* ]]; then
        [[ "${1:-}" == --migrate ]] || { echo "Для перехода с временной подписи запустите build.command --migrate"; exit 1; }
    else
        codesign --verify --strict -R="$rule" "$bundle" || { echo "Подпись изменилась. Обновление остановлено."; exit 1; }
        newrule=$(codesign -dr - "$bundle" 2>&1 | sed -n 's/^.*designated => //p')
        [[ "$rule" == "$newrule" ]] || { echo "Изменились требования к подписи."; exit 1; }
    fi
fi
service="gui/$(id -u)/local.asger.Orbit"
if [[ -e "$app" || -L "$app" ]]; then
    [[ ! -L "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == local.asger.Orbit ]] || exit 1
    launchctl print "$service" >/dev/null
    mv "$app" "$dir/previous.app"
    if ! mv "$bundle" "$app"; then mv "$dir/previous.app" "$app"; exit 1; fi
    pkill -TERM -x -f "$app/Contents/MacOS/Orbit" || true
    if ! launchctl kickstart -k "$service" || ! sleep 5 || ! pgrep -x -f "$app/Contents/MacOS/Orbit" >/dev/null; then
        mv "$app" "$dir/failed.app"
        mv "$dir/previous.app" "$app"
        launchctl kickstart -k "$service"
        echo "Не удалось запустить обновление, восстановлена предыдущая версия."
        exit 1
    fi
else
    mv "$bundle" "$app"
fi
echo "Готово: $app"
