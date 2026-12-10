#include "Json.hpp"

#include <cctype>
#include <cstdlib>

namespace broomservice::json {
namespace {

class Parser {
public:
    explicit Parser(std::string_view t) : t_(t) {}

    bool parseValue(Value& out, int depth = 0) {
        if (depth > 200) return false;
        skipWs();
        if (i_ >= t_.size()) return false;
        char c = t_[i_];
        if (c == '{') return parseObject(out, depth);
        if (c == '[') return parseArray(out, depth);
        if (c == '"') {
            out.type = Value::Type::String;
            return parseString(out.string);
        }
        if (literal("true")) {
            out.type = Value::Type::Bool;
            out.boolean = true;
            return true;
        }
        if (literal("false")) {
            out.type = Value::Type::Bool;
            return true;
        }
        if (literal("null")) return true;
        return parseNumber(out);
    }

    bool atEnd() {
        skipWs();
        return i_ == t_.size();
    }

private:
    void skipWs() {
        while (i_ < t_.size() && std::isspace(static_cast<unsigned char>(t_[i_]))) ++i_;
    }

    bool literal(std::string_view word) {
        if (t_.substr(i_, word.size()) != word) return false;
        i_ += word.size();
        return true;
    }

    bool parseNumber(Value& out) {
        size_t start = i_;
        while (i_ < t_.size() && (std::isdigit(static_cast<unsigned char>(t_[i_])) || t_[i_] == '-' || t_[i_] == '+' ||
                                  t_[i_] == '.' || t_[i_] == 'e' || t_[i_] == 'E'))
            ++i_;
        if (start == i_) return false;
        out.type = Value::Type::Number;
        out.number = std::strtod(std::string(t_.substr(start, i_ - start)).c_str(), nullptr);
        return true;
    }

    static void appendUtf8(std::string& s, unsigned cp) {
        if (cp < 0x80) {
            s += static_cast<char>(cp);
        } else if (cp < 0x800) {
            s += static_cast<char>(0xC0 | (cp >> 6));
            s += static_cast<char>(0x80 | (cp & 0x3F));
        } else if (cp < 0x10000) {
            s += static_cast<char>(0xE0 | (cp >> 12));
            s += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
            s += static_cast<char>(0x80 | (cp & 0x3F));
        } else {
            s += static_cast<char>(0xF0 | (cp >> 18));
            s += static_cast<char>(0x80 | ((cp >> 12) & 0x3F));
            s += static_cast<char>(0x80 | ((cp >> 6) & 0x3F));
            s += static_cast<char>(0x80 | (cp & 0x3F));
        }
    }

    bool hex4(unsigned& cp) {
        if (i_ + 4 > t_.size()) return false;
        cp = static_cast<unsigned>(std::strtoul(std::string(t_.substr(i_, 4)).c_str(), nullptr, 16));
        i_ += 4;
        return true;
    }

    bool parseString(std::string& out) {
        ++i_;  // opening quote
        while (i_ < t_.size()) {
            char c = t_[i_++];
            if (c == '"') return true;
            if (c != '\\') {
                out += c;
                continue;
            }
            if (i_ >= t_.size()) return false;
            char esc = t_[i_++];
            switch (esc) {
                case 'n': out += '\n'; break;
                case 't': out += '\t'; break;
                case 'r': out += '\r'; break;
                case 'b': out += '\b'; break;
                case 'f': out += '\f'; break;
                case 'u': {
                    unsigned cp;
                    if (!hex4(cp)) return false;
                    if (cp >= 0xD800 && cp <= 0xDBFF && t_.substr(i_, 2) == "\\u") {
                        i_ += 2;
                        unsigned lo;
                        if (!hex4(lo)) return false;
                        cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                    }
                    appendUtf8(out, cp);
                    break;
                }
                default: out += esc; break;
            }
        }
        return false;
    }

    bool parseArray(Value& out, int depth) {
        out.type = Value::Type::Array;
        ++i_;
        skipWs();
        if (i_ < t_.size() && t_[i_] == ']') {
            ++i_;
            return true;
        }
        while (true) {
            Value v;
            if (!parseValue(v, depth + 1)) return false;
            out.array.push_back(std::move(v));
            skipWs();
            if (i_ >= t_.size()) return false;
            if (t_[i_] == ',') {
                ++i_;
                continue;
            }
            if (t_[i_] == ']') {
                ++i_;
                return true;
            }
            return false;
        }
    }

    bool parseObject(Value& out, int depth) {
        out.type = Value::Type::Object;
        ++i_;
        skipWs();
        if (i_ < t_.size() && t_[i_] == '}') {
            ++i_;
            return true;
        }
        while (true) {
            skipWs();
            if (i_ >= t_.size() || t_[i_] != '"') return false;
            std::string key;
            if (!parseString(key)) return false;
            skipWs();
            if (i_ >= t_.size() || t_[i_] != ':') return false;
            ++i_;
            Value v;
            if (!parseValue(v, depth + 1)) return false;
            out.object[std::move(key)] = std::move(v);
            skipWs();
            if (i_ >= t_.size()) return false;
            if (t_[i_] == ',') {
                ++i_;
                continue;
            }
            if (t_[i_] == '}') {
                ++i_;
                return true;
            }
            return false;
        }
    }

    std::string_view t_;
    size_t i_ = 0;
};

}  // namespace

const Value* Value::get(const std::string& key) const {
    if (type != Type::Object) return nullptr;
    auto it = object.find(key);
    return it == object.end() ? nullptr : &it->second;
}

std::string Value::str(const std::string& key) const {
    const Value* v = get(key);
    return (v && v->type == Type::String) ? v->string : std::string();
}

std::optional<Value> parse(std::string_view text) {
    Parser p(text);
    Value v;
    if (!p.parseValue(v) || !p.atEnd()) return std::nullopt;
    return v;
}

}  // namespace broomservice::json
