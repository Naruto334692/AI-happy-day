import 'dart:io';

import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_cmake/native_toolchain_cmake.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final logger = Logger('local_ai_native')
      ..level = Level.ALL
      ..onRecord.listen((record) => stderr.writeln(record));

    final sourceDir = input.packageRoot.resolve('../../native/local_ai/');

    await _buildEngine(
      input: input,
      output: output,
      logger: logger,
      sourceDir: sourceDir,
      engine: 'LLAMA',
      targetName: 'ahd_llama_backend',
      installDirectory: 'install-llama',
      dartAssetName: 'src/llm_bindings.dart',
    );

    await _buildEngine(
      input: input,
      output: output,
      logger: logger,
      sourceDir: sourceDir,
      engine: 'WHISPER',
      targetName: 'ahd_whisper_engine',
      installDirectory: 'install-whisper',
      dartAssetName: 'src/whisper_bindings.dart',
    );
  });
}

Future<void> _buildEngine({
  required BuildInput input,
  required BuildOutputBuilder output,
  required Logger logger,
  required Uri sourceDir,
  required String engine,
  required String targetName,
  required String installDirectory,
  required String dartAssetName,
}) async {
  final installPath =
      '${input.outputDirectory.toFilePath()}/$installDirectory';

  final builder = CMakeBuilder.create(
    name: targetName,
    sourceDir: sourceDir,
    defines: {
      'AHD_ENGINE': engine,
      'AHD_BUILD_TESTS': 'OFF',
      'AHD_BUILD_FFI_SHARED': 'ON',
      'CMAKE_BUILD_TYPE': 'Release',
      'CMAKE_INSTALL_PREFIX': installPath,
    },
    targets: const ['install'],
    parallelJobs: 2,
    buildLocal: true,
    logger: logger,
  );

  await builder.run(input: input, output: output, logger: logger);

  final pattern = engine == 'LLAMA'
      ? r'(lib)?ahd_llama_backend\.(dll|so|dylib)'
      : r'(lib)?ahd_whisper_engine\.(dll|so|dylib)';

  final found = await output.findAndAddCodeAssets(
    input,
    names: {pattern: dartAssetName},
    outDir: input.outputDirectory.resolve('$installDirectory/'),
    logger: logger,
    regExp: true,
  );

  if (found.isEmpty) {
    throw StateError('CMake did not install the $targetName shared library.');
  }
}
