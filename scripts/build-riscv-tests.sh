#!/bin/sh
# Builds the -p- programs of riscv-tests (rv32ui, rv32um, rv32ua) into build/riscv-tests with clang
# and lld. RISCV_TESTS may name a checkout; otherwise the commit below is fetched.
set -eu
cd "$(dirname "$0")/.."
COMMIT=d11abcf43810c3f3abcb3e033d4b7de165cd07e7
OUT=build/riscv-tests
SRC=${RISCV_TESTS:-build/riscv-tests-src}
if [ ! -d "$SRC" ]; then
    git init -q "$SRC"
    git -C "$SRC" fetch -q --depth 1 https://github.com/riscv-software-src/riscv-tests "$COMMIT"
    git -C "$SRC" checkout -q FETCH_HEAD
    git -C "$SRC" submodule update -q --init --depth 1 env
fi
mkdir -p "$OUT"
for suite in rv32ui rv32um rv32ua; do
    for file in "$SRC/isa/$suite"/*.S; do
        name=$suite-p-$(basename "$file" .S)
        clang --target=riscv32 -march=rv32ima_zicsr_zifencei -mabi=ilp32 -mno-relax -static \
            -nostdlib -nostartfiles -fuse-ld=lld -Wno-unused-command-line-argument \
            -I "$SRC/env/p" -I "$SRC/isa/macros/scalar" -T "$SRC/env/p/link.ld" \
            -o "$OUT/$name" "$file"
    done
done
echo "$(ls "$OUT" | wc -l) programs in $OUT"
