#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
build="$PWD/.build"
opus="$build/opus-1.5.2"
if ! test -s "$opus/.libs/libopus.a"; then
    archive="$opus.tar.gz"
    if ! test -f "$archive"; then
        curl -fLsS --retry 2 https://downloads.xiph.org/releases/opus/opus-1.5.2.tar.gz -o "$archive.download"
        mv "$archive.download" "$archive"
    fi
    echo "65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1  $archive" | shasum -a 256 -c -
    tar -xzf "$archive" -C "$build"
    (cd "$opus" && ./configure --disable-shared --enable-static --disable-doc --disable-extra-programs && make -j4)
fi
export CGO_ENABLED=1
export CGO_CFLAGS="\"-I$opus/include\""
export CGO_LDFLAGS="\"$opus/.libs/libopus.a\""
cd Tools/LivePeer
go build -mod=readonly -trimpath -ldflags="-s -w" -o "$build/LightdivePeer" .
licenses="$build/live-licenses"
mkdir -p "$licenses"
cp "$opus/COPYING" "$licenses/Opus-LICENSE"
cp "$(go env GOROOT)/LICENSE" "$licenses/Go-LICENSE"
go list -mod=readonly -deps -f '{{if .Module}}{{.Module.Path}} {{.Module.Dir}}{{end}}' . | sort -u > "$build/live-modules.txt"
while read -r name dir; do
    if [[ -z "$name" || "$name" == "lightdive/rtc" ]]; then continue; fi
    file=$(find "$dir" -maxdepth 1 -iname 'license*' -type f | head -1)
    test -n "$file" || { echo "Missing license $name" >&2; exit 1; }
    install -m 644 "$file" "$licenses/$(echo "$name" | tr / _)-LICENSE"
done < "$build/live-modules.txt"
