#!/bin/sh
set -eu

# Keeps FirebaseMessagingInstallationIdEnabled in the built Runner.app/Info.plist
# strictly aligned with Dart's `--dart-define=USE_FCM_FID=true|false` (or an explicit
# FIREBASE_MESSAGING_INSTALLATION_ID_ENABLED build setting).
#
# Never mutates source ios/Runner/Info.plist or GoogleService-Info.plist.

PLIST_PATH="${BUILT_PRODUCTS_DIR}/${INFOPLIST_PATH}"
if [ ! -f "$PLIST_PATH" ]; then
  echo "[FCM] Built Info.plist not found at $PLIST_PATH; skipping FID flag sync."
  exit 0
fi

FID_ENABLED="false"

if [ -n "${FIREBASE_MESSAGING_INSTALLATION_ID_ENABLED:-}" ]; then
  case "$(printf '%s' "$FIREBASE_MESSAGING_INSTALLATION_ID_ENABLED" | tr '[:upper:]' '[:lower:]')" in
    true|yes|1) FID_ENABLED="true" ;;
    false|no|0) FID_ENABLED="false" ;;
  esac
elif [ -n "${DART_DEFINES:-}" ]; then
  OLD_IFS="$IFS"
  IFS=','
  for entry in $DART_DEFINES; do
    decoded=$(printf '%s' "$entry" | /usr/bin/base64 -d 2>/dev/null || true)
    case "$decoded" in
      USE_FCM_FID=*)
        val=$(printf '%s' "${decoded#USE_FCM_FID=}" | tr '[:upper:]' '[:lower:]')
        if [ "$val" = "true" ]; then
          FID_ENABLED="true"
        elif [ "$val" = "false" ]; then
          FID_ENABLED="false"
        fi
        ;;
    esac
  done
  IFS="$OLD_IFS"
fi

/usr/libexec/PlistBuddy -c "Set :FirebaseMessagingInstallationIdEnabled $FID_ENABLED" "$PLIST_PATH" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :FirebaseMessagingInstallationIdEnabled bool $FID_ENABLED" "$PLIST_PATH"

echo "[FCM] Synced FirebaseMessagingInstallationIdEnabled=$FID_ENABLED in built Info.plist"
