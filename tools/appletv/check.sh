#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
trap 'rm -f "$out/home-tests"; rmdir "$out"' EXIT
swiftc -frontend -parse appletv/CueTV/*.swift appletv/CueRemoteTests/*.swift
plutil -lint -- appletv/CueTV.xcodeproj/project.pbxproj
swiftc -swift-version 5 appletv/CueTV/Models.swift appletv/CueTV/HomeStream.swift tools/appletv/HomeTests.swift -o "$out/home-tests"
"$out/home-tests"
python3 -B -m unittest discover -s tools/appletv -v
