#!/bin/zsh
set -eu
source_dir="${0:A:h}"
temporary=$(mktemp -d)
trap '/usr/bin/find "$temporary" -depth -delete' EXIT
xcrun swiftc -swift-version 5 -import-objc-header "$source_dir/Sources/LidNotifications.h" \
    "$source_dir/Sources/Copy.swift" "$source_dir/Sources/BrightnessRules.swift" "$source_dir/Sources/MacHardware.swift" "$source_dir/Sources/BrightnessSession.swift" \
    "$source_dir/Tests/BrightnessSessionTests.swift" -o "$temporary/session-tests"
"$temporary/session-tests" "$source_dir/Resources"
