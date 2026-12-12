enum AuthFlowStatus {
  idle,
  starting,
  preparingChallenge,
  capturing,
  uploading,
  faceFailed,
  faceVerified,
  awaitingCard,
  granted,
  denied,
  expired,
  cancelled,
  error,
}

class AuthFlowState {
  const AuthFlowState({
    this.status = AuthFlowStatus.idle,
    this.sessionId,
    this.prompt,
    this.direction,
    this.message,
    this.reason,
    this.secondsLeft,
    this.attemptsLeft,
  });

  final AuthFlowStatus status;
  final String? sessionId;
  final String? prompt;
  final String? direction;
  final String? message;
  final String? reason;
  final int? secondsLeft;
  final int? attemptsLeft;

  bool get isTerminal =>
      status == AuthFlowStatus.granted ||
      status == AuthFlowStatus.denied ||
      status == AuthFlowStatus.expired ||
      status == AuthFlowStatus.cancelled;

  AuthFlowState copyWith({
    AuthFlowStatus? status,
    String? sessionId,
    String? prompt,
    String? direction,
    String? message,
    String? reason,
    int? secondsLeft,
    int? attemptsLeft,
  }) =>
      AuthFlowState(
        status: status ?? this.status,
        sessionId: sessionId ?? this.sessionId,
        prompt: prompt ?? this.prompt,
        direction: direction ?? this.direction,
        message: message ?? this.message,
        reason: reason ?? this.reason,
        secondsLeft: secondsLeft ?? this.secondsLeft,
        attemptsLeft: attemptsLeft ?? this.attemptsLeft,
      );
}

/// Friendly text for every face-verify backend reason code.
String faceReasonMessage(String reason) => switch (reason) {
      'NO_FACE_DETECTED' =>
        'No face was detected. Center your face in the frame and try again.',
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
        'Look straight at the camera first, as prompted.',
      'FACE_NOT_ENROLLED' =>
        'No face is enrolled for your account. Please contact your administrator.',
      'FACE_NOT_RECOGNISED' => 'Your face did not match. Please try again.',
      'LIVENESS_FAILED' =>
        'The head-turn check failed. Follow the on-screen prompt exactly.',
      'CHALLENGE_NOT_FOUND' || 'CHALLENGE_EXPIRED' =>
        'The verification challenge timed out. Please retry.',
      'FRAME_TOO_LARGE' => 'A captured frame was too large. Please retry.',
      'INVALID_IMAGE' => 'A captured frame could not be read. Please retry.',
      'NO_FRAMES' || 'TOO_FEW_FRAMES' =>
        'Not enough frames were captured. Please retry.',
      'TOO_MANY_FRAMES' => 'Too many frames were captured. Please retry.',
      'FACE_LOCKED_OUT' =>
        'Too many failed face attempts. Please wait a while and try again later.',
      'FACE_ENGINE_UNAVAILABLE' =>
        'Face verification is temporarily unavailable. Please try again later.',
      'SESSION_EXPIRED' => 'This session expired. Please start again.',
      _ => 'Face verification failed ($reason). Please try again.',
    };

/// Friendly text for terminal status-poll reasons (RFID phase).
String statusReasonMessage(String reason) => switch (reason) {
      'SESSION_EXPIRED' => 'This session expired before a card was scanned.',
      'NO_SESSION' => 'No active session was found at the device.',
      'CARD_USER_MISMATCH' =>
        'The card scanned does not belong to the signed-in user.',
      'CARD_DISABLED' => 'This card or account is disabled.',
      'UNKNOWN_CARD' => 'This card is not registered.',
      'LOCKED_OUT' => 'Access is locked after too many failed attempts.',
      '' => 'Access was denied.',
      _ => faceReasonMessage(reason),
    };
