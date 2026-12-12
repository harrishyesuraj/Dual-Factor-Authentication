"""Live webcam pose demo for the yaw-ratio liveness signal.

Usage (from backend/):
  python tools/webcam_pose_demo.py [--camera 0]

Opens the webcam, detects a face per frame, draws the bounding box and
landmarks, and labels the pose FRONT / TURN_LEFT / TURN_RIGHT from the
yaw ratio ((nose_x - eye_mid_x) / inter-eye distance). Press q to quit.

Mirroring convention: this demo does NOT flip frames, and detection
runs on the raw captured frame. ``cv2.VideoCapture``/``cv2.imshow``
present the sensor image as-is, so you see yourself as another person
facing you would: your own LEFT appears on the RIGHT side of the
window. Labels are from the subject's perspective: positive yaw
(nose toward the right side of the window) is the person's own LEFT
(``TURN_LEFT``); nose toward the left side of the window is
``TURN_RIGHT``. If your camera/driver/virtual-cam flips frames
horizontally before capture, the yaw sign inverts and LEFT/RIGHT swap
-- flip frames back (``cv2.flip(frame, 1)``) before detection to
restore this convention (the backend makes the same unmirrored
assumption for uploaded frames).

NOTE: this demo has not been run against a real webcam in CI; verify
the behaviour on your own hardware before relying on the thresholds.
"""

import argparse
import sys
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

import cv2  # noqa: E402

from config import settings  # noqa: E402
from services.face_engine import load_face_engine  # noqa: E402
from services.face_quality import is_front, satisfies_turn, yaw_ratio  # noqa: E402


def label_for(face) -> str:
    if is_front(face):
        return "FRONT"
    if satisfies_turn(face, "TURN_LEFT"):
        return "TURN_LEFT"
    if satisfies_turn(face, "TURN_RIGHT"):
        return "TURN_RIGHT"
    yaw = yaw_ratio(face)
    return f"yaw={yaw:+.2f}" if yaw is not None else "yaw=n/a"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--camera", type=int, default=0)
    args = parser.parse_args()

    engine = load_face_engine(settings.face_detect_score)
    if not engine.available:
        print("Face engine unavailable (models missing/mismatched?)", file=sys.stderr)
        return 1

    capture = cv2.VideoCapture(args.camera)
    if not capture.isOpened():
        print(f"Cannot open webcam index {args.camera}", file=sys.stderr)
        return 1
    try:
        while True:
            ok, frame = capture.read()
            if not ok:
                print("Webcam frame read failed", file=sys.stderr)
                return 1
            faces = engine.detect(frame)
            if len(faces) == 1:
                face = faces[0]
                x, y, w, h = (int(v) for v in face.box)
                cv2.rectangle(frame, (x, y), (x + w, y + h), (0, 255, 0), 2)
                for lx, ly in face.landmarks:
                    cv2.circle(frame, (int(lx), int(ly)), 3, (0, 0, 255), -1)
                cv2.putText(
                    frame,
                    label_for(face),
                    (x, max(0, y - 10)),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.7,
                    (0, 255, 0),
                    2,
                )
            else:
                cv2.putText(
                    frame,
                    f"faces: {len(faces)}",
                    (10, 30),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.7,
                    (0, 0, 255),
                    2,
                )
            cv2.imshow("pose demo (q to quit)", frame)
            if cv2.waitKey(1) & 0xFF == ord("q"):
                break
    finally:
        capture.release()
        cv2.destroyAllWindows()
    return 0


if __name__ == "__main__":
    sys.exit(main())
