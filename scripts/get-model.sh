#!/bin/zsh
# Downloads the panel detector (58 MB, Apache-2.0) from its own page, at the exact version this app was tested with.
# usage: get-model.sh
set -e
cd "${0:A:h}/.."
from=https://huggingface.co/forkger/manga-panel-rfdetr/resolve/4affe8220ac7869e8b0ae9469364147ab9e7d7a5
model=manga-panel-rfdetr-med-576-fp16.mlpackage
typeset -A sums=(
  $model/Manifest.json 0e79ed62aa22f1d3305bd313d4111d10313c3b9b637034bc992073c79608bc8c
  $model/Data/com.apple.CoreML/model.mlmodel 659f05e34165d5edb55224ff26305c95c31dfec25d5c118fa283d66aebde1bd2
  $model/Data/com.apple.CoreML/weights/weight.bin 0010f88d285227b4f4523c00ab45e69bc506f52467aa6bbaf710fbd5980f514d
  LICENSE cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30
  NOTICE 07356fec65c96c22b2762cc6c7d965e38ce96c6adc9767dd297c2e82170f5aad
)
right() { [[ -f $1 && $(shasum -a 256 "$1" | cut -d' ' -f1) == $2 ]] }
for file sum in ${(kv)sums}; do
  to=Models/rfdetr/$file
  right "$to" $sum && continue
  mkdir -p "${to:h}"
  curl --fail --location --progress-bar --output "$to.part" "$from/$file"
  right "$to.part" $sum || { rm -f "$to.part"; echo "$file is not the expected version; nothing was kept."; exit 1; }
  mv "$to.part" "$to"
done
echo "The panel detector is ready in Models/rfdetr."
