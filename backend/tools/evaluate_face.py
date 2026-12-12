"""Offline face-match evaluation helper.

Usage (from backend/):
  python tools/evaluate_face.py --enroll enroll.jpg --probe a.jpg b.jpg

For each probe image it detects the single face, embeds it, and prints
the cosine similarity against the enrollment embedding plus PASS/FAIL
at the configured FACE_MATCH_THRESHOLD. Use genuine/impostor probe sets
you collected yourself to calibrate thresholds; this tool makes no
accuracy claim by itself. Images are read only, never modified.
"""

import argparse
import sys
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from config import settings  # noqa: E402
from services.face_engine import (  # noqa: E402
    cosine_similarity,
    decode_image,
    load_face_engine,
)
from services.face_quality import qualify_face  # noqa: E402


def embed_single(engine, path: Path):
    data = path.read_bytes()
    image = decode_image(
        data,
        max_bytes=settings.face_max_frame_bytes,
        max_dimension=settings.face_max_dimension,
    )
    faces = engine.detect(image)
    face, reason = qualify_face(image, faces)
    if face is None:
        raise SystemExit(f"{path}: no qualified face ({reason})")
    return engine.embed(image, face)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--enroll", required=True, help="Enrollment image")
    parser.add_argument(
        "--probe", nargs="+", required=True, help="One or more probe images"
    )
    parser.add_argument(
        "--threshold",
        type=float,
        default=settings.face_match_threshold,
        help="Cosine threshold (default FACE_MATCH_THRESHOLD)",
    )
    args = parser.parse_args()

    engine = load_face_engine(settings.face_detect_score)
    if not engine.available:
        print("Face engine unavailable (models missing/mismatched?)", file=sys.stderr)
        return 1

    reference = embed_single(engine, Path(args.enroll))
    failures = 0
    for probe in args.probe:
        embedding = embed_single(engine, Path(probe))
        score = cosine_similarity(reference, embedding)
        verdict = "PASS" if score >= args.threshold else "FAIL"
        if verdict == "FAIL":
            failures += 1
        print(f"{probe}: cosine={score:.4f} {verdict} (threshold={args.threshold})")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
