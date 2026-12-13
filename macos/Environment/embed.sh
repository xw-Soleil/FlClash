#!/bin/sh
set -eu
source_dir="$SRCROOT/Environment"
contents="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"
helper="$contents/Helpers/FlClashEnvironment"
identifier=com.follow.clash.environment
mkdir -p "$contents/Helpers" "$contents/Library/LaunchDaemons"
set --
for architecture in $ARCHS; do
  slice="$TARGET_TEMP_DIR/FlClashEnvironment-$architecture"
  xcrun swiftc -sdk "$SDKROOT" -target "$architecture-apple-macosx13.0" \
    -swift-version 5 -O -parse-as-library "$source_dir/EnvironmentProtocol.swift" \
    "$source_dir/EnvironmentDaemon.swift" -o "$slice"
  set -- "$@" "$slice"
done
xcrun lipo -create "$@" -output "$helper"
if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]; then
  /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" \
    --options runtime --identifier "$identifier" "$helper"
fi
cp "$source_dir/$identifier.plist" "$contents/Library/LaunchDaemons/"
