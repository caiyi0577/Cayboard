#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
JNI_DIR="$ROOT/app/src/main/jni"

LIBRIME_URL="https://github.com/ximeiorg/librime.git"
LIBRIME_COMMIT="1141816890b0d675dc1223f79cb0bd328d7b3fdd"
SNAPPY_URL="https://github.com/google/snappy.git"
SNAPPY_COMMIT="6281a07b7e08629884ec93a89fea6e05c62e599c"

prepare_checkout() {
  local name="$1" url="$2" revision="$3" required_file="$4"
  local directory="$JNI_DIR/$name"
  local fresh_checkout=0

  if [[ ! -e "$directory" ]]; then
    git clone --filter=blob:none --no-checkout "$url" "$directory"
    git -C "$directory" checkout --detach "$revision"
    fresh_checkout=1
  fi

  if ! git -C "$directory" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "$directory exists but is not the pinned source repository; refusing to replace it." >&2
    return 2
  fi
  local actual
  actual="$(git -C "$directory" rev-parse HEAD)"
  if [[ "$actual" != "$revision" ]]; then
    echo "$name source is at $actual; expected $revision. Refusing to change the checkout." >&2
    return 2
  fi

  if [[ "$name" == "librime" && "$fresh_checkout" -eq 1 ]]; then
    git -C "$directory" submodule update --init --recursive --checkout
  fi
  test -f "$directory/$required_file" || {
    echo "$name checkout is missing $required_file." >&2
    return 2
  }
  echo "$name pinned at $revision"
}

prepare_checkout librime "$LIBRIME_URL" "$LIBRIME_COMMIT" CMakeLists.txt
prepare_checkout snappy "$SNAPPY_URL" "$SNAPPY_COMMIT" CMakeLists.txt
