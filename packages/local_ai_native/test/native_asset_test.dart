import 'package:local_ai_native/local_ai_native.dart';
import 'package:test/test.dart';

void main() {
  test('both native shared libraries resolve through Dart code assets', () {
    final textRuntime = LocalAiTextRuntime();
    final speechRuntime = LocalAiSpeechRuntime();

    expect(textRuntime.engineVersion, isNotEmpty);
    expect(speechRuntime.engineVersion, isNotEmpty);
  });
}
