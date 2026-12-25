class LocalModelFile {
  const LocalModelFile({
    required this.privateRoot,
    required this.relativePath,
    required this.sha256,
  });

  final String privateRoot;
  final String relativePath;
  final String sha256;

  void validate() {
    if (privateRoot.trim().isEmpty || privateRoot.contains('\u0000')) {
      throw ArgumentError.value(privateRoot, 'privateRoot');
    }
    if (relativePath.trim().isEmpty || relativePath.contains('\u0000')) {
      throw ArgumentError.value(relativePath, 'relativePath');
    }

    final normalized = relativePath.replaceAll('\\', '/');
    if (normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized) ||
        normalized.split('/').any((part) => part == '..')) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Model path must remain relative to the app private model directory.',
      );
    }

    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256)) {
      throw ArgumentError.value(
        sha256,
        'sha256',
        'Expected 64 hexadecimal characters.',
      );
    }
  }
}

void validateThreadCount(int threadCount) {
  if (threadCount < 1 || threadCount > 32) {
    throw RangeError.range(threadCount, 1, 32, 'threadCount');
  }
}
