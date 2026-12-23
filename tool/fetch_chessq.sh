#!/usr/bin/env bash
# Downloads ChessQ V6 Lite (https://github.com/JSeytre/chessqueries) into assets/models/.
# The model is under the PolyForm Noncommercial License 1.0.0: personal, non-commercial use only.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p assets/models
curl -fL -o assets/models/chessq-lite.onnx.part \
  "https://huggingface.co/joelseytre/chessq-lite/resolve/a0393fdd5a7dfafd1a6d91e0d9b7c50aeacff025/cq-vit-s-644-v6-seed1-onnx-int8-r1.onnx"
echo "b5469a816bbc0c0574c4c02da6aff95286b1e3c90cb233e4e3d8750e1eed6e51  assets/models/chessq-lite.onnx.part" | sha256sum -c
mv assets/models/chessq-lite.onnx.part assets/models/chessq-lite.onnx
