#!/bin/sh
# Puts the static files of the web version in site/. IMAGE names the kernel (images/dev.Image by
# default) and IMAGE_INFO the JSON with its versions (the file next to it with .json by default).
set -eu
cd "$(dirname "$0")/.."
IMAGE=${IMAGE:-images/dev.Image}
IMAGE_INFO=${IMAGE_INFO:-$IMAGE.json}
XTERM=6.0.0
XTERM_SHA=$(cat scripts/xterm.sha256)
FIT=0.11.0

mkdir -p build
[ -f build/xterm.tgz ] || curl -fsSL --retry 3 -o build/xterm.tgz "https://registry.npmjs.org/@xterm/xterm/-/xterm-$XTERM.tgz"
[ -f build/fit.tgz ] || curl -fsSL --retry 3 -o build/fit.tgz "https://registry.npmjs.org/@xterm/addon-fit/-/addon-fit-$FIT.tgz"
echo "$XTERM_SHA" | sha256sum -c -

puy build --target linux-x64
puy build --target web --compress

rm -rf site
mkdir -p site/emulator site/xterm
cp web/index.html web/style.css web/app.js web/worker.js site/
cp dist/web/puyrv/puy.js dist/web/puyrv/*.wasm dist/web/puyrv/puyrv.puyc site/emulator/
tar -xzf build/xterm.tgz -C site/xterm --strip-components=2 package/lib/xterm.js package/css/xterm.css
tar -xzf build/xterm.tgz -C site/xterm --strip-components=1 package/LICENSE
tar -xzf build/fit.tgz -C site/xterm --strip-components=2 package/lib/addon-fit.js

puy run tools/pack.pas "$IMAGE" site/linux.zst
# The same instruction clock each time, so the snapshot is always the same
dist/linux-x64/puyrv "$IMAGE" --instruction-clock 20 --until '# ' --save site/snapshot.zst < /dev/null > build/boot.log
python3 - "$IMAGE_INFO" "$XTERM" <<'P' > site/site.json
import json, sys, tomllib
package = tomllib.load(open('puy.toml', 'rb'))['package']
repository = 'https://github.com/tokibito/puy-rv'
versions = [
    {'name': 'puy-rv', 'version': package['version'], 'license': 'MIT', 'url': repository},
    {'name': 'Puy', 'version': package['toolchain'], 'license': 'MIT', 'url': 'https://github.com/puy-lang/puy'},
    *json.load(open(sys.argv[1])),
    {'name': 'xterm.js', 'version': sys.argv[2], 'license': 'MIT', 'url': 'https://github.com/xtermjs/xterm.js'},
]
json.dump({'versions': versions}, sys.stdout, ensure_ascii=False, indent=1)
P
touch site/.nojekyll
ls -l site site/emulator
