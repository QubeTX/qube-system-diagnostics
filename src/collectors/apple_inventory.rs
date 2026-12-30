//! Native read-only CoreGraphics/IOKit inventory, run inside the bounded probe
//! process. Every Create/Copy reference is released before returning.
use super::{
    display::{DisplayData, DisplayInfo},
    system_info::SystemInfoData,
    thermals::BatteryInfo,
};
use crate::observation::Observation;
use std::{
    ffi::{c_void, CStr},
    ptr,
    sync::OnceLock,
};
type CfRef = *const c_void;
struct Owned(CfRef);
impl Owned {
    fn new(value: CfRef) -> Option<Self> {
        (!value.is_null()).then(|| Self(value))
    }
}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { CFRelease(self.0) }
    }
}

#[repr(C)]
struct Size {
    width: f64,
    height: f64,
}
// Each owned worker only loads the frameworks its topic actually uses. Retain
// system framework handles for the worker lifetime, including Objective-C classes.
struct Framework(*mut c_void);
// dlopen handles may be used from any thread; these are never closed or mutated.
unsafe impl Send for Framework {}
unsafe impl Sync for Framework {}
impl Framework {
    fn open(path: &CStr) -> Option<Self> {
        let handle = unsafe { libc::dlopen(path.as_ptr(), libc::RTLD_LOCAL | libc::RTLD_LAZY) };
        (!handle.is_null()).then_some(Self(handle))
    }
    // The caller supplies the exact ABI of the named public framework function.
    unsafe fn function<T: Copy>(&self, symbol: &CStr) -> Option<T> {
        let ptr = unsafe { libc::dlsym(self.0, symbol.as_ptr()) };
        if ptr.is_null() || std::mem::size_of::<T>() != std::mem::size_of_val(&ptr) {
            return None;
        }
        Some(unsafe { std::mem::transmute_copy(&ptr) })
    }
}
struct DisplayApi {
    list: unsafe extern "C" fn(u32, *mut u32, *mut u32) -> i32,
    size: unsafe extern "C" fn(u32) -> Size,
    builtin: unsafe extern "C" fn(u32) -> u32,
}
impl DisplayApi {
    fn get() -> Option<&'static Self> {
        static API: OnceLock<Option<DisplayApi>> = OnceLock::new();
        API.get_or_init(|| {
            let library =
                Framework::open(c"/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")?;
            unsafe {
                Some(Self {
                    list: library.function(c"CGGetActiveDisplayList")?,
                    size: library.function(c"CGDisplayScreenSize")?,
                    builtin: library.function(c"CGDisplayIsBuiltin")?,
                })
            }
        })
        .as_ref()
    }
}
#[link(name = "IOKit", kind = "framework")]
unsafe extern "C" {
    fn IORegistryEntryIDMatching(id: u64) -> CfRef;
    fn IOServiceGetMatchingService(port: u32, matching: CfRef) -> u32;
    fn IORegistryEntryCreateCFProperty(
        entry: u32,
        key: CfRef,
        allocator: CfRef,
        options: u32,
    ) -> CfRef;
    fn IOServiceMatching(name: *const i8) -> CfRef;
    fn IOServiceGetMatchingServices(port: u32, matching: CfRef, iterator: *mut u32) -> i32;
    fn IOIteratorNext(iterator: u32) -> u32;
    fn IOObjectRelease(object: u32) -> i32;
    fn IORegistryEntryGetName(entry: u32, name: *mut i8) -> i32;
    fn IORegistryEntryGetRegistryEntryID(entry: u32, id: *mut u64) -> i32;
    fn IORegistryEntryGetChildIterator(entry: u32, plane: *const i8, iterator: *mut u32) -> i32;
    fn IOPSCopyPowerSourcesInfo() -> CfRef;
    fn IOPSCopyPowerSourcesList(info: CfRef) -> CfRef;
    fn IOPSGetPowerSourceDescription(info: CfRef, source: CfRef) -> CfRef;
}
#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFStringCreateWithCString(allocator: CfRef, value: *const i8, encoding: u32) -> CfRef;
    fn CFRelease(value: CfRef);
    fn CFGetTypeID(value: CfRef) -> usize;
    fn CFBooleanGetTypeID() -> usize;
    fn CFBooleanGetValue(value: CfRef) -> u8;
    fn CFStringGetTypeID() -> usize;
    fn CFStringGetCString(value: CfRef, buffer: *mut i8, size: isize, encoding: u32) -> u8;
    fn CFArrayGetCount(array: CfRef) -> isize;
    fn CFArrayGetValueAtIndex(array: CfRef, index: isize) -> CfRef;
    fn CFPropertyListCreateData(
        allocator: CfRef,
        value: CfRef,
        format: isize,
        options: usize,
        error: *mut CfRef,
    ) -> CfRef;
    fn CFDataGetLength(data: CfRef) -> isize;
    fn CFDataGetBytePtr(data: CfRef) -> *const u8;
}

#[link(name = "objc")]
unsafe extern "C" {
    fn objc_msgSend();
    fn objc_getClass(name: *const i8) -> CfRef;
    fn sel_registerName(name: *const i8) -> *const c_void;
    fn objc_autoreleasePoolPush() -> *mut c_void;
    fn objc_autoreleasePoolPop(pool: *mut c_void);
}
pub(super) struct Pool(*mut c_void);
impl Pool {
    pub(super) fn new() -> Self {
        Self(unsafe { objc_autoreleasePoolPush() })
    }
}
impl Drop for Pool {
    fn drop(&mut self) {
        unsafe { objc_autoreleasePoolPop(self.0) }
    }
}

pub fn gpus() -> (Vec<super::gpu::GpuAdapter>, Observation) {
    let _pool = Pool::new();
    type CopyDevices = unsafe extern "C" fn() -> CfRef;
    static COPY_DEVICES: OnceLock<Option<CopyDevices>> = OnceLock::new();
    let Some(copy_devices) = COPY_DEVICES.get_or_init(|| {
        let metal = Framework::open(c"/System/Library/Frameworks/Metal.framework/Metal")?;
        unsafe { metal.function(c"MTLCopyAllDevices") }
    }) else {
        return (
            vec![],
            Observation::unavailable("Metal", "Device enumeration is unavailable"),
        );
    };
    let Some(devices) = Owned::new(unsafe { copy_devices() }) else {
        return (
            vec![],
            Observation::unavailable("Metal", "Metal returned no device array"),
        );
    };
    // These Objective-C selectors return scalars/pointers, never structs. Use
    // their precise C ABI signatures on both Intel and Apple Silicon.
    let get_u64: unsafe extern "C" fn(CfRef, *const c_void) -> u64 =
        unsafe { std::mem::transmute(objc_msgSend as unsafe extern "C" fn()) };
    let get_bool: unsafe extern "C" fn(CfRef, *const c_void) -> u8 =
        unsafe { std::mem::transmute(objc_msgSend as unsafe extern "C" fn()) };
    let get_ptr: unsafe extern "C" fn(CfRef, *const c_void) -> CfRef =
        unsafe { std::mem::transmute(objc_msgSend as unsafe extern "C" fn()) };
    let mut rows = Vec::new();
    for index in 0..unsafe { CFArrayGetCount(devices.0) }.clamp(0, 64) {
        let device = unsafe { CFArrayGetValueAtIndex(devices.0, index) };
        if device.is_null() {
            continue;
        }
        let registry = unsafe { get_u64(device, sel_registerName(c"registryID".as_ptr())) };
        let unified =
            unsafe { get_bool(device, sel_registerName(c"hasUnifiedMemory".as_ptr())) } != 0;
        let recommended = unsafe {
            get_u64(
                device,
                sel_registerName(c"recommendedMaxWorkingSetSize".as_ptr()),
            )
        };
        let name = unsafe { get_ptr(device, sel_registerName(c"name".as_ptr())) };
        let mut buffer = [0i8; 512];
        let name = if !name.is_null()
            && unsafe {
                CFStringGetCString(name, buffer.as_mut_ptr(), buffer.len() as isize, 0x08000100)
            } != 0
        {
            unsafe { std::ffi::CStr::from_ptr(buffer.as_ptr()) }
                .to_string_lossy()
                .into_owned()
        } else {
            "Metal graphics device".into()
        };
        let utilization = gpu_utilization(registry);
        let mut fields = std::collections::BTreeMap::new();
        if utilization.is_some() {
            fields.insert(
                "utilization_percent".into(),
                Observation::available(
                    "IOKit PerformanceStatistics / Device Utilization % (model-specific)",
                ),
            );
        }
        rows.push(super::gpu::GpuAdapter {
            utilization_percent: utilization,
            fields,
            device_id: format!("iokit:{registry:016x}"),
            name,
            unified_memory: Some(unified),
            recommended_working_set_mb: (recommended > 0).then_some(recommended / 1_048_576),
            // Neither recommendedMaxWorkingSetSize nor currentAllocatedSize
            // is total VRAM/system-wide usage. Preserve absent metrics.
            source: "Metal registry ID and memory architecture".into(),
            ..Default::default()
        });
    }
    let status = if rows.is_empty() {
        Observation::unavailable("Metal", "No Metal devices available in this session")
    } else {
        Observation::available("MTLCopyAllDevices")
    };
    (rows, status)
}

fn gpu_utilization(id: u64) -> Option<f32> {
    // Metal registryID identifies the exact accelerator, including on multi-GPU Macs.
    let matching = unsafe { IORegistryEntryIDMatching(id) };
    if matching.is_null() {
        return None;
    }
    let service = IoObject(unsafe { IOServiceGetMatchingService(0, matching) });
    if service.0 == 0 {
        return None;
    }
    let key = Owned::new(unsafe {
        CFStringCreateWithCString(ptr::null(), c"PerformanceStatistics".as_ptr(), 0x08000100)
    })?;
    let stats =
        Owned::new(unsafe { IORegistryEntryCreateCFProperty(service.0, key.0, ptr::null(), 0) })?;
    let value = property_list(stats.0)?;
    let percent = value.as_dictionary()?.get("Device Utilization %")?;
    let percent = percent
        .as_real()
        .or_else(|| percent.as_unsigned_integer().map(|v| v as f64))?;
    (0.0..=100.0).contains(&percent).then_some(percent as f32)
}

pub(super) fn sysctl_value(key: &str) -> Option<Vec<u8>> {
    let key = std::ffi::CString::new(key).ok()?;
    let mut bytes = [0u8; 128];
    let mut size = bytes.len();
    let status = unsafe {
        libc::sysctlbyname(
            key.as_ptr(),
            bytes.as_mut_ptr().cast(),
            &mut size,
            ptr::null_mut(),
            0,
        )
    };
    (status == 0 && size <= bytes.len()).then(|| bytes[..size].to_vec())
}
pub(super) fn is_mac18_1() -> bool {
    static MODEL: OnceLock<bool> = OnceLock::new();
    *MODEL.get_or_init(|| sysctl_value("hw.model").as_deref() == Some(b"Mac18,1\0"))
}

#[cfg(target_arch = "aarch64")]
pub(super) const HID_TEMPERATURE_SOURCE: &str = "IOKit HID temperature service";

/// Read each temperature service separately. Firmware can give multiple battery
/// or power-management channels the same product name. Registry IDs distinguish
/// live services without reading their serial numbers.
#[cfg(target_arch = "aarch64")]
pub(super) fn hid_temperatures() -> Option<Vec<super::thermals::SensorInfo>> {
    use super::thermals::{mac_temperature, platform_component_kind, SensorInfo};
    unsafe extern "C" {
        fn IOHIDEventSystemClientCreate(allocator: CfRef) -> CfRef;
        fn IOHIDEventSystemClientCopyServices(client: CfRef) -> CfRef;
        fn IOHIDServiceClientConformsTo(service: CfRef, page: u32, usage: u32) -> i32;
        fn IOHIDServiceClientGetRegistryID(service: CfRef) -> CfRef;
        fn IOHIDServiceClientCopyProperty(service: CfRef, key: CfRef) -> CfRef;
        fn IOHIDServiceClientCopyEvent(
            service: CfRef,
            kind: i64,
            options: i32,
            flags: i64,
        ) -> CfRef;
        fn IOHIDEventGetFloatValue(event: CfRef, field: i64) -> f64;
        fn CFNumberGetTypeID() -> usize;
        fn CFNumberGetValue(number: CfRef, kind: isize, out: *mut i64) -> u8;
    }
    const APPLE_VENDOR_PAGE: u32 = 0xff00;
    const TEMPERATURE_SENSOR: u32 = 5;
    const TEMPERATURE_EVENT: i64 = 15;
    const CF_NUMBER_SINT64: isize = 4;
    let client = Owned::new(unsafe { IOHIDEventSystemClientCreate(ptr::null()) })?;
    let services = Owned::new(unsafe { IOHIDEventSystemClientCopyServices(client.0) })?;
    let product = Owned::new(unsafe {
        CFStringCreateWithCString(ptr::null(), c"Product".as_ptr(), 0x08000100)
    })?;
    let mut sensors = Vec::new();
    for index in 0..unsafe { CFArrayGetCount(services.0) } {
        let service = unsafe { CFArrayGetValueAtIndex(services.0, index) };
        if unsafe { IOHIDServiceClientConformsTo(service, APPLE_VENDOR_PAGE, TEMPERATURE_SENSOR) }
            == 0
        {
            continue;
        }
        // Temperature event (15) and its temperature field, as in sysinfo's HID reader.
        let Some(event) =
            Owned::new(unsafe { IOHIDServiceClientCopyEvent(service, TEMPERATURE_EVENT, 0, 0) })
        else {
            continue;
        };
        let Some(temperature) =
            mac_temperature(unsafe { IOHIDEventGetFloatValue(event.0, TEMPERATURE_EVENT << 16) })
        else {
            continue;
        };
        let number = unsafe { IOHIDServiceClientGetRegistryID(service) };
        let mut id = 0;
        let has_id = !number.is_null()
            && unsafe {
                CFGetTypeID(number) == CFNumberGetTypeID()
                    && CFNumberGetValue(number, CF_NUMBER_SINT64, &mut id) != 0
            }
            && id > 0;
        let label = Owned::new(unsafe { IOHIDServiceClientCopyProperty(service, product.0) })
            .and_then(|value| cf_name(&value))
            .unwrap_or_else(|| "Temperature sensor".into());
        sensors.push(SensorInfo {
            device_id: has_id.then(|| format!("hid:temperature:{id}")),
            kind: platform_component_kind(&label),
            label,
            temperature,
            critical: None,
            source: HID_TEMPERATURE_SOURCE.into(),
        });
    }
    (!sensors.is_empty()).then_some(sensors)
}

fn cpu_groups() -> Vec<super::system_info::CpuGroup> {
    let number = |key: &str| Some(u32::from_ne_bytes(sysctl_value(key)?.try_into().ok()?));
    (0..number("hw.nperflevels").unwrap_or(0).min(32))
        .filter_map(|i| {
            let prefix = format!("hw.perflevel{i}");
            let name = sysctl_value(&format!("{prefix}.name"))?;
            let name = std::ffi::CStr::from_bytes_until_nul(&name)
                .ok()?
                .to_str()
                .ok()?
                .to_string();
            let logical_cpus = number(&format!("{prefix}.logicalcpu"))?;
            (!name.is_empty() && logical_cpus != 0)
                .then_some(super::system_info::CpuGroup { name, logical_cpus })
        })
        .collect()
}

pub fn displays() -> DisplayData {
    let mut count = 0;
    // Cap the allocation and perform the query in one native call so hotplug
    // cannot invalidate a separately queried allocation size.
    let mut ids = [0u32; 64];
    let Some(api) = DisplayApi::get() else {
        return DisplayData {
            inventory_status: Observation::unavailable(
                "CoreGraphics",
                "Display enumeration is unavailable",
            ),
            ..Default::default()
        };
    };
    let result = unsafe { (api.list)(ids.len() as u32, ids.as_mut_ptr(), &mut count) };
    if result != 0 || count as usize > ids.len() {
        return DisplayData {
            inventory_status: Observation::error(
                "CoreGraphics",
                format!("Active display enumeration failed ({result})"),
            ),
            ..Default::default()
        };
    }
    let displays = ids[..count as usize].iter().map(|id| {
        let size = unsafe { (api.size)(*id) };
        let builtin = unsafe { (api.builtin)(*id) } != 0;
        let dimension = |mm: f64| (mm.is_finite() && mm > 0.0 && mm < 655_350.0).then(|| (mm / 10.0).round() as u16);
        DisplayInfo { label: format!("{} display {id}", if builtin { "Built-in" } else { "External" }), active: Some(true),
            connection: if builtin { "Internal" } else { "External (connector type not exposed by CoreGraphics)" }.into(),
            brightness_percent: None, physical_width_cm: dimension(size.width), physical_height_cm: dimension(size.height), source: "CoreGraphics active display inventory; physical dimensions in mm converted to cm".into() }
    }).collect::<Vec<_>>();
    let inventory_status = if displays.is_empty() {
        Observation::unavailable(
            "CoreGraphics",
            "No active displays; a headless session can have none",
        )
    } else {
        Observation::available("CGGetActiveDisplayList")
    };
    DisplayData { displays, inventory_status, brightness_status: Observation::unsupported("CoreGraphics", "Public CoreGraphics display enumeration does not expose brightness; no private control API is used") }
}

/// A single registered HCI controller is sufficient to identify the local
/// Bluetooth controller. Defer unrecognized and multiple-controller layouts
/// to the existing structured inventory, which can supply model-specific names.
pub fn bluetooth_controller() -> Option<String> {
    let matching = unsafe { IOServiceMatching(c"IOBluetoothHCIController".as_ptr()) };
    let mut raw = 0;
    if matching.is_null()
        || unsafe { IOServiceGetMatchingServices(0, matching, &mut raw) } != 0
        || raw == 0
    {
        return None;
    }
    let iterator = IoObject(raw);
    let controller = IoObject(unsafe { IOIteratorNext(iterator.0) });
    let other = IoObject(unsafe { IOIteratorNext(iterator.0) });
    if controller.0 == 0 || other.0 != 0 {
        return None;
    }
    let product = Owned::new(unsafe {
        CFStringCreateWithCString(ptr::null(), c"Product".as_ptr(), 0x08000100)
    })?;
    let Some(name) = Owned::new(unsafe {
        IORegistryEntryCreateCFProperty(controller.0, product.0, ptr::null(), 0)
    }) else {
        return Some("Bluetooth Controller".into());
    };
    cf_name(&name)
}

fn cf_name(name: &Owned) -> Option<String> {
    if unsafe { CFGetTypeID(name.0) } != unsafe { CFStringGetTypeID() } {
        return None;
    }
    let mut buffer = [0i8; 1024];
    if unsafe {
        CFStringGetCString(
            name.0,
            buffer.as_mut_ptr(),
            buffer.len() as isize,
            0x08000100,
        )
    } == 0
    {
        return None;
    }
    let text = unsafe { CStr::from_ptr(buffer.as_ptr()) }
        .to_str()
        .ok()?
        .trim();
    (!text.is_empty()).then(|| text.to_owned())
}

/// Names of the current CoreAudio device list. No streams are opened and no
/// input samples or paired-device information are requested. A hotplug race
/// or an unreadable name falls back to the structured system profiler.
pub fn audio_devices() -> Option<Vec<String>> {
    #[repr(C)]
    struct Address {
        selector: u32,
        scope: u32,
        element: u32,
    }
    type GetSize = unsafe extern "C" fn(u32, &Address, u32, CfRef, &mut u32) -> i32;
    type GetData = unsafe extern "C" fn(u32, &Address, u32, CfRef, &mut u32, *mut c_void) -> i32;
    static API: OnceLock<Option<(GetSize, GetData)>> = OnceLock::new();
    let (get_size, get_data) = API
        .get_or_init(|| {
            let library =
                Framework::open(c"/System/Library/Frameworks/CoreAudio.framework/CoreAudio")?;
            unsafe {
                Some((
                    library.function(c"AudioObjectGetPropertyDataSize")?,
                    library.function(c"AudioObjectGetPropertyData")?,
                ))
            }
        })
        .as_ref()?;
    // AudioHardware.h: kAudioObjectSystemObject, kAudioHardwarePropertyDevices,
    // kAudioObjectPropertyName, global scope and main element.
    const SYSTEM: u32 = 1;
    let global = |selector: [u8; 4]| Address {
        selector: u32::from_be_bytes(selector),
        scope: u32::from_be_bytes(*b"glob"),
        element: 0,
    };
    let list = global(*b"dev#");
    let name = global(*b"lnam");
    let mut size = 0;
    if unsafe { get_size(SYSTEM, &list, 0, ptr::null(), &mut size) } != 0
        || size > 4096
        || !size.is_multiple_of(4)
    {
        return None;
    }
    if size == 0 {
        return Some(Vec::new());
    }
    let mut ids = vec![0u32; size as usize / 4];
    let capacity = size;
    if unsafe {
        get_data(
            SYSTEM,
            &list,
            0,
            ptr::null(),
            &mut size,
            ids.as_mut_ptr().cast(),
        )
    } != 0
        || size > capacity
        || !size.is_multiple_of(4)
    {
        return None;
    }
    ids.truncate(size as usize / 4);
    ids.into_iter()
        .map(|id| {
            let mut value: CfRef = ptr::null();
            let mut bytes = std::mem::size_of::<CfRef>() as u32;
            if unsafe {
                get_data(
                    id,
                    &name,
                    0,
                    ptr::null(),
                    &mut bytes,
                    (&raw mut value).cast(),
                )
            } != 0
            {
                return None;
            }
            let text = Owned::new(value)?;
            if bytes as usize != std::mem::size_of::<CfRef>() {
                return None;
            }
            cf_name(&text)
        })
        .collect()
}

struct IoObject(u32);
impl Drop for IoObject {
    fn drop(&mut self) {
        if self.0 != 0 {
            unsafe {
                IOObjectRelease(self.0);
            }
        }
    }
}
fn property_list(value: CfRef) -> Option<plist::Value> {
    if value.is_null() {
        return None;
    }
    let data = Owned::new(unsafe {
        CFPropertyListCreateData(ptr::null(), value, 100, 0, ptr::null_mut())
    })?;
    let length = unsafe { CFDataGetLength(data.0) };
    let bytes = unsafe { CFDataGetBytePtr(data.0) };
    if !(1..=1_048_576).contains(&length) || bytes.is_null() {
        return None;
    }
    super::macos::parse_plist(unsafe { std::slice::from_raw_parts(bytes, length as usize) }).ok()
}
struct StorageKeys {
    stats: Owned,
    whole: Owned,
    name: Owned,
}

impl StorageKeys {
    fn new() -> Option<Self> {
        let key = |s: &CStr| {
            Owned::new(unsafe { CFStringCreateWithCString(ptr::null(), s.as_ptr(), 0x08000100) })
        };
        Some(Self {
            stats: key(c"Statistics")?,
            whole: key(c"Whole")?,
            name: key(c"BSD Name")?,
        })
    }
}

fn registry_node(
    entry: u32,
    depth: usize,
    remaining: &mut usize,
    keys: &StorageKeys,
) -> Option<plist::Value> {
    if depth > 8 || *remaining == 0 {
        return None;
    }
    *remaining -= 1;
    let property = |key: &Owned| {
        Owned::new(unsafe { IORegistryEntryCreateCFProperty(entry, key.0, ptr::null(), 0) })
    };
    // The counter parser consumes only driver statistics and the identity of
    // its whole medium. Other registry properties can contain large blobs.
    let mut row = plist::Dictionary::new();
    if let Some(stats) = property(&keys.stats).and_then(|v| property_list(v.0)) {
        row.insert("Statistics".into(), stats);
        let mut id = 0;
        if unsafe { IORegistryEntryGetRegistryEntryID(entry, &mut id) } == 0 {
            row.insert("IORegistryEntryID".into(), id.into());
        }
    }
    if let Some(whole) = property(&keys.whole) {
        if unsafe {
            CFGetTypeID(whole.0) == CFBooleanGetTypeID() && CFBooleanGetValue(whole.0) != 0
        } {
            row.insert("Whole".into(), true.into());
            if let Some(name) = property(&keys.name).and_then(|value| cf_name(&value)) {
                row.insert("BSD Name".into(), name.into());
            }
            return Some(plist::Value::Dictionary(row));
        }
    }
    let mut children = 0;
    if unsafe { IORegistryEntryGetChildIterator(entry, c"IOService".as_ptr(), &mut children) } == 0
        && children != 0
    {
        let iterator = IoObject(children);
        let mut rows = Vec::new();
        while *remaining > 0 {
            let child = IoObject(unsafe { IOIteratorNext(iterator.0) });
            if child.0 == 0 {
                break;
            }
            if let Some(value) = registry_node(child.0, depth + 1, remaining, keys) {
                rows.push(value);
            }
        }
        row.insert("IORegistryEntryChildren".into(), plist::Value::Array(rows));
    }
    Some(plist::Value::Dictionary(row))
}
/// Read only fields shown in the input inventory. Report descriptors and registry
/// descendants can occupy megabytes and do not describe additional devices here.
pub fn hid_registry() -> Option<plist::Value> {
    let matching = unsafe { IOServiceMatching(c"IOHIDDevice".as_ptr()) };
    let mut iterator = 0;
    if matching.is_null()
        || unsafe { IOServiceGetMatchingServices(0, matching, &mut iterator) } != 0
        || iterator == 0
    {
        return None;
    }
    let iterator = IoObject(iterator);
    let mut keys = Vec::new();
    for (name, key) in [
        ("Product", c"Product"),
        ("PrimaryUsagePage", c"PrimaryUsagePage"),
        ("PrimaryUsage", c"PrimaryUsage"),
        ("DeviceUsagePairs", c"DeviceUsagePairs"),
    ] {
        let key = Owned::new(unsafe {
            CFStringCreateWithCString(ptr::null(), key.as_ptr(), 0x08000100)
        })?;
        keys.push((name, key));
    }
    let mut rows = Vec::new();
    loop {
        let entry = IoObject(unsafe { IOIteratorNext(iterator.0) });
        if entry.0 == 0 {
            break;
        }
        let mut row = plist::Dictionary::new();
        for (name, key) in &keys {
            if let Some(value) = Owned::new(unsafe {
                IORegistryEntryCreateCFProperty(entry.0, key.0, ptr::null(), 0)
            }) {
                row.insert((*name).into(), property_list(value.0)?);
            }
        }
        // io_name_t is a NUL-terminated 128-byte array.
        let mut name = [0i8; 128];
        if unsafe { IORegistryEntryGetName(entry.0, name.as_mut_ptr()) } == 0 {
            name[127] = 0;
            let name = unsafe { std::ffi::CStr::from_ptr(name.as_ptr()) };
            row.insert(
                "IORegistryEntryName".into(),
                name.to_string_lossy().into_owned().into(),
            );
        }
        rows.push(plist::Value::Dictionary(row));
    }
    Some(plist::Value::Array(rows))
}

pub fn storage_registry() -> Result<plist::Value, String> {
    let matching = unsafe { IOServiceMatching(c"IOBlockStorageDriver".as_ptr()) };
    if matching.is_null() {
        return Err("IOKit could not create a storage matching dictionary".into());
    }
    let mut iterator = 0;
    // Matching consumes one CF reference on both success and failure.
    let status = unsafe { IOServiceGetMatchingServices(0, matching, &mut iterator) };
    if status != 0 {
        return Err(format!("IOKit storage enumeration failed ({status})"));
    }
    let iterator = IoObject(iterator);
    let mut nodes = Vec::new();
    let mut remaining = 1024;
    let keys = StorageKeys::new().ok_or("Could not create storage registry keys")?;
    while iterator.0 != 0 && remaining > 0 {
        let entry = IoObject(unsafe { IOIteratorNext(iterator.0) });
        if entry.0 == 0 {
            break;
        }
        if let Some(value) = registry_node(entry.0, 0, &mut remaining, &keys) {
            nodes.push(value);
        }
    }
    if remaining == 0 {
        return Err("IOKit storage enumeration exceeded its node budget".into());
    }
    Ok(plist::Value::Array(nodes))
}

fn power_sources() -> Option<Vec<plist::Value>> {
    let info = Owned::new(unsafe { IOPSCopyPowerSourcesInfo() })?;
    let list = Owned::new(unsafe { IOPSCopyPowerSourcesList(info.0) })?;
    let count = unsafe { CFArrayGetCount(list.0) };
    let mut rows = Vec::new();
    for index in 0..count.clamp(0, 64) {
        let source = unsafe { CFArrayGetValueAtIndex(list.0, index) };
        let description = unsafe { IOPSGetPowerSourceDescription(info.0, source) };
        if description.is_null() {
            continue;
        }
        // Serialize only the API-owned property-list dictionary while its
        // parent snapshot is alive. XML format is kCFPropertyListXMLFormat_v1_0.
        let Some(data) = Owned::new(unsafe {
            CFPropertyListCreateData(ptr::null(), description, 100, 0, ptr::null_mut())
        }) else {
            continue;
        };
        let length = unsafe { CFDataGetLength(data.0) };
        let bytes = unsafe { CFDataGetBytePtr(data.0) };
        if !(1..=1_048_576).contains(&length) || bytes.is_null() {
            continue;
        }
        if let Ok(value) =
            super::macos::parse_plist(unsafe { std::slice::from_raw_parts(bytes, length as usize) })
        {
            rows.push(value);
        }
    }
    Some(rows)
}

pub fn thermal_pressure() -> Option<String> {
    static FOUNDATION: OnceLock<Option<Framework>> = OnceLock::new();
    FOUNDATION
        .get_or_init(|| {
            Framework::open(c"/System/Library/Frameworks/Foundation.framework/Foundation")
        })
        .as_ref()?;
    let _pool = Pool::new();
    let class = unsafe { objc_getClass(c"NSProcessInfo".as_ptr()) };
    if class.is_null() {
        return None;
    }
    let send_object: unsafe extern "C" fn(CfRef, *const c_void) -> CfRef =
        unsafe { std::mem::transmute(objc_msgSend as unsafe extern "C" fn()) };
    let send_integer: unsafe extern "C" fn(CfRef, *const c_void) -> isize =
        unsafe { std::mem::transmute(objc_msgSend as unsafe extern "C" fn()) };
    let info = unsafe { send_object(class, sel_registerName(c"processInfo".as_ptr())) };
    if info.is_null() {
        return None;
    }
    let level = unsafe { send_integer(info, sel_registerName(c"thermalState".as_ptr())) };
    ["Nominal", "Fair", "Serious", "Critical"]
        .get(usize::try_from(level).ok()?)
        .map(|s| s.to_string())
}

// Read only the internal pack's cycle counter. IOPS still owns charge and health.
fn battery_cycles() -> Option<u32> {
    let matching = unsafe { IOServiceMatching(c"AppleSmartBattery".as_ptr()) };
    if matching.is_null() {
        return None;
    }
    let service = IoObject(unsafe { IOServiceGetMatchingService(0, matching) });
    if service.0 == 0 {
        return None;
    }
    let key = Owned::new(unsafe {
        CFStringCreateWithCString(ptr::null(), c"CycleCount".as_ptr(), 0x08000100)
    })?;
    let number =
        Owned::new(unsafe { IORegistryEntryCreateCFProperty(service.0, key.0, ptr::null(), 0) })?;
    property_list(number.0)?
        .as_unsigned_integer()?
        .try_into()
        .ok()
}

pub fn battery() -> (Option<BatteryInfo>, Observation) {
    let Some(sources) = power_sources() else {
        return (
            None,
            Observation::error(
                "IOKit power sources",
                "Could not obtain a power-source snapshot",
            ),
        );
    };
    for source in sources {
        if let Some(mut battery) = super::macos::parse_battery(&source) {
            battery.cycle_count = battery_cycles();
            let provider = if battery.cycle_count.is_some() {
                "IOKit IOPowerSources + AppleSmartBattery CycleCount"
            } else {
                "IOKit IOPowerSources"
            };
            return (Some(battery), Observation::available(provider));
        }
    }
    (None, Observation::unavailable("IOKit power sources", "No present internal battery with readable capacity and state; desktops commonly have none"))
}

pub fn hardware(data: &mut SystemInfoData) {
    data.cpu_groups = cpu_groups();
    match super::macos::command_plist(
        "/usr/sbin/ioreg",
        // All three identity fields belong to the root platform service.
        // Descendants contain unrelated device data and can occupy megabytes.
        &["-a", "-r", "-c", "IOPlatformExpertDevice", "-d", "1"],
    ) {
        Ok(value) => {
            let row = value
                .as_array()
                .and_then(|rows| rows.first())
                .and_then(plist::Value::as_dictionary);
            let get = |key: &str| {
                row.and_then(|row| row.get(key))
                    .and_then(|v| {
                        v.as_string().map(str::to_string).or_else(|| {
                            v.as_data()
                                .and_then(|bytes| std::str::from_utf8(bytes).ok())
                                .map(|s| s.trim_matches('\0').to_string())
                        })
                    })
                    .filter(|s| !s.is_empty())
            };
            data.manufacturer = get("manufacturer");
            data.model = get("model");
            data.bios_version = get("boot-rom-version");
            data.hardware_status = if data.model.is_some() {
                Observation::available("IOPlatformExpertDevice")
            } else {
                Observation::unavailable(
                    "IOPlatformExpertDevice",
                    "Hardware identity properties were not exposed",
                )
            };
        }
        Err(error) => data.hardware_status = Observation::error("IOPlatformExpertDevice", error),
    }
}
