#include "ahd_whisper_engine.hpp"

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

int main() {
    if (ahd::local_ai::WhisperEngine::engine_version() == nullptr) {
        std::cerr << "whisper.cpp version query returned null\n";
        return EXIT_FAILURE;
    }

    ahd::local_ai::WhisperEngine engine;
    if (engine.is_loaded()) {
        std::cerr << "speech engine must start unloaded\n";
        return EXIT_FAILURE;
    }

    std::atomic_bool cancelled{false};
    std::vector<ahd::local_ai::TranscriptSegment> segments;
    std::string error;
    if (engine.transcribe(nullptr, 0, 16000, 1, "ru",
                          cancelled, segments, error)) {
        std::cerr << "transcription without an installed model must fail closed\n";
        return EXIT_FAILURE;
    }
    if (error != "audio must be finite float32 PCM, 16 kHz, mono, and at most 30 seconds") {
        // Audio validation precedes the loaded-model check. This proves bad input
        // is rejected before the inference context can be touched.
        std::cerr << "unexpected invalid-audio result: " << error << "\n";
        return EXIT_FAILURE;
    }

    const auto unique = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    const auto base = std::filesystem::temp_directory_path() /
        (std::string("ahd-whisper-smoke-") + unique);
    const auto root = base / "models";
    std::filesystem::create_directories(root);
    {
        std::ofstream model(root / "fake.bin", std::ios::binary);
        model.write("not-a-real-whisper-model", 24);
    }
    {
        std::ofstream outside(base / "outside.bin", std::ios::binary);
        outside.write("outside-private-model-directory", 32);
    }

    const std::string wrong_digest(64, '0');
    if (engine.load_model(root, "fake.bin", wrong_digest, 1, error) ||
        error.find("SHA-256") == std::string::npos) {
        std::cerr << "adapter did not reject a mismatched speech-model digest: " << error << "\n";
        std::filesystem::remove_all(base);
        return EXIT_FAILURE;
    }

    if (engine.load_model(root, "../outside.bin", wrong_digest, 1, error) ||
        error.find("escapes") == std::string::npos) {
        std::cerr << "adapter did not reject a speech-model path outside private storage: " << error << "\n";
        std::filesystem::remove_all(base);
        return EXIT_FAILURE;
    }

    std::filesystem::remove_all(base);
    return EXIT_SUCCESS;
}
