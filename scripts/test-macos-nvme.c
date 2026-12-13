// Exercise the actual disk image classifier without mounting a volume in CI.
#include <IOKit/IOKitLib.h>
#include <assert.h>
#include <stdbool.h>
#include <string.h>

enum { device_id = 101, parent_id = 102 };
static const char *device_class;
static const char *parent_class;
static int lookups, releases;

static bool conforms(io_object_t object, const char *name) {
    assert(object == device_id || object == parent_id);
    return strcmp(object == device_id ? device_class : parent_class, name) == 0;
}

static kern_return_t mock_parent(io_service_t device, const char *plane, io_service_t *out) {
    assert(device == device_id && !strcmp(plane, kIOServicePlane));
    ++lookups;
    if (!parent_class) return KERN_FAILURE;
    *out = parent_id;
    return KERN_SUCCESS;
}

static kern_return_t release_object(io_object_t object) {
    assert(object == parent_id);
    ++releases;
    return KERN_SUCCESS;
}

#define IOObjectConformsTo conforms
#define IORegistryEntryGetParentEntry mock_parent
#define IOObjectRelease release_object
#include "../src/collectors/macos_nvme.c"

static void check(const char *device, const char *controller, bool expected, int reads) {
    device_class = device;
    parent_class = controller;
    lookups = releases = 0;
    assert(is_disk_image(device_id) == expected);
    assert(lookups == reads);
    assert(releases == (controller ? reads : 0));
}

int main(void) {
    const char *image = "IODiskImageBlockStorageDeviceInKernel";
    const char *hdi = "IOHDIXHDDriveInKernel";
    check("AppleDiskImageDevice", NULL, true, 0);
    check(image, hdi, true, 1);
    check(image, NULL, false, 1);
    check(image, "OtherController", false, 1);
    check("IOEmbeddedNVMeBlockDevice", hdi, false, 0);
    check("UnknownDevice", hdi, false, 0);
    return 0;
}
