#!/bin/sh
# Runs the Lua specs. They use the spec helpers and shared code of the game: ./run_specs.sh /path/to/Beyond-All-Reason
# More arguments go to busted, and SPEC_ORDER=reverse runs the files the other way round.
set -e
here=$(cd "$(dirname "$0")" && pwd)
game=$(cd "${1:?Give the folder with the source code of Beyond All Reason}" && pwd)
shift
overlay=$(mktemp -d)
trap 'rm -rf "$overlay"' EXIT
for path in "$game"/* "$game/.busted"; do
	ln -s "$path" "$overlay/"
done
rm "$overlay/modules"
mkdir "$overlay/modules"
for path in "$game"/modules/*; do
	[ "$(basename "$path")" = mcp_bridge ] || ln -s "$path" "$overlay/modules/"
done
ln -s "$here/modules/mcp_bridge" "$overlay/modules/"
ln -s "$here" "$overlay/mcp_ai"
cd "$overlay"
if [ "$SPEC_ORDER" = reverse ]; then
	set -- "$@" $(find -L modules/mcp_bridge/spec -name '*_spec.lua' | sort -r)
else
	set -- "$@" modules/mcp_bridge/spec
fi
busted "$@"
