#pragma once

#include <CoreFoundation/CoreFoundation.h>

#include <string>

namespace broomservice::cf {

// CoreFoundation 객체용 RAII 래퍼.
template <typename T>
class Ref {
public:
    Ref() = default;
    explicit Ref(T r) : r_(r) {}
    ~Ref() {
        if (r_) CFRelease(r_);
    }
    Ref(const Ref&) = delete;
    Ref& operator=(const Ref&) = delete;
    Ref(Ref&& o) noexcept : r_(o.r_) { o.r_ = nullptr; }
    Ref& operator=(Ref&& o) noexcept {
        if (this != &o) {
            if (r_) CFRelease(r_);
            r_ = o.r_;
            o.r_ = nullptr;
        }
        return *this;
    }
    T get() const { return r_; }
    explicit operator bool() const { return r_ != nullptr; }

private:
    T r_ = nullptr;
};

std::string toStd(CFStringRef s);
Ref<CFStringRef> fromStd(const std::string& s);
Ref<CFDictionaryRef> readPlist(const std::string& path);
std::string dictString(CFDictionaryRef dict, const char* key);

}  // namespace broomservice::cf
