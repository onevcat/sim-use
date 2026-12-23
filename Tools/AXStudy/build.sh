#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")/../../.."
root=$PWD
cd idb
test "$(git rev-parse HEAD)" = 08c829d170d7b959f3396c85405d77adc404ca1d
xcodegen generate
python3 -m CI.xcodegen_headers FBSimulatorControl.xcodeproj/project.pbxproj
(cd SimulatorFrameworkBridge && xcodegen generate)
python3 -m CI.xcodegen_headers SimulatorFrameworkBridge/SimulatorFrameworkBridge.xcodeproj/project.pbxproj
flags=(-configuration Release -derivedDataPath "$root/dd" ARCHS=arm64 CLANG_ENABLE_EXPLICIT_MODULES=NO -jobs 5)
xcodebuild -project SimulatorFrameworkBridge/SimulatorFrameworkBridge.xcodeproj -scheme SimulatorFrameworkBridge-iOS -sdk iphonesimulator "${flags[@]}" build >"$root/guest.log" 2>&1
xcodebuild -project FBSimulatorControl.xcodeproj -scheme FBSimulatorAX -destination 'platform=macOS,arch=arm64' "${flags[@]}" build >"$root/host.log" 2>&1
cd "$root"
if [[ ! -e Resources ]]; then ln -s dd/Build/Products/Release-iphonesimulator Resources; fi
study=$(cd "$(dirname "$0")" && pwd)
python3 "$study/link.py"
