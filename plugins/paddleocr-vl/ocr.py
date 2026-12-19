"""Line-level OCR with PaddleOCR-VL's "spotting" task, one JSON line per image."""
import json
import sys

# The libraries print progress on stdout; keep stdout for results only.
out, sys.stdout = sys.stdout, sys.stderr

from paddleocr import PaddleOCRVL

pipeline = PaddleOCRVL(
    vl_rec_backend="mlx-vlm-server",
    vl_rec_server_url="http://127.0.0.1:8111/",
    vl_rec_api_model_name="PaddlePaddle/PaddleOCR-VL-1.6",
    use_layout_detection=False,
)

for image in sys.argv[1:]:
    lines = []
    for result in pipeline.predict(image, prompt_label="spotting"):
        found = result.get("spotting_res") or {}
        for quad, text in zip(found.get("rec_polys", []), found.get("rec_texts", [])):
            lines.append({"text": text, "quad": [[float(x), float(y)] for x, y in quad]})
    print(json.dumps({"image": image, "lines": lines}, ensure_ascii=False), file=out, flush=True)
