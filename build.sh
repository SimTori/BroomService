#!/bin/zsh
# BroomService 빌드 스크립트
#   ./build.sh          → build/BroomService.app
#   ./build.sh run      → 빌드 후 실행
#   ./build.sh install  → /Applications 에 복사
set -euo pipefail
cd "$(dirname "$0")"

# Homebrew clang이 PATH 앞에 있어도 Apple clang(Objective-C++/AppKit)을 쓴다.
export CC=/usr/bin/clang CXX=/usr/bin/clang++ OBJCXX=/usr/bin/clang++

# 앱 아이콘 생성 (최초 1회)
if [[ ! -f resources/AppIcon.icns ]]; then
  echo "▸ 앱 아이콘 생성"
  tmp=$(mktemp -d)
  /usr/bin/clang++ -std=c++20 -fobjc-arc tools/make_icon.mm -framework Cocoa -o "$tmp/make_icon"
  "$tmp/make_icon" "$tmp/AppIcon.iconset"
  iconutil -c icns "$tmp/AppIcon.iconset" -o resources/AppIcon.icns
  rm -rf "$tmp"
fi

cmake -S . -B build -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build build -j "$(sysctl -n hw.ncpu)"
# Info.plist만 바뀌면 링크가 다시 돌지 않아 POST_BUILD 서명이 빠지므로 항상 다시 서명한다
codesign --force --deep --sign - build/BroomService.app

echo "✔ build/BroomService.app"

case "${1:-}" in
  run) open build/BroomService.app ;;
  install)
    rm -rf /Applications/BroomService.app
    cp -R build/BroomService.app /Applications/
    echo "✔ /Applications/BroomService.app 설치 완료"
    ;;
esac
