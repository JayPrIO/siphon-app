# Sourced by the other scripts. Lets Siphon build with only the Command Line
# Tools installed: SwiftUI in the macOS 27 SDK needs a macro plugin that ships
# with Xcode, so fall back to the newest 26.x SDK when Xcode is not selected.
SWIFT_FLAGS=()
if [[ "$(xcode-select -p)" == */CommandLineTools ]]; then
  clt="$(xcode-select -p)"
  sdk="$(ls -d "$clt"/SDKs/MacOSX26.*.sdk 2>/dev/null | sort -V | tail -1)"
  [[ -n "$sdk" ]] && export SDKROOT="$sdk"
  SWIFT_FLAGS+=(-Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing")
fi
