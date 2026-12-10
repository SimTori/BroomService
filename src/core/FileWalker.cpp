#include "FileWalker.hpp"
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
#include <mutex>
#include <thread>

#ifndef SF_DATALESS
#define SF_DATALESS 0x40000000
#endif

namespace broomservice {
namespace {

template <typename T>
T take(char*& p) {
    T v;
    std::memcpy(&v, p, sizeof v);
    p += sizeof v;
    return v;
}

class Walker {
public:
    explicit Walker(const WalkOptions& o) : opt_(o) {}

    std::vector<FileRecord> run(const std::vector<std::string>& roots) {
        for (const auto& r : roots) {
            struct stat st;
            if (!isExcludedPath(r) && stat(r.c_str(), &st) == 0 && S_ISDIR(st.st_mode)) push(r);
        }
        unsigned n = std::clamp(std::thread::hardware_concurrency(), 4u, 12u);
        std::vector<std::thread> threads;
        for (unsigned i = 0; i < n; ++i) threads.emplace_back([this] { worker(); });
        for (auto& t : threads) t.join();
        return std::move(results_);
    }

private:
    void push(std::string dir) {
        {
            std::lock_guard<std::mutex> lock(mutex_);
            queue_.push_back(std::move(dir));
            ++pending_;
        }
        cv_.notify_one();
    }

    void worker() {
        while (true) {
            std::string dir;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                cv_.wait(lock, [&] { return !queue_.empty() || pending_ == 0; });
                if (queue_.empty()) return;
                dir = std::move(queue_.back());
                queue_.pop_back();
            }
            if (!(opt_.cancel && opt_.cancel->load(std::memory_order_relaxed))) scan(dir);
            {
                std::lock_guard<std::mutex> lock(mutex_);
                if (--pending_ == 0) cv_.notify_all();
            }
        }
    }

    void scan(const std::string& dir) {
        int fd = open(dir.c_str(), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) return;

        attrlist attrs{};
        attrs.bitmapcount = ATTR_BIT_MAP_COUNT;
        // 버퍼 안의 순서는 비트 값 순서: NAME, OBJTYPE, MODTIME, ACCTIME, FLAGS, FILEID
        attrs.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME |
                           ATTR_CMN_ACCTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID;
        attrs.fileattr = ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH;

        alignas(8) static thread_local char buffer[256 * 1024];
        std::vector<std::string> subdirs;
        std::vector<FileRecord> found;
        uint64_t seen = 0;
        const std::string base = dir == "/" ? std::string() : dir;

        while (true) {
            // 항목이 수십만 개인 폴더도 있으므로 폴더 안에서도 중지 요청을 확인한다
            if (opt_.cancel && opt_.cancel->load(std::memory_order_relaxed)) break;
            int count = getattrlistbulk(fd, &attrs, buffer, sizeof buffer, 0);
            if (count <= 0) break;
            char* entry = buffer;
            for (int i = 0; i < count; ++i) {
                char* p = entry;
                uint32_t length;
                std::memcpy(&length, p, sizeof length);
                entry += length;
                p += sizeof(uint32_t);
                auto returned = take<attribute_set_t>(p);

                std::string name;
                if (returned.commonattr & ATTR_CMN_NAME) {
                    attrreference_t ref;
                    std::memcpy(&ref, p, sizeof ref);
                    name.assign(p + ref.attr_dataoffset);
                    p += sizeof ref;
                }
                fsobj_type_t type = VNON;
                if (returned.commonattr & ATTR_CMN_OBJTYPE) type = take<fsobj_type_t>(p);
                timespec mtime{}, atime{};
                if (returned.commonattr & ATTR_CMN_MODTIME) mtime = take<timespec>(p);
                if (returned.commonattr & ATTR_CMN_ACCTIME) atime = take<timespec>(p);
                uint32_t flags = 0;
                if (returned.commonattr & ATTR_CMN_FLAGS) flags = take<uint32_t>(p);
                uint64_t fileId = 0;
                if (returned.commonattr & ATTR_CMN_FILEID) fileId = take<uint64_t>(p);
                off_t alloc = 0, length64 = 0;
                if (returned.fileattr & ATTR_FILE_ALLOCSIZE) alloc = take<off_t>(p);
                if (returned.fileattr & ATTR_FILE_DATALENGTH) length64 = take<off_t>(p);
                if (name.empty()) continue;

                std::string path = base + "/" + name;
                if (type == VDIR) {
                    if ((!opt_.skipDirectory || !opt_.skipDirectory(dir, name)) && !isExcludedPath(path))
                        subdirs.push_back(std::move(path));
                    continue;
                }
                if (type != VREG) continue;
                ++seen;
                if (flags & SF_DATALESS) continue;  // iCloud에만 있는 파일 (읽으면 다운로드됨)
                FileRecord rec;
                rec.path = std::move(path);
                rec.size = length64 > 0 ? static_cast<uint64_t>(length64) : 0;
                rec.allocated = alloc > 0 ? static_cast<uint64_t>(alloc) : 0;
                rec.fileId = fileId;
                rec.mtime = mtime.tv_sec;
                rec.atime = atime.tv_sec;
                if (!opt_.keep || opt_.keep(rec)) found.push_back(std::move(rec));
            }
        }
        close(fd);

        if (opt_.filesSeen) opt_.filesSeen->fetch_add(seen, std::memory_order_relaxed);
        if (!found.empty()) {
            std::lock_guard<std::mutex> lock(resultMutex_);
            for (auto& f : found) results_.push_back(std::move(f));
        }
        for (auto& s : subdirs) push(std::move(s));
    }

    const WalkOptions& opt_;
    std::mutex mutex_;
    std::condition_variable cv_;
    std::deque<std::string> queue_;
    size_t pending_ = 0;
    std::mutex resultMutex_;
    std::vector<FileRecord> results_;
};

}  // namespace

std::vector<FileRecord> walkFiles(const std::vector<std::string>& roots, const WalkOptions& options) {
    Walker w(options);
    return w.run(roots);
}

}  // namespace broomservice
