#!/bin/sh
set -eu
MODULA_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
. "$MODULA_ROOT/ios/.xcode.env"
[ "$("$NODE_BINARY" -p 'process.versions.node.split(".")[0]')" = 22 ] || { echo 'error: Modula runtime requires Node 22'; exit 1; }

STAMP_FILE="${DERIVED_FILE_DIR:?DERIVED_FILE_DIR is required}/modula-runtime-bundle.stamp"
BUNDLE_FILE="${TARGET_BUILD_DIR:?TARGET_BUILD_DIR is required}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?UNLOCALIZED_RESOURCES_FOLDER_PATH is required}/main.jsbundle"

runtime_fingerprint() {
  {
    (cd "$MODULA_ROOT" && find runtime packages -type f | sort | while IFS= read -r f; do shasum -a 256 "$f"; done)
    (cd "$MODULA_ROOT" && shasum -a 256 package-lock.json ios/.xcode.env scripts/bundle-runtime.sh node_modules/react-native/scripts/react-native-xcode.sh Tools/Nodus/manifests/nodus-r7-experimental.json Tools/Nodus/scripts/prepare-development-model.sh)
  } | shasum -a 256 | cut -d' ' -f1
}

FINGERPRINT="$(runtime_fingerprint)"

export PROJECT_ROOT="$MODULA_ROOT/runtime"
export REACT_NATIVE_PATH="$MODULA_ROOT/node_modules/react-native"
export ENTRY_FILE=index.js
export FORCE_BUNDLING=1
export NODE_BINARY
if [ -f "$STAMP_FILE" ] && [ -f "$BUNDLE_FILE" ] && [ "$(cat "$STAMP_FILE")" = "$FINGERPRINT" ]; then
  echo "Module runtime bundle is current, skipping Metro bundling"
else
  /bin/sh "$REACT_NATIVE_PATH/scripts/react-native-xcode.sh"
  printf '%s\n' "$FINGERPRINT" > "$STAMP_FILE"
fi
"$MODULA_ROOT/Tools/Nodus/scripts/prepare-development-model.sh"
