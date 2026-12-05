#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_SRC="$ROOT/platforms/macos/build/TSInputMethod.app"
DEST_DIR="/Library/Input Methods"
DEST_APP="$DEST_DIR/TSInputMethod.app"
AGENT_LABEL="com.surteam.tsimed"
ENTITLEMENTS="$ROOT/platforms/macos/TSInputMethod.entitlements"
SIGN_IDENTITY="${TSIME_SIGN_IDENTITY:-}"

export GOSUMDB="${GOSUMDB:-off}"

STAGE_TMP="$(mktemp -d)"
trap 'rm -rf "$STAGE_TMP"' EXIT

APP_STAGE="$STAGE_TMP/TSInputMethod.app"

resolve_sign_identity() {
  if [[ -n "$SIGN_IDENTITY" ]]; then
    return 0
  fi
  local line
  line="$(/usr/bin/security find-identity -v -p codesigning | /usr/bin/awk '/SurTeam/ {print; exit}')"
  if [[ -z "$line" ]]; then
    echo "error: no SurTeam codesigning identity found in keychain" >&2
    exit 1
  fi
  SIGN_IDENTITY="$(printf '%s\n' "$line" | /usr/bin/sed -E 's/.*"([^"]+)".*/\1/')"
  if [[ -z "$SIGN_IDENTITY" ]]; then
    echo "error: failed to parse SurTeam identity from: $line" >&2
    exit 1
  fi
}

sign_path() {
  local target="$1"
  /usr/bin/codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$target"
}

sign_app_bundle() {
  local app="$1"
  local dylib
  for dylib in "$app"/Contents/Frameworks/*.dylib; do
    [[ -f "$dylib" ]] || continue
    sign_path "$dylib"
  done
  if [[ -x "$app/Contents/MacOS/tsimed" ]]; then
    sign_path "$app/Contents/MacOS/tsimed"
  fi
  if [[ -x "$app/Contents/MacOS/TSInputMethod" ]]; then
    if [[ -f "$ENTITLEMENTS" ]]; then
      /usr/bin/codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$app/Contents/MacOS/TSInputMethod"
    else
      sign_path "$app/Contents/MacOS/TSInputMethod"
    fi
  fi
  if [[ -f "$ENTITLEMENTS" && -x "$app/Contents/MacOS/TSInputMethod" ]]; then
    /usr/bin/codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$app"
  else
    /usr/bin/codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$app"
  fi
}

echo "==> build macOS IMKit app + tsimed"
(cd "$ROOT/platforms/macos" && make app)

cp -R "$APP_SRC" "$APP_STAGE"

echo "==> embed dictionary and LaunchAgent template"
mkdir -p "$APP_STAGE/Contents/Resources/data/dicts" "$APP_STAGE/Contents/Resources/LaunchAgents"
cp "$ROOT/data/dicts/rime-ice.tsdict" "$APP_STAGE/Contents/Resources/data/dicts/"
cp "$ROOT/data/dicts/LICENSE.rime-ice.json" "$APP_STAGE/Contents/Resources/data/dicts/"
if [[ -f "$ROOT/data/dicts/rime-ice.tsdict.meta.json" ]]; then
  cp "$ROOT/data/dicts/rime-ice.tsdict.meta.json" "$APP_STAGE/Contents/Resources/data/dicts/"
fi
if [[ -f "$ROOT/data/dicts/emoji.txt" ]]; then
  cp "$ROOT/data/dicts/emoji.txt" "$APP_STAGE/Contents/Resources/data/dicts/"
fi

cat > "$APP_STAGE/Contents/Resources/LaunchAgents/$AGENT_LABEL.plist" <<'EOF'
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

echo "==> codesign with SurTeam identity"
resolve_sign_identity
echo "using identity: $SIGN_IDENTITY"
sign_app_bundle "$APP_STAGE"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_STAGE"
/usr/bin/codesign --verify --verbose=2 "$APP_STAGE/Contents/MacOS/tsimed"

if [[ "$(/usr/bin/id -u)" -eq 0 ]]; then
  CONSOLE_USER="$(/usr/bin/stat -f %Su /dev/console 2>/dev/null || true)"
  if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" || "$CONSOLE_USER" == "_mbsetupuser" ]]; then
    CONSOLE_USER="${SUDO_USER:-}"
  fi
  if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" ]]; then
    USER_HOME="$(/usr/bin/dscl . -read "/Users/$CONSOLE_USER" NFSHomeDirectory | /usr/bin/awk '{print $2}')"
    UID_NUM="$(/usr/bin/id -u "$CONSOLE_USER")"
  else
    USER_HOME="$HOME"
    UID_NUM="$(/usr/bin/id -u)"
  fi
else
  CONSOLE_USER="$(/usr/bin/id -un)"
  USER_HOME="$HOME"
  UID_NUM="$(/usr/bin/id -u)"
fi

USER_DEST="$USER_HOME/Library/Input Methods/TSInputMethod.app"
AGENT_DIR="$USER_HOME/Library/LaunchAgents"
AGENT_PLIST="$AGENT_DIR/$AGENT_LABEL.plist"
LOG_DIR="$USER_HOME/Library/Logs"

run_as_console_user() {
  local cmd="$1"
  if [[ "$(/usr/bin/id -u)" -eq 0 && -n "${CONSOLE_USER:-}" && "$CONSOLE_USER" != "root" ]]; then
    /usr/bin/su -m "$CONSOLE_USER" -c "$cmd"
  else
    /bin/bash -lc "$cmd"
  fi
}

echo "==> install to $DEST_APP"
if [[ "$(/usr/bin/id -u)" -eq 0 ]]; then
  /bin/mkdir -p "$DEST_DIR"
  /bin/rm -rf "$DEST_APP"
  /bin/cp -R "$APP_STAGE" "$DEST_APP"
  /usr/bin/xattr -dr com.apple.quarantine "$DEST_APP" >/dev/null 2>&1 || true
  /usr/bin/xattr -cr "$DEST_APP" >/dev/null 2>&1 || true
  /usr/sbin/chown -R root:wheel "$DEST_APP"
  /bin/rm -rf "$USER_DEST" || true
else
  /usr/bin/sudo /bin/mkdir -p "$DEST_DIR"
  /usr/bin/sudo /bin/rm -rf "$DEST_APP"
  /usr/bin/sudo /bin/cp -R "$APP_STAGE" "$DEST_APP"
  /usr/bin/sudo /usr/bin/xattr -dr com.apple.quarantine "$DEST_APP" >/dev/null 2>&1 || true
  /usr/bin/sudo /usr/bin/xattr -cr "$DEST_APP" >/dev/null 2>&1 || true
  /usr/bin/sudo /usr/sbin/chown -R root:wheel "$DEST_APP"
  /bin/rm -rf "$USER_DEST" || true
fi

TSIMED="$DEST_APP/Contents/MacOS/tsimed"
IME_BIN="$DEST_APP/Contents/MacOS/TSInputMethod"
DICT="$DEST_APP/Contents/Resources/data/dicts/rime-ice.tsdict"
TEMPLATE="$DEST_APP/Contents/Resources/LaunchAgents/$AGENT_LABEL.plist"
STDOUT="$LOG_DIR/tsimed.log"
STDERR="$LOG_DIR/tsimed.err.log"

echo "==> refresh input source registration and daemon"
/usr/bin/killall TSInputMethod >/dev/null 2>&1 || true
/usr/bin/killall TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true
if [[ -x "$IME_BIN" ]]; then
  run_as_console_user "\"$IME_BIN\" --register-input-source" || true
  run_as_console_user "\"$IME_BIN\" --enable-input-source" || true
fi
/usr/bin/killall TextInputMenuAgent TextInputSwitcher >/dev/null 2>&1 || true

run_as_console_user "mkdir -p '$AGENT_DIR' '$LOG_DIR'"
run_as_console_user "
  if launchctl print 'gui/$UID_NUM/com.surteam.tsime.imed' >/dev/null 2>&1; then
    launchctl bootout 'gui/$UID_NUM/com.surteam.tsime.imed' >/dev/null 2>&1 || true
  fi
  rm -f '$AGENT_DIR/com.surteam.tsime.imed.plist'
  if launchctl print 'gui/$UID_NUM/$AGENT_LABEL' >/dev/null 2>&1; then
    launchctl bootout 'gui/$UID_NUM/$AGENT_LABEL' >/dev/null 2>&1 || true
  fi
  sed \
    -e 's|__TSIMED__|$TSIMED|g' \
    -e 's|__DICT__|$DICT|g' \
    -e 's|__STDOUT__|$STDOUT|g' \
    -e 's|__STDERR__|$STDERR|g' \
    '$TEMPLATE' > '$AGENT_PLIST'
  launchctl bootstrap 'gui/$UID_NUM' '$AGENT_PLIST'
  launchctl enable 'gui/$UID_NUM/$AGENT_LABEL' >/dev/null 2>&1 || true
  launchctl kickstart -k 'gui/$UID_NUM/$AGENT_LABEL' >/dev/null 2>&1 || true
"

for _ in 1 2 3 4 5 6 7 8 9 10; do
  if /usr/bin/pgrep -x tsimed >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done
/usr/bin/killall TSInputMethod >/dev/null 2>&1 || true

echo "==> upgraded $DEST_APP (signed with: $SIGN_IDENTITY)"
