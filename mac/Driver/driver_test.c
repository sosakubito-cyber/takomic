// Loads TakomicAudio.driver outside coreaudiod and checks its properties and loopback IO.
// Usage: driver_test <path to TakomicAudio.driver>
// Exits 0 when every check passes. Needs no admin rights.

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static int failures = 0;
#define CHECK(cond, ...)                                                                                              \
    do {                                                                                                              \
        if (cond) {                                                                                                   \
            printf("ok    ");                                                                                         \
        } else {                                                                                                      \
            printf("FAIL  ");                                                                                         \
            failures++;                                                                                               \
        }                                                                                                             \
        printf(__VA_ARGS__);                                                                                          \
        printf("\n");                                                                                                 \
    } while (0)

static int changes = 0;
static OSStatus HostPropertiesChanged(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n,
                                      const AudioObjectPropertyAddress *a) {
    (void)h; (void)o; (void)n; (void)a;
    changes++;
    return 0;
}
static OSStatus HostCopyFromStorage(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *d) {
    (void)h; (void)k;
    *d = NULL;
    return 0;
}
static OSStatus HostWriteToStorage(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef d) {
    (void)h; (void)k; (void)d;
    return 0;
}
static OSStatus HostDeleteFromStorage(AudioServerPlugInHostRef h, CFStringRef k) {
    (void)h; (void)k;
    return 0;
}
static OSStatus HostRequestConfigChange(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *b) {
    (void)h; (void)o; (void)a; (void)b;
    return 0;
}

static AudioServerPlugInHostInterface gHost = {
    HostPropertiesChanged, HostCopyFromStorage, HostWriteToStorage, HostDeleteFromStorage, HostRequestConfigChange,
};

static AudioServerPlugInDriverRef drv;

static UInt32 GetU32(AudioObjectID obj, AudioObjectPropertySelector sel, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = {sel, scope, kAudioObjectPropertyElementMain};
    UInt32 v = 0xFFFFFFFF, size = 0;
    if (!(*drv)->HasProperty(drv, obj, 0, &a)) return 0xFFFFFFFE;
    (*drv)->GetPropertyData(drv, obj, 0, &a, 0, NULL, sizeof(v), &size, &v);
    return v;
}

static int GetString(AudioObjectID obj, AudioObjectPropertySelector sel, char *buf, size_t len) {
    AudioObjectPropertyAddress a = {sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CFStringRef s = NULL;
    UInt32 size = 0;
    if ((*drv)->GetPropertyData(drv, obj, 0, &a, 0, NULL, sizeof(s), &size, &s) != 0 || s == NULL) return 0;
    CFStringGetCString(s, buf, (CFIndex)len, kCFStringEncodingUTF8);
    CFRelease(s);
    return 1;
}

static UInt32 Count(AudioObjectID obj, AudioObjectPropertySelector sel, AudioObjectPropertyScope scope,
                    AudioObjectID *ids) {
    AudioObjectPropertyAddress a = {sel, scope, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    (*drv)->GetPropertyDataSize(drv, obj, 0, &a, 0, NULL, &size);
    if (ids && size) (*drv)->GetPropertyData(drv, obj, 0, &a, 0, NULL, size, &size, ids);
    return size / sizeof(AudioObjectID);
}

static AudioObjectID Translate(const char *uid) {
    AudioObjectPropertyAddress a = {kAudioPlugInPropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal,
                                    kAudioObjectPropertyElementMain};
    CFStringRef s = CFStringCreateWithCString(NULL, uid, kCFStringEncodingUTF8);
    AudioObjectID id = 0;
    UInt32 size = 0;
    (*drv)->GetPropertyData(drv, kAudioObjectPlugInObject, 0, &a, sizeof(s), &s, sizeof(id), &size, &id);
    CFRelease(s);
    return id;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: driver_test <TakomicAudio.driver>\n");
        return 2;
    }
    char path[1024];
    snprintf(path, sizeof(path), "%s/Contents/MacOS/TakomicAudio", argv[1]);
    void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    CHECK(lib != NULL, "dlopen %s", path);
    if (!lib) return 1;
    void *(*create)(CFAllocatorRef, CFUUIDRef) = dlsym(lib, "TakomicAudio_Create");
    CHECK(create != NULL, "factory TakomicAudio_Create is exported");
    if (!create) return 1;
    CHECK(create(NULL, kAudioServerPlugInDriverInterfaceUUID) == NULL, "factory refuses other types");
    void *unknown = create(NULL, kAudioServerPlugInTypeUUID);
    CHECK(unknown != NULL, "factory returns the driver");
    AudioServerPlugInDriverRef got = NULL;
    HRESULT hr = (*(AudioServerPlugInDriverRef)unknown)
                     ->QueryInterface(unknown, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),
                                      (LPVOID *)&got);
    CHECK(hr == S_OK && got != NULL, "QueryInterface(driver interface)");
    drv = got;
    AudioServerPlugInHostInterface *hp = &gHost;
    CHECK((*drv)->Initialize(drv, hp) == 0, "Initialize");

    AudioObjectID devs[4];
    CHECK(Count(kAudioObjectPlugInObject, kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, devs) == 2,
          "plug-in lists 2 devices");
    AudioObjectID mic = Translate("TakomicMicrophone_UID"), feed = Translate("TakomicFeed_UID");
    CHECK(mic == 2 && feed == 4, "UIDs translate (mic=%u feed=%u)", mic, feed);
    CHECK(Translate("nope") == kAudioObjectUnknown, "unknown UID -> unknown");

    char name[256];
    CHECK(GetString(mic, kAudioObjectPropertyName, name, sizeof(name)) && strcmp(name, "Takomic Microphone") == 0,
          "mic name '%s'", name);
    CHECK(GetString(feed, kAudioObjectPropertyName, name, sizeof(name)) && strcmp(name, "Takomic Feed") == 0,
          "feed name '%s'", name);
    CHECK(GetU32(mic, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == 0, "mic visible");
    CHECK(GetU32(feed, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal) == 1, "feed hidden");
    CHECK(GetU32(mic, kAudioObjectPropertyClass, kAudioObjectPropertyScopeGlobal) == kAudioDeviceClassID,
          "mic class");
    CHECK(GetU32(mic, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeInput) == 1,
          "mic can be default input");
    CHECK(GetU32(feed, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) == 0,
          "feed never default output");
    CHECK(GetU32(mic, kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal) ==
              GetU32(feed, kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal),
          "one clock domain");

    // The HAL asks both directions on every device; a missing answer makes it drop the device.
    CHECK(GetU32(mic, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput) == 0, "mic answers output latency");
    CHECK(GetU32(feed, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeInput) == 0, "feed answers input latency");
    CHECK(GetU32(feed, kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput) == 0,
          "feed answers input safety offset");

    // Owned objects honour a class qualifier (AudioHardwareBase.h).
    {
        AudioObjectPropertyAddress o = {kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal,
                                        kAudioObjectPropertyElementMain};
        AudioClassID box = kAudioBoxClassID, dev = kAudioDeviceClassID;
        AudioObjectID ids[4];
        UInt32 sz = sizeof(ids);
        (*drv)->GetPropertyData(drv, kAudioObjectPlugInObject, 0, &o, sizeof(box), &box, sz, &sz, ids);
        CHECK(sz == 0, "no boxes owned");
        sz = sizeof(ids);
        (*drv)->GetPropertyData(drv, kAudioObjectPlugInObject, 0, &o, sizeof(dev), &dev, sz, &sz, ids);
        CHECK(sz == 2 * sizeof(AudioObjectID), "2 devices owned");
        UInt32 dsz = 0;
        (*drv)->GetPropertyDataSize(drv, kAudioObjectPlugInObject, 0, &o, sizeof(box), &box, &dsz);
        CHECK(dsz == 0, "size with box qualifier is 0");
    }

    AudioObjectID streams[4];
    CHECK(Count(mic, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, streams) == 1 && streams[0] == 3,
          "mic has 1 input stream");
    CHECK(Count(mic, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, NULL) == 0,
          "mic has no output stream");
    CHECK(Count(feed, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, streams) == 1 && streams[0] == 5,
          "feed has 1 output stream");
    CHECK(Count(feed, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput, NULL) == 0,
          "feed has no input stream");
    CHECK(GetU32(3, kAudioStreamPropertyDirection, kAudioObjectPropertyScopeGlobal) == 1, "mic stream is input");
    CHECK(GetU32(5, kAudioStreamPropertyDirection, kAudioObjectPropertyScopeGlobal) == 0, "feed stream is output");

    AudioObjectPropertyAddress fa = {kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
    AudioStreamBasicDescription f;
    UInt32 size = 0;
    (*drv)->GetPropertyData(drv, 3, 0, &fa, 0, NULL, sizeof(f), &size, &f);
    CHECK(f.mSampleRate == 48000 && f.mChannelsPerFrame == 1 && f.mBitsPerChannel == 32, "format 48 kHz mono f32");

    // Unknown property and bad object are refused.
    AudioObjectPropertyAddress bogus = {'zzzz', kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CHECK(!(*drv)->HasProperty(drv, mic, 0, &bogus), "unknown property absent");
    CHECK((*drv)->StartIO(drv, 99, 1) != 0, "StartIO on bad object fails");

    // Loopback IO: what the feed writes at sample time T is what the mic reads at T, once.
    changes = 0;
    CHECK((*drv)->StartIO(drv, feed, 1) == 0 && (*drv)->StartIO(drv, mic, 2) == 0, "StartIO both");
    CHECK(GetU32(mic, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal) == 1, "mic running");
    CHECK(changes == 2, "running change notified (%d)", changes);
    Float64 st = 0;
    UInt64 ht = 0, seed = 0;
    (*drv)->GetZeroTimeStamp(drv, mic, 2, &st, &ht, &seed);
    Float64 st2 = 0;
    UInt64 ht2 = 0;
    (*drv)->GetZeroTimeStamp(drv, feed, 1, &st2, &ht2, &seed);
    CHECK(st == st2 && ht == ht2, "both devices share zero time stamps");

    Boolean will = 0, inplace = 0;
    (*drv)->WillDoIOOperation(drv, mic, 2, kAudioServerPlugInIOOperationReadInput, &will, &inplace);
    CHECK(will, "mic does ReadInput");
    (*drv)->WillDoIOOperation(drv, feed, 1, kAudioServerPlugInIOOperationWriteMix, &will, &inplace);
    CHECK(will, "feed does WriteMix");
    (*drv)->WillDoIOOperation(drv, mic, 2, kAudioServerPlugInIOOperationWriteMix, &will, &inplace);
    CHECK(!will, "mic does not WriteMix");

    enum { N = 512 };
    Float32 out[N], in[N];
    AudioServerPlugInIOCycleInfo info;
    memset(&info, 0, sizeof(info));
    Float64 T = 1000000;
    for (int block = 0; block < 4; block++) {
        for (int i = 0; i < N; i++) out[i] = sinf((float)(2 * M_PI * 440.0 * (T + block * N + i) / 48000.0));
        info.mOutputTime.mSampleTime = T + block * N;
        (*drv)->DoIOOperation(drv, feed, 5, 1, kAudioServerPlugInIOOperationWriteMix, N, &info, out, NULL);
    }
    double err = 0;
    for (int block = 0; block < 4; block++) {
        info.mInputTime.mSampleTime = T + block * N;
        (*drv)->DoIOOperation(drv, mic, 3, 2, kAudioServerPlugInIOOperationReadInput, N, &info, in, NULL);
        for (int i = 0; i < N; i++) {
            float want = sinf((float)(2 * M_PI * 440.0 * (T + block * N + i) / 48000.0));
            err = fmax(err, fabs(in[i] - want));
        }
    }
    CHECK(err < 1e-6, "mic reads exactly what the feed wrote (max err %g)", err);

    info.mInputTime.mSampleTime = T;
    (*drv)->DoIOOperation(drv, mic, 3, 2, kAudioServerPlugInIOOperationReadInput, N, &info, in, NULL);
    double peak = 0;
    for (int i = 0; i < N; i++) peak = fmax(peak, fabs(in[i]));
    CHECK(peak == 0, "a second read of the same time is silent (peak %g)", peak);

    info.mInputTime.mSampleTime = T + 10 * N; // nothing written there yet
    for (int i = 0; i < N; i++) in[i] = 1;
    (*drv)->DoIOOperation(drv, mic, 3, 2, kAudioServerPlugInIOOperationReadInput, N, &info, in, NULL);
    peak = 0;
    for (int i = 0; i < N; i++) peak = fmax(peak, fabs(in[i]));
    CHECK(peak == 0, "reading ahead of the feed is silent");

    // A gap in the feed's writes reads as silence, not as stale audio from a full ring ago.
    for (int i = 0; i < N; i++) out[i] = 0.5f;
    info.mOutputTime.mSampleTime = T + 65536; // exactly one ring later: same slots as T
    (*drv)->DoIOOperation(drv, feed, 5, 1, kAudioServerPlugInIOOperationWriteMix, N, &info, out, NULL);
    info.mOutputTime.mSampleTime = T + 65536 + 4 * N; // skip 3 blocks
    (*drv)->DoIOOperation(drv, feed, 5, 1, kAudioServerPlugInIOOperationWriteMix, N, &info, out, NULL);
    info.mInputTime.mSampleTime = T + 65536 + 2 * N;
    for (int i = 0; i < N; i++) in[i] = 1;
    (*drv)->DoIOOperation(drv, mic, 3, 2, kAudioServerPlugInIOOperationReadInput, N, &info, in, NULL);
    peak = 0;
    for (int i = 0; i < N; i++) peak = fmax(peak, fabs(in[i]));
    CHECK(peak == 0, "gap reads as silence");
    info.mInputTime.mSampleTime = T + 65536 + 4 * N;
    (*drv)->DoIOOperation(drv, mic, 3, 2, kAudioServerPlugInIOOperationReadInput, N, &info, in, NULL);
    CHECK(in[0] == 0.5f && in[N - 1] == 0.5f, "audio after the gap arrives");

    CHECK((*drv)->StopIO(drv, mic, 2) == 0 && (*drv)->StopIO(drv, feed, 1) == 0, "StopIO both");
    CHECK(GetU32(mic, kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal) == 0, "mic stopped");

    printf(failures ? "\n%d FAILED\n" : "\nALL PASSED\n", failures);
    return failures ? 1 : 0;
}
