#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist/macos"
STAGE="$DIST/TSInputMethod-macos"
APP_SRC="$ROOT/platforms/macos/build/TSInputMethod.app"
APP_STAGE="$STAGE/TSInputMethod.app"
INSTALLER_STAGE="$STAGE/Install TSInputMethod.app"
DMG_STAGE="$DIST/dmg-root"
DMG_PATH="$DIST/TSInputMethod-macos.dmg"
SIGN_IDENTITY="${TSIME_SIGN_IDENTITY:-}"

export GOSUMDB="${GOSUMDB:-off}"

resolve_sign_identity() {
  if [[ -n "$SIGN_IDENTITY" ]]; then
    return 0
  fi
  local line
  line="$(security find-identity -v -p codesigning | awk '/SurTeam/ {print; exit}')"
  if [[ -z "$line" ]]; then
    echo "error: no SurTeam codesigning identity found in keychain" >&2
    exit 1
  fi
  SIGN_IDENTITY="$(printf '%s\n' "$line" | sed -E 's/.*"([^"]+)".*/\1/')"
  if [[ -z "$SIGN_IDENTITY" ]]; then
    echo "error: failed to parse SurTeam identity from: $line" >&2
    exit 1
  fi
}

sign_path() {
  local target="$1"
  codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$target"
}

sign_app_bundle() {
  local app="$1"
  local entitlements="$ROOT/platforms/macos/TSInputMethod.entitlements"
  local dylib
  for dylib in "$app"/Contents/Frameworks/*.dylib; do
    [[ -f "$dylib" ]] || continue
    sign_path "$dylib"
  done
  if [[ -x "$app/Contents/MacOS/tsimed" ]]; then
    sign_path "$app/Contents/MacOS/tsimed"
  fi
  if [[ -x "$app/Contents/MacOS/TSInputMethod" ]]; then
    if [[ -f "$entitlements" ]]; then
      codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign "$SIGN_IDENTITY" "$app/Contents/MacOS/TSInputMethod"
    else
      sign_path "$app/Contents/MacOS/TSInputMethod"
    fi
  fi
  if [[ -x "$app/Contents/MacOS/install" ]]; then
    sign_path "$app/Contents/MacOS/install"
  fi
  if [[ -f "$entitlements" && -x "$app/Contents/MacOS/TSInputMethod" ]]; then
    codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign "$SIGN_IDENTITY" "$app"
  else
    codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$app"
  fi
}

rm -rf "$STAGE" "$DMG_STAGE"
mkdir -p "$STAGE" "$DMG_STAGE"

echo "==> build tsimed"
mkdir -p "$STAGE/bin"
(cd "$ROOT" && go build -o "$STAGE/bin/tsimed" ./cmd/tsimed)

echo "==> build macOS IMKit app"
(cd "$ROOT/platforms/macos" && make app)
rm -rf "$APP_STAGE"
cp -R "$APP_SRC" "$APP_STAGE"

echo "==> embed tsimed + dictionary into app bundle"
mkdir -p "$APP_STAGE/Contents/MacOS" \
  "$APP_STAGE/Contents/Resources/data/dicts" \
  "$APP_STAGE/Contents/Resources/LaunchAgents"
cp "$STAGE/bin/tsimed" "$APP_STAGE/Contents/MacOS/tsimed"
chmod +x "$APP_STAGE/Contents/MacOS/tsimed"
	cp "$ROOT/data/dicts/rime-ice.tsdict" "$APP_STAGE/Contents/Resources/data/dicts/"
	cp "$ROOT/data/dicts/LICENSE.rime-ice.json" "$APP_STAGE/Contents/Resources/data/dicts/"
	if [[ -f "$ROOT/data/dicts/rime-ice.tsdict.meta.json" ]]; then
	  cp "$ROOT/data/dicts/rime-ice.tsdict.meta.json" "$APP_STAGE/Contents/Resources/data/dicts/"
	fi
	if [[ -f "$ROOT/data/dicts/emoji.txt" ]]; then
	  cp "$ROOT/data/dicts/emoji.txt" "$APP_STAGE/Contents/Resources/data/dicts/"
	fi

cat > "$APP_STAGE/Contents/Resources/LaunchAgents/com.surteam.tsimed.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.surteam.tsimed</string>
  <key>ProgramArguments</key>
  <array>
    <string>__TSIMED__</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>TSIME_SCHEME</key>
    <string>xiaohe</string>
    <key>TSIME_DICT</key>
    <string>__DICT__</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>__STDOUT__</string>
  <key>StandardErrorPath</key>
  <string>__STDERR__</string>
</dict>
</plist>
EOF

echo "==> bundle macOS runtime dylibs"
python3 "$ROOT/scripts/bundle_macos_dylibs.py" "$APP_STAGE"

echo "==> create Install TSInputMethod.app"
rm -rf "$INSTALLER_STAGE"
mkdir -p "$INSTALLER_STAGE/Contents/MacOS" "$INSTALLER_STAGE/Contents/Resources"

cp "$APP_STAGE/Contents/Resources/AppIcon.icns" "$INSTALLER_STAGE/Contents/Resources/AppIcon.icns"

cat > "$INSTALLER_STAGE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>install</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon.icns</string>
  <key>CFBundleIdentifier</key>
  <string>com.surteam.TSInputMethod.Installer</string>
  <key>CFBundleName</key>
  <string>Install TSInputMethod</string>
  <key>CFBundleDisplayName</key>
  <string>Install TSInputMethod</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleVersion</key>
  <string>0.2.0</string>
  <key>LSUIElement</key>
  <false/>
</dict>
</plist>
EOF

cat > "$INSTALLER_STAGE/Contents/MacOS/install" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_APP="$SELF_DIR/../Resources/TSInputMethod.app"
DEST_DIR="/Library/Input Methods"
DEST_APP="$DEST_DIR/TSInputMethod.app"
USER_DEST="$HOME/Library/Input Methods/TSInputMethod.app"
AGENT_LABEL="com.surteam.tsimed"
AGENT_DIR="$HOME/Library/LaunchAgents"
AGENT_PLIST="$AGENT_DIR/$AGENT_LABEL.plist"
LOG_DIR="$HOME/Library/Logs"
TEMPLATE="$SRC_APP/Contents/Resources/LaunchAgents/$AGENT_LABEL.plist"

if [[ ! -d "$SRC_APP" ]]; then
  osascript -e 'display alert "TSInputMethod installer" message "Embedded IME app is missing from the installer bundle." as critical' || true
  exit 1
fi

mkdir -p "$AGENT_DIR" "$LOG_DIR" "$HOME/Library/Input Methods"

INSTALL_TMP="$(mktemp -d)/TSInputMethod.app"
cp -R "$SRC_APP" "$INSTALL_TMP"
osascript <<COPY
do shell script "mkdir -p '/Library/Input Methods' && rm -rf '/Library/Input Methods/TSInputMethod.app' && cp -R '$INSTALL_TMP' '/Library/Input Methods/TSInputMethod.app' && xattr -cr '/Library/Input Methods/TSInputMethod.app' && chown -R root:wheel '/Library/Input Methods/TSInputMethod.app' && rm -rf '$USER_DEST'" with administrator privileges with prompt "TSInputMethod needs administrator access to install into /Library/Input Methods. Touch ID or password is OK."
COPY

TSIMED="$DEST_APP/Contents/MacOS/tsimed"
IME_BIN="$DEST_APP/Contents/MacOS/TSInputMethod"
DICT="$DEST_APP/Contents/Resources/data/dicts/rime-ice.tsdict"
STDOUT="$LOG_DIR/tsimed.log"
STDERR="$LOG_DIR/tsimed.err.log"

if [[ ! -x "$TSIMED" ]]; then
  osascript -e 'display alert "TSInputMethod installer" message "Embedded tsimed binary is missing." as critical' || true
  exit 1
fi
if [[ ! -f "$DICT" ]]; then
  osascript -e 'display alert "TSInputMethod installer" message "Embedded dictionary is missing." as critical' || true
  exit 1
fi

killall TSInputMethod >/dev/null 2>&1 || true
killall TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
if [[ -x "$IME_BIN" ]]; then
  "$IME_BIN" --register-input-source >/tmp/tsime-register.log 2>&1 || true
fi
killall TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true

UID_NUM="$(id -u)"
OLD_AGENT_LABELS=("com.surteam.tsime.imed")
for OLD_AGENT_LABEL in "${OLD_AGENT_LABELS[@]}"; do
  if launchctl print "gui/$UID_NUM/$OLD_AGENT_LABEL" >/dev/null 2>&1; then
    launchctl bootout "gui/$UID_NUM/$OLD_AGENT_LABEL" >/dev/null 2>&1 || true
  fi
  rm -f "$AGENT_DIR/$OLD_AGENT_LABEL.plist"
done
if launchctl print "gui/$UID_NUM/$AGENT_LABEL" >/dev/null 2>&1; then
  launchctl bootout "gui/$UID_NUM/$AGENT_LABEL" >/dev/null 2>&1 || true
fi

sed \
  -e "s|__TSIMED__|$TSIMED|g" \
  -e "s|__DICT__|$DICT|g" \
  -e "s|__STDOUT__|$STDOUT|g" \
  -e "s|__STDERR__|$STDERR|g" \
  "$TEMPLATE" > "$AGENT_PLIST"

launchctl bootstrap "gui/$UID_NUM" "$AGENT_PLIST"
launchctl enable "gui/$UID_NUM/$AGENT_LABEL" >/dev/null 2>&1 || true
launchctl kickstart -k "gui/$UID_NUM/$AGENT_LABEL" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if pgrep -x tsimed >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done
if ! pgrep -x tsimed >/dev/null 2>&1; then
  launchctl bootstrap "gui/$UID_NUM" "$AGENT_PLIST" >/dev/null 2>&1 || true
  launchctl kickstart -k "gui/$UID_NUM/$AGENT_LABEL" >/dev/null 2>&1 || true
  sleep 0.5
fi
killall TSInputMethod >/dev/null 2>&1 || true

osascript <<OSA
display dialog "TSInputMethod installed to:\n$DEST_APP\n\nDaemon LaunchAgent loaded (Xiaohe default).\nHans input mode registered and enabled.\nIMKit process refreshed after install.\n\nIf the menu bar is still stale, use the IME menu Restart item or reopen Keyboard settings. Log out/in only as a last resort." buttons {"OK"} default button 1 with title "TSInputMethod"
OSA

EOF
chmod +x "$INSTALLER_STAGE/Contents/MacOS/install"

cat > "$STAGE/README.md" <<'EOF'
# TSInputMethod macOS trial

Primary install: open the DMG and double-click **Install TSInputMethod**.

That installer:

1. Copies `TSInputMethod.app` into `/Library/Input Methods` (admin prompt)
2. Registers and enables the Hans input mode (`TISRegisterInputSource` only when missing + enable parent/Hans + `AppleEnabledThirdPartyInputSources` record; refreshes TextInput agents)
3. Installs a LaunchAgent that auto-starts embedded `tsimed` from `/Library`
4. Defaults `TSIME_SCHEME=xiaohe`
5. Refreshes the running IMKit process (`killall TSInputMethod`) so updates do not require a logout

Then enable the input source in System Settings → Keyboard → Input Sources → 简体中文.
If the menu bar is still stale, use the IME menu **Restart** item or reopen Keyboard settings; log out/in only as a last resort.

Developer fallback (not required for trial):

```bash
bash scripts/package_macos.sh
```
EOF

echo "==> codesign with SurTeam identity"
resolve_sign_identity
echo "using identity: $SIGN_IDENTITY"
sign_app_bundle "$APP_STAGE"
rm -rf "$INSTALLER_STAGE/Contents/Resources/TSInputMethod.app"
cp -R "$APP_STAGE" "$INSTALLER_STAGE/Contents/Resources/TSInputMethod.app"
sign_app_bundle "$INSTALLER_STAGE"

echo "==> create DMG"
cp -R "$INSTALLER_STAGE" "$DMG_STAGE/Install TSInputMethod.app"
cat > "$DMG_STAGE/README.txt" <<'EOF'
Double-click "Install TSInputMethod" to install the IME into /Library/Input Methods, register it, refresh the IMKit process, and start the daemon.
Then add TSInputMethod under System Settings → Keyboard → Input Sources → 简体中文.
If the menu bar is still stale, use the IME menu Restart item or reopen Keyboard settings; log out/in only as a last resort.
Default scheme: Xiaohe (flypy).
Signed with SurTeam identity from the build machine keychain.
EOF

rm -f "$DMG_PATH"
hdiutil create \
  -volname "TSInputMethod" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

codesign --force --sign "$SIGN_IDENTITY" "$DMG_PATH" || true

echo "==> verify signatures"
codesign --verify --deep --strict --verbose=2 "$APP_STAGE"
codesign --verify --verbose=2 "$APP_STAGE/Contents/MacOS/tsimed"
codesign --verify --deep --strict --verbose=2 "$INSTALLER_STAGE/Contents/Resources/TSInputMethod.app"
codesign --verify --deep --strict --verbose=2 "$INSTALLER_STAGE"
codesign --display --verbose=2 "$APP_STAGE" 2>&1 | sed -n '1,20p'
codesign --display --verbose=2 "$APP_STAGE/Contents/MacOS/tsimed" 2>&1 | sed -n '1,20p'

echo "==> optional zip fallback (secondary)"
ARCHIVE="$DIST/TSInputMethod-macos.zip"
rm -f "$ARCHIVE"
(cd "$DIST" && zip -qr "TSInputMethod-macos.zip" "TSInputMethod-macos")

echo "primary package: $DMG_PATH"
echo "stage dir: $STAGE"
echo "secondary zip: $ARCHIVE"
echo "sign identity: $SIGN_IDENTITY"
echo "note: SurTeamCode is a self-signed codesign identity (issuer=SurTeamCode), not Apple Developer ID Application; Gatekeeper may still warn for downloaded artifacts; notarization is not claimed."

