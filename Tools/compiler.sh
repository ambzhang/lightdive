#!/bin/bash
set -eu
mkdir -p .build/Fast
flags=(-swift-version 5 -target x86_64-apple-macos14.0 -module-cache-path "$PWD/.build/Fast")
# Some installations of Command Line Tools retain a second, older definition of SwiftBridging.
headers="$(xcode-select -p)/usr/include/swift"
if [[ -f "$headers/bridging.modulemap" && -f "$headers/module.modulemap" ]] && grep -q "module SwiftBridging" "$headers/module.modulemap"; then
    : > .build/empty.map
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/.build/empty.map"}]}\n' "$headers" "$PWD" > .build/headers.json
    flags+=(-vfsoverlay "$PWD/.build/headers.json" -Xcc -ivfsoverlay -Xcc "$PWD/.build/headers.json")
fi
xcrun swiftc "${flags[@]}" "$@"
