#pragma once

#include <CoreServices/CoreServices.h>

#include <cstdint>
#include <string>
#include <vector>

namespace broomservice::spotlight {

// Spotlight 메타데이터의 날짜 속성 (unix time, 없으면 0)
int64_t date(const std::string& path, CFStringRef attribute);
// 문자열 배열 속성 (예: kMDItemWhereFroms)
std::vector<std::string> strings(const std::string& path, CFStringRef attribute);

}  // namespace broomservice::spotlight
