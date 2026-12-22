#include "ahd_whisper_engine.hpp"

#include <atomic>
#include <cstdlib>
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
    if (error != "whisper.cpp speech model is not loaded") {
        std::cerr << "unexpected unloaded-engine error: " << error << "\n";
        return EXIT_FAILURE;
    }

    return EXIT_SUCCESS;
}
