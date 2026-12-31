#!/usr/bin/env bash
# Checks ss-gameforge-save-cloud in a new project, with a pretend cloud.
# Usage: GODOT=/path/to/godot validation/save-cloud/run.sh
set -euo pipefail

GODOT="${GODOT:-godot}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cp -R "$root/validation/save-cloud/project/." "$work/"
mkdir -p "$work/addons"
for a in ss-gameforge-singleton ss-gameforge-save ss-gameforge-save-cloud; do
	cp -R "$root/addons/$a" "$work/addons/"
done

"$GODOT" --headless --path "$work" --import >/dev/null 2>&1 || true
mkdir "$work/.state"
STATE_DIR="$work/.state" "$GODOT" --headless --path "$work" -s res://validate.gd 2>&1 | tee "$work/out.txt"
grep -q '^RESULT: PASS' "$work/out.txt"
! grep -qE 'SCRIPT ERROR|Parse Error' "$work/out.txt"
