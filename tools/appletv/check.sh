#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -f "$out/home-tests" "$out/frames"; rmdir "$out"' EXIT
swiftc -frontend -parse appletv/CueTV/*.swift appletv/CueRemoteTests/*.swift
swiftc -frontend -parse -D DEBUG appletv/CueTV/*.swift
plutil -lint -- appletv/CueTV.xcodeproj/project.pbxproj appletv/CueTV/Info.plist
swiftc -swift-version 5 -D FRAME_TEST appletv/CueTV/Diagnostics.swift tools/appletv/FrameTests.swift -o "$out/frames"
"$out/frames"
swiftc -swift-version 5 appletv/CueTV/Models.swift appletv/CueTV/HomeStream.swift appletv/CueTV/PlayerTimeline.swift tools/appletv/HomeTests.swift -o "$out/home-tests"
"$out/home-tests"
python3 -B -m unittest discover -s tools/appletv -v
