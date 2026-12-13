#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOBSD.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <libkern/OSByteOrder.h>
#include <stdbool.h>
#include <string.h>

struct sd_nvme_drive {
    char bsd[64];
    char model[256];
    uint16_t kelvin;
    uint8_t critical_warning;
};

static bool copy_string(CFTypeRef value, char *buffer, size_t capacity) {
    return value && CFGetTypeID(value) == CFStringGetTypeID() &&
           CFStringGetCString(value, buffer, (CFIndex)capacity, kCFStringEncodingUTF8);
}

static bool read_log(io_service_t device, struct sd_nvme_drive *out) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(device, kIONVMeSMARTUserClientTypeID,
            kIOCFPlugInInterfaceID, &plugin, &score) != KERN_SUCCESS || !plugin) return false;
    IONVMeSMARTInterface **smart = NULL;
    HRESULT result = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
                                               (void **)&smart);
    bool ok = false;
    if (result == S_OK && smart) {
        NVMeSMARTData log = {0};
        if ((*smart)->SMARTReadData(smart, &log) == KERN_SUCCESS) {
            // Some unsupported devices return an empty or erased log.
            const unsigned char *bytes = (const unsigned char *)&log;
            size_t i = 0;
            while (i < sizeof(log) && bytes[i] == bytes[0]) ++i;
            if (i < sizeof(log)) {
                out->kelvin = OSSwapLittleToHostInt16(log.TEMPERATURE);
                out->critical_warning = log.CRITICAL_WARNING;
                ok = true;
            }
        }
        (*smart)->Release(smart);
    }
    IODestroyPlugInInterface(plugin);
    return ok;
}

enum media_result { fallback = -1, synthetic = 0, observed = 1 };

static bool read_device(io_service_t media, io_service_t device, struct sd_nvme_drive *out) {
    CFTypeRef capable = IORegistryEntryCreateCFProperty(device, CFSTR(kIOPropertyNVMeSMARTCapableKey), NULL, 0);
    if (!capable) return false;
    bool supported = CFEqual(capable, kCFBooleanTrue);
    CFRelease(capable);
    if (!supported) return false;

    CFTypeRef id = IORegistryEntryCreateCFProperty(media, CFSTR(kIOBSDNameKey), NULL, 0);
    CFTypeRef attrs = IORegistryEntryCreateCFProperty(device, CFSTR(kIOPropertyDeviceCharacteristicsKey), NULL, 0);
    CFTypeRef model = attrs && CFGetTypeID(attrs) == CFDictionaryGetTypeID()
        ? CFDictionaryGetValue(attrs, CFSTR(kIOPropertyProductNameKey)) : NULL;
    bool identified = copy_string(id, out->bsd, sizeof(out->bsd)) &&
                      copy_string(model, out->model, sizeof(out->model));
    if (attrs) CFRelease(attrs);
    if (id) CFRelease(id);
    return identified && read_log(device, out);
}

// Disk images can be served by either the DiskImages controller or the
// in-kernel HDI stack. Leave unfamiliar or incomplete stacks to diskutil.
static bool is_disk_image(io_service_t device) {
    if (IOObjectConformsTo(device, "AppleDiskImageDevice")) return true;
    if (!IOObjectConformsTo(device, "IODiskImageBlockStorageDeviceInKernel")) return false;
    io_service_t parent = 0;
    if (IORegistryEntryGetParentEntry(device, kIOServicePlane, &parent) != KERN_SUCCESS)
        return false;
    bool image = IOObjectConformsTo(parent, "IOHDIXHDDriveInKernel");
    IOObjectRelease(parent);
    return image;
}

static enum media_result inspect_media(io_service_t media, struct sd_nvme_drive *out) {
    io_service_t driver = 0, device = 0;
    if (IORegistryEntryGetParentEntry(media, kIOServicePlane, &driver) != KERN_SUCCESS)
        return fallback;
    enum media_result result = fallback;
    if (IOObjectConformsTo(media, "AppleAPFSMedia") &&
        IOObjectConformsTo(driver, "AppleAPFSContainerScheme")) {
        result = synthetic;
    } else if (IOObjectConformsTo(driver, "IOBlockStorageDriver") &&
               IORegistryEntryGetParentEntry(driver, kIOServicePlane, &device) == KERN_SUCCESS) {
        if (is_disk_image(device)) {
            result = synthetic;
        } else if (read_device(media, device, out)) {
            result = observed;
        }
        IOObjectRelease(device);
    }
    IOObjectRelease(driver);
    return result;
}

// Accept a native inventory only when every whole media object can be accounted
// for. Unrecognized storage stacks, permission failures and concurrent removal
// use the existing diskutil physical inventory.
int sd_macos_nvme_inventory(struct sd_nvme_drive *rows, size_t capacity) {
    CFMutableDictionaryRef match = IOServiceMatching(kIOMediaClass);
    if (!match) return -1;
    const void *key = CFSTR(kIOMediaWholeKey), *value = kCFBooleanTrue;
    CFDictionaryRef filter = CFDictionaryCreate(NULL, &key, &value, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!filter) { CFRelease(match); return -1; }
    CFDictionarySetValue(match, CFSTR(kIOPropertyMatchKey), filter);
    CFRelease(filter);
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(MACH_PORT_NULL, match, &it) != KERN_SUCCESS) return -1;
    int count = 0;
    io_service_t media;
    while ((media = IOIteratorNext(it))) {
        struct sd_nvme_drive row = {0};
        enum media_result result = inspect_media(media, &row);
        IOObjectRelease(media);
        if (result == fallback || (result == observed && (size_t)count >= capacity)) {
            count = -1;
            break;
        }
        if (result == observed) rows[count++] = row;
    }
    if (!IOIteratorIsValid(it)) count = -1;
    IOObjectRelease(it);
    return count;
}

// Mixed inventories can still report a native reading for each supported disk.
bool sd_macos_nvme_named_disk(const char *name, struct sd_nvme_drive *out) {
    CFMutableDictionaryRef match = IOBSDNameMatching(MACH_PORT_NULL, 0, name);
    if (!match) return false;
    io_service_t media = IOServiceGetMatchingService(MACH_PORT_NULL, match);
    if (!media) return false;
    CFTypeRef whole = IORegistryEntryCreateCFProperty(media, CFSTR(kIOMediaWholeKey), NULL, 0);
    bool ok = whole && CFEqual(whole, kCFBooleanTrue) && inspect_media(media, out) == observed &&
              strcmp(out->bsd, name) == 0;
    if (whole) CFRelease(whole);
    IOObjectRelease(media);
    return ok;
}
