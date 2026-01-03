#!/usr/bin/env sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BUILD_DIR="$ROOT/build"
BIN_DIR="$BUILD_DIR/bin"
CACHE_DIR="$BUILD_DIR/.nimcache"
TOBARI_DIR="$BUILD_DIR/tobari"

mkdir -p "$BIN_DIR" "$CACHE_DIR" "$TOBARI_DIR"

nim c --nimcache:"$CACHE_DIR" -o:"$BIN_DIR/tobari" "$ROOT/src/tobari_cli.nim"

nim c --nimcache:"$CACHE_DIR" --path:"$ROOT/src" -o:"$BIN_DIR/basic" \
  -d:tobari -d:tobariLine -d:tobariBranch -d:tobariEmitPath="$TOBARI_DIR/tobari.json" \
  "$ROOT/examples/basic/main.nim"

nim c --nimcache:"$CACHE_DIR" --path:"$ROOT/src" -o:"$BIN_DIR/messaging" \
  -d:tobari -d:tobariLine -d:tobariBranch -d:tobariAsync -d:tobariEmitPath="$TOBARI_DIR/tobari.json" \
  "$ROOT/examples/messaging/main.nim"

nim c --nimcache:"$CACHE_DIR" --path:"$ROOT/src" -o:"$BIN_DIR/http" \
  -d:tobari -d:tobariLine -d:tobariBranch -d:tobariAsync -d:tobariEmitPath="$TOBARI_DIR/tobari.json" \
  "$ROOT/examples/http/main.nim"

echo "built: $BIN_DIR/tobari"
echo "built: $BIN_DIR/basic"
echo "built: $BIN_DIR/messaging"
echo "built: $BIN_DIR/http"
