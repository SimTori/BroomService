#pragma once

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace broomservice {

// 바이트 수를 Finder와 같은 10진 단위(KB = 1000)로 표시한다.
std::string formatBytes(uint64_t bytes);
// 메모리는 활동 모니터처럼 2진 단위(1 GB = 1024 MB)로 표시한다.
std::string formatMemory(uint64_t bytes);

std::string homeDirectory();
std::string toLower(std::string_view s);
std::vector<std::string> split(std::string_view s, char sep);
std::string basename(std::string_view path);

inline bool startsWith(std::string_view s, std::string_view prefix) {
    return s.size() >= prefix.size() && s.compare(0, prefix.size(), prefix) == 0;
}

inline bool endsWith(std::string_view s, std::string_view suffix) {
    return s.size() >= suffix.size() && s.compare(s.size() - suffix.size(), suffix.size(), suffix) == 0;
}

// 디렉터리(또는 파일)가 디스크에서 실제로 차지하는 크기.
uint64_t allocatedSize(const std::string& path, const std::atomic<bool>* cancel = nullptr);

bool pathExists(const std::string& path);

// 스캔에서 빼는 경로. 사용자가 "제외"로 정한 폴더와, 언제나 빼는 사진 보관함(.photoslibrary 등).
// 모든 스캐너(폴더 탐색, 디스크 용량, 크기 계산)가 이 목록을 따른다.
void setExcludedPaths(std::vector<std::string> paths);
bool isExcludedPath(std::string_view path);

// 셸 명령을 실행하고 표준 출력을 돌려준다.
std::string runCommand(const std::string& cmd);
// 셸에 안전하게 넘길 수 있도록 작은따옴표로 감싼다.
std::string shellQuote(const std::string& s);

// [0, count) 구간을 여러 스레드로 나눠 처리한다.
template <typename Fn>
void parallelFor(size_t count, Fn&& fn, unsigned maxThreads = 8) {
    if (count == 0) return;
    unsigned hw = std::max(1u, std::thread::hardware_concurrency());
    unsigned n = static_cast<unsigned>(std::min<size_t>({count, static_cast<size_t>(hw), static_cast<size_t>(maxThreads)}));
    std::atomic<size_t> next{0};
    auto worker = [&] {
        for (size_t i; (i = next.fetch_add(1)) < count;) fn(i);
    };
    std::vector<std::thread> threads;
    threads.reserve(n);
    for (unsigned t = 1; t < n; ++t) threads.emplace_back(worker);
    worker();
    for (auto& t : threads) t.join();
}

}  // namespace broomservice
