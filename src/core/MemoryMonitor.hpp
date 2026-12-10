#pragma once

#include <sys/types.h>

#include <cstdint>
#include <string>
#include <vector>

namespace broomservice {

enum class MemoryPressure { Normal, Warning, Critical };

// 활동 모니터와 같은 기준으로 계산한 메모리 사용량
struct MemoryStats {
    uint64_t total = 0;
    uint64_t app = 0;         // 앱 메모리
    uint64_t wired = 0;       // 확보된(wired) 메모리
    uint64_t compressed = 0;  // 압축됨
    uint64_t cached = 0;      // 캐시된 파일
    uint64_t free = 0;
    uint64_t swapUsed = 0;
    uint64_t swapTotal = 0;
    MemoryPressure pressure = MemoryPressure::Normal;

    uint64_t used() const { return app + wired + compressed; }
};

struct ProcessMemory {
    pid_t pid = 0;
    uid_t uid = 0;
    std::string name;
    std::string path;
    uint64_t footprint = 0;  // 활동 모니터의 "메모리" 열과 같은 값
};

MemoryStats readMemoryStats();

// 메모리를 많이 쓰는 순으로 상위 limit개 (권한이 없는 프로세스는 제외)
std::vector<ProcessMemory> topProcesses(size_t limit);

const char* pressureName(MemoryPressure p);

}  // namespace broomservice
