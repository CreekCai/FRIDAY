#include "capture.h"
#include <cmath>
#include <memory>

#include <multimedia/player_framework/native_avscreen_capture.h>
#include <multimedia/player_framework/native_avcodec_videoencoder.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <native_window/external_window.h>

#include <algorithm>
#include <dlfcn.h>

// Public Media Kit API 26. Resolve the complete set on the device so a
// missing capability never prevents loading the application on API 24.
struct PauseApi {
    using Configure = OH_AVSCREEN_CAPTURE_ErrCode (*)(OH_AVScreenCapture_CaptureStrategy*,bool);
    using Change = OH_AVSCREEN_CAPTURE_ErrCode (*)(OH_AVScreenCapture*);
    void *library = dlopen("libnative_avscreen_capture.so",RTLD_NOW);
    Configure enable = library ? reinterpret_cast<Configure>(dlsym(library,"OH_AVScreenCapture_StrategyForPause")) : nullptr;
    Change pause = library ? reinterpret_cast<Change>(dlsym(library,"OH_AVScreenCapture_PauseScreenCapture")) : nullptr;
    Change resume = library ? reinterpret_cast<Change>(dlsym(library,"OH_AVScreenCapture_ResumeScreenCapture")) : nullptr;
    bool supported() const { return enable && pause && resume; }
};
static const PauseApi pauseApi;
#include <cstring>
#include <vector>
#include <native_buffer/native_buffer.h>
#include <array>
#include <cerrno>
#include <cstdint>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <mutex>
#include <thread>
#include <time.h>

namespace {
constexpr int RAW = 0;
constexpr int CLOUD = 3;
constexpr int DESKTOP = 4;
constexpr int64_t DESKTOP_FRAME_TTL_MS = 1500;
constexpr int PREVIEW = 1;
constexpr int ENCODE = 2;

// One fully authorized desktop. Only this small image goes over the existing
// ArkWeb bridge. Match ScreenMap.coord's pixel centres even for 3:2 screens.
inline void downsample(uint8_t *out, const uint8_t *src, int w, int h, int stride, bool bgra) {
    std::array<int,1280> offsets;
    for (int x = 0; x < 1280; ++x) offsets[x] = 4 * ((2*x+1)*w / 2560);
    for (int y = 0; y < 720; ++y) {
        const auto *row = src + ((2*y+1)*h / 1440) * stride;
        for (int x = 0; x < 1280; ++x, out += 4) {
            const auto *p = row + offsets[x];
            out[0] = p[bgra ? 2 : 0];
            out[1] = p[1];
            out[2] = p[bgra ? 0 : 2];
            out[3] = 255;
        }
    }
}


static bool chooseCaptureSize(int &w,int &h) {
        auto *cap=OH_AVCodec_GetCapabilityByCategory(OH_AVCODEC_MIMETYPE_VIDEO_AVC,true,HARDWARE);
        if (!cap || !OH_AVCapability_IsHardware(cap)) return false;
        // Prefer the display's actual pixel grid. Only shrink (both axes
        // together) if a 30 fps H.264 hardware profile cannot accept it.
        for (int edge : {std::max(w,h),3840,3200,2880,2560,2160,1920,1600,1440,1280}) {
            if (edge>std::max(w,h)) continue;
            const double ratio=double(edge)/std::max(w,h);
            int width=int(std::round(w*ratio/2))*2;
            int height=int(std::round(h*ratio/2))*2;
            if (OH_AVCapability_AreVideoSizeAndFrameRateSupported(cap,width,height,30)) {
                w=width; h=height; return true;
            }
        }
        return false;
}

constexpr int TARGET_FPS = 30;
constexpr int MAX_SECONDS = 1800;
constexpr int PENDING = -1;

int64_t milliseconds(clockid_t clock = CLOCK_BOOTTIME) {
    timespec value{};
    clock_gettime(clock, &value);
    return value.tv_sec * 1000LL + value.tv_nsec / 1000000;
}

struct Measurements {
    uintptr_t generation = 0;
    int mode = RAW;
    int width=0,height=0;
    int state = PENDING;
    int error = 0;
    int stage = 0;
    int fpsCode = -1;
    int cursorCode = -1;
    int pickerCode = -1;
    int cleanup = 0;
    int64_t request = 0;
    int64_t started = 0;
    int64_t processStart = 0;
    int64_t ended = 0;
    int64_t processEnd = 0;
    int64_t frames = 0;
    int64_t bytes = 0;
    int64_t first = 0;
    int64_t last = 0;
    int64_t largestGap = 0;
    int64_t lastVideoTimestamp = 0;
    bool ending = false;
    bool managed = false, canPause = false, priming = false;
    int64_t pausedAt = 0, sleepOffset = 0;
    unsigned cycle = 0;
    int32_t expectedDisplay = -1;
    int32_t selectedDisplay = -1;
    int selection = 0; // 0: waiting, 1: verified physical screen, -1: rejected
};

struct Session {
    // API calls are serialized separately from callbacks. A blocking media stop may
    // wait on a callback and must never hold the measurements mutex.
    std::mutex api;
    std::mutex data;
    std::condition_variable wake;
    Measurements stats;
    std::vector<uint8_t> sample, scratch;
    // Called under data. Both buffers belong to the active capture cycle.
    void releasePixels() {
        std::fill(sample.begin(),sample.end(),0);
        std::vector<uint8_t>().swap(sample);
        std::vector<uint8_t>().swap(scratch);
    }
    int64_t sampleAt = 0;
    int64_t sampleReadyAt = 0;
    int64_t deliveredAt = 0;
    bool fresh = false;
    OH_AVScreenCapture *screen = nullptr;
    OH_AVCodec *codec = nullptr;
    OHNativeWindow *surface = nullptr;
    bool encoderRunning = false;
    bool captureRequested = false;
    uintptr_t next = 0;
    std::thread watchdog;
    bool shutdown = false;

    void close();
    void watch();
    ~Session() {
        {
            std::lock_guard<std::mutex> lock(api);
            shutdown = true;
            close();
        }
        wake.notify_all();
        if (watchdog.joinable()) watchdog.join();
    }
};
Session session;

bool valid(void *token) {
    return session.stats.generation == reinterpret_cast<uintptr_t>(token) && !session.stats.ending;
}

// Requires session.data. Picker configuration alone is never evidence of a full-screen selection.
bool shareable(const Measurements &s) {
    return !s.ending && !s.priming && !s.pausedAt && s.state == OH_SCREEN_CAPTURE_STATE_STARTED &&
        (s.mode == CLOUD || (s.mode == DESKTOP && s.selection == 1 && s.selectedDisplay == s.expectedDisplay));
}

void onSelection(OH_AVScreenCapture *, OH_AVScreenCapture_UserSelectionInfo *info, void *token) {
    int32_t type = -1;
    uint64_t display = UINT64_MAX;
    // The SDK owns info. Extract both fields while the callback is running.
    const bool screen = info && !OH_AVScreenCapture_GetCaptureTypeSelected(info, &type) && type == 0 &&
        !OH_AVScreenCapture_GetDisplayIdSelected(info, &display) && display <= INT32_MAX;
    std::lock_guard<std::mutex> guard(session.data);
    if (!valid(token)) return;
    auto &s = session.stats;
    s.selectedDisplay = screen ? static_cast<int32_t>(display) : -1;
    // Re-selecting a source invalidates the coordinate system, even on the same display.
    if (screen && s.selection == 0 && s.selectedDisplay == s.expectedDisplay) {
        s.selection = 1;
    } else {
        s.stage = 15;
        s.error = s.selection != 0 ? -116 : screen ? -115 : -114;
        s.selection = -1;
        s.ending = true;
        session.wake.notify_one();
    }
}

void failure(void *token, int stage, int code) {
    std::lock_guard<std::mutex> guard(session.data);
    if (!valid(token)) return;
    session.stats.stage = stage;
    session.stats.error = code;
    session.stats.ending = true;
    session.wake.notify_one();
}

void onState(OH_AVScreenCapture *, OH_AVScreenCaptureStateCode state, void *token) {
    std::lock_guard<std::mutex> guard(session.data);
    if (!valid(token)) return;
    auto &stats = session.stats;
    // API 26 PAUSED_BY_APP / RESUMED_BY_APP acknowledge synchronous
    // calls. User-originated changes (11/12) invalidate control.
    if (stats.managed && (int(state)==13 || int(state)==14)) return;
    if (state == OH_SCREEN_CAPTURE_STATE_STARTED) {
        if (stats.started == 0) {
            stats.started = milliseconds();
            stats.processStart = milliseconds(CLOCK_PROCESS_CPUTIME_ID);
        }
    } else if (state == OH_SCREEN_CAPTURE_STATE_MIC_MUTED_BY_USER ||
               state == OH_SCREEN_CAPTURE_STATE_MIC_UNAVAILABLE) {
        return; // No audio sources are configured.
    } else {
        // A protected scene, user stop, refusal or system interruption terminates the trial.
        stats.ending = true;
    }
    stats.state = static_cast<int>(state);
    session.wake.notify_one();
}

void countFrame(void *token, int32_t bytes) {
    std::lock_guard<std::mutex> guard(session.data);
    if (!valid(token)) return;
    auto &stats = session.stats;
    int64_t now = milliseconds();
    if (!stats.first) stats.first = now;
    if (stats.last) stats.largestGap = std::max(stats.largestGap, now - stats.last);
    stats.last = now;
    stats.frames++;
    stats.bytes += bytes;
}

// Only explicitly shared cloud modes can stage pixels for WebRTC.
// The normal preview and diagnostics never expose frames to ArkWeb.
void onRaw(OH_AVScreenCapture *, OH_AVBuffer *buffer, OH_AVScreenCaptureBufferType type, int64_t timestamp, void *token) {
    if (!buffer || type != OH_SCREEN_CAPTURE_BUFFERTYPE_VIDEO) return;
    unsigned cycle;
    {
        std::lock_guard<std::mutex> lock(session.data);
        const auto &s=session.stats;
        if (!valid(token) || s.priming) return;
        // A late buffer cannot renew freshness. The device timestamp's unit
        // is immaterial here; only compare values from this capture session.
        if (s.managed && timestamp > 0 && !s.pausedAt) {
            if (timestamp <= s.lastVideoTimestamp) return;
            session.stats.lastVideoTimestamp = timestamp;
        }
        if (s.pausedAt) {
            if (milliseconds()-s.pausedAt>500) {
                session.stats.error=-125;
                session.stats.ending=true;
                session.wake.notify_one();
            }
            return;
        }
        cycle=s.cycle;
    }
    countFrame(token, 0);
    int64_t sampled;
    int width,height;
    bool cloud;
    {
        std::lock_guard<std::mutex> guard(session.data);
        sampled = milliseconds();
        if (!valid(token) || cycle!=session.stats.cycle || !shareable(session.stats)) return;
        const auto &s=session.stats;
        width=s.width;
        height=s.height;
        cloud=sampled-session.sampleAt>=300;
        if (!cloud) return;
        session.sampleAt=sampled;
    }
    auto *native = OH_AVBuffer_GetNativeBuffer(buffer);
    if (!native) return failure(token, 14, -111);
    OH_NativeBuffer_Config config{};
    OH_NativeBuffer_GetConfig(native, &config);
    void *address = nullptr;
    bool bgra = config.format == NATIVEBUFFER_PIXEL_FMT_BGRA_8888;
    if (config.width != width || config.height != height || config.stride < width*4 || config.stride > 65536 ||
        (!bgra && config.format != NATIVEBUFFER_PIXEL_FMT_RGBA_8888 && config.format != NATIVEBUFFER_PIXEL_FMT_RGBX_8888)) {
        OH_NativeBuffer_Unreference(native);
        return failure(token, 14, -112);
    }
    int rc = OH_NativeBuffer_Map(native, &address);
    if (rc == 0) {
        if (address) {
            const auto *src=static_cast<const uint8_t*>(address);
            bool allowed;
            std::vector<uint8_t> pixels;
            {
                std::lock_guard<std::mutex> guard(session.data);
                allowed=valid(token) && cycle==session.stats.cycle && shareable(session.stats);
                if (allowed) pixels.swap(session.scratch);
            }
            if (allowed) {
                // Downsample outside the control/authorization lock.
                pixels.resize(1280*720*4);
                downsample(pixels.data(),src,width,height,config.stride,bgra);
                std::lock_guard<std::mutex> guard(session.data);
                if (valid(token) && cycle==session.stats.cycle && shareable(session.stats) && session.sampleAt==sampled) {
                    session.sample.swap(pixels);
                    session.sampleReadyAt=sampled;
                    session.fresh=true;
                    std::fill(pixels.begin(),pixels.end(),0);
                    session.scratch.swap(pixels);
                } else {
                    // A late frame must never repopulate a paused session.
                    std::fill(pixels.begin(),pixels.end(),0);
                }
            }
        } else rc = -113;
        OH_NativeBuffer_Unmap(native);
    }
    OH_NativeBuffer_Unreference(native);
    if (rc) failure(token, 14, rc);
}

napi_value readCloudFrame(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> guard(session.data);
    napi_value value;
    bool available = shareable(session.stats) && session.fresh &&
        (session.stats.mode != DESKTOP || milliseconds() - session.sampleReadyAt <= DESKTOP_FRAME_TTL_MS);
    size_t size = available ? session.sample.size() : 0;
    void *bytes = nullptr;
    if (napi_create_arraybuffer(env, size, &bytes, &value) != napi_ok) return nullptr;
    if (size && bytes) {
        std::memcpy(bytes, session.sample.data(), size);
        session.deliveredAt = session.sampleReadyAt;
        session.fresh = false;
    }
    return value;
}

void onEncoded(OH_AVCodec *codec, uint32_t index, OH_AVBuffer *buffer, void *token) {
    OH_AVCodecBufferAttr attr{};
    int rc = buffer ? OH_AVBuffer_GetBufferAttr(buffer, &attr) : -106;
    if (rc == 0 && attr.size > 0 && !(attr.flags & (AVCODEC_BUFFER_FLAGS_CODEC_DATA | AVCODEC_BUFFER_FLAGS_EOS))) {
        countFrame(token, attr.size);
    }
    int release = OH_VideoEncoder_FreeOutputBuffer(codec, index);
    if (rc || release) failure(token, 11, rc ? rc : release);
}

void Session::close() {
    if (!screen && !codec && !surface) return;
    {
        std::lock_guard<std::mutex> guard(data);
        stats.ending = true;
        stats.ended = milliseconds();
        releasePixels();
        sampleAt = 0;
        sampleReadyAt = 0;
        deliveredAt = 0;
        fresh = false;
        stats.processEnd = milliseconds(CLOCK_PROCESS_CPUTIME_ID);
    }
    int cleanup = 0;
    auto check = [&cleanup](int rc) { if (rc && !cleanup) cleanup = rc; };
    if (screen) {
        if (captureRequested) check(OH_AVScreenCapture_StopScreenCapture(screen));
        check(OH_AVScreenCapture_Release(screen));
        screen = nullptr;
    }
    captureRequested = false;
    if (codec && encoderRunning) check(OH_VideoEncoder_Stop(codec));
    encoderRunning = false;
    if (surface) OH_NativeWindow_DestroyNativeWindow(surface);
    surface = nullptr;
    if (codec) check(OH_VideoEncoder_Destroy(codec));
    codec = nullptr;
    std::lock_guard<std::mutex> guard(data);
    stats.cleanup = cleanup;
}

// Caller holds api. Never enter Media Kit under the callback mutex.
int changeCapture(bool pause) {
    auto &s=session.stats;
    {
        std::lock_guard<std::mutex> lock(session.data);
        if (!session.screen || !s.managed || !s.started || s.ending) return -121;
        if (!s.canPause) return -122;
        if (milliseconds()-milliseconds(CLOCK_MONOTONIC)-s.sleepOffset>150) return -126;
        if (pause==bool(s.pausedAt)) return 0;
        s.priming=true;
        ++s.cycle;
        s.lastVideoTimestamp=0;
        session.fresh=false;
        session.sampleAt=session.sampleReadyAt=session.deliveredAt=0;
        session.releasePixels();
    }
    int rc=(pause ? pauseApi.pause : pauseApi.resume)(session.screen);
    std::lock_guard<std::mutex> lock(session.data);
    if (rc || s.ending) return rc ? rc : -123;
    s.priming=false;
    s.pausedAt=pause ? milliseconds() : 0;
    if (!pause) s.started=milliseconds();
    return 0;
}

// A delayed ArkUI timer cannot prolong a grant indefinitely. This thread never
// starts capture and never renews a grant, including after sleep or cancellation.
void Session::watch() {
    std::unique_lock<std::mutex> guard(api);
    while (!shutdown) {
        if (!screen) {
            wake.wait(guard);
            continue;
        }
        bool done, prime, idle;
        {
            std::lock_guard<std::mutex> statsGuard(data);
            int64_t deadline = stats.started ? stats.started + (stats.mode == DESKTOP ? 600 : MAX_SECONDS) * 1000LL : stats.request + 60000;
            if (!stats.ending && stats.mode == DESKTOP && stats.started && stats.selection == 0 &&
                milliseconds() - stats.started >= 4000) {
                stats.stage = 15;
                stats.error = -117;
                stats.ending = true;
            }
            if (stats.managed && milliseconds()-milliseconds(CLOCK_MONOTONIC)-stats.sleepOffset>150) {
                stats.error=-126;
                stats.ending=true;
            }
            if (!stats.ending && !stats.pausedAt && milliseconds() >= deadline) {
                stats.stage = 12;
                stats.error = stats.started ? 0 : -108;
                stats.ending = true;
            }
            prime=stats.priming && stats.started;
            done = stats.ending;
            idle = stats.managed && stats.pausedAt && stats.selection==1;
        }
        if (done) close();
        else if (prime) {
            int rc=changeCapture(true);
            if (rc) {
                { std::lock_guard<std::mutex> lock(data); stats.error=rc; }
                close();
            }
        }
        // Termination, revoked selection, stray frames, resume and shutdown
        // signal wake directly. The idle timeout only backs up OS callbacks.
        else wake.wait_for(guard, std::chrono::milliseconds(idle ? 30000 : 250));
    }
}

int setupEncoder(int width, int height, void *token) {
    const char *mime = OH_AVCODEC_MIMETYPE_VIDEO_AVC;
    OH_AVCapability *cap = OH_AVCodec_GetCapabilityByCategory(mime, true, HARDWARE);
    if (!cap || !OH_AVCapability_IsHardware(cap)) return -101;
    const char *name = OH_AVCapability_GetName(cap);
    if (!name || !OH_AVCapability_IsVideoSizeSupported(cap, width, height)) return -102;
    auto *codec = OH_VideoEncoder_CreateByName(name);
    session.codec = codec;
    if (!codec) return -103;
    OH_AVCodecCallback cb{};
    cb.onError = [](OH_AVCodec *, int32_t rc, void *tag) { failure(tag, 10, rc); };
    cb.onStreamChanged = [](OH_AVCodec *, OH_AVFormat *, void *) {};
    cb.onNeedInputBuffer = [](OH_AVCodec *, uint32_t, OH_AVBuffer *, void *) {};
    cb.onNewOutputBuffer = onEncoded;
    int rc = OH_VideoEncoder_RegisterCallback(codec, cb, token);
    if (rc) return rc;
    auto *format = OH_AVFormat_CreateVideoFormat(mime, width, height);
    if (!format) return -104;
    bool set = OH_AVFormat_SetIntValue(format, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT) &&
        OH_AVFormat_SetDoubleValue(format, OH_MD_KEY_FRAME_RATE, TARGET_FPS) &&
        OH_AVFormat_SetLongValue(format, OH_MD_KEY_BITRATE, width == 1920 ? 6000000 : 3000000);
    rc = set ? OH_VideoEncoder_Configure(codec, format) : -105;
    OH_AVFormat_Destroy(format);
    if (rc) return rc;
    rc = OH_VideoEncoder_GetSurface(codec, &session.surface);
    if (rc || !session.surface) return rc ? rc : -107;
    rc = OH_VideoEncoder_Prepare(codec);
    if (!rc) rc = OH_VideoEncoder_Start(codec);
    session.encoderRunning = rc == 0;
    return rc;
}

int begin(int mode, int width, int height, uint64_t previewId, int32_t expectedDisplay, bool managed=false, bool prime=false) {
    std::lock_guard<std::mutex> guard(session.api);
    if (session.screen) return -110;
    auto *token = reinterpret_cast<void *>(++session.next);
    {
        std::lock_guard<std::mutex> dataGuard(session.data);
        session.stats = Measurements{};
        session.stats.managed=managed;
        session.stats.priming=prime;
        session.stats.sleepOffset=milliseconds()-milliseconds(CLOCK_MONOTONIC);
        session.stats.width=width;
        session.stats.height=height;
        session.stats.generation = session.next;
        session.stats.request = milliseconds();
        session.stats.mode = mode;
        session.stats.expectedDisplay = expectedDisplay;
    }
    auto fail = [token](int stage, int rc) {
        failure(token, stage, rc);
        session.close();
        return rc;
    };
    auto *screen = OH_AVScreenCapture_Create();
    session.screen = screen;
    if (!screen) return fail(1, -100);
    int rc = OH_AVScreenCapture_SetStateCallback(screen, onState, token);
    if (!rc) rc = OH_AVScreenCapture_SetErrorCallback(screen,
        [](OH_AVScreenCapture *, int32_t code, void *tag) { failure(tag, 9, code); }, token);
    if (rc) return fail(2, rc);

    // Leave all audio fields zero so both internal audio and microphone are omitted.
    OH_AVScreenCaptureConfig config{};
    config.captureMode = OH_CAPTURE_HOME_SCREEN;
    config.dataType = OH_ORIGINAL_STREAM;
    auto &video = config.videoInfo.videoCapInfo;
    video.videoFrameWidth = width;
    video.videoFrameHeight = height;
    video.videoSource = OH_VIDEO_SOURCE_SURFACE_RGBA;
    rc = OH_AVScreenCapture_Init(screen, config);
    if (rc) return fail(3, rc);
    rc = OH_AVScreenCapture_SetMicrophoneEnabled(screen, false);
    if (rc) return fail(4, rc);
    if (mode == DESKTOP) {
        rc = OH_AVScreenCapture_SetSelectionCallback(screen, onSelection, token);
        if (!rc) rc = OH_AVScreenCapture_SetCaptureContentChangedCallback(screen,
            [](OH_AVScreenCapture *, OH_AVScreenCaptureContentChangedEvent event, OH_Rect *, void *tag) {
                if (event != OH_SCREEN_CAPTURE_CONTENT_VISIBLE) failure(tag, 15, -118);
            }, token);
        if (!rc) rc = OH_AVScreenCapture_SetPrivacyProtectCallback(screen,
            [](OH_AVScreenCapture *, OH_PrivacyProtectInfo *info, void *tag) {
                if (!info || info->systemWindowProtection || info->sensitiveAppProtection) failure(tag, 15, -119);
            }, token);
        if (!rc) rc = OH_AVScreenCapture_SetPickerMode(screen, OH_CAPTURE_PICKER_MODE_SCREEN_ONLY);
        if (rc) return fail(15, rc);
    }
    if (mode == RAW || mode == CLOUD || mode == DESKTOP) {
        rc = OH_AVScreenCapture_SetDataCallback(screen, onRaw, token);
        if (rc) return fail(5, rc);
    } else if (mode == ENCODE) {
        rc = setupEncoder(width, height, token);
        if (rc) return fail(6, rc);
    } else {
        rc = OH_NativeWindow_CreateNativeWindowFromSurfaceId(previewId, &session.surface);
        if (rc || !session.surface) return fail(7, rc ? rc : -107);
    }
    auto *strategy = OH_AVScreenCapture_CreateCaptureStrategy();
    int pickerCode = -1;
    if (strategy) {
        pickerCode = OH_AVScreenCapture_StrategyForPickerPopUp(strategy, true);
        if (!pickerCode && mode == DESKTOP) {
            // Stretch to the complete canvas, so that each axis maps directly to physical pixels.
            pickerCode = OH_AVScreenCapture_StrategyForFillMode(strategy, OH_SCREENCAPTURE_FILLMODE_SCALE_TO_FILL);
        }
        if (!pickerCode && managed && pauseApi.supported() && !pauseApi.enable(strategy,true)) {
            std::lock_guard<std::mutex> lock(session.data);
            session.stats.canPause=true;
        }
        if (!pickerCode) pickerCode = OH_AVScreenCapture_SetCaptureStrategy(screen, strategy);
        OH_AVScreenCapture_ReleaseCaptureStrategy(strategy);
    }
    int frameCode = OH_AVScreenCapture_SetMaxVideoFrameRate(screen, TARGET_FPS);
    int cursorCode = OH_AVScreenCapture_ShowCursor(screen, true);
    {
        std::lock_guard<std::mutex> dataGuard(session.data);
        session.stats.pickerCode = pickerCode;
        session.stats.fpsCode = frameCode;
        session.stats.cursorCode = cursorCode;
    }
    if (pickerCode) return fail(13, pickerCode);
    rc = (mode == RAW || mode == CLOUD || mode == DESKTOP) ? OH_AVScreenCapture_StartScreenCapture(screen) :
        OH_AVScreenCapture_StartScreenCaptureWithSurface(screen, session.surface);
    if (rc) return fail(8, rc);
    session.captureRequested = true;
    if (!session.watchdog.joinable()) session.watchdog = std::thread([] { session.watch(); });
    session.wake.notify_one();
    return 0;
}

napi_value number(napi_env env, double value) {
    napi_value result = nullptr;
    napi_create_double(env, value, &result);
    return result;
}

napi_value start(napi_env env, napi_callback_info info) {
    size_t count = 6;
    napi_value args[6]{};
    int32_t mode, width, height;
    if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 4 ||
        napi_get_value_int32(env, args[0], &mode) != napi_ok ||
        napi_get_value_int32(env, args[1], &width) != napi_ok ||
        napi_get_value_int32(env, args[2], &height) != napi_ok ||
        mode < RAW || mode > DESKTOP) return number(env,-109);
    if (((mode==CLOUD || mode==DESKTOP) && width!=1280) ||
        !((width==1920 && height==1080) || (width==1280 && height==720))) return number(env,-109);
    uint64_t surfaceId = 0;
    int32_t expectedDisplay = -1;
    if (mode == DESKTOP) {
        char id[16]{};
        size_t length = 0;
        if (napi_get_value_string_utf8(env, args[3], id, sizeof(id), &length) != napi_ok ||
            length == 0 || length > 10 || (length > 1 && id[0] == '0')) return number(env, -109);
        int64_t value = 0;
        for (size_t i = 0; i < length; ++i) {
            if (id[i] < '0' || id[i] > '9') return number(env, -109);
            value = value * 10 + id[i] - '0';
        }
        if (value > INT32_MAX) return number(env, -109);
        expectedDisplay = static_cast<int32_t>(value);
    }
    if (mode == PREVIEW) {
        char id[32]{};
        size_t length = 0;
        if (napi_get_value_string_utf8(env, args[3], id, sizeof(id), &length) != napi_ok ||
            length == 0 || length >= sizeof(id) - 1 || id[0] < '1' || id[0] > '9') return number(env, -109);
        char *end = nullptr;
        errno = 0;
        surfaceId = std::strtoull(id, &end, 10);
        if (errno || *end || !surfaceId) return number(env, -109);
    }
    return number(env, begin(mode, width, height, surfaceId, expectedDisplay));
}

napi_value prepareScreen(napi_env env,napi_callback_info info) {
    napi_value args[4]{};
    size_t n=4;
    int32_t width,height,id;
    bool prime;
    if (napi_get_cb_info(env,info,&n,args,nullptr,nullptr)!=napi_ok || n!=4 ||
        napi_get_value_int32(env,args[0],&width)!=napi_ok ||
        napi_get_value_int32(env,args[1],&height)!=napi_ok ||
        napi_get_value_int32(env,args[2],&id)!=napi_ok ||
        napi_get_value_bool(env,args[3],&prime)!=napi_ok ||
        id<0 || width<320 || height<240 || width>16384 || height>16384) return number(env,-109);
    // Capability query only. No encoder or file is created in standby.
    if (!chooseCaptureSize(width,height)) { width=1280; height=720; }
    return number(env,begin(DESKTOP,width,height,0,id,true,prime));
}

// Replace the full list on each popup change. The capture handle is owned
// by session.api. Never hold the callback lock while entering Media Kit.
napi_value excludeFloatWindows(napi_env env, napi_callback_info info) {
    size_t count = 1;
    napi_value arg;
    uint32_t length = 0;
    std::array<int32_t, 3> ids{};
    if (napi_get_cb_info(env, info, &count, &arg, nullptr, nullptr) != napi_ok || count != 1 ||
        napi_get_array_length(env, arg, &length) != napi_ok || !length || length > ids.size()) {
        return number(env, -109);
    }
    for (uint32_t i = 0; i < length; ++i) {
        napi_value value;
        if (napi_get_element(env, arg, i, &value) != napi_ok ||
            napi_get_value_int32(env, value, &ids[i]) != napi_ok || ids[i] <= 0) return number(env, -109);
    }
    std::lock_guard<std::mutex> guard(session.api);
    if (!session.screen) return number(env, -110);
    {
        std::lock_guard<std::mutex> lock(session.data);
        if (session.stats.mode != DESKTOP || session.stats.ending) return number(env, -110);
    }
    auto *filter = OH_AVScreenCapture_CreateContentFilter();
    if (!filter) return number(env, -104);
    int rc = OH_AVScreenCapture_ContentFilter_AddWindowContent(filter, ids.data(), static_cast<int32_t>(length));
    if (!rc) rc = OH_AVScreenCapture_ExcludeContent(session.screen, filter);
    OH_AVScreenCapture_ReleaseContentFilter(filter);
    return number(env, rc);
}

napi_value holdScreen(napi_env env,napi_callback_info info) {
    size_t n=1;
    napi_value arg;
    bool pause;
    if (napi_get_cb_info(env,info,&n,&arg,nullptr,nullptr)!=napi_ok || n!=1 ||
        napi_get_value_bool(env,arg,&pause)!=napi_ok) return number(env,-109);
    std::lock_guard<std::mutex> guard(session.api);
    int rc=changeCapture(pause);
    if (rc) session.close();
    session.wake.notify_one();
    return number(env,rc);
}

napi_value stop(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> guard(session.api);
    session.close();
    std::lock_guard<std::mutex> dataGuard(session.data);
    return number(env, session.stats.cleanup);
}

napi_value snapshot(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> guard(session.api);
    std::lock_guard<std::mutex> dataGuard(session.data);
    const auto &s = session.stats;
    int64_t end = s.ended ? s.ended : milliseconds();
    int64_t cpu = s.ended ? s.processEnd : milliseconds(CLOCK_PROCESS_CPUTIME_ID);
    int64_t elapsed = s.started ? end - s.started : 0;
    double values[] = {
        session.screen ? 1.0 : 0.0, double(s.state), double(s.error), double(s.stage),
        double(s.frames), double(s.bytes), double(elapsed),
        s.started && s.first >= s.started ? double(s.first - s.started) : -1.0,
        double(s.fpsCode), double(s.cursorCode), double(s.cleanup),
        elapsed > 0 ? 100.0 * (cpu - s.processStart) / elapsed : -1.0,
        double(s.largestGap),
        s.mode == DESKTOP && s.ending ? -1.0 : double(s.selection), double(s.selectedDisplay),
        session.sampleReadyAt ? double(milliseconds() - session.sampleReadyAt) : -1.0,
        double(s.pausedAt!=0), double(s.managed), double(s.priming),
        double(s.generation), double(s.cycle), double(s.width), double(s.height),
        session.deliveredAt ? double(milliseconds() - session.deliveredAt) : -1.0
    };
    napi_value out;
    napi_create_array_with_length(env, std::size(values), &out);
    for (size_t i = 0; i < std::size(values); i++) napi_set_element(env, out, i, number(env, values[i]));
    return out;
}

} // namespace

// Input uses the age of the last frame actually read by the ArkTS publisher.
// A live capture alone cannot validate an operation if the UI stopped draining it.
bool IsDesktopCaptureReady(int32_t displayId) {
    std::lock_guard<std::mutex> guard(session.data);
    const auto &s = session.stats;
    return s.mode == DESKTOP && shareable(s) && s.selectedDisplay == displayId && session.deliveredAt > 0 &&
        milliseconds() - session.deliveredAt <= DESKTOP_FRAME_TTL_MS;
}

bool RegisterCapture(napi_env env, napi_value exports) {
    napi_property_descriptor methods[] = {
        {"prepareScreen", nullptr, prepareScreen, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"excludeFloatWindows", nullptr, excludeFloatWindows, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"holdScreen", nullptr, holdScreen, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"captureStart", nullptr, start, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"captureStop", nullptr, stop, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"readCloudFrame", nullptr, readCloudFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"captureInfo", nullptr, snapshot, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    return napi_define_properties(env, exports, std::size(methods), methods) == napi_ok;
}
