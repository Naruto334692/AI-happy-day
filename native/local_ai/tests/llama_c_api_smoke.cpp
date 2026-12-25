#include "ahd_llm_c_api.h"

#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>

int main() {
    ahd_llm_handle* handle = nullptr;
    if (ahd_llm_create(&handle) != AHD_NATIVE_OK || handle == nullptr) return 1;
    if (ahd_llm_engine_version() == nullptr) {
        ahd_llm_destroy(handle);
        return 2;
    }

    const char prompt[] = "offline smoke";
    if (ahd_llm_start(handle, 42, prompt, sizeof(prompt) - 1, 16) !=
        AHD_NATIVE_MODEL_NOT_FOUND) {
        ahd_llm_destroy(handle);
        return 3;
    }

    char output[16]{};
    size_t required = 0;
    ahd_llm_event_type event_type{};
    int32_t event_error = 0;
    if (ahd_llm_poll(handle, 42, output, sizeof(output), &required,
                     &event_type, &event_error) != AHD_NATIVE_NO_EVENT) {
        ahd_llm_destroy(handle);
        return 4;
    }

    const auto unique = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    const auto root = std::filesystem::temp_directory_path() /
        (std::string("ahd-llm-c-api-") + unique);
    std::filesystem::create_directories(root);
    {
        std::ofstream model(root / "test.gguf", std::ios::binary);
        model.write("GGUFnot-a-model", 15);
    }
    const std::string wrong_digest(64, '0');
    char error[256]{};
    size_t error_required = 0;
    const auto load_status = ahd_llm_load_model(
        handle, root.string().c_str(), "test.gguf", wrong_digest.c_str(),
        512, 1, error, sizeof(error), &error_required);
    std::filesystem::remove_all(root);
    if (load_status != AHD_NATIVE_MODEL_INVALID ||
        std::strstr(error, "SHA-256") == nullptr || error_required == 0U) {
        ahd_llm_destroy(handle);
        return 5;
    }

    if (ahd_llm_cancel(handle, 42) != AHD_NATIVE_INVALID_STATE) {
        ahd_llm_destroy(handle);
        return 6;
    }
    if (ahd_llm_unload(handle) != AHD_NATIVE_OK) {
        ahd_llm_destroy(handle);
        return 7;
    }
    ahd_llm_destroy(handle);
    return 0;
}
