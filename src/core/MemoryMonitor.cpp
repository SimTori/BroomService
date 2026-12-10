#include "MemoryMonitor.hpp"

#include <libproc.h>
#include <mach/mach.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>

#include <algorithm>

#include "Util.hpp"

namespace broomservice {

MemoryStats readMemoryStats() {
    static const mach_port_t host = mach_host_self();
    MemoryStats s;

    int64_t memsize = 0;
    size_t len = sizeof memsize;
    sysctlbyname("hw.memsize", &memsize, &len, nullptr, 0);
    s.total = static_cast<uint64_t>(memsize);

    vm_size_t pageSize = 0;
    host_page_size(host, &pageSize);
    vm_statistics64_data_t vm{};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, reinterpret_cast<host_info64_t>(&vm), &count) == KERN_SUCCESS) {
        const uint64_t page = pageSize;
        uint64_t internal = vm.internal_page_count, purgeable = vm.purgeable_count;
        s.app = (internal > purgeable ? internal - purgeable : 0) * page;
        s.wired = static_cast<uint64_t>(vm.wire_count) * page;
        s.compressed = static_cast<uint64_t>(vm.compressor_page_count) * page;
        s.cached = (static_cast<uint64_t>(vm.external_page_count) + purgeable) * page;
        uint64_t accounted = s.app + s.wired + s.compressed + s.cached;
        s.free = s.total > accounted ? s.total - accounted : 0;
    }

    xsw_usage swap{};
    len = sizeof swap;
    if (sysctlbyname("vm.swapusage", &swap, &len, nullptr, 0) == 0) {
        s.swapUsed = swap.xsu_used;
        s.swapTotal = swap.xsu_total;
    }

    int level = 1;
    len = sizeof level;
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &len, nullptr, 0) == 0) {
        s.pressure = level >= 4 ? MemoryPressure::Critical : level >= 2 ? MemoryPressure::Warning : MemoryPressure::Normal;
    }
    return s;
}

std::vector<ProcessMemory> topProcesses(size_t limit) {
    std::vector<ProcessMemory> result;
    int n = proc_listallpids(nullptr, 0);
    if (n <= 0) return result;
    std::vector<pid_t> pids(static_cast<size_t>(n) + 64);
    n = proc_listallpids(pids.data(), static_cast<int>(pids.size() * sizeof(pid_t)));
    if (n <= 0) return result;
    pids.resize(static_cast<size_t>(n));

    for (pid_t pid : pids) {
        if (pid <= 0) continue;
        rusage_info_v4 ri{};
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, reinterpret_cast<rusage_info_t*>(&ri)) != 0) continue;

        ProcessMemory p;
        p.pid = pid;
        p.footprint = ri.ri_phys_footprint;

        char path[PROC_PIDPATHINFO_MAXSIZE] = {};
        if (proc_pidpath(pid, path, sizeof path) > 0) p.path = path;

        proc_bsdinfo info{};
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) == sizeof info) p.uid = info.pbi_uid;

        // 앱 표시 이름은 UI에서 NSRunningApplication으로 덮어쓴다.
        if (!p.path.empty()) {
            p.name = basename(p.path);
        } else {
            char name[2 * MAXCOMLEN + 1] = {};
            proc_name(pid, name, sizeof name);
            p.name = name;
        }
        result.push_back(std::move(p));
    }

    std::sort(result.begin(), result.end(),
              [](const ProcessMemory& a, const ProcessMemory& b) { return a.footprint > b.footprint; });
    if (result.size() > limit) result.resize(limit);
    return result;
}

const char* pressureName(MemoryPressure p) {
    switch (p) {
        case MemoryPressure::Normal: return "정상";
        case MemoryPressure::Warning: return "경고";
        case MemoryPressure::Critical: return "위험";
    }
    return "";
}

}  // namespace broomservice
