#!/usr/bin/env bash
# Run Godot on the software renderer (Xvfb + Mesa lavapipe) for previews, smoke tests and QC shots,
# retrying when lavapipe crashes. Its crash (signal 11 on an "llvmpipe-N" thread) is a fragment shader
# reading a texel at a negative index: lavapipe gathers with 32-bit offsets and no bounds check unless
# the app asks for robust image access, which Godot doesn't. Metal and real GPUs don't fault on it.
# See PLAN.md (lavapipe crash). Usage: tools/sw_render.sh <godot args…>
set -u
G=${GODOT:-godot}
TRIES=${TRIES:-3}
cd "$(dirname "$0")/.."
for k in $(seq 1 "$TRIES"); do
  log=$(mktemp)
  xvfb-run -a -s "-screen 0 1440x900x24" "$G" --path . --resolution 1440x900 "$@" > "$log" 2>&1
  code=$?
  grep -vE "^ALSA|^ERROR: Condition \"status < 0\"" "$log"
  if [ $code -eq 0 ] || ! grep -q "signal 11" "$log"; then rm -f "$log"; exit $code; fi
  echo "sw_render: lavapipe crashed (try $k of $TRIES)" >&2
  rm -f "$log"
done
exit 139
