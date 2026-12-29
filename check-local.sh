#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" == "--waveform" ]]; then
    bash Tools/compiler.sh -parse-as-library Sources/Waveform.swift Tests/WaveformChecks.swift -o .build/waveform-tests
    shift
    exec .build/waveform-tests "$@"
fi
source_files=()
for f in Sources/*.swift; do
    if [[ "$f" != "Sources/App.swift" ]]; then source_files+=("$f"); fi
done
source Tools/speech-flags.sh
bash Tools/compiler.sh "${speech_flags[@]}" -Xlinker -rpath -Xlinker @executable_path/../Vendor/Sherpa -D LOCAL_TESTS -parse-as-library -whole-module-optimization -O "${source_files[@]}" Tests/OCR.swift Tests/LocalTests.swift Tests/SymbolChecks.swift Tests/AutomationChecks.swift Tests/VocabularyChecks.swift Tests/IntentChecks.swift Tests/GlobalChecks.swift Tests/GoalChecks.swift Tests/Scenario.swift Tests/WindowHit.swift Tests/MessageChecks.swift Tests/VoiceReplay.swift Tests/RefactorChecks.swift Tests/Speed.swift Tests/LiveChecks.swift Tests/OnlineChecks.swift Tests/VoiceFocusChecks.swift -o .build/local-tests
if [[ "$*" != "--build" ]]; then .build/local-tests "$@"; fi
