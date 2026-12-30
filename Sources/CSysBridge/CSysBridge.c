#include "CSysBridge.h"

#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <string.h>
#include <IOKit/IOKitLib.h>

// MARK: - Process Sampling (Bounds-checked, zero dynamic allocations)

int32_t pb_list_pids(pid_t *buffer, int32_t max_count) {
    if (buffer == NULL || max_count <= 0) {
        return -1;
    }
    int byte_capacity = (int)((size_t)max_count * sizeof(pid_t));
    int bytes_written = proc_listallpids(buffer, byte_capacity);
    if (bytes_written <= 0) {
        return 0;
    }
    // proc_listallpids returns number of PIDs (on modern Darwin) or bytes depending on wrapper;
    // clamp strictly to max_count to guarantee no out-of-bounds reads by caller.
    int32_t count = (int32_t)bytes_written;
    if (count > max_count) {
        count = max_count;
    }
    return count;
}

static mach_timebase_info_data_t g_timebase = {0, 0};

static uint64_t pb_mach_ticks_to_ns(uint64_t ticks) {
    if (g_timebase.denom == 0) {
        mach_timebase_info(&g_timebase);
        if (g_timebase.denom == 0) {
            g_timebase.numer = 1;
            g_timebase.denom = 1;
        }
    }
    // Avoid 64-bit overflow via __uint128_t intermediate arithmetic
    __uint128_t scaled = ((__uint128_t)ticks * (__uint128_t)g_timebase.numer) / (__uint128_t)g_timebase.denom;
    return (uint64_t)scaled;
}

pb_proc_sample_t pb_sample_pid(pid_t pid) {
    pb_proc_sample_t out;
    memset(&out, 0, sizeof(out));
    if (pid <= 0) {
        return out;
    }

    struct proc_taskinfo ti;
    memset(&ti, 0, sizeof(ti));
    int ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, (int)sizeof(ti));
    if (ret != (int)sizeof(ti)) {
        return out;
    }

    uint64_t raw_ticks = ti.pti_total_user + ti.pti_total_system;
    out.total_cpu_ns = pb_mach_ticks_to_ns(raw_ticks);
    out.phys_footprint_bytes = ti.pti_resident_size;

    // Prefer phys_footprint from rusage_info_v4 when accessible (matches Activity Monitor)
    struct rusage_info_v4 ru;
    memset(&ru, 0, sizeof(ru));
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ru) == 0 && ru.ri_phys_footprint > 0) {
        out.phys_footprint_bytes = ru.ri_phys_footprint;
    }

    int path_len = proc_pidpath(pid, out.path, (uint32_t)(sizeof(out.path) - 1));
    if (path_len > 0 && (size_t)path_len < sizeof(out.path)) {
        out.path[path_len] = '\0';
    } else {
        out.path[0] = '\0';
    }

    int name_len = proc_name(pid, out.name, (uint32_t)(sizeof(out.name) - 1));
    if (name_len > 0 && (size_t)name_len < sizeof(out.name)) {
        out.name[name_len] = '\0';
    } else if (out.path[0] != '\0') {
        const char *slash = strrchr(out.path, '/');
        const char *base = (slash != NULL) ? (slash + 1) : out.path;
        strncpy(out.name, base, sizeof(out.name) - 1);
        out.name[sizeof(out.name) - 1] = '\0';
    }

    out.valid = true;
    return out;
}

// MARK: - Read-Only AppleSMC Client (Strictly bounded structs, guaranteed handle release)

#define KERNEL_INDEX_SMC 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_READ_KEYINFO 9

typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    uint16_t release;
} smc_key_data_vers_t;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} smc_key_data_plimit_t;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    char dataAttributes;
} smc_key_data_kinfo_t;

typedef struct {
    uint32_t key;
    smc_key_data_vers_t vers;
    smc_key_data_plimit_t pLimitData;
    smc_key_data_kinfo_t keyInfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    uint8_t bytes[32];
} smc_key_data_t;

static uint32_t pb_fourcc(const char *str) {
    return ((uint32_t)(uint8_t)str[0] << 24) |
           ((uint32_t)(uint8_t)str[1] << 16) |
           ((uint32_t)(uint8_t)str[2] << 8)  |
           ((uint32_t)(uint8_t)str[3]);
}

static bool pb_smc_read_key(io_connect_t conn, const char *key_str, double *out_val) {
    if (key_str == NULL || strlen(key_str) != 4 || out_val == NULL) {
        return false;
    }

    smc_key_data_t in_data;
    smc_key_data_t out_data;
    memset(&in_data, 0, sizeof(in_data));
    memset(&out_data, 0, sizeof(out_data));

    in_data.key = pb_fourcc(key_str);
    in_data.data8 = SMC_CMD_READ_KEYINFO;

    size_t out_size = sizeof(out_data);
    kern_return_t kr = IOConnectCallStructMethod(
        conn,
        KERNEL_INDEX_SMC,
        &in_data,
        sizeof(in_data),
        &out_data,
        &out_size
    );
    if (kr != kIOReturnSuccess || out_data.keyInfo.dataSize == 0 || out_data.keyInfo.dataSize > 32) {
        return false;
    }

    uint32_t data_size = out_data.keyInfo.dataSize;
    uint32_t data_type = out_data.keyInfo.dataType;

    memset(&in_data, 0, sizeof(in_data));
    in_data.key = pb_fourcc(key_str);
    in_data.keyInfo.dataSize = data_size;
    in_data.data8 = SMC_CMD_READ_BYTES;

    memset(&out_data, 0, sizeof(out_data));
    out_size = sizeof(out_data);
    kr = IOConnectCallStructMethod(
        conn,
        KERNEL_INDEX_SMC,
        &in_data,
        sizeof(in_data),
        &out_data,
        &out_size
    );
    if (kr != kIOReturnSuccess) {
        return false;
    }

    // Decode common SMC numeric types safely without unaligned pointer casts
    if (data_type == pb_fourcc("flt ") && data_size == 4) {
        float f = 0.0f;
        memcpy(&f, out_data.bytes, sizeof(float));
        *out_val = (double)f;
        return true;
    } else if (data_type == pb_fourcc("sp78") && data_size == 2) {
        int16_t raw = (int16_t)(((uint16_t)out_data.bytes[0] << 8) | (uint16_t)out_data.bytes[1]);
        *out_val = (double)raw / 256.0;
        return true;
    } else if (data_type == pb_fourcc("fpe2") && data_size == 2) {
        uint16_t raw = (uint16_t)(((uint16_t)out_data.bytes[0] << 8) | (uint16_t)out_data.bytes[1]);
        *out_val = (double)raw / 4.0;
        return true;
    } else if (data_type == pb_fourcc("ui16") && data_size == 2) {
        uint16_t raw = (uint16_t)(((uint16_t)out_data.bytes[0] << 8) | (uint16_t)out_data.bytes[1]);
        *out_val = (double)raw;
        return true;
    } else if (data_type == pb_fourcc("ui8 ") && data_size == 1) {
        *out_val = (double)out_data.bytes[0];
        return true;
    }
    return false;
}

static double pb_first_valid_temp(io_connect_t conn, const char *const *keys, size_t count) {
    for (size_t i = 0; i < count; i++) {
        double val = 0.0;
        if (pb_smc_read_key(conn, keys[i], &val) && val > 5.0 && val < 130.0) {
            return val;
        }
    }
    return 0.0;
}

pb_smc_snapshot_t pb_read_smc_snapshot(void) {
    pb_smc_snapshot_t snap;
    memset(&snap, 0, sizeof(snap));

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == IO_OBJECT_NULL) {
        return snap;
    }

    io_connect_t conn = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &conn);
    IOObjectRelease(service);

    if (kr != kIOReturnSuccess || conn == IO_OBJECT_NULL) {
        return snap;
    }

    snap.has_smc = true;

    // Apple Silicon + Intel fallback sensor keys (Tg1b/Tg0c: M6)
    static const char *const cpu_keys[] = {"Tp09", "Tp0T", "Tp01", "Tp05", "Tc0p", "TC0P", "TC0D"};
    static const char *const gpu_keys[] = {"Tg05", "Tg0D", "Tg0f", "Tg0j", "Tg1b", "Tg0c", "TG0P", "TG0D"};
    static const char *const ssd_keys[] = {"TH0x", "TH0a", "TH0b", "TH0A", "TH00"};

    snap.cpu_temp_c = pb_first_valid_temp(conn, cpu_keys, sizeof(cpu_keys) / sizeof(cpu_keys[0]));
    snap.gpu_temp_c = pb_first_valid_temp(conn, gpu_keys, sizeof(gpu_keys) / sizeof(gpu_keys[0]));
    snap.ssd_temp_c = pb_first_valid_temp(conn, ssd_keys, sizeof(ssd_keys) / sizeof(ssd_keys[0]));

    double pstr = 0.0;
    if (pb_smc_read_key(conn, "PSTR", &pstr) && pstr >= 0.0 && pstr < 500.0) {
        snap.system_power_watts = pstr;
    }

    double fnum = 0.0;
    if (pb_smc_read_key(conn, "FNum", &fnum) && fnum >= 0.0 && fnum <= 8.0) {
        snap.fan_count = (int32_t)fnum;
    }
    double f0 = 0.0;
    if (pb_smc_read_key(conn, "F0Ac", &f0) && f0 >= 0.0 && f0 < 12000.0) {
        snap.fan_left_rpm = (int32_t)(f0 + 0.5);
    }
    double f1 = 0.0;
    if (pb_smc_read_key(conn, "F1Ac", &f1) && f1 >= 0.0 && f1 < 12000.0) {
        snap.fan_right_rpm = (int32_t)(f1 + 0.5);
    }

    IOServiceClose(conn);
    return snap;
}

uint64_t pb_kernel_page_size(void) {
    return (uint64_t)vm_kernel_page_size;
}

void pb_vm_deallocate(void *address, size_t byte_count) {
    if (address != NULL && byte_count > 0) {
        vm_deallocate(mach_task_self(), (vm_address_t)address, (vm_size_t)byte_count);
    }
}

uint32_t pb_current_mach_port_count(void) {
    mach_port_name_array_t names = NULL;
    mach_msg_type_number_t names_count = 0;
    mach_port_type_array_t types = NULL;
    mach_msg_type_number_t types_count = 0;

    kern_return_t kr = mach_port_names(
        mach_task_self(),
        &names,
        &names_count,
        &types,
        &types_count
    );
    if (kr != KERN_SUCCESS) {
        return 0;
    }
    if (names != NULL && names_count > 0) {
        vm_deallocate(mach_task_self(), (vm_address_t)names, (vm_size_t)names_count * sizeof(mach_port_name_t));
    }
    if (types != NULL && types_count > 0) {
        vm_deallocate(mach_task_self(), (vm_address_t)types, (vm_size_t)types_count * sizeof(mach_port_type_t));
    }
    return (uint32_t)names_count;
}

uint64_t pb_current_phys_footprint(void) {
    task_vm_info_data_t vm_info;
    memset(&vm_info, 0, sizeof(vm_info));
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm_info, &count);
    if (kr != KERN_SUCCESS) {
        return 0;
    }
    return (uint64_t)vm_info.phys_footprint;
}


