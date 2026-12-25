#!/bin/sh
# Shows which operations of the instruction loop run how often; with --weights, tunes the loop to it
set -eu
cd "$(dirname "$0")/.."
trap 'puy run tools/genloop.pas && puy fmt src/Rv/Machine.pas' EXIT
puy run tools/genloop.pas --count
puy --define COUNT_OPS run tools/profile.pas "${IMAGE:-images/linux.Image}" "$@"
