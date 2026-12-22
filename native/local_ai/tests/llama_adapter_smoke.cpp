#include "ahd_llama_backend.hpp"

#include <atomic>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

int main() {
    if (ahd::local_ai::LlamaBackend::engine_version() == nullptr) {
        std::cerr << "llama.cpp version query returned null\n";
        return EXIT_FAILURE;
    }

    ahd::local_ai::LlamaBackend backend;
    if (backend.is_loaded()) {
        std::cerr << "backend must start unloaded\n";
        return EXIT_FAILURE;
    }

    std::atomic_bool cancelled{false};
    std::string error;
    const bool generated = backend.generate(
        "offline adapter smoke test", 8, cancelled,
        [](std::string_view) { return true; }, error);
    if (generated || error != "llama.cpp model is not loaded") {
        std::cerr << "unloaded backend did not fail closed\n";
        return EXIT_FAILURE;
    }

    const auto unique = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    const auto base = std::filesystem::temp_directory_path() /
        (std::string("ahd-llama-smoke-") + unique);
    const auto root = base / "models";
    std::filesystem::create_directories(root);
    {
        std::ofstream model(root / "fake.gguf", std::ios::binary);
        model.write("GGUF-not-a-real-model", 21);
    }
    {
        std::ofstream outside(base / "outside.gguf", std::ios::binary);
        outside.write("GGUF-outside-root", 17);
    }

    const std::string wrong_digest(64, '0');
    if (backend.load_verified_model(root, "fake.gguf", wrong_digest,
                                    512, 1, error) ||
        error.find("SHA-256") == std::string::npos) {
        std::cerr << "adapter did not reject a mismatched model digest: " << error << "\n";
        std::filesystem::remove_all(base);
        return EXIT_FAILURE;
    }

    if (backend.load_verified_model(root, "../outside.gguf", wrong_digest,
                                    512, 1, error) ||
        error.find("escapes") == std::string::npos) {
        std::cerr << "adapter did not reject a model path outside private storage: " << error << "\n";
        std::filesystem::remove_all(base);
        return EXIT_FAILURE;
    }

    std::filesystem::remove_all(base);
    return EXIT_SUCCESS;
}
