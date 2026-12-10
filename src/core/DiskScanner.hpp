#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace broomservice {

struct DiskNode {
    std::string name;
    uint64_t size = 0;        // 디스크 할당 크기 (하위 포함)
    uint64_t fileCount = 0;   // 하위 파일 수
    bool isDir = false;
    bool isAggregate = false; // 작은 파일들을 묶은 가상 노드
    DiskNode* parent = nullptr;
    std::vector<std::unique_ptr<DiskNode>> children;  // 크기 내림차순

    std::string path() const;
    // 자신을 트리에서 떼어내고 조상들의 크기를 갱신한다. 부모가 자신을 소유하므로 호출 후 this는 무효.
    void removeFromParent();
};

struct ScanProgress {
    std::atomic<uint64_t> files{0};
    std::atomic<uint64_t> bytes{0};
    std::atomic<uint64_t> errors{0};
    std::atomic<bool> cancel{false};

    std::string currentPath() const;
    void setCurrentPath(const std::string& p);

private:
    mutable std::mutex mutex_;
    std::string current_;
};

struct DiskScanOptions {
    std::vector<std::string> excludedPaths;  // 건너뛸 경로 (정확히 일치)
    bool stayOnVolume = true;
    uint64_t smallFileThreshold = 512 * 1024;  // 이보다 작은 파일은 폴더별로 묶는다
};

// 시작 디스크 전체를 스캔할 때 제외할 경로 (펌링크 중복, 다른 볼륨 등)
DiskScanOptions wholeDiskOptions();

std::unique_ptr<DiskNode> scanDisk(const std::string& root, const DiskScanOptions& options, ScanProgress& progress);

}  // namespace broomservice
