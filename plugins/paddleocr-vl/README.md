# PaddleOCR-VL plugin

Makes text in scanned (image-only) pages selectable, searchable and highlightable.
Recognition runs locally.

Needs a working [PaddleOCR-VL Apple Silicon setup](https://www.paddleocr.ai/latest/en/version3.x/pipeline_usage/PaddleOCR-VL-Apple-Silicon.html)
with its MLX-VLM server on `127.0.0.1:8111`. The plugin expects a folder containing an
`env.sh` that activates the Python environment, by default
`~/Library/Application Support/PaddleOCR-VL` (override with `PADDLEOCR_VL_HOME`).

Install:

```sh
mkdir -p "$HOME/Library/Application Support/PDF Annotator/Plugins"
cp -R plugins/paddleocr-vl "$HOME/Library/Application Support/PDF Annotator/Plugins/OCR"
```

Then use **Annotate → Recognize Text** in the app.

Any other engine can be swapped in: provide an executable `Plugins/OCR/run` that
follows the contract described at the top of [`run`](run).
