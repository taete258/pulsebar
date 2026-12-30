#ifndef CSYSBRIDGE_H
#define CSYSBRIDGE_H

#include <stdint.h>
#include <stdbool.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Snapshot of process CPU time (nanoseconds) and physical memory footprint (bytes).
typedef struct {
    uint64_t total_cpu_ns;
    uint64_t phys_footprint_bytes;
    char name[256];
    char path[4096];
    bool valid;
} pb_proc_sample_t;

/// Lists active PIDs up to max_count. Returns number of PIDs written (>= 0), or -1 on error.
int32_t pb_list_pids(pid_t *buffer, int32_t max_count);

/// Reads CPU time, physical memory footprint, process name, and executable path for a PID safely.
pb_proc_sample_t pb_sample_pid(pid_t pid);

/// Read-only AppleSMC snapshot (temperatures in Celsius, fan RPMs, system power in Watts).
/// All calls strictly open read-only user clients and release IOKit handles before returning.
typedef struct {
    double cpu_temp_c;
    double gpu_temp_c;
    double ssd_temp_c;
    double system_power_watts;
    int32_t fan_left_rpm;
    int32_t fan_right_rpm;
    int32_t fan_count;
    bool has_smc;
} pb_smc_snapshot_t;

pb_smc_snapshot_t pb_read_smc_snapshot(void);

/// Swift 6 concurrency-safe wrappers around Darwin Mach globals.
uint64_t pb_kernel_page_size(void);
void pb_vm_deallocate(void *address, size_t byte_count);
uint32_t pb_current_mach_port_count(void);
uint64_t pb_current_phys_footprint(void);

#ifdef __cplusplus
}
#endif

#endif /* CSYSBRIDGE_H */
