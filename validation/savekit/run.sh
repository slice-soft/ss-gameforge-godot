#!/usr/bin/env bash
# Checks ss-gameforge-save-savekit with the real SaveKit, in a new project.
# Usage: GODOT=/path/to/godot validation/savekit/run.sh
set -euo pipefail

SAVEKIT_COMMIT=9ca2dab
SAVEKIT_TAG=0.1.1
GODOT="${GODOT:-godot}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cp -R "$root/validation/savekit/project/." "$work/"
mkdir -p "$work/addons"
for a in ss-gameforge-singleton ss-gameforge-save ss-gameforge-save-savekit; do
	cp -R "$root/addons/$a" "$work/addons/"
done
git clone -q --depth 1 --branch "$SAVEKIT_TAG" -c advice.detachedHead=false \
	https://github.com/fernforestgames/godot-savekit "$work/.savekit"
commit="$(git -C "$work/.savekit" rev-parse --short=7 HEAD)"
[ "$commit" = "$SAVEKIT_COMMIT" ] || { echo "SaveKit $SAVEKIT_TAG is $commit, expected $SAVEKIT_COMMIT"; exit 1; }
cp -R "$work/.savekit/addons/savekit" "$work/addons/"
rm -rf "$work/.savekit"

"$GODOT" --headless --path "$work" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$work" -s res://validate.gd 2>&1 | tee "$work/out.txt"
grep -q '^RESULT: PASS' "$work/out.txt"
