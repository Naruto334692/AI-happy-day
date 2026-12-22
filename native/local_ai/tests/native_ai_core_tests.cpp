#include "ahd_audio_pcm_contract.hpp"
#include "ahd_event_queue.hpp"
#include "ahd_generation_worker.hpp"
#include "ahd_sha256.hpp"
#include "ahd_utf8_stream.hpp"

#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using namespace std::chrono_literals;
using ahd::local_ai::AudioValidation;
using ahd::local_ai::BoundedEventQueue;
using ahd::local_ai::Event;
using ahd::local_ai::EventType;
using ahd::local_ai::GenerationWorker;
using ahd::local_ai::ITextBackend;
using ahd::local_ai::PopResult;
using ahd::local_ai::StartResult;

#define CHECK(condition) do { \
    if (!(condition)) { \
        std::cerr << "CHECK failed at " << __FILE__ << ":" << __LINE__ \
                  << ": " #condition << std::endl; \
        std::exit(1); \
    } \
} while (false)

namespace {

class FakeBackend final : public ITextBackend {
public:
    explicit FakeBackend(std::vector<std::string> chunks,
                         std::chrono::milliseconds delay = 0ms)
        : chunks_(std::move(chunks)), delay_(delay) {}

    bool is_loaded() const noexcept override { return loaded_; }

    bool generate(const std::string_view,
                  const std::uint32_t,
                  const std::atomic_bool& cancelled,
                  const std::function<bool(std::string_view)>& emit,
                  std::string& error_message) override {
        for (const auto& chunk : chunks_) {
            if (cancelled.load(std::memory_order_acquire)) return false;
            if (!emit(chunk)) return false;
            if (delay_.count() > 0) std::this_thread::sleep_for(delay_);
        }
        error_message.clear();
        return !cancelled.load(std::memory_order_acquire);
    }

    void unload() noexcept override { loaded_ = false; }
    void set_loaded(bool loaded) noexcept { loaded_ = loaded; }

private:
    std::vector<std::string> chunks_;
    std::chrono::milliseconds delay_;
    bool loaded_{true};
};

void test_queue_capacity_and_poll() {
    BoundedEventQueue queue(2, 8);
    std::atomic_bool cancelled{false};
    CHECK(queue.push(Event{7, EventType::text, "abc", 0}, cancelled));
    CHECK(queue.push(Event{7, EventType::text, "def", 0}, cancelled));
    CHECK(queue.size() == 2);
    CHECK(queue.queued_bytes() == 6);

    Event out;
    std::size_t required = 0;
    CHECK(queue.try_pop(7, 2, out, required) == PopResult::buffer_too_small);
    CHECK(required == 3);
    CHECK(queue.size() == 2);

    CHECK(queue.try_pop(7, 3, out, required) == PopResult::event);
    CHECK(out.payload == "abc");
    CHECK(queue.size() == 1);
}

void test_queue_cancel_unblocks_producer() {
    BoundedEventQueue queue(1, 16);
    std::atomic_bool cancelled{false};
    CHECK(queue.push(Event{8, EventType::text, "first", 0}, cancelled));

    std::atomic_bool pushed{true};
    std::thread producer([&] {
        pushed.store(queue.push(Event{8, EventType::text, "second", 0}, cancelled),
                     std::memory_order_release);
    });
    std::this_thread::sleep_for(20ms);
    cancelled.store(true, std::memory_order_release);
    queue.notify_waiters();
    producer.join();
    CHECK(!pushed.load(std::memory_order_acquire));
}

void test_terminal_event_has_priority() {
    BoundedEventQueue queue(1, 16);
    std::atomic_bool cancelled{false};
    CHECK(queue.push(Event{9, EventType::text, "pending", 0}, cancelled));
    CHECK(queue.push_terminal(Event{9, EventType::cancelled, {}, 0}));
    CHECK(queue.size() == 1);

    Event out;
    std::size_t required = 0;
    CHECK(queue.try_pop(9, 0, out, required) == PopResult::event);
    CHECK(out.type == EventType::cancelled);
}

void test_worker_generates_chunks_and_completes() {
    auto backend = std::make_shared<FakeBackend>(
        std::vector<std::string>{"Привет", ", мир!"});
    GenerationWorker worker(backend, 8, 1024);
    CHECK(worker.start(101, "test prompt", 64) == StartResult::started);

    const auto deadline = std::chrono::steady_clock::now() + 2s;
    while (worker.running() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(1ms);
    }
    CHECK(!worker.running());

    std::string joined;
    bool complete = false;
    Event out;
    std::size_t required = 0;
    while (worker.poll(101, 1024, out, required) == PopResult::event) {
        if (out.type == EventType::text) joined += out.payload;
        if (out.type == EventType::complete) complete = true;
    }
    CHECK(joined == "Привет, мир!");
    CHECK(complete);
    CHECK(!worker.cancel(101));
}

void test_worker_cancel_and_reject_concurrent_job() {
    std::vector<std::string> chunks(100, "x");
    auto backend = std::make_shared<FakeBackend>(std::move(chunks), 2ms);
    GenerationWorker worker(backend, 1, 8);
    CHECK(worker.start(202, "prompt", 100) == StartResult::started);
    CHECK(worker.start(203, "another", 100) == StartResult::busy);
    std::this_thread::sleep_for(10ms);
    CHECK(worker.cancel(202));

    const auto deadline = std::chrono::steady_clock::now() + 2s;
    while (worker.running() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(1ms);
    }
    CHECK(!worker.running());

    Event out;
    std::size_t required = 0;
    bool cancelled = false;
    while (worker.poll(202, 8, out, required) == PopResult::event) {
        if (out.type == EventType::cancelled) cancelled = true;
    }
    CHECK(cancelled);
    CHECK(!worker.cancel(999));
}

class ThrowingBackend final : public ITextBackend {
public:
    bool is_loaded() const noexcept override { return true; }
    bool generate(const std::string_view,
                  const std::uint32_t,
                  const std::atomic_bool&,
                  const std::function<bool(std::string_view)>&,
                  std::string&) override {
        throw std::runtime_error("intentional backend failure");
    }
    void unload() noexcept override {}
};

void test_worker_exception_reports_error() {
    auto backend = std::make_shared<ThrowingBackend>();
    GenerationWorker worker(backend);
    CHECK(worker.start(303, "prompt", 32) == StartResult::started);

    const auto deadline = std::chrono::steady_clock::now() + 2s;
    while (worker.running() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(1ms);
    }
    CHECK(!worker.running());

    Event out;
    std::size_t required = 0;
    bool got_error = false;
    while (worker.poll(303, 2048, out, required) == PopResult::event) {
        if (out.type == EventType::error) {
            got_error = true;
            CHECK(out.payload == "intentional backend failure");
            CHECK(out.error_code == 2);
        }
    }
    CHECK(got_error);
    CHECK(!worker.cancel(303));
}

void test_worker_input_limits_and_backend_state() {
    auto backend = std::make_shared<FakeBackend>(std::vector<std::string>{"ok"});
    GenerationWorker worker(backend);
    CHECK(worker.start(0, "prompt", 10) == StartResult::invalid_argument);
    CHECK(worker.start(1, "", 10) == StartResult::invalid_argument);
    CHECK(worker.start(1, "prompt", 0) == StartResult::invalid_argument);
    CHECK(worker.start(1, "prompt", 9000) == StartResult::invalid_argument);

    backend->set_loaded(false);
    CHECK(worker.start(2, "prompt", 10) == StartResult::backend_unavailable);
}

void test_audio_pcm_contract() {
    std::vector<float> samples(16000, 0.1F);
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), samples.size(), 16000, 1) == AudioValidation::valid);
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), samples.size(), 44100, 1) == AudioValidation::unsupported_sample_rate);
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), samples.size(), 16000, 2) == AudioValidation::unsupported_channels);
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), 0, 16000, 1) == AudioValidation::empty);
    CHECK(ahd::local_ai::validate_audio_chunk(
        nullptr, samples.size(), 16000, 1) == AudioValidation::null_samples);
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), ahd::local_ai::kMaxAudioChunkSamples + 1, 16000, 1) ==
        AudioValidation::chunk_too_large);

    samples[3] = std::numeric_limits<float>::quiet_NaN();
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), samples.size(), 16000, 1) == AudioValidation::non_finite_sample);
    samples[3] = 1.2F;
    CHECK(ahd::local_ai::validate_audio_chunk(
        samples.data(), samples.size(), 16000, 1) == AudioValidation::sample_out_of_range);
}

void test_sha256_file() {
    const auto unique = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    const auto path = std::filesystem::temp_directory_path() /
        (std::string("ahd-sha256-") + unique + ".txt");
    {
        std::ofstream output(path, std::ios::binary);
        CHECK(static_cast<bool>(output));
        output << "abc";
        CHECK(static_cast<bool>(output));
    }

    std::string digest;
    std::string error;
    CHECK(ahd::local_ai::sha256_file(path, digest, error));
    CHECK(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(ahd::local_ai::is_sha256_hex(digest));
    std::string upper = digest;
    for (auto& ch : upper) {
        if (ch >= 'a' && ch <= 'f') ch = static_cast<char>(ch - 'a' + 'A');
    }
    CHECK(ahd::local_ai::sha256_equal(digest, upper));
    CHECK(!ahd::local_ai::is_sha256_hex("not-a-digest"));
    std::error_code ec;
    std::filesystem::remove(path, ec);
    CHECK(!ec);
}


void test_utf8_stream_assembler() {
    ahd::local_ai::Utf8OutputAssembler stream;
    std::atomic_bool cancelled{false};
    std::string output;
    const auto emit = [&](std::string_view chunk) {
        output.append(chunk.data(), chunk.size());
        return true;
    };

    // Russian/Cyrillic two-byte sequence split across token boundaries.
    const char cyrillic_first[] = {static_cast<char>(0xD0)};
    const char cyrillic_second[] = {static_cast<char>(0x96), '!'};
    CHECK(stream.push(std::string_view(cyrillic_first, sizeof(cyrillic_first)),
                      emit, cancelled));
    CHECK(output.empty());
    CHECK(stream.push(std::string_view(cyrillic_second, sizeof(cyrillic_second)),
                      emit, cancelled));
    CHECK(output == "Ж!");

    // Four-byte emoji split across two more token pieces.
    const char emoji_first[] = {static_cast<char>(0xF0), static_cast<char>(0x9F)};
    const char emoji_second[] = {static_cast<char>(0x92), static_cast<char>(0xA9)};
    CHECK(stream.push(std::string_view(emoji_first, sizeof(emoji_first)),
                      emit, cancelled));
    CHECK(output == "Ж!");
    CHECK(stream.push(std::string_view(emoji_second, sizeof(emoji_second)),
                      emit, cancelled));
    CHECK(output == "Ж!💩");

    // Invalid bytes are replaced instead of leaking malformed UTF-8.
    const char invalid = static_cast<char>(0xff);
    CHECK(stream.push(std::string_view(&invalid, 1), emit, cancelled));
    CHECK(output == "Ж!💩�");

    // Incomplete tail is finalized as U+FFFD at the end of generation.
    const char incomplete_tail[] = {
        static_cast<char>(0xE2), static_cast<char>(0x82)
    };
    CHECK(stream.push(std::string_view(incomplete_tail, sizeof(incomplete_tail)),
                      emit, cancelled));
    CHECK(stream.finish(emit, cancelled));
    CHECK(output == "Ж!💩��");
}

}  // namespace

int main() {
    test_queue_capacity_and_poll();
    test_queue_cancel_unblocks_producer();
    test_terminal_event_has_priority();
    test_worker_generates_chunks_and_completes();
    test_worker_cancel_and_reject_concurrent_job();
    test_worker_exception_reports_error();
    test_worker_input_limits_and_backend_state();
    test_audio_pcm_contract();
    test_sha256_file();
    test_utf8_stream_assembler();
    std::cout << "native_ai_core_tests: 10 test groups passed\n";
    return 0;
}
