#include <CoreAudio/AudioHardware.h>
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

enum {
    kCableCapacity = 48000,
    kCablePeriod = 512,
    kCableChannels = 2,
    kCableRate = 48000,
    kCableMax = 8
};

typedef struct Cable {
    AudioObjectID device;
    AudioObjectID output;
    AudioObjectID input;
    CFStringRef name;
    CFStringRef uid;
    Float32 *ring;
    _Atomic UInt64 published;
    UInt32 running;
} Cable;

static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePointer = &gInterface;
static AudioServerPlugInHostRef gHost = NULL;
static UInt32 gRetain = 1;
static UInt64 gAnchorHost = 0;
static bool gAnchored = false;

static int gCableCount = 0;
static Float32 gRings[kCableMax][kCableCapacity * kCableChannels];
static Cable gCables[kCableMax];

static Float64 HostTicksPerFrame(void) {
    static Float64 ticks = 0;
    if (ticks == 0) {
        struct mach_timebase_info info;
        mach_timebase_info(&info);
        double ticksPerSecond = 1e9 * ((double)info.denom / (double)info.numer);
        ticks = ticksPerSecond / (double)kCableRate;
    }
    return ticks;
}

static AudioObjectID CableDeviceID(int index) {
    return (AudioObjectID)(10 + index * 3);
}

static int LoadCableCount(void) {
    int count = 2;
    CFBundleRef bundle = CFBundleGetBundleWithIdentifier(CFSTR("local.fader.cable"));
    if (bundle == NULL) { bundle = CFBundleGetMainBundle(); }
    if (bundle != NULL) {
        CFTypeRef value = CFBundleGetValueForInfoDictionaryKey(bundle, CFSTR("FaderCableCount"));
        if (value != NULL && CFGetTypeID(value) == CFNumberGetTypeID()) {
            int parsed = count;
            if (CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &parsed)) { count = parsed; }
        }
    }
    if (count < 0) { count = 0; }
    if (count > kCableMax) { count = kCableMax; }
    return count;
}

static void DefaultCableName(int index, char *name, size_t size) {
    if (index == 0) { snprintf(name, size, "Stream"); }
    else if (index == 1) { snprintf(name, size, "Zweiton"); }
    else { snprintf(name, size, "Kabel %d", index + 1); }
}

static void ReadCableName(int index, char *name, size_t size) {
    DefaultCableName(index, name, size);
    CFBundleRef bundle = CFBundleGetBundleWithIdentifier(CFSTR("local.fader.cable"));
    if (bundle == NULL) { bundle = CFBundleGetMainBundle(); }
    if (bundle == NULL) { return; }
    CFTypeRef value = CFBundleGetValueForInfoDictionaryKey(bundle, CFSTR("FaderCableNames"));
    if (value == NULL || CFGetTypeID(value) != CFArrayGetTypeID()) { return; }
    CFArrayRef names = (CFArrayRef)value;
    if (index < 0 || index >= CFArrayGetCount(names)) { return; }
    CFTypeRef item = CFArrayGetValueAtIndex(names, index);
    if (item == NULL || CFGetTypeID(item) != CFStringGetTypeID()) { return; }
    char custom[64];
    if (!CFStringGetCString((CFStringRef)item, custom, sizeof(custom), kCFStringEncodingUTF8)) { return; }
    if (custom[0] == '\0') { return; }
    snprintf(name, size, "%s", custom);
}

static void ConfigureCables(void) {
    gCableCount = LoadCableCount();
    for (int index = 0; index < gCableCount; index++) {
        char name[64];
        char uid[64];
        ReadCableName(index, name, sizeof(name));
        if (index == 0) {
            snprintf(uid, sizeof(uid), "cable.fader.stream");
        } else if (index == 1) {
            snprintf(uid, sizeof(uid), "cable.fader.zweiton");
        } else {
            snprintf(uid, sizeof(uid), "cable.fader.%d", index + 1);
        }
        gCables[index].device = CableDeviceID(index);
        gCables[index].output = CableDeviceID(index) + 1;
        gCables[index].input = CableDeviceID(index) + 2;
        gCables[index].name = CFStringCreateWithCString(kCFAllocatorDefault, name, kCFStringEncodingUTF8);
        gCables[index].uid = CFStringCreateWithCString(kCFAllocatorDefault, uid, kCFStringEncodingUTF8);
        gCables[index].ring = gRings[index];
        atomic_store(&gCables[index].published, 0);
        gCables[index].running = 0;
    }
}

static Cable *CableForDevice(AudioObjectID objectID) {
    for (int index = 0; index < gCableCount; index++) {
        if (gCables[index].device == objectID || gCables[index].output == objectID || gCables[index].input == objectID) {
            return &gCables[index];
        }
    }
    return NULL;
}

static void AnchorClock(void) {
    if (gAnchored) { return; }
    gAnchorHost = mach_absolute_time();
    gAnchored = true;
}

static bool WriteUInt32(UInt32 value, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(UInt32) || outData == NULL) { return false; }
    *((UInt32 *)outData) = value;
    *outSize = sizeof(UInt32);
    return true;
}

static bool WriteUInt32Pair(UInt32 first, UInt32 second, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(UInt32) * 2 || outData == NULL) { return false; }
    UInt32 *values = outData;
    values[0] = first;
    values[1] = second;
    *outSize = sizeof(UInt32) * 2;
    return true;
}

static bool WriteFloat64(Float64 value, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(Float64) || outData == NULL) { return false; }
    *((Float64 *)outData) = value;
    *outSize = sizeof(Float64);
    return true;
}

static bool WriteString(CFStringRef value, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (inSize < sizeof(CFStringRef) || outData == NULL) { return false; }
    *((CFStringRef *)outData) = value;
    CFRetain(value);
    *outSize = sizeof(CFStringRef);
    return true;
}

static bool WriteObjectList(const AudioObjectID *items, UInt32 count, UInt32 inSize, UInt32 *outSize, void *outData) {
    UInt32 bytes = count * (UInt32)sizeof(AudioObjectID);
    if (count == 0) { *outSize = 0; return true; }
    if (inSize < bytes || outData == NULL) { return false; }
    memcpy(outData, items, bytes);
    *outSize = bytes;
    return true;
}

static AudioStreamBasicDescription CableFormat(void) {
    AudioStreamBasicDescription format = {0};
    format.mSampleRate = kCableRate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    format.mBytesPerPacket = kCableChannels * (UInt32)sizeof(Float32);
    format.mFramesPerPacket = 1;
    format.mBytesPerFrame = kCableChannels * (UInt32)sizeof(Float32);
    format.mChannelsPerFrame = kCableChannels;
    format.mBitsPerChannel = 32;
    return format;
}

static void WriteFormat(UInt32 inSize, UInt32 *outSize, void *outData) {
    AudioStreamBasicDescription format = CableFormat();
    memcpy(outData, &format, sizeof(format));
    *outSize = sizeof(format);
}

static UInt32 StreamConfigurationBytes(void) {
    return (UInt32)offsetof(AudioBufferList, mBuffers) + (UInt32)sizeof(AudioBuffer);
}

static void WriteStreamConfiguration(UInt32 inSize, UInt32 *outSize, void *outData) {
    (void)inSize;
    AudioBufferList *list = outData;
    list->mNumberBuffers = 1;
    list->mBuffers[0].mNumberChannels = kCableChannels;
    list->mBuffers[0].mDataByteSize = 0;
    list->mBuffers[0].mData = NULL;
    *outSize = StreamConfigurationBytes();
}

static HRESULT FaderQueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(kCFAllocatorDefault, inUUID);
    CFUUIDRef unknown = CFUUIDGetConstantUUIDWithBytes(NULL, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46);
    bool match = requested != NULL && (CFEqual(requested, unknown) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID));
    if (requested != NULL) { CFRelease(requested); }
    if (!match || outInterface == NULL) { return E_NOINTERFACE; }
    *outInterface = inDriver;
    gRetain += 1;
    return S_OK;
}

static ULONG FaderAddRef(void *inDriver) {
    (void)inDriver;
    gRetain += 1;
    return gRetain;
}

static ULONG FaderRelease(void *inDriver) {
    (void)inDriver;
    if (gRetain > 1) { gRetain -= 1; }
    return gRetain;
}

static OSStatus FaderInitialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    (void)inDriver;
    gHost = inHost;
    ConfigureCables();
    return noErr;
}

static OSStatus FaderCreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo *inClientInfo, AudioObjectID *outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus FaderDestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus FaderAddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return noErr;
}

static OSStatus FaderRemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return noErr;
}

static OSStatus FaderPerformConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return noErr;
}

static OSStatus FaderAbortConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return noErr;
}

static Boolean FaderHasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress) {
    (void)inDriver; (void)inClientProcessID;
    AudioObjectPropertySelector selector = inAddress->mSelector;
    if (inObjectID == kAudioObjectPlugInObject) {
        switch (selector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioPlugInPropertyBoxList:
            case kAudioPlugInPropertyClockDeviceList:
            case kAudioPlugInPropertyBundleID:
                return true;
            default:
                return false;
        }
    }
    Cable *cable = CableForDevice(inObjectID);
    if (cable == NULL) { return false; }
    if (inObjectID == cable->device) {
        switch (selector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyModelName:
            case kAudioObjectPropertySerialNumber:
            case kAudioObjectPropertyFirmwareVersion:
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
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertyStreams:
            case kAudioObjectPropertyControlList:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyNominalSampleRate:
            case kAudioDevicePropertyAvailableNominalSampleRates:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyPreferredChannelsForStereo:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyStreamConfiguration:
            case kAudioDevicePropertyBufferFrameSize:
            case kAudioDevicePropertyBufferFrameSizeRange:
                return true;
            default:
                return false;
        }
    }
    switch (selector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
        case kAudioStreamPropertyIsActive:
            return true;
        default:
            return false;
    }
}

static OSStatus FaderIsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, Boolean *outIsSettable) {
    (void)inDriver; (void)inObjectID; (void)inClientProcessID; (void)inAddress;
    if (outIsSettable != NULL) { *outIsSettable = false; }
    return noErr;
}

static OSStatus FaderGetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 *outDataSize) {
    (void)inQualifierDataSize; (void)inQualifierData;
    if (!FaderHasProperty(inDriver, inObjectID, inClientProcessID, inAddress)) {
        return kAudioHardwareUnknownPropertyError;
    }
    AudioObjectPropertySelector selector = inAddress->mSelector;
    if (inObjectID == kAudioObjectPlugInObject) {
        switch (selector) {
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
                *outDataSize = (UInt32)gCableCount * (UInt32)sizeof(AudioObjectID);
                return noErr;
            case kAudioPlugInPropertyBoxList:
            case kAudioPlugInPropertyClockDeviceList:
                *outDataSize = 0;
                return noErr;
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
                *outDataSize = sizeof(UInt32);
                return noErr;
            default:
                *outDataSize = sizeof(CFStringRef);
                return noErr;
        }
    }
    Cable *cable = CableForDevice(inObjectID);
    if (cable == NULL) { return kAudioHardwareBadObjectError; }
    if (inObjectID != cable->device) {
        switch (selector) {
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                *outDataSize = sizeof(AudioStreamBasicDescription);
                return noErr;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                *outDataSize = sizeof(AudioStreamRangedDescription);
                return noErr;
            case kAudioObjectPropertyName:
                *outDataSize = sizeof(CFStringRef);
                return noErr;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return noErr;
            default:
                *outDataSize = sizeof(UInt32);
                return noErr;
        }
    }
    switch (selector) {
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyModelName:
        case kAudioObjectPropertySerialNumber:
        case kAudioObjectPropertyFirmwareVersion:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            *outDataSize = sizeof(CFStringRef);
            return noErr;
        case kAudioDevicePropertyNominalSampleRate:
            *outDataSize = sizeof(Float64);
            return noErr;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            *outDataSize = sizeof(UInt32) * 2;
            return noErr;
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyBufferFrameSizeRange:
            *outDataSize = sizeof(AudioValueRange);
            return noErr;
        case kAudioDevicePropertyStreamConfiguration:
            *outDataSize = StreamConfigurationBytes();
            return noErr;
        case kAudioObjectPropertyControlList:
            *outDataSize = 0;
            return noErr;
        case kAudioDevicePropertyRelatedDevices:
            *outDataSize = sizeof(AudioObjectID);
            return noErr;
        case kAudioDevicePropertyStreams:
        case kAudioObjectPropertyOwnedObjects: {
            bool both = inAddress->mScope == kAudioObjectPropertyScopeGlobal;
            *outDataSize = (both ? 2 : 1) * (UInt32)sizeof(AudioObjectID);
            return noErr;
        }
        default:
            *outDataSize = sizeof(UInt32);
            return noErr;
    }
}

static OSStatus FaderGetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    (void)inClientProcessID;
    if (!FaderHasProperty(inDriver, inObjectID, inClientProcessID, inAddress)) {
        return kAudioHardwareUnknownPropertyError;
    }
    AudioObjectPropertySelector selector = inAddress->mSelector;
    if (inObjectID == kAudioObjectPlugInObject) {
        switch (selector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
                return WriteUInt32(kAudioPlugInClassID, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyOwner:
                return WriteUInt32(kAudioObjectSystemObject, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
                return WriteString(CFSTR("Fader"), inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioPlugInPropertyBundleID:
                return WriteString(CFSTR("local.fader.cable"), inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList: {
                AudioObjectID devices[kCableMax];
                for (int index = 0; index < gCableCount; index++) { devices[index] = gCables[index].device; }
                return WriteObjectList(devices, (UInt32)gCableCount, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            }
            case kAudioPlugInPropertyBoxList:
            case kAudioPlugInPropertyClockDeviceList:
                *outDataSize = 0;
                return noErr;
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                AudioObjectID found = kAudioObjectUnknown;
                if (inQualifierDataSize >= sizeof(CFStringRef) && inQualifierData != NULL) {
                    CFStringRef uid = *(CFStringRef *)inQualifierData;
                    for (int index = 0; index < gCableCount; index++) {
                        if (uid != NULL && CFEqual(uid, gCables[index].uid)) { found = gCables[index].device; }
                    }
                }
                return WriteUInt32(found, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            }
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    Cable *cable = CableForDevice(inObjectID);
    if (cable == NULL) { return kAudioHardwareBadObjectError; }
    bool isInput = inObjectID == cable->input;
    bool isDevice = inObjectID == cable->device;

    if (!isDevice) {
        switch (selector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
                return WriteUInt32(kAudioStreamClassID, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyOwner:
                return WriteUInt32(cable->device, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyName:
                return WriteString(isInput ? CFSTR("Eingang") : CFSTR("Ausgang"), inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return noErr;
            case kAudioStreamPropertyDirection:
                return WriteUInt32(isInput ? 1 : 0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioStreamPropertyTerminalType:
                return WriteUInt32(isInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioStreamPropertyStartingChannel:
                return WriteUInt32(1, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioStreamPropertyLatency:
                return WriteUInt32(0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioStreamPropertyIsActive:
                return WriteUInt32(cable->running > 0 ? 1 : 0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                if (inDataSize < sizeof(AudioStreamBasicDescription)) { return kAudioHardwareBadPropertySizeError; }
                WriteFormat(inDataSize, outDataSize, outData);
                return noErr;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: {
                if (inDataSize < sizeof(AudioStreamRangedDescription)) { return kAudioHardwareBadPropertySizeError; }
                AudioStreamRangedDescription range = {0};
                range.mFormat = CableFormat();
                range.mSampleRateRange.mMinimum = kCableRate;
                range.mSampleRateRange.mMaximum = kCableRate;
                memcpy(outData, &range, sizeof(range));
                *outDataSize = sizeof(range);
                return noErr;
            }
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    switch (selector) {
        case kAudioObjectPropertyBaseClass:
            return WriteUInt32(kAudioObjectClassID, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioObjectPropertyClass:
            return WriteUInt32(kAudioDeviceClassID, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioObjectPropertyOwner:
            return WriteUInt32(kAudioObjectPlugInObject, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioObjectPropertyName:
            return WriteString(cable->name, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyModelName:
            return WriteString(CFSTR("Fader"), inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioObjectPropertySerialNumber:
        case kAudioObjectPropertyFirmwareVersion:
            return WriteString(CFSTR("1"), inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            return WriteString(cable->uid, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyTransportType:
            return WriteUInt32(kAudioDeviceTransportTypeVirtual, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyRelatedDevices:
            return WriteObjectList(&cable->device, 1, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyLatency:
            return WriteUInt32(0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyDeviceIsAlive:
            return WriteUInt32(1, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyDeviceIsRunning:
            return WriteUInt32(cable->running > 0 ? 1 : 0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            return WriteUInt32(1, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            return WriteUInt32(inAddress->mScope == kAudioObjectPropertyScopeInput ? 0 : 1, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioDevicePropertyBufferFrameSize:
            return WriteUInt32(kCablePeriod, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyNominalSampleRate:
            return WriteFloat64(kCableRate, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyIsHidden:
            return WriteUInt32(0, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            return WriteUInt32Pair(1, 2, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        case kAudioDevicePropertyStreams:
        case kAudioObjectPropertyOwnedObjects: {
            AudioObjectID streams[2];
            UInt32 count = 0;
            if (inAddress->mScope != kAudioObjectPropertyScopeInput) { streams[count++] = cable->output; }
            if (inAddress->mScope != kAudioObjectPropertyScopeOutput) { streams[count++] = cable->input; }
            return WriteObjectList(streams, count, inDataSize, outDataSize, outData) ? noErr : kAudioHardwareBadPropertySizeError;
        }
        case kAudioObjectPropertyControlList:
            *outDataSize = 0;
            return noErr;
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyBufferFrameSizeRange: {
            if (inDataSize < sizeof(AudioValueRange)) { return kAudioHardwareBadPropertySizeError; }
            AudioValueRange range = { kCableRate, kCableRate };
            if (selector == kAudioDevicePropertyBufferFrameSizeRange) {
                range.mMinimum = kCablePeriod;
                range.mMaximum = kCablePeriod;
            }
            memcpy(outData, &range, sizeof(range));
            *outDataSize = sizeof(range);
            return noErr;
        }
        case kAudioDevicePropertyStreamConfiguration:
            if (inDataSize < StreamConfigurationBytes()) {
                return kAudioHardwareBadPropertySizeError;
            }
            WriteStreamConfiguration(inDataSize, outDataSize, outData);
            return noErr;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus FaderSetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize, const void *inQualifierData, UInt32 inDataSize, const void *inData) {
    (void)inDriver; (void)inObjectID; (void)inClientProcessID; (void)inAddress; (void)inQualifierDataSize; (void)inQualifierData; (void)inDataSize; (void)inData;
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus FaderStartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    Cable *cable = CableForDevice(inDeviceObjectID);
    if (cable == NULL) { return kAudioHardwareBadObjectError; }
    AnchorClock();
    cable->running += 1;
    return noErr;
}

static OSStatus FaderStopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    Cable *cable = CableForDevice(inDeviceObjectID);
    if (cable == NULL) { return kAudioHardwareBadObjectError; }
    if (cable->running > 0) { cable->running -= 1; }
    return noErr;
}

static OSStatus FaderGetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    AnchorClock();
    Float64 ticks = HostTicksPerFrame();
    Float64 frames = (Float64)(mach_absolute_time() - gAnchorHost) / ticks;
    if (frames < 0) { frames = 0; }
    UInt64 periods = (UInt64)frames / kCablePeriod;
    *outSampleTime = (Float64)(periods * kCablePeriod);
    *outHostTime = gAnchorHost + (UInt64)((double)(periods * kCablePeriod) * ticks);
    *outSeed = 1;
    return noErr;
}

static OSStatus FaderWillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean *outWillDo, Boolean *outWillDoInPlace) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    bool active = inOperationID == kAudioServerPlugInIOOperationReadInput || inOperationID == kAudioServerPlugInIOOperationWriteMix;
    if (outWillDo != NULL) { *outWillDo = active; }
    if (outWillDoInPlace != NULL) { *outWillDoInPlace = true; }
    return noErr;
}

static OSStatus FaderBeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return noErr;
}

static OSStatus FaderEndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return noErr;
}

static Float32 *ChannelSamples(AudioBufferList *buffer, UInt32 channel, UInt32 frame, bool *interleaved) {
    if (buffer == NULL || buffer->mNumberBuffers == 0 || buffer->mNumberBuffers > 8) { return NULL; }
    if (buffer->mNumberBuffers == 1 && buffer->mBuffers[0].mNumberChannels >= kCableChannels && buffer->mBuffers[0].mNumberChannels <= 8) {
        *interleaved = true;
        Float32 *samples = buffer->mBuffers[0].mData;
        if (samples == NULL) { return NULL; }
        return samples + frame * buffer->mBuffers[0].mNumberChannels + channel;
    }
    *interleaved = false;
    if (channel >= buffer->mNumberBuffers || buffer->mBuffers[channel].mData == NULL) { return NULL; }
    return ((Float32 *)buffer->mBuffers[channel].mData) + frame;
}

static void WriteSample(Cable *cable, UInt64 frameIndex, UInt32 channel, Float32 value) {
    UInt64 position = frameIndex % kCableCapacity;
    cable->ring[position * kCableChannels + channel] = value;
}

static Float32 ReadSample(Cable *cable, UInt64 frameIndex, UInt32 channel) {
    UInt64 position = frameIndex % kCableCapacity;
    return cable->ring[position * kCableChannels + channel];
}

static void Transfer(Cable *cable, UInt32 frames, Float64 sampleTime, AudioBufferList *buffer, bool writing) {
    if (frames == 0 || buffer == NULL || cable->ring == NULL) { return; }
    if (sampleTime < 0) { sampleTime = 0; }
    UInt64 start = (UInt64)sampleTime;
    if (writing) {
        for (UInt32 frame = 0; frame < frames; frame++) {
            for (UInt32 channel = 0; channel < kCableChannels; channel++) {
                bool interleaved = false;
                Float32 *sample = ChannelSamples(buffer, channel, frame, &interleaved);
                if (sample == NULL) { continue; }
                WriteSample(cable, start + frame, channel, *sample);
            }
        }
        UInt64 end = start + frames;
        UInt64 current = atomic_load_explicit(&cable->published, memory_order_relaxed);
        while (end > current && !atomic_compare_exchange_weak_explicit(&cable->published, &current, end, memory_order_release, memory_order_relaxed)) {}
        return;
    }

    UInt64 published = atomic_load_explicit(&cable->published, memory_order_acquire);
    UInt64 readStart = start;
    if (published > frames && readStart + frames > published) {
        readStart = published - frames;
    }
    for (UInt32 frame = 0; frame < frames; frame++) {
        bool available = published > 0 && readStart + frame < published;
        for (UInt32 channel = 0; channel < kCableChannels; channel++) {
            bool interleaved = false;
            Float32 *sample = ChannelSamples(buffer, channel, frame, &interleaved);
            if (sample == NULL) { continue; }
            *sample = available ? ReadSample(cable, readStart + frame, channel) : 0;
        }
    }
}

static OSStatus FaderDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo *inIOCycleInfo, void *ioMainBuffer, void *ioSecondaryBuffer) {
    (void)inDriver; (void)inStreamObjectID; (void)inClientID; (void)ioSecondaryBuffer;
    Cable *cable = CableForDevice(inDeviceObjectID);
    if (cable == NULL || inIOCycleInfo == NULL) { return kAudioHardwareBadObjectError; }
    AudioBufferList *buffer = ioMainBuffer;
    if (inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        Transfer(cable, inIOBufferFrameSize, inIOCycleInfo->mOutputTime.mSampleTime, buffer, true);
    } else if (inOperationID == kAudioServerPlugInIOOperationReadInput) {
        Transfer(cable, inIOBufferFrameSize, inIOCycleInfo->mInputTime.mSampleTime, buffer, false);
    }
    return noErr;
}

void *FaderCable_Create(CFAllocatorRef allocator, CFUUIDRef typeUUID) {
    (void)allocator;
    if (typeUUID == NULL || !CFEqual(typeUUID, kAudioServerPlugInTypeUUID)) { return NULL; }
    gInterface = (AudioServerPlugInDriverInterface) {
        ._reserved = NULL,
        .QueryInterface = FaderQueryInterface,
        .AddRef = FaderAddRef,
        .Release = FaderRelease,
        .Initialize = FaderInitialize,
        .CreateDevice = FaderCreateDevice,
        .DestroyDevice = FaderDestroyDevice,
        .AddDeviceClient = FaderAddDeviceClient,
        .RemoveDeviceClient = FaderRemoveDeviceClient,
        .PerformDeviceConfigurationChange = FaderPerformConfigurationChange,
        .AbortDeviceConfigurationChange = FaderAbortConfigurationChange,
        .HasProperty = FaderHasProperty,
        .IsPropertySettable = FaderIsPropertySettable,
        .GetPropertyDataSize = FaderGetPropertyDataSize,
        .GetPropertyData = FaderGetPropertyData,
        .SetPropertyData = FaderSetPropertyData,
        .StartIO = FaderStartIO,
        .StopIO = FaderStopIO,
        .GetZeroTimeStamp = FaderGetZeroTimeStamp,
        .WillDoIOOperation = FaderWillDoIOOperation,
        .BeginIOOperation = FaderBeginIOOperation,
        .DoIOOperation = FaderDoIOOperation,
        .EndIOOperation = FaderEndIOOperation
    };
    return &gInterfacePointer;
}
