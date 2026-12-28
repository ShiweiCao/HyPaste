#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
for mode in idle sync panel batch; do
    轻贴.app/Contents/MacOS/QuickPaste --bench "$mode" | tee "Reports/$mode.txt"
done
