#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Reports
bin="轻贴.app/Contents/MacOS/QuickPaste"
"$bin" --smoke | tee Reports/smoke.txt
"$bin" --test | tee Reports/regression.txt
"$bin" --screens | tee Reports/ui.txt
