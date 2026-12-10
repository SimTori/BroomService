#include "DiskScanner.hpp"
#include "Util.hpp"

#include <fcntl.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>

#include <algorithm>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <set>
#include <thread>
#include <unordered_set>
#include <utility>

namespace broomservice {
namespace {

void sortChildren(DiskNode* node) {
    std::sort(node->children.begin(), node->children.end(),
              [](const auto& a, const auto& b) { return a->size > b->size; });
}

// 스캔이 끝난 뒤 하위 크기를 합산하고 정렬한다.
void sumTree(DiskNode* node) {
    if (!node->isDir) return;
    uint64_t size = 0, files = 0;
    for (auto& c : node->children) {
        sumTree(c.get());
        size += c->size;
        files += (c->isDir || c->isAggregate) ? c->fileCount : 1;
    }
    node->size = size;
    node->fileCount = files;
    sortChildren(node);
}

// 폴더 하나의 파일들 중 작은 것들을 "작은 파일 N개" 노드 하나로 묶어 메모리를 아낀다.
void aggregateSmallFiles(DiskNode* dir, uint64_t threshold) {
    size_t smallCount = 0;
    for (auto& c : dir->children)
        if (!c->isDir && c->size < threshold) ++smallCount;
    if (smallCount < 2) return;

    auto agg = std::make_unique<DiskNode>();
    agg->isAggregate = true;
    agg->parent = dir;
    std::vector<std::unique_ptr<DiskNode>> kept;
    kept.reserve(dir->children.size() - smallCount + 1);
    for (auto& c : dir->children) {
        if (!c->isDir && c->size < threshold) {
            agg->size += c->size;
            ++agg->fileCount;
        } else {
            kept.push_back(std::move(c));
        }
    }
    agg->name = "작은 파일 " + std::to_string(agg->fileCount) + "개";
    kept.push_back(std::move(agg));
    dir->children = std::move(kept);
}

struct Task {
    DiskNode* node;
    std::string path;
};

class ParallelScanner {
public:
    ParallelScanner(const DiskScanOptions& options, ScanProgress& progress, std::unordered_set<dev_t> devices)
        : options_(options), progress_(progress), devices_(std::move(devices)),
          excluded_(options.excludedPaths.begin(), options.excludedPaths.end()) {}

    void run(DiskNode* root, const std::string& rootPath) {
        push({root, rootPath});
        unsigned n = std::clamp(std::thread::hardware_concurrency(), 4u, 16u);
        std::vector<std::thread> threads;
        for (unsigned i = 0; i < n; ++i) threads.emplace_back([this] { worker(); });
        for (auto& t : threads) t.join();
    }

private:
    void push(Task t) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            queue_.push_back(std::move(t));
            ++pending_;
        }
        cv_.notify_one();
    }

    void worker() {
        while (true) {
            Task task;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                cv_.wait(lock, [&] { return !queue_.empty() || pending_ == 0; });
                if (queue_.empty()) return;  // pending_ == 0: 모든 작업 완료
                // 깊이 우선(LIFO)으로 처리하면 대기열이 작게 유지된다.
                task = std::move(queue_.back());
                queue_.pop_back();
            }
            if (!progress_.cancel.load(std::memory_order_relaxed)) scanDirectory(task);
            {
                std::lock_guard<std::mutex> lock(mutex_);
                if (--pending_ == 0) cv_.notify_all();
            }
        }
    }

    bool claimHardLink(dev_t dev, uint64_t ino) {
        std::lock_guard<std::mutex> lock(linkMutex_);
        return hardLinks_.insert({static_cast<uint64_t>(dev), ino}).second;
    }

    void scanDirectory(const Task& task) {
        int fd = open(task.path.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) {
            progress_.errors.fetch_add(1, std::memory_order_relaxed);
            return;
        }

        attrlist attrs{};
        attrs.bitmapcount = ATTR_BIT_MAP_COUNT;
        attrs.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID;
        attrs.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE;

        alignas(8) static thread_local char buffer[256 * 1024];
        std::vector<Task> subdirs;
        uint64_t filesHere = 0, bytesHere = 0;
        const std::string base = task.path == "/" ? std::string() : task.path;

        while (true) {
            if (progress_.cancel.load(std::memory_order_relaxed)) break;  // 큰 폴더 안에서도 바로 멈춘다
            int count = getattrlistbulk(fd, &attrs, buffer, sizeof buffer, 0);
            if (count <= 0) {
                if (count < 0) progress_.errors.fetch_add(1, std::memory_order_relaxed);
                break;
            }
            char* entry = buffer;
            for (int i = 0; i < count; ++i) {
                char* p = entry;
                uint32_t length;
                std::memcpy(&length, p, sizeof length);
                entry += length;
                p += sizeof(uint32_t);

                attribute_set_t returned;
                std::memcpy(&returned, p, sizeof returned);
                p += sizeof returned;

                std::string name;
                if (returned.commonattr & ATTR_CMN_NAME) {
                    attrreference_t ref;
                    std::memcpy(&ref, p, sizeof ref);
                    name.assign(p + ref.attr_dataoffset);  // NUL 종료 문자열
                    p += sizeof ref;
                }
                dev_t dev = 0;
                if (returned.commonattr & ATTR_CMN_DEVID) {
                    std::memcpy(&dev, p, sizeof dev);
                    p += sizeof dev;
                }
                fsobj_type_t type = VNON;
                if (returned.commonattr & ATTR_CMN_OBJTYPE) {
                    std::memcpy(&type, p, sizeof type);
                    p += sizeof type;
                }
                uint64_t fileId = 0;
                if (returned.commonattr & ATTR_CMN_FILEID) {
                    std::memcpy(&fileId, p, sizeof fileId);
                    p += sizeof fileId;
                }
                uint32_t links = 1;
                if (returned.fileattr & ATTR_FILE_LINKCOUNT) {
                    std::memcpy(&links, p, sizeof links);
                    p += sizeof links;
                }
                off_t alloc = 0;
                if (returned.fileattr & ATTR_FILE_ALLOCSIZE) {
                    std::memcpy(&alloc, p, sizeof alloc);
                    p += sizeof alloc;
                }
                if (name.empty()) continue;

                auto node = std::make_unique<DiskNode>();
                node->name = name;
                node->parent = task.node;

                if (type == VDIR) {
                    std::string childPath = base + "/" + name;
                    if (excluded_.count(childPath) || isExcludedPath(childPath) || (!devices_.empty() && !devices_.count(dev)))
                        continue;
                    node->isDir = true;
                    subdirs.push_back({node.get(), std::move(childPath)});
                } else {
                    uint64_t size = alloc > 0 ? static_cast<uint64_t>(alloc) : 0;
                    if (type == VREG && links > 1 && !claimHardLink(dev, fileId)) size = 0;  // 하드 링크 중복 제외
                    node->size = size;
                    ++filesHere;
                    bytesHere += size;
                }
                task.node->children.push_back(std::move(node));
            }
        }
        close(fd);

        aggregateSmallFiles(task.node, options_.smallFileThreshold);
        progress_.files.fetch_add(filesHere, std::memory_order_relaxed);
        progress_.bytes.fetch_add(bytesHere, std::memory_order_relaxed);
        if ((dirCounter_.fetch_add(1, std::memory_order_relaxed) & 255) == 0) progress_.setCurrentPath(task.path);
        for (auto& sub : subdirs) push(std::move(sub));
    }

    const DiskScanOptions& options_;
    ScanProgress& progress_;
    std::unordered_set<dev_t> devices_;
    std::set<std::string> excluded_;

    std::mutex mutex_;
    std::condition_variable cv_;
    std::deque<Task> queue_;
    size_t pending_ = 0;

    std::mutex linkMutex_;
    std::set<std::pair<uint64_t, uint64_t>> hardLinks_;
    std::atomic<uint64_t> dirCounter_{0};
};

}  // namespace

std::string DiskNode::path() const {
    if (!parent) return name;
    std::string base = parent->path();
    if (base.empty() || base.back() != '/') base += '/';
    return base + name;
}

void DiskNode::removeFromParent() {
    DiskNode* p = parent;
    if (!p) return;
    uint64_t removedSize = size;
    uint64_t removedFiles = (isDir || isAggregate) ? fileCount : 1;
    auto& siblings = p->children;
    auto it = std::find_if(siblings.begin(), siblings.end(), [this](const auto& c) { return c.get() == this; });
    if (it == siblings.end()) return;
    siblings.erase(it);  // this 해제됨
    for (DiskNode* a = p; a; a = a->parent) {
        a->size -= std::min(a->size, removedSize);
        a->fileCount -= std::min(a->fileCount, removedFiles);
        sortChildren(a);
    }
}

std::string ScanProgress::currentPath() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return current_;
}

void ScanProgress::setCurrentPath(const std::string& p) {
    std::lock_guard<std::mutex> lock(mutex_);
    current_ = p;
}

DiskScanOptions wholeDiskOptions() {
    DiskScanOptions o;
    // "/"와 데이터 볼륨은 펌링크로 연결되어 있다. 두 볼륨만 따라가고 그 밖의 마운트는 건너뛴다.
    o.stayOnVolume = false;
    o.excludedPaths = {"/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/cores"};
    return o;
}

std::unique_ptr<DiskNode> scanDisk(const std::string& rootPath, const DiskScanOptions& options, ScanProgress& progress) {
    auto root = std::make_unique<DiskNode>();
    root->name = rootPath;
    root->isDir = true;

    std::unordered_set<dev_t> devices;
    struct stat st;
    if (lstat(rootPath.c_str(), &st) != 0) return root;
    if (!S_ISDIR(st.st_mode)) {
        root->isDir = false;
        root->size = static_cast<uint64_t>(st.st_blocks) * 512ULL;
        return root;
    }
    devices.insert(st.st_dev);
    if (!options.stayOnVolume && stat("/System/Volumes/Data", &st) == 0) devices.insert(st.st_dev);

    ParallelScanner scanner(options, progress, std::move(devices));
    scanner.run(root.get(), rootPath);
    sumTree(root.get());
    return root;
}

}  // namespace broomservice
