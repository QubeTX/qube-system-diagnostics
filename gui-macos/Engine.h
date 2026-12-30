#include <stdint.h>
#include <stddef.h>

typedef struct { uint64_t sequence, captured_unix_ms; float cpu_percent, memory_percent;
    uint64_t memory_used_bytes, memory_total_bytes; uint32_t logical_processors, warning_count; } SDFast;
typedef struct { uint64_t sequence; float gpu_percent, storage_free_percent;
    uint32_t gpu_available, storage_available, disk_health, reserved; } SDTray;
typedef struct { uint32_t pid; float cpu_percent; uint64_t memory_bytes; double memory_percent;
    uint32_t name_len, friendly_name_len, status_len, availability_flags; uint64_t start_time_unix_ms;
    uint8_t name[96], friendly_name[96], status[32]; } SDProcess;
typedef struct { uint64_t sequence, captured_unix_ms; uint32_t total_count, total_threads,
    row_count, matched_count, page_offset, observation_status; SDProcess rows[16]; } SDProcesses;
_Static_assert(sizeof(SDFast)==48 && sizeof(SDTray)==32 && sizeof(SDProcess)==272 && sizeof(SDProcesses)==4392, "SD-300 ABI 2 layout");

uint32_t sd300_engine_abi_version(void);
uint32_t sd300_engine_schema_version(void);
int32_t sd300_engine_metadata(uint8_t *,size_t,size_t *);
int32_t sd300_engine_read_settings(uint8_t *,size_t,size_t *);
int32_t sd300_engine_write_settings(const uint8_t *,size_t);
int32_t sd300_engine_set_launch_at_login(uint32_t,uint32_t);
int32_t sd300_engine_request_update(uint8_t *,size_t,size_t *);
int32_t sd300_engine_create(void **);
int32_t sd300_engine_start(void *);
int32_t sd300_engine_stop(void *);
int32_t sd300_engine_destroy(void *);
int32_t sd300_engine_set_profile(void *,uint32_t);
int32_t sd300_engine_set_process_sort(void *,uint32_t);
int32_t sd300_engine_set_process_query(void *,const uint8_t *,size_t,uint32_t);
int32_t sd300_engine_set_inventory_query(void *,uint32_t,const uint8_t *,size_t,uint32_t,uint32_t);
int32_t sd300_engine_request_companion(void *,uint32_t,uint32_t);
int32_t sd300_engine_analyze_space(void *,uint32_t,const uint8_t *,size_t,uint8_t *,size_t,size_t *);
int32_t sd300_engine_request_storage_probe(void *,uint32_t,const uint8_t *,size_t);
int32_t sd300_engine_request_driver_scan(void *);
int32_t sd300_engine_request_export(void *,uint32_t);
int32_t sd300_engine_read_export_status(void *,uint8_t *,size_t,size_t *);
int32_t sd300_engine_read_topic(void *,uint32_t,uint64_t,uint8_t *,size_t,size_t *,uint64_t *);
int32_t sd300_engine_read_fast_summary(void *,SDFast *);
int32_t sd300_engine_read_tray_summary(void *,SDTray *);
int32_t sd300_engine_read_process_summary(void *,uint64_t,SDProcesses *);
int sd300_claim_unix_instance(void);
