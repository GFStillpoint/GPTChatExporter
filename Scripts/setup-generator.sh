#!/bin/bash
set -euo pipefail
# Pin the universal release to avoid a Homebrew source build on Intel hosts.
cd "$RUNNER_TEMP"
curl -fsSL --retry 2 --max-time 90 https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.artifactbundle.zip -o xcodegen.zip
echo "ff0f326038509375ba0406181d6c3c395250c0a451e0a4cf4e7f918a6ee27529  xcodegen.zip" | shasum -a 256 -c -
unzip -q xcodegen.zip -d generator
generator=$(find "$RUNNER_TEMP/generator" -type f -path '*/bin/xcodegen' -print -quit)
test -n "$generator"
chmod +x "$generator"
"$generator" --help >/dev/null
dirname "$generator" >> "$GITHUB_PATH"
