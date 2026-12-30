#!/bin/bash
# Opens the app with made-up data, for screenshots and UI work. Your own data is not touched.
set -euo pipefail
cd "$(dirname "$0")/.."
D="$PWD/build/demo"
node scripts/demo-data.js "$D"
node Resources/refresh.js "$D" --summary >/dev/null
TOKEN_USAGE_DATA="$D" "build/Token Usage.app/Contents/MacOS/TokenUsage"
