#include "ahd_llama_backend.hpp"

#include <atomic>
#include <cstdlib>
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

    return EXIT_SUCCESS;
}
