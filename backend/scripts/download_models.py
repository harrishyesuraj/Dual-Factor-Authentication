"""Download the YuNet/SFace ONNX models from the official OpenCV Zoo
repository and record their SHA-256 hashes in models/models.lock.json.

The zoo stores these files in Git LFS, so the download uses the same
repository's LFS media endpoint (media.githubusercontent.com/media/
opencv/opencv_zoo/...), which serves the real file contents.

Run from backend/:  python -m scripts.download_models

If a download fails, the exact URL and error are reported and the
script exits non-zero. No alternate source is invented.
"""

import hashlib
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

MODELS_DIR = Path(__file__).resolve().parent.parent / "models"
LOCK_PATH = MODELS_DIR / "models.lock.json"

MODEL_URLS = {
    "face_detection_yunet_2023mar.onnx": (
        "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/"
        "models/face_detection_yunet/face_detection_yunet_2023mar.onnx"
    ),
    "face_recognition_sface_2021dec.onnx": (
        "https://media.githubusercontent.com/media/opencv/opencv_zoo/main/"
        "models/face_recognition_sface/face_recognition_sface_2021dec.onnx"
    ),
}


def _sha256_of_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_models() -> int:
    MODELS_DIR.mkdir(parents=True, exist_ok=True)
    lock: dict[str, dict[str, str]] = {}
    for filename, url in MODEL_URLS.items():
        destination = MODELS_DIR / filename
        temporary = MODELS_DIR / (filename + ".tmp")
        print(f"Downloading {url}")
        try:
            with urllib.request.urlopen(url, timeout=120) as response:
                with temporary.open("wb") as out:
                    while True:
                        chunk = response.read(1024 * 1024)
                        if not chunk:
                            break
                        out.write(chunk)
        except (urllib.error.URLError, OSError) as exc:
            print(f"ERROR downloading from {url}: {exc}", file=sys.stderr)
            temporary.unlink(missing_ok=True)
            return 1
        temporary.replace(destination)
        sha256 = _sha256_of_file(destination)
        lock[filename] = {"sha256": sha256, "source": url}
        print(f"  {filename}: sha256={sha256} ({destination.stat().st_size} bytes)")

    LOCK_PATH.write_text(json.dumps(lock, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"Wrote {LOCK_PATH}")
    return 0


def main() -> int:
    return download_models()


if __name__ == "__main__":
    sys.exit(main())
