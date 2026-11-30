#!/bin/sh
# Convert the owner-provided GLB with Apple's USD tools; source stays unchanged.
set -eu
if [ "$#" -ne 1 ]; then
    echo 'Usage: sh Tools/convert_kitt_model.sh /path/to/KITT.glb' >&2
    exit 2
fi
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
conversion_dir=$(mktemp -d "${TMPDIR:-/tmp}/kitt-model.XXXXXX")
/usr/bin/usdextract "$1" -o "$conversion_dir"
source_name=$(basename "$1" .glb)
mkdir -p "$project_dir/KITTVisionPro/Resources/Models"
/usr/bin/usdzip "$project_dir/KITTVisionPro/Resources/Models/KITT.usdz" \
    --arkitAsset "$conversion_dir/$source_name.usdc"
echo 'Converted model: KITTVisionPro/Resources/Models/KITT.usdz'
