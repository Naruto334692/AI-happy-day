enum LocalAiStatus {
  ok(0),
  busy(1),
  invalidArgument(2),
  modelNotFound(3),
  modelInvalid(4),
  queueFull(5),
  cancelled(6),
  outOfMemory(7),
  engineNotLinked(8),
  internalError(9),
  noEvent(10),
  bufferTooSmall(11),
  invalidState(12),
  unknown(-1);

  const LocalAiStatus(this.code);

  final int code;

  static LocalAiStatus fromCode(int code) {
    for (final status in values) {
      if (status.code == code) return status;
    }
    return unknown;
  }
}

class LocalAiException implements Exception {
  const LocalAiException(
    this.status, {
    this.message = 'Native local-AI operation failed.',
  });

  final LocalAiStatus status;
  final String message;

  @override
  String toString() => 'LocalAiException(${status.name}): $message';
}

void checkNativeStatus(int code, {String? message}) {
  final status = LocalAiStatus.fromCode(code);
  if (status != LocalAiStatus.ok) {
    throw LocalAiException(status, message: message ?? status.name);
  }
}
