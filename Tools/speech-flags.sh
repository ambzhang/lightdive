# Keep the native speech and local intent engines identical for app and tests.
mkdir -p .build
if [[ ! -s .build/planner.o || Tools/Planner.cpp -nt .build/planner.o ]]; then
    clang++ -std=c++17 -target x86_64-apple-macos14 -O2 -Wno-deprecated-declarations -IVendor/Planner/include -c Tools/Planner.cpp -o .build/planner.o
fi
speech_flags=(-import-objc-header "$PWD/Tools/LightCue.h" -L "$PWD/Vendor/Sherpa" -lsherpa-onnx-c-api .build/planner.o Vendor/Planner/libQwen.a -lc++)
