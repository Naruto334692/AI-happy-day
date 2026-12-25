import 'package:local_ai_native/src/model_spec.dart';
import 'package:local_ai_native/src/native_status.dart';
import 'package:test/test.dart';

void main() {
  group('LocalAiStatus', () {
    test('maps declared native status values', () {
      expect(LocalAiStatus.fromCode(0), LocalAiStatus.ok);
      expect(LocalAiStatus.fromCode(1), LocalAiStatus.busy);
      expect(LocalAiStatus.fromCode(3), LocalAiStatus.modelNotFound);
      expect(LocalAiStatus.fromCode(6), LocalAiStatus.cancelled);
      expect(LocalAiStatus.fromCode(11), LocalAiStatus.bufferTooSmall);
      expect(LocalAiStatus.fromCode(12), LocalAiStatus.invalidState);
      expect(LocalAiStatus.fromCode(777), LocalAiStatus.unknown);
    });

    test('throws a typed exception for non-zero status', () {
      expect(
        () => checkNativeStatus(3, message: 'model missing'),
        throwsA(
          isA<LocalAiException>()
              .having(
                (error) => error.status,
                'status',
                LocalAiStatus.modelNotFound,
              )
              .having((error) => error.message, 'message', 'model missing'),
        ),
      );
    });
  });

  group('LocalModelFile', () {
    const valid = LocalModelFile(
      privateRoot: '/private/app/models',
      relativePath: 'text/model.gguf',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    );

    test('accepts a private relative model path and SHA-256', () {
      expect(valid.validate, returnsNormally);
    });

    test('rejects absolute paths', () {
      expect(
        () => const LocalModelFile(
          privateRoot: '/private/app/models',
          relativePath: '/tmp/model.gguf',
          sha256:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ).validate(),
        throwsArgumentError,
      );
    });

    test('rejects parent path traversal', () {
      expect(
        () => const LocalModelFile(
          privateRoot: '/private/app/models',
          relativePath: '../outside/model.gguf',
          sha256:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ).validate(),
        throwsArgumentError,
      );
    });

    test('rejects malformed SHA-256', () {
      expect(
        () => const LocalModelFile(
          privateRoot: '/private/app/models',
          relativePath: 'text/model.gguf',
          sha256: 'not-a-checksum',
        ).validate(),
        throwsArgumentError,
      );
    });

    test('rejects excessive thread count', () {
      expect(() => validateThreadCount(33), throwsRangeError);
    });
  });
}
