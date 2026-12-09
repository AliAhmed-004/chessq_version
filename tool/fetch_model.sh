#!/usr/bin/env bash
# Downloads the ChessCam model used by @chesscam/recorder into assets/models/.
# The model is under the PolyForm Noncommercial License 1.0.0: personal, non-commercial use only.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p assets/models
curl -fL -o assets/models/chesscam.tflite \
  "https://huggingface.co/PBatch23888/chesscam-mobilenetv4/resolve/d298e9078659094e2ca718345f528c97a20406a5/chesscam-mobilenetv4-320-v3-cal-fp16.tflite"
echo "Model saved to assets/models/chesscam.tflite"
