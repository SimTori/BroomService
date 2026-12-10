#include "Spotlight.hpp"

#include "CFUtil.hpp"

namespace broomservice::spotlight {
namespace {

cf::Ref<CFTypeRef> attributeValue(const std::string& path, CFStringRef attribute) {
    auto p = cf::fromStd(path);
    if (!p) return {};
    cf::Ref<MDItemRef> item(MDItemCreate(kCFAllocatorDefault, p.get()));
    if (!item) return {};
    return cf::Ref<CFTypeRef>(MDItemCopyAttribute(item.get(), attribute));
}

}  // namespace

int64_t date(const std::string& path, CFStringRef attribute) {
    auto value = attributeValue(path, attribute);
    if (!value || CFGetTypeID(value.get()) != CFDateGetTypeID()) return 0;
    return static_cast<int64_t>(CFDateGetAbsoluteTime(static_cast<CFDateRef>(value.get())) +
                                kCFAbsoluteTimeIntervalSince1970);
}

std::vector<std::string> strings(const std::string& path, CFStringRef attribute) {
    std::vector<std::string> out;
    auto value = attributeValue(path, attribute);
    if (!value || CFGetTypeID(value.get()) != CFArrayGetTypeID()) return out;
    auto array = static_cast<CFArrayRef>(value.get());
    for (CFIndex i = 0; i < CFArrayGetCount(array); ++i) {
        CFTypeRef v = CFArrayGetValueAtIndex(array, i);
        if (v && CFGetTypeID(v) == CFStringGetTypeID()) out.push_back(cf::toStd(static_cast<CFStringRef>(v)));
    }
    return out;
}

}  // namespace broomservice::spotlight
