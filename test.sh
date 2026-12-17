#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source_files=()
for f in Sources/*.swift; do
    if [[ "$f" != "Sources/App.swift" ]]; then source_files+=("$f"); fi
done
source Tools/speech-flags.sh
bash Tools/compiler.sh "${speech_flags[@]}" -Xlinker -rpath -Xlinker @executable_path/../Vendor/Sherpa -D TRANSPORT_FIXTURES -parse-as-library -whole-module-optimization -O "${source_files[@]}" Tests/Tests.swift Tests/Scenario.swift Tests/WindowHit.swift Tests/MessageChecks.swift Tests/VoiceReplay.swift Tests/RefactorChecks.swift Tests/Speed.swift -o .build/tests
if [[ "$*" == "--windows" ]]; then .build/tests --windows; exit; fi
if [[ "$*" != "--build" ]]; then python3 Tests/Mock.py; fi
