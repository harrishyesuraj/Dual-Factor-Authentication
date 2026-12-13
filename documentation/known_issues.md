# Known Issues

- Developer tools "Capture test frame" fails with `no_frame` on the
  Windows webcam; the operator and enrollment flows work. Planned
  fix: take the test frame from the same preview stream.
- ESP32 firmware compiles but has NEVER been tested on hardware
  (RC522, LCD address, relay polarity, Wi-Fi, HMAC on device).
- Android, iOS and Linux apps have never been built or run; only
  Windows was tested.
- Enrollment API is all-or-nothing and gives one rejection reason
  (no per-photo detail in the response; face status reports only
  enrolled-or-not plus `created_at`, no count).
- Printed-photo spoof not tested; deepfake not tested.
- Face calibration not done (see `documentation/security_status.md`):
  no false accept/reject rates measured; webcam tuning values were
  hand-tuned on one laptop webcam by one person.
- Flutter project name is `flutter_application_1` (left as is to
  avoid changing the Android application id).
- Backend uses plain HTTP; no HTTPS reverse proxy yet.
