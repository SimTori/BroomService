#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace broomservice {

struct FileRecord {
    std::string path;
    uint64_t size = 0;       // 논리 크기 (Finder 표시 크기)
    uint64_t allocated = 0;  // 디스크 할당 크기
    uint64_t fileId = 0;
    int64_t mtime = 0;
    int64_t atime = 0;
};

struct WalkOptions {
    // true를 돌려주면 그 폴더는 들어가지 않는다.
    std::function<bool(const std::string& dirPath, const std::string& name)> skipDirectory;
    // true를 돌려주면 결과에 넣는다. (일반 파일만, iCloud에만 있는 파일은 미리 제외)
    std::function<bool(const FileRecord&)> keep;
    const std::atomic<bool>* cancel = nullptr;
    std::atomic<uint64_t>* filesSeen = nullptr;
};

// getattrlistbulk 기반 병렬 파일 수집기
std::vector<FileRecord> walkFiles(const std::vector<std::string>& roots, const WalkOptions& options);

}  // namespace broomservice
