#include "CFUtil.hpp"

#include <fstream>
#include <iterator>
#include <vector>

namespace broomservice::cf {

std::string toStd(CFStringRef s) {
    if (!s) return {};
    if (const char* fast = CFStringGetCStringPtr(s, kCFStringEncodingUTF8)) return fast;
    CFIndex len = CFStringGetLength(s);
    CFIndex max = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
    std::string buf(static_cast<size_t>(max), '\0');
    if (!CFStringGetCString(s, buf.data(), max, kCFStringEncodingUTF8)) return {};
    buf.resize(std::char_traits<char>::length(buf.c_str()));
    return buf;
}

Ref<CFStringRef> fromStd(const std::string& s) {
    return Ref<CFStringRef>(CFStringCreateWithBytes(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(s.data()),
                                                    static_cast<CFIndex>(s.size()), kCFStringEncodingUTF8, false));
}

Ref<CFDictionaryRef> readPlist(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) return {};
    std::vector<char> bytes((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (bytes.empty()) return {};
    Ref<CFDataRef> data(CFDataCreate(kCFAllocatorDefault, reinterpret_cast<const UInt8*>(bytes.data()),
                                     static_cast<CFIndex>(bytes.size())));
    if (!data) return {};
    CFPropertyListRef plist =
        CFPropertyListCreateWithData(kCFAllocatorDefault, data.get(), kCFPropertyListImmutable, nullptr, nullptr);
    if (!plist) return {};
    if (CFGetTypeID(plist) != CFDictionaryGetTypeID()) {
        CFRelease(plist);
        return {};
    }
    return Ref<CFDictionaryRef>(static_cast<CFDictionaryRef>(plist));
}

std::string dictString(CFDictionaryRef dict, const char* key) {
    if (!dict) return {};
    Ref<CFStringRef> k(CFStringCreateWithCString(kCFAllocatorDefault, key, kCFStringEncodingUTF8));
    CFTypeRef v = CFDictionaryGetValue(dict, k.get());
    if (!v) return {};
    if (CFGetTypeID(v) == CFStringGetTypeID()) return toStd(static_cast<CFStringRef>(v));
    if (CFGetTypeID(v) == CFNumberGetTypeID()) {
        long long n = 0;
        CFNumberGetValue(static_cast<CFNumberRef>(v), kCFNumberLongLongType, &n);
        return std::to_string(n);
    }
    return {};
}

}  // namespace broomservice::cf
