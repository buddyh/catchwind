#pragma once
#include "../../vendor/sherpa-onnx/c-api.h"

// Derive the dynamically loaded function signatures from the pinned C API.
typedef __typeof__(&SherpaOnnxCreateOfflineRecognizer) CWCreateRecognizer;
typedef __typeof__(&SherpaOnnxDestroyOfflineRecognizer) CWDestroyRecognizer;
typedef __typeof__(&SherpaOnnxCreateOfflineStream) CWCreateStream;
typedef __typeof__(&SherpaOnnxDestroyOfflineStream) CWDestroyStream;
typedef __typeof__(&SherpaOnnxOfflineStreamSetOption) CWSetStreamOption;
typedef __typeof__(&SherpaOnnxAcceptWaveformOffline) CWAcceptWaveform;
typedef __typeof__(&SherpaOnnxDecodeOfflineStream) CWDecodeStream;
typedef __typeof__(&SherpaOnnxGetOfflineStreamResult) CWGetResult;
typedef __typeof__(&SherpaOnnxDestroyOfflineRecognizerResult) CWDestroyResult;

// All strings remain valid for the duration of create(), which copies them.
static inline const SherpaOnnxOfflineRecognizer *CWCreateOfflineTransducer(
    CWCreateRecognizer create, const char *encoder, const char *decoder,
    const char *joiner, const char *tokens) {
    SherpaOnnxOfflineRecognizerConfig c = {0};
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    c.model_config.transducer.encoder = encoder;
    c.model_config.transducer.decoder = decoder;
    c.model_config.transducer.joiner = joiner;
    c.model_config.tokens = tokens;
    c.model_config.model_type = "transducer";
    c.model_config.num_threads = 2;
    c.model_config.provider = "cpu";
    c.decoding_method = "modified_beam_search";
    c.max_active_paths = 4;
    return create(&c);
}

// Rumble uses the Qwen3-ASR decoder. The pinned runtime reads its control
// tokens from the tokenizer and builds the system prompt for each stream.
static const int32_t CWRumbleMaxNewTokens = 384;

static inline const SherpaOnnxOfflineRecognizer *CWCreateRumble(
    CWCreateRecognizer create, const char *frontend, const char *encoder,
    const char *decoder, const char *tokenizer) {
    SherpaOnnxOfflineRecognizerConfig c = {0};
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 128;
    c.model_config.qwen3_asr.conv_frontend = frontend;
    c.model_config.qwen3_asr.encoder = encoder;
    c.model_config.qwen3_asr.decoder = decoder;
    c.model_config.qwen3_asr.tokenizer = tokenizer;
    c.model_config.qwen3_asr.max_total_len = 1024;
    c.model_config.qwen3_asr.max_new_tokens = CWRumbleMaxNewTokens;
    c.model_config.num_threads = 3;
    c.model_config.provider = "cpu";
    c.decoding_method = "greedy_search";
    return create(&c);
}
