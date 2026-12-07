#!/bin/zsh
set -eu
physica_root="${0:A:h:h}"
exec "$physica_root/.tools/Godot.app/Contents/MacOS/Godot" --path "$physica_root" "$@"
