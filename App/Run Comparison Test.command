#!/bin/bash
# Runs the app on the 12 test originals, routed as if they were in the job's TIFFs_Temp,
# writing everything to "Test Output" (nothing in the real job or Dropbox folders is touched).
cd "$(dirname "$0")"
HERE="$(pwd)"
OUT="$HERE/../Test Output"
rm -rf "$OUT"; mkdir -p "$OUT"
exec > >(tee "$OUT/run.log") 2>&1
JOBTEMP="$HOME/Pictures/Active Jobs (Laptop)/03 Portraits - Lifestyle and Studio/261003 Maddison, George, Ronnie & Freddie/Level 1/TIFFs/Evoto/TIFFs_Temp"
time "/Applications/PW Derivatives.app/Contents/MacOS/PW Derivatives" --process --recipe "PW Derivatives" \
   --test-root "$OUT" --pretend-dir "$JOBTEMP" "$HERE/../Test Originals"
echo "=== TEST RUN FINISHED ==="
