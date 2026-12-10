#pragma once

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace broomservice::json {

// 업데이트 확인 응답 처리에 필요한 만큼만 구현한 작은 JSON 파서.
struct Value {
    enum class Type { Null, Bool, Number, String, Array, Object };
    Type type = Type::Null;
    bool boolean = false;
    double number = 0;
    std::string string;
    std::vector<Value> array;
    std::map<std::string, Value> object;

    const Value* get(const std::string& key) const;
    std::string str(const std::string& key) const;  // 문자열 필드, 없으면 ""
    bool isArray() const { return type == Type::Array; }
    bool isObject() const { return type == Type::Object; }
    bool isString() const { return type == Type::String; }
};

std::optional<Value> parse(std::string_view text);

}  // namespace broomservice::json
