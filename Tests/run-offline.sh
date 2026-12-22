#!/bin/bash
# Compile only the headless tests. Never resolve packages or launch TomatoBar.
set -euo pipefail
cd "$(dirname "$0")/.."

lock=TomatoBar.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
export GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=file
revision=
index=0
while identity=$(plutil -extract "pins.$index.identity" raw -o - "$lock" 2>/dev/null); do
    if [[ "$identity" == swiftstate ]]; then
        revision=$(plutil -extract "pins.$index.state.revision" raw -o - "$lock")
        break
    fi
    index=$((index+1))
done
: "${revision:?SwiftState revision missing from Package.resolved}"
repo=${1:-}
if [[ -z "$repo" ]]; then
    for candidate in "$HOME"/Library/Caches/org.swift.swiftpm/repositories/SwiftState-*; do
        if [[ -d "$candidate" ]] && git -C "$candidate" cat-file -e "$revision^{commit}" 2>/dev/null; then
            repo=$candidate
            break
        fi
    done
fi
if [[ -z "$repo" || ! -d "$repo" ]]; then
    echo "缺少本地 SwiftState 缓存。可将已有的 SwiftState 仓库路径作为参数传入。" >&2
    exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/tomatobar-tests.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp"
export CLANG_MODULE_CACHE_PATH="$work/modules" SWIFT_MODULECACHE_PATH="$work/modules"
mkdir -p "$HOME" "$TMPDIR"
git -C "$repo" archive "$revision" Sources | tar -xf - -C "$work"
swiftc -emit-module -emit-library -module-name SwiftState "$work"/Sources/*.swift -o "$work/libSwiftState.dylib"
for test in SessionTests BoundaryTests; do
    swiftc -I "$work" -L "$work" -lSwiftState -Xlinker -rpath -Xlinker "$work" \
        TomatoBar/State.swift TomatoBar/StudyLog.swift "Tests/$test.swift" -o "$work/$test"
done
swiftc TomatoBar/StudyLog.swift Tests/StudyLedgerTests.swift -o "$work/ledger"
swiftc TomatoBar/Notifications.swift Tests/NotificationActionTests.swift -o "$work/notification"
"$work/SessionTests"
"$work/BoundaryTests"
"$work/ledger"
"$work/notification"
