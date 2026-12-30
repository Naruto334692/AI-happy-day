#include "ahd_whisper_c_api.h"

#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>

int main() {
    ahd_whisper_handle* handle = nullptr;
    if (ahd_whisper_create(&handle) != AHD_NATIVE_OK || handle == nullptr) return 1;
    if (ahd_whisper_engine_version() == nullptr) {
        ahd_whisper_destroy(handle);
        return 2;
    }

    if (ahd_whisper_cancel(handle) != AHD_NATIVE_INVALID_STATE) {
        ahd_whisper_destroy(handle);
        return 3;
    }

    size_t segment_count = 0;
    if (ahd_whisper_segment_count(handle, &segment_count) != AHD_NATIVE_OK ||
        segment_count != 0U) {
        ahd_whisper_destroy(handle);
        return 4;
    }

    const auto unique = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    const auto root = std::filesystem::temp_directory_path() /
        (std::string("ahd-whisper-c-api-") + unique);
    std::filesystem::create_directories(root);
    {
        std::ofstream model(root / "test.bin", std::ios::binary);
        model.write("not-a-whisper-model", 19);
    }

    const std::string wrong_digest(64, '0');
    char error[256]{};
    size_t error_required = 0;
    const auto load_status = ahd_whisper_load_model(
        handle, root.string().c_str(), "test.bin", wrong_digest.c_str(),
        1, error, sizeof(error), &error_required);
    std::filesystem::remove_all(root);

    if (load_status != AHD_NATIVE_MODEL_INVALID ||
        std::strstr(error, "SHA-256") == nullptr || error_required == 0U) {
        ahd_whisper_destroy(handle);
        return 5;
    }

    if (ahd_whisper_unload(handle) != AHD_NATIVE_OK) {
        ahd_whisper_destroy(handle);
        return 6;
    }
    ahd_whisper_destroy(handle);
    return 0;
}
