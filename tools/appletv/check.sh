#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -f "$out/home-tests" "$out/frames" "$out/menu-tests"; rmdir "$out"' EXIT
echo "Checking Swift sources"
swiftc -frontend -parse appletv/CueTV/*.swift appletv/CueRemoteTests/*.swift
swiftc -frontend -parse -D DEBUG appletv/CueTV/*.swift
echo "Checking the Xcode project and Info.plist"
plutil -lint -- appletv/CueTV.xcodeproj/project.pbxproj
plutil -lint -- appletv/CueTV/Info.plist
echo "Checking layout diagnostics"
swiftc -swift-version 5 -D FRAME_TEST appletv/CueTV/Diagnostics.swift tools/appletv/FrameTests.swift -o "$out/frames"
"$out/frames"
echo "Checking remote navigation"
swiftc -swift-version 5 appletv/CueTV/PageNavigation.swift tools/appletv/MenuTests.swift -o "$out/menu-tests"
"$out/menu-tests"
echo "Checking playback and Home"
swiftc -swift-version 5 appletv/CueTV/Models.swift appletv/CueTV/HomeStream.swift appletv/CueTV/PlayerTimeline.swift appletv/CueTV/LivePlaybackSupport.swift tools/appletv/HomeTests.swift -o "$out/home-tests"
"$out/home-tests"
echo "Checking the local fixtures, schemes and viewer"
python3 -B -m unittest discover -s tools/appletv -v
