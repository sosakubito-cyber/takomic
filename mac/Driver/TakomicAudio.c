// TakomicAudio: a Core Audio AudioServerPlugIn (HAL plug-in) that publishes two devices.
//
//   "Takomic Microphone"  visible, input only. Other apps record from it.
//   "Takomic Feed"        hidden, output only. The Takomic app plays the phone's audio into it.
//
// Both devices live in this one plug-in, share one clock and one ring buffer, so what the app
// writes to the feed at sample time T is what recorders read from the microphone at T.
// Written from scratch against the public AudioServerPlugIn.h API, following the structure of
// Apple's NullAudio sample (object ids, property tables, a host-clock based zero time stamp).
//
// Licensed under the Apache License, Version 2.0 (see LICENSE at the repository root).

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <os/lock.h>
#include <os/log.h>
#include <stdatomic.h>
#include <string.h>

// MARK: - Object ids and constants

enum {
    kObjectID_PlugIn = kAudioObjectPlugInObject, // 1
    kObjectID_Mic = 2,
    kObjectID_MicStream = 3,
    kObjectID_Feed = 4,
    kObjectID_FeedStream = 5,
};

#define kSampleRate 48000.0
#define kChannels 1
#define kBytesPerFrame (sizeof(Float32) * kChannels)
#define kRingFrames 65536 // ~1.4 s; must be a power of two
#define kZeroTimeStampPeriod 16384
#define kClockDomain 0x54616B6F // 'Tako'

#define kManufacturer CFSTR("Takomic")
#define kMicName CFSTR("Takomic Microphone")
#define kMicUID CFSTR("TakomicMicrophone_UID")
#define kFeedName CFSTR("Takomic Feed")
#define kFeedUID CFSTR("TakomicFeed_UID")
#define kModelUID CFSTR("TakomicAudio_ModelUID")

// MARK: - State

static AudioServerPlugInHostRef gHost = NULL;
static os_log_t gLog;
static _Atomic UInt32 gRefCount = 0;

static Float64 gTicksPerFrame = 0; // host clock ticks per sample frame
static UInt64 gAnchorHostTime = 0;  // shared by both devices so their sample times line up

static os_unfair_lock gStateLock = OS_UNFAIR_LOCK_INIT;
static UInt32 gMicIOCount = 0;
static UInt32 gFeedIOCount = 0;
static Boolean gMicStreamActive = true;
static Boolean gFeedStreamActive = true;

static os_unfair_lock gRingLock = OS_UNFAIR_LOCK_INIT;
static Float32 gRing[kRingFrames * kChannels];
static SInt64 gWriteEnd = 0;      // one past the last sample time the feed wrote
static Boolean gHasWritten = false;

// Diagnostics, logged about every 2 s of audio (from the IO threads; one short line each).
static Float32 gWritePeak = 0, gReadPeak = 0;
static UInt64 gWriteFrames = 0, gReadFrames = 0, gReadHits = 0;
static SInt64 gNextWriteLog = 0, gNextReadLog = 0;

static inline Boolean IsDevice(AudioObjectID id) { return id == kObjectID_Mic || id == kObjectID_Feed; }
static inline Boolean IsStream(AudioObjectID id) { return id == kObjectID_MicStream || id == kObjectID_FeedStream; }

static AudioStreamBasicDescription StreamFormat(void) {
    AudioStreamBasicDescription f;
    memset(&f, 0, sizeof(f));
    f.mSampleRate = kSampleRate;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    f.mBytesPerPacket = kBytesPerFrame;
    f.mFramesPerPacket = 1;
    f.mBytesPerFrame = kBytesPerFrame;
    f.mChannelsPerFrame = kChannels;
    f.mBitsPerChannel = 32;
    return f;
}

static void NotifyRunning(AudioObjectID device) {
    if (gHost == NULL) return;
    AudioObjectPropertyAddress a = {kAudioDevicePropertyDeviceIsRunning, kAudioObjectPropertyScopeGlobal,
                                    kAudioObjectPropertyElementMain};
    gHost->PropertiesChanged(gHost, device, 1, &a);
}

// MARK: - Ring buffer (sample-time indexed)

static void RingWrite(SInt64 start, UInt32 frames, const Float32 *src) {
    os_unfair_lock_lock(&gRingLock);
    if (!gHasWritten || start > gWriteEnd + kRingFrames || start + (SInt64)frames < gWriteEnd - kRingFrames) {
        // First write, or the timeline jumped: forget everything.
        memset(gRing, 0, sizeof(gRing));
        gHasWritten = true;
        gWriteEnd = start;
    } else if (start > gWriteEnd) {
        // Gap since the last write: clear it so recorders never hear stale audio there.
        for (SInt64 t = gWriteEnd; t < start; t++) {
            memset(&gRing[(t & (kRingFrames - 1)) * kChannels], 0, kBytesPerFrame);
        }
    }
    for (UInt32 i = 0; i < frames; i++) {
        SInt64 t = start + i;
        memcpy(&gRing[(t & (kRingFrames - 1)) * kChannels], &src[i * kChannels], kBytesPerFrame);
    }
    if (start + (SInt64)frames > gWriteEnd) gWriteEnd = start + frames;
    for (UInt32 i = 0; i < frames * kChannels; i++) {
        Float32 v = src[i] < 0 ? -src[i] : src[i];
        if (v > gWritePeak) gWritePeak = v;
    }
    gWriteFrames += frames;
    Boolean logNow = start >= gNextWriteLog;
    Float32 peak = gWritePeak;
    UInt64 count = gWriteFrames;
    if (logNow) {
        gNextWriteLog = start + 2 * (SInt64)kSampleRate;
        gWritePeak = 0;
        gWriteFrames = 0;
    }
    os_unfair_lock_unlock(&gRingLock);
    if (logNow && gLog != NULL) {
        os_log(gLog, "feed write: t=%lld frames=%llu peak=%.4f", (long long)start, (unsigned long long)count, peak);
    }
}

static void RingRead(SInt64 start, UInt32 frames, Float32 *dst) {
    os_unfair_lock_lock(&gRingLock);
    for (UInt32 i = 0; i < frames; i++) {
        SInt64 t = start + i;
        Float32 *slot = &gRing[(t & (kRingFrames - 1)) * kChannels];
        if (gHasWritten && t < gWriteEnd && t >= gWriteEnd - kRingFrames) {
            memcpy(&dst[i * kChannels], slot, kBytesPerFrame);
            memset(slot, 0, kBytesPerFrame); // read once: a stopped feed turns into silence
            gReadHits++;
        } else {
            memset(&dst[i * kChannels], 0, kBytesPerFrame);
        }
    }
    for (UInt32 i = 0; i < frames * kChannels; i++) {
        Float32 v = dst[i] < 0 ? -dst[i] : dst[i];
        if (v > gReadPeak) gReadPeak = v;
    }
    gReadFrames += frames;
    Boolean logNow = start >= gNextReadLog;
    Float32 peak = gReadPeak;
    UInt64 count = gReadFrames, hits = gReadHits;
    SInt64 writeEnd = gWriteEnd;
    if (logNow) {
        gNextReadLog = start + 2 * (SInt64)kSampleRate;
        gReadPeak = 0;
        gReadFrames = 0;
        gReadHits = 0;
    }
    os_unfair_lock_unlock(&gRingLock);
    if (logNow && gLog != NULL) {
        os_log(gLog, "mic read: t=%lld frames=%llu from_feed=%llu peak=%.4f feed_end=%lld", (long long)start,
               (unsigned long long)count, (unsigned long long)hits, peak, (long long)writeEnd);
    }
}

// MARK: - IUnknown

static HRESULT QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface);
static ULONG AddRef(void *inDriver);
static ULONG Release(void *inDriver);
static OSStatus Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost);
static OSStatus CreateDevice(AudioServerPlugInDriverRef, CFDictionaryRef, const AudioServerPlugInClientInfo *,
                             AudioObjectID *);
static OSStatus DestroyDevice(AudioServerPlugInDriverRef, AudioObjectID);
static OSStatus AddDeviceClient(AudioServerPlugInDriverRef, AudioObjectID, const AudioServerPlugInClientInfo *);
static OSStatus RemoveDeviceClient(AudioServerPlugInDriverRef, AudioObjectID, const AudioServerPlugInClientInfo *);
static OSStatus PerformDeviceConfigurationChange(AudioServerPlugInDriverRef, AudioObjectID, UInt64, void *);
static OSStatus AbortDeviceConfigurationChange(AudioServerPlugInDriverRef, AudioObjectID, UInt64, void *);
static Boolean HasProperty(AudioServerPlugInDriverRef, AudioObjectID, pid_t, const AudioObjectPropertyAddress *);
static OSStatus IsPropertySettable(AudioServerPlugInDriverRef, AudioObjectID, pid_t,
                                   const AudioObjectPropertyAddress *, Boolean *);
static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef, AudioObjectID, pid_t,
                                    const AudioObjectPropertyAddress *, UInt32, const void *, UInt32 *);
static OSStatus GetPropertyData(AudioServerPlugInDriverRef, AudioObjectID, pid_t, const AudioObjectPropertyAddress *,
                                UInt32, const void *, UInt32, UInt32 *, void *);
static OSStatus SetPropertyData(AudioServerPlugInDriverRef, AudioObjectID, pid_t, const AudioObjectPropertyAddress *,
                                UInt32, const void *, UInt32, const void *);
static OSStatus StartIO(AudioServerPlugInDriverRef, AudioObjectID, UInt32);
static OSStatus StopIO(AudioServerPlugInDriverRef, AudioObjectID, UInt32);
static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef, AudioObjectID, UInt32, Float64 *, UInt64 *, UInt64 *);
static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef, AudioObjectID, UInt32, UInt32, Boolean *, Boolean *);
static OSStatus BeginIOOperation(AudioServerPlugInDriverRef, AudioObjectID, UInt32, UInt32, UInt32,
                                 const AudioServerPlugInIOCycleInfo *);
static OSStatus DoIOOperation(AudioServerPlugInDriverRef, AudioObjectID, AudioObjectID, UInt32, UInt32, UInt32,
                              const AudioServerPlugInIOCycleInfo *, void *, void *);
static OSStatus EndIOOperation(AudioServerPlugInDriverRef, AudioObjectID, UInt32, UInt32, UInt32,
                               const AudioServerPlugInIOCycleInfo *);

static AudioServerPlugInDriverInterface gInterface = {
    NULL,
    QueryInterface,
    AddRef,
    Release,
    Initialize,
    CreateDevice,
    DestroyDevice,
    AddDeviceClient,
    RemoveDeviceClient,
    PerformDeviceConfigurationChange,
    AbortDeviceConfigurationChange,
    HasProperty,
    IsPropertySettable,
    GetPropertyDataSize,
    GetPropertyData,
    SetPropertyData,
    StartIO,
    StopIO,
    GetZeroTimeStamp,
    WillDoIOOperation,
    BeginIOOperation,
    DoIOOperation,
    EndIOOperation,
};
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;
static AudioServerPlugInDriverRef gDriverRef = &gInterfacePtr;

// The factory named in Info.plist (CFPlugInFactories).
__attribute__((visibility("default"))) void *TakomicAudio_Create(CFAllocatorRef allocator, CFUUIDRef requestedType) {
    (void)allocator;
    if (!CFEqual(requestedType, kAudioServerPlugInTypeUUID)) return NULL;
    return gDriverRef;
}

static HRESULT QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    if (inDriver != gDriverRef || outInterface == NULL) return kAudioHardwareBadObjectError;
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (requested == NULL) return kAudioHardwareIllegalOperationError;
    HRESULT result = E_NOINTERFACE;
    if (CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID)) {
        atomic_fetch_add(&gRefCount, 1);
        *outInterface = gDriverRef;
        result = S_OK;
    }
    CFRelease(requested);
    return result;
}

static ULONG AddRef(void *inDriver) {
    if (inDriver != gDriverRef) return 0;
    return atomic_fetch_add(&gRefCount, 1) + 1;
}

static ULONG Release(void *inDriver) {
    if (inDriver != gDriverRef) return 0;
    UInt32 old = atomic_load(&gRefCount);
    while (old > 0 && !atomic_compare_exchange_weak(&gRefCount, &old, old - 1)) {
    }
    return old > 0 ? old - 1 : 0;
}

// MARK: - Basic operations

static OSStatus Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    if (inDriver != gDriverRef) return kAudioHardwareBadObjectError;
    gHost = inHost;
    gLog = os_log_create("jp.shibehasu.takomic.audio", "driver");
    os_log(gLog, "TakomicAudio initialized: Takomic Microphone (input) and Takomic Feed (hidden output)");
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    Float64 ticksPerSecond = 1.0e9 * (Float64)tb.denom / (Float64)tb.numer;
    gTicksPerFrame = ticksPerSecond / kSampleRate;
    gAnchorHostTime = mach_absolute_time();
    return 0;
}

static OSStatus CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *c,
                             AudioObjectID *out) {
    (void)d; (void)desc; (void)c; (void)out;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID id) {
    (void)d; (void)id;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus AddDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *c) {
    (void)c;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    return IsDevice(id) ? 0 : kAudioHardwareBadObjectError;
}

static OSStatus RemoveDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id,
                                   const AudioServerPlugInClientInfo *c) {
    (void)c;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    return IsDevice(id) ? 0 : kAudioHardwareBadObjectError;
}

static OSStatus PerformDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 a, void *b) {
    (void)a; (void)b;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    return IsDevice(id) ? 0 : kAudioHardwareBadObjectError;
}

static OSStatus AbortDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 a, void *b) {
    (void)a; (void)b;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    return IsDevice(id) ? 0 : kAudioHardwareBadObjectError;
}

// MARK: - Property helpers

static Boolean ScopeHasStream(AudioObjectID device, AudioObjectPropertyScope scope) {
    if (scope == kAudioObjectPropertyScopeGlobal) return true;
    if (device == kObjectID_Mic) return scope == kAudioObjectPropertyScopeInput;
    return scope == kAudioObjectPropertyScopeOutput;
}

static AudioObjectID StreamOf(AudioObjectID device) {
    return device == kObjectID_Mic ? kObjectID_MicStream : kObjectID_FeedStream;
}

static AudioObjectID DeviceOf(AudioObjectID stream) {
    return stream == kObjectID_MicStream ? kObjectID_Mic : kObjectID_Feed;
}

// True when an object of class `c` belongs in a list filtered by the qualifier, an optional array
// of AudioClassIDs (AudioHardwareBase.h, kAudioObjectPropertyOwnedObjects).
static Boolean Wanted(AudioClassID c, UInt32 qSize, const void *qData) {
    UInt32 count = qData != NULL ? qSize / (UInt32)sizeof(AudioClassID) : 0;
    if (count == 0) return true;
    const AudioClassID *q = (const AudioClassID *)qData;
    for (UInt32 i = 0; i < count; i++) {
        if (q[i] == c || q[i] == kAudioObjectClassID) return true;
    }
    return false;
}

// kAudioObjectPropertyOwnedObjects of the plug-in (devices) or a device (its stream).
static UInt32 OwnedObjects(AudioObjectID obj, AudioObjectPropertyScope scope, UInt32 qSize, const void *qData,
                           AudioObjectID out[2]) {
    UInt32 n = 0;
    if (obj == kObjectID_PlugIn) {
        if (Wanted(kAudioDeviceClassID, qSize, qData)) {
            out[n++] = kObjectID_Mic;
            out[n++] = kObjectID_Feed;
        }
    } else if (IsDevice(obj) && ScopeHasStream(obj, scope) && Wanted(kAudioStreamClassID, qSize, qData)) {
        out[n++] = StreamOf(obj);
    }
    return n;
}

// Writes a CFString property (the caller of GetPropertyData releases it).
static OSStatus PutString(CFStringRef s, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
    *(CFStringRef *)outData = (CFStringRef)CFRetain(s);
    *outSize = sizeof(CFStringRef);
    return 0;
}

static OSStatus PutU32(UInt32 v, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
    *(UInt32 *)outData = v;
    *outSize = sizeof(UInt32);
    return 0;
}

static OSStatus PutID(AudioObjectID v, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
    *(AudioObjectID *)outData = v;
    *outSize = sizeof(AudioObjectID);
    return 0;
}

static OSStatus PutIDs(const AudioObjectID *ids, UInt32 count, UInt32 inSize, UInt32 *outSize, void *outData) {
    UInt32 n = inSize / sizeof(AudioObjectID);
    if (n > count) n = count;
    memcpy(outData, ids, n * sizeof(AudioObjectID));
    *outSize = n * sizeof(AudioObjectID);
    return 0;
}

// MARK: - HasProperty

static Boolean PlugInHas(const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyManufacturer:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyBoxList:
    case kAudioPlugInPropertyTranslateUIDToBox:
    case kAudioPlugInPropertyDeviceList:
    case kAudioPlugInPropertyTranslateUIDToDevice:
    case kAudioPlugInPropertyResourceBundle:
        return true;
    }
    return false;
}

static Boolean DeviceHas(AudioObjectID device, const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyName:
    case kAudioObjectPropertyManufacturer:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyDeviceUID:
    case kAudioDevicePropertyModelUID:
    case kAudioDevicePropertyTransportType:
    case kAudioDevicePropertyRelatedDevices:
    case kAudioDevicePropertyClockDomain:
    case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyDeviceIsRunning:
    case kAudioDevicePropertyDeviceCanBeDefaultDevice:
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
    case kAudioDevicePropertyStreams:
    case kAudioObjectPropertyControlList:
    case kAudioDevicePropertyNominalSampleRate:
    case kAudioDevicePropertyAvailableNominalSampleRates:
    case kAudioDevicePropertyIsHidden:
    case kAudioDevicePropertyZeroTimeStampPeriod:
    case kAudioDevicePropertyClockIsStable:
        return true;
    case kAudioDevicePropertyLatency:
    case kAudioDevicePropertySafetyOffset:
    case kAudioDevicePropertyPreferredChannelsForStereo:
    case kAudioDevicePropertyPreferredChannelLayout:
        // Like NullAudio: answered for both directions, whatever streams the device has.
        (void)device;
        return a->mScope == kAudioObjectPropertyScopeInput || a->mScope == kAudioObjectPropertyScopeOutput;
    }
    return false;
}

static Boolean StreamHas(const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioStreamPropertyIsActive:
    case kAudioStreamPropertyDirection:
    case kAudioStreamPropertyTerminalType:
    case kAudioStreamPropertyStartingChannel:
    case kAudioStreamPropertyLatency:
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats:
        return true;
    }
    return false;
}

static Boolean HasProperty(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid,
                           const AudioObjectPropertyAddress *a) {
    (void)pid;
    if (d != gDriverRef || a == NULL) return false;
    if (obj == kObjectID_PlugIn) return PlugInHas(a);
    if (IsDevice(obj)) return DeviceHas(obj, a);
    if (IsStream(obj)) return StreamHas(a);
    return false;
}

static OSStatus IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid,
                                   const AudioObjectPropertyAddress *a, Boolean *out) {
    if (d != gDriverRef || a == NULL || out == NULL) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, obj, pid, a)) return kAudioHardwareUnknownPropertyError;
    *out = false;
    if (IsStream(obj)) {
        switch (a->mSelector) {
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            *out = true;
            break;
        }
    } else if (IsDevice(obj) && a->mSelector == kAudioDevicePropertyNominalSampleRate) {
        *out = true; // only 48 kHz is accepted
    }
    return 0;
}

// MARK: - GetPropertyDataSize

static OSStatus GetPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid,
                                    const AudioObjectPropertyAddress *a, UInt32 qSize, const void *qData,
                                    UInt32 *outSize) {
    if (d != gDriverRef || a == NULL || outSize == NULL) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, obj, pid, a)) return kAudioHardwareUnknownPropertyError;
    if (a->mSelector == kAudioObjectPropertyOwnedObjects) {
        AudioObjectID ids[2];
        *outSize = OwnedObjects(obj, a->mScope, qSize, qData, ids) * (UInt32)sizeof(AudioObjectID);
        return 0;
    }
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
        *outSize = sizeof(AudioClassID);
        return 0;
    case kAudioObjectPropertyOwner:
        *outSize = sizeof(AudioObjectID);
        return 0;
    case kAudioObjectPropertyName:
    case kAudioObjectPropertyManufacturer:
        *outSize = sizeof(CFStringRef);
        return 0;
    }
    if (obj == kObjectID_PlugIn) {
        switch (a->mSelector) {
        case kAudioPlugInPropertyDeviceList:
            *outSize = 2 * sizeof(AudioObjectID);
            return 0;
        case kAudioPlugInPropertyBoxList:
            *outSize = 0;
            return 0;
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToDevice:
            *outSize = sizeof(AudioObjectID);
            return 0;
        case kAudioPlugInPropertyResourceBundle:
            *outSize = sizeof(CFStringRef);
            return 0;
        }
    } else if (IsDevice(obj)) {
        switch (a->mSelector) {
        case kAudioDevicePropertyStreams:
            *outSize = ScopeHasStream(obj, a->mScope) ? sizeof(AudioObjectID) : 0;
            return 0;
        case kAudioObjectPropertyControlList:
            *outSize = 0;
            return 0;
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            *outSize = sizeof(CFStringRef);
            return 0;
        case kAudioDevicePropertyRelatedDevices:
            *outSize = sizeof(AudioObjectID);
            return 0;
        case kAudioDevicePropertyNominalSampleRate:
            *outSize = sizeof(Float64);
            return 0;
        case kAudioDevicePropertyAvailableNominalSampleRates:
            *outSize = sizeof(AudioValueRange);
            return 0;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            *outSize = 2 * sizeof(UInt32);
            return 0;
        case kAudioDevicePropertyPreferredChannelLayout:
            *outSize = (UInt32)(offsetof(AudioChannelLayout, mChannelDescriptions) +
                                kChannels * sizeof(AudioChannelDescription));
            return 0;
        default:
            *outSize = sizeof(UInt32);
            return 0;
        }
    } else if (IsStream(obj)) {
        switch (a->mSelector) {
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            *outSize = sizeof(AudioStreamBasicDescription);
            return 0;
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            *outSize = sizeof(AudioStreamRangedDescription);
            return 0;
        default:
            *outSize = sizeof(UInt32);
            return 0;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

// MARK: - GetPropertyData

static OSStatus GetPlugInData(const AudioObjectPropertyAddress *a, UInt32 qSize, const void *qData, UInt32 inSize,
                              UInt32 *outSize, void *out) {
    static const AudioObjectID devices[2] = {kObjectID_Mic, kObjectID_Feed};
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
        return PutU32(kAudioObjectClassID, inSize, outSize, out);
    case kAudioObjectPropertyClass:
        return PutU32(kAudioPlugInClassID, inSize, outSize, out);
    case kAudioObjectPropertyOwner:
        return PutID(kAudioObjectUnknown, inSize, outSize, out);
    case kAudioObjectPropertyManufacturer:
        return PutString(kManufacturer, inSize, outSize, out);
    case kAudioObjectPropertyOwnedObjects: {
        AudioObjectID ids[2];
        UInt32 n = OwnedObjects(kObjectID_PlugIn, a->mScope, qSize, qData, ids);
        return PutIDs(ids, n, inSize, outSize, out);
    }
    case kAudioPlugInPropertyDeviceList:
        return PutIDs(devices, 2, inSize, outSize, out);
    case kAudioPlugInPropertyBoxList:
        *outSize = 0;
        return 0;
    case kAudioPlugInPropertyTranslateUIDToBox:
        return PutID(kAudioObjectUnknown, inSize, outSize, out);
    case kAudioPlugInPropertyTranslateUIDToDevice: {
        if (qSize < sizeof(CFStringRef) || qData == NULL) return kAudioHardwareBadPropertySizeError;
        CFStringRef uid = *(const CFStringRef *)qData;
        AudioObjectID id = kAudioObjectUnknown;
        if (uid != NULL && CFEqual(uid, kMicUID)) id = kObjectID_Mic;
        if (uid != NULL && CFEqual(uid, kFeedUID)) id = kObjectID_Feed;
        return PutID(id, inSize, outSize, out);
    }
    case kAudioPlugInPropertyResourceBundle:
        return PutString(CFSTR(""), inSize, outSize, out);
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus GetDeviceData(AudioObjectID dev, const AudioObjectPropertyAddress *a, UInt32 qSize, const void *qData,
                              UInt32 inSize, UInt32 *outSize, void *out) {
    Boolean mic = dev == kObjectID_Mic;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
        return PutU32(kAudioObjectClassID, inSize, outSize, out);
    case kAudioObjectPropertyClass:
        return PutU32(kAudioDeviceClassID, inSize, outSize, out);
    case kAudioObjectPropertyOwner:
        return PutID(kObjectID_PlugIn, inSize, outSize, out);
    case kAudioObjectPropertyName:
        return PutString(mic ? kMicName : kFeedName, inSize, outSize, out);
    case kAudioObjectPropertyManufacturer:
        return PutString(kManufacturer, inSize, outSize, out);
    case kAudioObjectPropertyOwnedObjects: {
        AudioObjectID ids[2];
        UInt32 n = OwnedObjects(dev, a->mScope, qSize, qData, ids);
        return PutIDs(ids, n, inSize, outSize, out);
    }
    case kAudioDevicePropertyStreams:
        if (!ScopeHasStream(dev, a->mScope)) {
            *outSize = 0;
            return 0;
        }
        {
            AudioObjectID s = StreamOf(dev);
            return PutIDs(&s, 1, inSize, outSize, out);
        }
    case kAudioObjectPropertyControlList:
        *outSize = 0;
        return 0;
    case kAudioDevicePropertyDeviceUID:
        return PutString(mic ? kMicUID : kFeedUID, inSize, outSize, out);
    case kAudioDevicePropertyModelUID:
        return PutString(kModelUID, inSize, outSize, out);
    case kAudioDevicePropertyTransportType:
        return PutU32(kAudioDeviceTransportTypeVirtual, inSize, outSize, out);
    case kAudioDevicePropertyRelatedDevices:
        return PutIDs(&dev, 1, inSize, outSize, out);
    case kAudioDevicePropertyClockDomain:
        return PutU32(kClockDomain, inSize, outSize, out);
    case kAudioDevicePropertyDeviceIsAlive:
        return PutU32(1, inSize, outSize, out);
    case kAudioDevicePropertyDeviceIsRunning: {
        os_unfair_lock_lock(&gStateLock);
        UInt32 running = (mic ? gMicIOCount : gFeedIOCount) > 0;
        os_unfair_lock_unlock(&gStateLock);
        return PutU32(running, inSize, outSize, out);
    }
    case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        // Recorders may pick the microphone as their default input; the feed is never a default.
        return PutU32(mic && a->mScope != kAudioObjectPropertyScopeOutput, inSize, outSize, out);
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        return PutU32(0, inSize, outSize, out);
    case kAudioDevicePropertyLatency:
    case kAudioDevicePropertySafetyOffset:
        return PutU32(0, inSize, outSize, out);
    case kAudioDevicePropertyNominalSampleRate:
        if (inSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        *(Float64 *)out = kSampleRate;
        *outSize = sizeof(Float64);
        return 0;
    case kAudioDevicePropertyAvailableNominalSampleRates: {
        UInt32 n = inSize / sizeof(AudioValueRange);
        if (n >= 1) {
            ((AudioValueRange *)out)[0].mMinimum = kSampleRate;
            ((AudioValueRange *)out)[0].mMaximum = kSampleRate;
        }
        *outSize = (n >= 1 ? 1 : 0) * sizeof(AudioValueRange);
        return 0;
    }
    case kAudioDevicePropertyIsHidden:
        return PutU32(mic ? 0 : 1, inSize, outSize, out);
    case kAudioDevicePropertyZeroTimeStampPeriod:
        return PutU32(kZeroTimeStampPeriod, inSize, outSize, out);
    case kAudioDevicePropertyClockIsStable:
        return PutU32(1, inSize, outSize, out);
    case kAudioDevicePropertyPreferredChannelsForStereo:
        if (inSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        ((UInt32 *)out)[0] = 1;
        ((UInt32 *)out)[1] = 1;
        *outSize = 2 * sizeof(UInt32);
        return 0;
    case kAudioDevicePropertyPreferredChannelLayout: {
        UInt32 size = (UInt32)(offsetof(AudioChannelLayout, mChannelDescriptions) +
                               kChannels * sizeof(AudioChannelDescription));
        if (inSize < size) return kAudioHardwareBadPropertySizeError;
        AudioChannelLayout *layout = (AudioChannelLayout *)out;
        memset(layout, 0, size);
        layout->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
        layout->mNumberChannelDescriptions = kChannels;
        layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Mono;
        *outSize = size;
        return 0;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus GetStreamData(AudioObjectID stream, const AudioObjectPropertyAddress *a, UInt32 inSize,
                              UInt32 *outSize, void *out) {
    Boolean mic = stream == kObjectID_MicStream;
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
        return PutU32(kAudioObjectClassID, inSize, outSize, out);
    case kAudioObjectPropertyClass:
        return PutU32(kAudioStreamClassID, inSize, outSize, out);
    case kAudioObjectPropertyOwner:
        return PutID(DeviceOf(stream), inSize, outSize, out);
    case kAudioObjectPropertyOwnedObjects:
        *outSize = 0;
        return 0;
    case kAudioStreamPropertyIsActive: {
        os_unfair_lock_lock(&gStateLock);
        UInt32 active = mic ? gMicStreamActive : gFeedStreamActive;
        os_unfair_lock_unlock(&gStateLock);
        return PutU32(active, inSize, outSize, out);
    }
    case kAudioStreamPropertyDirection:
        return PutU32(mic ? 1 : 0, inSize, outSize, out); // 1 = input
    case kAudioStreamPropertyTerminalType:
        return PutU32(mic ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine, inSize, outSize,
                      out);
    case kAudioStreamPropertyStartingChannel:
        return PutU32(1, inSize, outSize, out);
    case kAudioStreamPropertyLatency:
        return PutU32(0, inSize, outSize, out);
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
        if (inSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        *(AudioStreamBasicDescription *)out = StreamFormat();
        *outSize = sizeof(AudioStreamBasicDescription);
        return 0;
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats: {
        UInt32 n = inSize / sizeof(AudioStreamRangedDescription);
        if (n >= 1) {
            AudioStreamRangedDescription *r = (AudioStreamRangedDescription *)out;
            r[0].mFormat = StreamFormat();
            r[0].mSampleRateRange.mMinimum = kSampleRate;
            r[0].mSampleRateRange.mMaximum = kSampleRate;
        }
        *outSize = (n >= 1 ? 1 : 0) * sizeof(AudioStreamRangedDescription);
        return 0;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus GetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid,
                                const AudioObjectPropertyAddress *a, UInt32 qSize, const void *qData, UInt32 inSize,
                                UInt32 *outSize, void *out) {
    if (d != gDriverRef || a == NULL || outSize == NULL || out == NULL) return kAudioHardwareIllegalOperationError;
    OSStatus st = kAudioHardwareUnknownPropertyError;
    if (!HasProperty(d, obj, pid, a)) {
        // Not an error by itself, but the HAL gives up on a device when an essential one is missing.
    } else if (obj == kObjectID_PlugIn) st = GetPlugInData(a, qSize, qData, inSize, outSize, out);
    else if (IsDevice(obj)) st = GetDeviceData(obj, a, qSize, qData, inSize, outSize, out);
    else if (IsStream(obj)) st = GetStreamData(obj, a, inSize, outSize, out);
    if (st != 0 && gLog != NULL) {
        os_log_error(gLog, "GetPropertyData object %u selector %{public}.4s scope %{public}.4s failed: %d", obj,
                     (const char *)&a->mSelector, (const char *)&a->mScope, (int)st);
    }
    return st;
}

// MARK: - SetPropertyData

static Boolean IsOurFormat(const AudioStreamBasicDescription *f) {
    return f->mFormatID == kAudioFormatLinearPCM && f->mSampleRate == kSampleRate &&
           f->mChannelsPerFrame == kChannels && f->mBitsPerChannel == 32 &&
           (f->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
}

static OSStatus SetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID obj, pid_t pid,
                                const AudioObjectPropertyAddress *a, UInt32 qSize, const void *qData, UInt32 inSize,
                                const void *in) {
    (void)qSize; (void)qData;
    if (d != gDriverRef || a == NULL || in == NULL) return kAudioHardwareIllegalOperationError;
    if (!HasProperty(d, obj, pid, a)) return kAudioHardwareUnknownPropertyError;
    if (IsDevice(obj) && a->mSelector == kAudioDevicePropertyNominalSampleRate) {
        if (inSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return *(const Float64 *)in == kSampleRate ? 0 : kAudioHardwareIllegalOperationError;
    }
    if (IsStream(obj)) {
        switch (a->mSelector) {
        case kAudioStreamPropertyIsActive: {
            if (inSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            Boolean on = *(const UInt32 *)in != 0;
            Boolean changed;
            os_unfair_lock_lock(&gStateLock);
            Boolean *flag = obj == kObjectID_MicStream ? &gMicStreamActive : &gFeedStreamActive;
            changed = *flag != on;
            *flag = on;
            os_unfair_lock_unlock(&gStateLock);
            if (changed && gHost != NULL) {
                AudioObjectPropertyAddress c = {kAudioStreamPropertyIsActive, kAudioObjectPropertyScopeGlobal,
                                                kAudioObjectPropertyElementMain};
                gHost->PropertiesChanged(gHost, obj, 1, &c);
            }
            return 0;
        }
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            if (inSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
            return IsOurFormat((const AudioStreamBasicDescription *)in) ? 0 : kAudioDeviceUnsupportedFormatError;
        }
    }
    return kAudioHardwareUnsupportedOperationError;
}

// MARK: - IO

static OSStatus StartIO(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client) {
    (void)client;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    if (!IsDevice(dev)) return kAudioHardwareBadObjectError;
    Boolean first;
    os_unfair_lock_lock(&gStateLock);
    UInt32 *count = dev == kObjectID_Mic ? &gMicIOCount : &gFeedIOCount;
    first = *count == 0;
    *count += 1;
    os_unfair_lock_unlock(&gStateLock);
    if (first) NotifyRunning(dev);
    return 0;
}

static OSStatus StopIO(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client) {
    (void)client;
    if (d != gDriverRef) return kAudioHardwareBadObjectError;
    if (!IsDevice(dev)) return kAudioHardwareBadObjectError;
    Boolean last;
    os_unfair_lock_lock(&gStateLock);
    UInt32 *count = dev == kObjectID_Mic ? &gMicIOCount : &gFeedIOCount;
    if (*count > 0) *count -= 1;
    last = *count == 0;
    os_unfair_lock_unlock(&gStateLock);
    if (last) NotifyRunning(dev);
    return 0;
}

// One clock for both devices: zero time stamps every kZeroTimeStampPeriod frames from a shared anchor.
static OSStatus GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, Float64 *outSample,
                                 UInt64 *outHost, UInt64 *outSeed) {
    (void)client;
    if (d != gDriverRef || !IsDevice(dev)) return kAudioHardwareBadObjectError;
    Float64 ticksPerPeriod = gTicksPerFrame * kZeroTimeStampPeriod;
    UInt64 now = mach_absolute_time();
    UInt64 n = now > gAnchorHostTime ? (UInt64)((Float64)(now - gAnchorHostTime) / ticksPerPeriod) : 0;
    *outSample = (Float64)(n * kZeroTimeStampPeriod);
    *outHost = gAnchorHostTime + (UInt64)((Float64)n * ticksPerPeriod);
    *outSeed = 1;
    return 0;
}

static OSStatus WillDoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op,
                                  Boolean *outWill, Boolean *outInPlace) {
    (void)client;
    if (d != gDriverRef || !IsDevice(dev)) return kAudioHardwareBadObjectError;
    Boolean will = (dev == kObjectID_Mic && op == kAudioServerPlugInIOOperationReadInput) ||
                   (dev == kObjectID_Feed && op == kAudioServerPlugInIOOperationWriteMix);
    if (outWill) *outWill = will;
    if (outInPlace) *outInPlace = true;
    return 0;
}

static OSStatus BeginIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op,
                                 UInt32 frames, const AudioServerPlugInIOCycleInfo *info) {
    (void)client; (void)op; (void)frames; (void)info;
    if (d != gDriverRef || !IsDevice(dev)) return kAudioHardwareBadObjectError;
    return 0;
}

static OSStatus DoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, AudioObjectID stream, UInt32 client,
                              UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *info, void *mainBuf,
                              void *secondaryBuf) {
    (void)client; (void)secondaryBuf;
    if (d != gDriverRef || !IsDevice(dev) || !IsStream(stream)) return kAudioHardwareBadObjectError;
    if (mainBuf == NULL || info == NULL) return 0;
    if (dev == kObjectID_Feed && op == kAudioServerPlugInIOOperationWriteMix) {
        RingWrite((SInt64)info->mOutputTime.mSampleTime, frames, (const Float32 *)mainBuf);
    } else if (dev == kObjectID_Mic && op == kAudioServerPlugInIOOperationReadInput) {
        RingRead((SInt64)info->mInputTime.mSampleTime, frames, (Float32 *)mainBuf);
    }
    return 0;
}

static OSStatus EndIOOperation(AudioServerPlugInDriverRef d, AudioObjectID dev, UInt32 client, UInt32 op,
                               UInt32 frames, const AudioServerPlugInIOCycleInfo *info) {
    (void)client; (void)op; (void)frames; (void)info;
    if (d != gDriverRef || !IsDevice(dev)) return kAudioHardwareBadObjectError;
    return 0;
}
