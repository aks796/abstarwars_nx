#!/bin/sh
# Build abstarwars_nx.nro (the launcher) with the runtime's launcher build
# (devkitPro's 64-bit toolchain container). Build the wrapper first
# (../build.sh): the NRO carries ../abstarwars_nx.nsp and ../abstarwars_nx.build.
HERE="$(cd "$(dirname "$0")" && pwd)"
LAUNCHER_DIR="$HERE" PAYLOAD=abstarwars_nx exec "$HERE/../runtime/launcher/build.sh" "$@"
