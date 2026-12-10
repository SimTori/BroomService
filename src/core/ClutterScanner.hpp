#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

#include "DevCaches.hpp"
#include "FileWalker.hpp"

namespace broomservice {

// 같은 내용(중복) 또는 비슷한 모양(유사 이미지)의 파일 묶음
struct FileGroup {
    std::vector<FileRecord> files;
    size_t keep = 0;  // 남겨 둘 것으로 추천하는 파일
    bool folders = false;        // true면 files 가 "내용이 완전히 같은 폴더" 두 개
    uint64_t folderFileCount = 0;    // 두 폴더에서 내용이 같은 파일 수
    uint64_t uniqueInRemovable = 0;  // 지울 쪽 폴더에만 있는(다른) 파일 수

    uint64_t reclaimable() const;  // keep 을 뺀 나머지 크기 합
};

struct LargeFile {
    FileRecord file;
    int64_t lastOpened = 0;  // Spotlight 마지막 사용일, 없으면 접근 시각
};

struct DownloadItem {
    std::string path;
    std::string name;
    std::string source;     // 내려받은 앱 (예: "Google Chrome"), 모르면 ""
    std::string url;        // 출처 URL
    uint64_t size = 0;
    int64_t added = 0;
    bool isDirectory = false;
};

struct ClutterOptions {
    uint64_t largeFileThreshold = 50ULL * 1000 * 1000;
    uint64_t minDuplicateSize = 16 * 1024;
    int similarityDistance = 5;  // dHash 해밍 거리 (0~64)
};

struct ClutterReport {
    std::vector<FileGroup> duplicates;   // 회수 가능한 크기 순, 최대 5000개
    size_t duplicateGroupsTotal = 0;
    uint64_t duplicateBytesTotal = 0;
    std::vector<FileGroup> similarImages;
    std::vector<LargeFile> largeFiles;
    std::vector<DownloadItem> downloads;
    std::vector<DevCacheItem> devCaches;
    uint64_t filesScanned = 0;
};

struct ClutterProgress {
    std::atomic<uint64_t> filesSeen{0};
    std::atomic<int> stage{0};  // 0 수집, 1 중복 비교, 2 이미지 비교, 3 다운로드, 4 개발 도구
    std::atomic<bool> cancel{false};
};

// 홈 폴더에서 중복 파일, 유사 이미지, 크고 오래된 파일, 다운로드 항목, 개발 도구 캐시를 찾는다.
// 중복·유사 이미지는 데스크탑/문서/다운로드/사진/동영상/음악 폴더만 본다.
ClutterReport scanClutter(const ClutterOptions& options, ClutterProgress& progress);

// 이미지 차이 해시 (64비트). 읽을 수 없으면 false.
bool imageDifferenceHash(const std::string& path, uint64_t& hash, double& aspect);

}  // namespace broomservice
