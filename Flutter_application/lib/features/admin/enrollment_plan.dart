/// Face-enrollment capture constants and guidance text.
///
/// Enrollment is FRONT-only (backend rejects turned faces): a 3-2-1
/// countdown, then 5 frames captured 700ms apart while the user looks
/// straight at the camera.
class EnrollmentPlanConstants {
  static const countdownSteps = 3;
  static const countdownInterval = Duration(seconds: 1);
  static const frameCount = 5;
  static const frameInterval = Duration(milliseconds: 700);
}

const enrollmentGuidance = <String>[
  'Face a bright, even light — no bright window or lamp behind you.',
  'Show your whole head and shoulders, centered in the frame.',
  'Look straight at the camera and keep your head still.',
  'Do not turn your head left or right during enrollment.',
  'Remove hats, sunglasses and hair covering your face.',
];

/// Friendly text for enrollment failure reason codes (backend returns
/// a single reason code; enrollment is all-or-nothing). Never names
/// another user for DUPLICATE_FACE.
String enrollReasonMessage(String reason) => switch (reason) {
      'DUPLICATE_FACE' =>
        'This face is already enrolled for another user.',
      'NO_FACE_DETECTED' =>
        'No face was detected. Center your face and try again.',
      'MULTIPLE_FACES' =>
        'More than one face was detected. Only you should be in the frame.',
      'FACE_TOO_UNCERTAIN' =>
        'Your face could not be read clearly. Face the camera directly.',
      'FACE_TOO_SMALL' => 'Move closer to the camera.',
      'IMAGE_TOO_BLURRY' =>
        'The image is blurry. Hold still in brighter light.',
      'FACE_INCONSISTENT' =>
        'Your frames did not look consistent. Stay still and try again.',
      'FACE_NOT_FRONT' =>
        'Look straight at the camera — do not turn your head during enrollment.',
      'FRAME_TOO_LARGE' => 'A captured frame was too large. Please retry.',
      'INVALID_IMAGE' => 'A captured frame could not be read. Please retry.',
      'NO_FRAMES' || 'TOO_FEW_FRAMES' =>
        'Not enough frames were captured. Please retry.',
      'TOO_MANY_FRAMES' => 'Too many frames were captured. Please retry.',
      'FACE_ENGINE_UNAVAILABLE' =>
        'Face enrollment is temporarily unavailable. Please try again later.',
      _ => 'Face enrollment failed ($reason). Please try again.',
    };
