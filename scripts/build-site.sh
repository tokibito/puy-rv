#!/bin/sh
# Puts the static files of the web version in site/. IMAGE names the kernel (images/linux.Image by
# default); its versions are in the file next to it with .json, and the license texts of what it
# contains in the one with .licenses.txt. SOURCES is the URL where the source code of the image is.
#
# Without both the texts and SOURCES the site must not be published (the image is under the GPL):
# the page says so then, and the release workflow stops.
set -eu
cd "$(dirname "$0")/.."
IMAGE=${IMAGE:-images/linux.Image}
SOURCES=${SOURCES:-}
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

# The licenses of all of it
scripts/fetch-notices.sh web
mkdir -p site/licenses
cp LICENSE site/licenses/puy-rv.txt
for file in LICENSE NOTICE THIRD-PARTY-NOTICES; do
    cp "build/notices/web/$file" "site/licenses/puy-$file.txt"
done
mv site/xterm/LICENSE site/licenses/xterm.txt
tar -xzOf build/fit.tgz package/LICENSE > site/licenses/xterm-addon-fit.txt
if [ -f "$IMAGE.licenses.txt" ]; then
    cp "$IMAGE.licenses.txt" site/licenses/linux-image.txt
else
    SOURCES=
fi

puy run tools/pack.pas "$IMAGE" site/linux.zst
# The same instruction clock each time, so the snapshot is always the same
dist/linux-x64/puyrv "$IMAGE" --instruction-clock 20 --until '# ' --save site/snapshot.zst < /dev/null > build/boot.log
python3 - "$IMAGE.json" "$XTERM" "$SOURCES" "$FIT" <<'P' > site/site.json
import json, sys, tomllib
package = tomllib.load(open('puy.toml', 'rb'))['package']
repository = 'https://github.com/tokibito/puy-rv'
image = [{**v, 'text': 'licenses/linux-image.txt'} if sys.argv[3] else v for v in json.load(open(sys.argv[1]))]
versions = [
    {'name': 'puy-rv', 'version': package['version'], 'license': package['license'], 'url': repository, 'text': 'licenses/puy-rv.txt'},
    {'name': 'Puy', 'version': package['toolchain'], 'license': 'MIT', 'url': 'https://github.com/puy-lang/puy', 'text': 'licenses/puy-LICENSE.txt'},
    {'name': 'Puy に含まれるもの', 'version': '', 'license': '表示の一覧', 'url': 'licenses/puy-NOTICE.txt', 'text': 'licenses/puy-THIRD-PARTY-NOTICES.txt'},
    *image,
    {'name': 'xterm.js', 'version': sys.argv[2], 'license': 'MIT', 'url': 'https://github.com/xtermjs/xterm.js', 'text': 'licenses/xterm.txt'},
    {'name': '@xterm/addon-fit', 'version': sys.argv[4], 'license': 'MIT', 'url': 'https://github.com/xtermjs/xterm.js', 'text': 'licenses/xterm-addon-fit.txt'},
]
json.dump({'versions': versions, 'sources': sys.argv[3]}, sys.stdout, ensure_ascii=False, indent=1)
P
touch site/.nojekyll
ls -l site site/emulator
