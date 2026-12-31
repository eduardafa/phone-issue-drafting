#include "ggml-backend.h"
#include "whisper.h"

#include <cstdio>
#include <fstream>
#include <string>
#include <vector>

static void discard_log(enum ggml_log_level, const char *, void *) {}

static std::vector<float> read_samples(const char * path) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    std::vector<float> samples;
    if (!file) {
        return samples;
    }
    const auto bytes = static_cast<size_t>(file.tellg());
    samples.resize(bytes / sizeof(float));
    file.seekg(0);
    file.read(reinterpret_cast<char *>(samples.data()), static_cast<std::streamsize>(samples.size() * sizeof(float)));
    return samples;
}

struct GpuChoice {
    bool found;
    int index;
};

static GpuChoice find_nvidia_gpu() {
    int gpu_index = 0;
    for (size_t i = 0; i < ggml_backend_dev_count(); ++i) {
        ggml_backend_dev_t device = ggml_backend_dev_get(i);
        const auto type = ggml_backend_dev_type(device);
        if (type != GGML_BACKEND_DEVICE_TYPE_GPU && type != GGML_BACKEND_DEVICE_TYPE_IGPU) {
            continue;
        }
        if (std::string(ggml_backend_dev_description(device)).find("NVIDIA") != std::string::npos) {
            return {true, gpu_index};
        }
        ++gpu_index;
    }
    return {false, 0};
}

static int fail(const char * message, whisper_context * ctx = nullptr) {
    std::fprintf(stderr, "%s\n", message);
    if (ctx) {
        whisper_free(ctx);
    }
    return 1;
}

int main(int argc, char ** argv) {
    if (argc != 5) {
        std::fprintf(stderr, "usage: %s GPU_MODEL CPU_MODEL SAMPLES_F32LE_16KHZ_MONO THREADS\n", argv[0]);
        return 2;
    }
    const char * gpu_model_path = argv[1];
    const char * cpu_model_path = argv[2];
    const int threads = std::stoi(argv[4]);
    whisper_log_set(discard_log, nullptr);

    const std::vector<float> samples = read_samples(argv[3]);
    if (samples.empty()) {
        return fail("No audio samples to transcribe.");
    }
    const int n_samples = static_cast<int>(samples.size());

    const GpuChoice nvidia = find_nvidia_gpu();
    whisper_context_params context_params = whisper_context_default_params();
    context_params.use_gpu = nvidia.found;
    context_params.gpu_device = nvidia.index;
    whisper_context * ctx = whisper_init_from_file_with_params(nvidia.found ? gpu_model_path : cpu_model_path, context_params);
    if (!ctx) {
        return fail("Couldn't load the speech model.");
    }

    if (whisper_pcm_to_mel(ctx, samples.data(), n_samples, threads) != 0) {
        return fail("Couldn't read the audio.", ctx);
    }
    std::vector<float> language_probabilities(whisper_lang_max_id() + 1, 0.0f);
    if (whisper_lang_auto_detect(ctx, 0, threads, language_probabilities.data()) < 0) {
        return fail("Couldn't detect the language.", ctx);
    }
    const float portuguese_probability = language_probabilities[whisper_lang_id("pt")];
    const float english_probability = language_probabilities[whisper_lang_id("en")];
    const float total = portuguese_probability + english_probability;
    const float portuguese_share = total > 0.0f ? portuguese_probability / total : 0.5f;
    const char * language = portuguese_share > 0.5f ? "pt" : "en";

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_BEAM_SEARCH);
    params.language = language;
    params.detect_language = false;
    params.n_threads = threads;
    params.beam_search.beam_size = 5;
    params.greedy.best_of = 5;
    params.no_timestamps = true;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.print_special = false;
    if (whisper_full(ctx, params, samples.data(), n_samples) != 0) {
        return fail("Transcription failed.", ctx);
    }

    std::printf("%s %.0f %s\n", language, 100.0f * (portuguese_share > 0.5f ? portuguese_share : 1.0f - portuguese_share),
                nvidia.found ? "gpu" : "cpu");
    const int n_segments = whisper_full_n_segments(ctx);
    for (int i = 0; i < n_segments; ++i) {
        std::printf("%s", whisper_full_get_segment_text(ctx, i));
    }
    std::printf("\n");
    whisper_free(ctx);
    return 0;
}
