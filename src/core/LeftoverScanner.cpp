#include "LeftoverScanner.hpp"

#include <dirent.h>

#include <cctype>

#include "Util.hpp"

namespace broomservice {
namespace {

enum class Kind {
    Any,             // 폴더/파일 이름이 곧 번들 ID
    PlistFile,       // com.foo.bar.plist
    ByHostPlist,     // com.foo.bar.<UUID>.plist
    SavedState,      // com.foo.bar.savedState
    GroupContainer,  // TEAMID.com.foo.bar / group.com.foo.bar
};

struct Location {
    const char* subdir;
    const char* category;
    Kind kind;
    bool safeToAutoSelect;  // 지워도 앱 데이터가 사라지지 않는 위치
};

const Location kLocations[] = {
    {"Caches", "캐시", Kind::Any, true},
    {"Logs", "로그", Kind::Any, true},
    {"Saved Application State", "저장된 앱 상태", Kind::SavedState, true},
    {"HTTPStorages", "HTTP 저장소", Kind::Any, true},
    {"WebKit", "WebKit 데이터", Kind::Any, true},
    {"Cookies", "쿠키", Kind::Any, true},
    {"Preferences", "환경설정", Kind::PlistFile, true},
    {"Preferences/ByHost", "환경설정", Kind::ByHostPlist, true},
    {"Application Support", "앱 지원 파일", Kind::Any, false},
    {"Containers", "컨테이너", Kind::Any, false},
    {"Group Containers", "그룹 컨테이너", Kind::GroupContainer, false},
    {"Application Scripts", "앱 스크립트", Kind::Any, false},
    {"LaunchAgents", "실행 에이전트", Kind::PlistFile, false},
};

void stripSuffix(std::string& s, std::string_view suffix) {
    if (endsWith(s, suffix)) s.resize(s.size() - suffix.size());
}

bool isUuidLike(std::string_view s) {
    if (s.size() != 36) return false;
    for (size_t i = 0; i < s.size(); ++i) {
        bool dash = (i == 8 || i == 13 || i == 18 || i == 23);
        if (dash ? s[i] != '-' : !std::isxdigit(static_cast<unsigned char>(s[i]))) return false;
    }
    return true;
}

bool isTeamId(std::string_view s) {
    if (s.size() != 10) return false;
    for (char c : s)
        if (!std::isupper(static_cast<unsigned char>(c)) && !std::isdigit(static_cast<unsigned char>(c))) return false;
    return true;
}

// 엔트리 이름에서 번들 ID 후보를 뽑아낸다 (소문자).
std::string candidateId(const std::string& entryName, Kind kind) {
    std::string s = entryName;
    switch (kind) {
        case Kind::PlistFile:
            if (!endsWith(s, ".plist")) return {};
            stripSuffix(s, ".plist");
            break;
        case Kind::ByHostPlist: {
            if (!endsWith(s, ".plist")) return {};
            stripSuffix(s, ".plist");
            size_t dot = s.rfind('.');
            if (dot != std::string::npos && (isUuidLike(std::string_view(s).substr(dot + 1)) ||
                                             s.size() - dot - 1 == 12 || s.size() - dot - 1 == 36))
                s.resize(dot);
            break;
        }
        case Kind::SavedState:
            stripSuffix(s, ".savedState");
            break;
        case Kind::GroupContainer: {
            size_t dot = s.find('.');
            if (dot != std::string::npos && isTeamId(std::string_view(s).substr(0, dot))) s = s.substr(dot + 1);
            if (startsWith(s, "group.")) s = s.substr(6);
            else if (startsWith(s, "groups.")) s = s.substr(7);
            break;
        }
        case Kind::Any:
            stripSuffix(s, ".binarycookies");
            stripSuffix(s, ".plist");
            break;
    }
    return toLower(s);
}

bool isSystemId(const std::string& id) {
    return startsWith(id, "com.apple.") || startsWith(id, "apple.") || id == "com.apple" ||
           startsWith(id, "systemgroup.") || startsWith(id, "group.com.apple.");
}

template <typename Fn>
void forEachEntry(const std::string& dir, Fn&& fn) {
    DIR* d = opendir(dir.c_str());
    if (!d) return;
    while (dirent* e = readdir(d)) {
        std::string name = e->d_name;
        if (name == "." || name == ".." || name == ".DS_Store" || name == ".localized") continue;
        fn(name);
    }
    closedir(d);
}

std::string vendorOf(const std::string& id) {
    size_t first = id.find('.');
    if (first == std::string::npos) return id;
    size_t second = id.find('.', first + 1);
    return second == std::string::npos ? id : id.substr(0, second);
}

}  // namespace

bool looksLikeBundleId(const std::string& id) {
    if (id.empty() || id.find(' ') != std::string::npos || id.find('/') != std::string::npos) return false;
    auto parts = split(id, '.');
    for (const auto& p : parts)
        if (p.empty()) return false;
    const std::string& tld = parts[0];
    bool alphaTld = tld.size() >= 2 && tld.size() <= 6 &&
                    std::all_of(tld.begin(), tld.end(), [](char c) { return std::isalpha(static_cast<unsigned char>(c)); });
    if (!alphaTld) return false;
    if (parts.size() >= 3) return true;
    return parts.size() == 2 && (tld == "com" || tld == "org" || tld == "net" || tld == "io");
}

void InstalledIndex::add(const std::string& bundleId) {
    if (bundleId.empty()) return;
    std::string id = toLower(bundleId);
    ids_.insert(id);
    vendors_.insert(vendorOf(id));
    for (size_t pos = id.find('.'); pos != std::string::npos; pos = id.find('.', pos + 1))
        prefixes_.insert(id.substr(0, pos));
}

void InstalledIndex::add(const AppInfo& app) {
    add(app.bundleId);
    for (const auto& id : app.nestedBundleIds) add(id);
}

bool InstalledIndex::isInstalled(const std::string& id) const {
    if (ids_.count(id) || prefixes_.count(id)) return true;
    // com.foo.app.helper 처럼 설치된 ID 아래에 붙은 경우
    for (size_t pos = id.rfind('.'); pos != std::string::npos && pos > 0; pos = id.rfind('.', pos - 1)) {
        std::string prefix = id.substr(0, pos);
        if (std::count(prefix.begin(), prefix.end(), '.') < 2) break;
        if (ids_.count(prefix)) return true;
    }
    return false;
}

bool InstalledIndex::vendorInstalled(const std::string& id) const { return vendors_.count(vendorOf(id)) > 0; }

std::vector<Leftover> scanLeftovers(const InstalledIndex& index, const std::atomic<bool>* cancel) {
    const std::string library = homeDirectory() + "/Library";
    std::vector<Leftover> found;

    for (const auto& loc : kLocations) {
        std::string dir = library + "/" + loc.subdir;
        forEachEntry(dir, [&](const std::string& name) {
            std::string id = candidateId(name, loc.kind);
            if (!looksLikeBundleId(id) || isSystemId(id) || index.isInstalled(id)) return;
            Leftover item;
            item.path = dir + "/" + name;
            item.name = name;
            item.category = loc.category;
            item.ownerId = id;
            item.confidence = index.vendorInstalled(id) ? Leftover::Confidence::Medium : Leftover::Confidence::High;
            item.selectByDefault = loc.safeToAutoSelect && item.confidence == Leftover::Confidence::High;
            found.push_back(std::move(item));
        });
    }

    parallelFor(found.size(), [&](size_t i) {
        if (cancel && cancel->load()) return;
        found[i].sizeBytes = allocatedSize(found[i].path, cancel);
    });

    std::sort(found.begin(), found.end(), [](const Leftover& a, const Leftover& b) { return a.sizeBytes > b.sizeBytes; });
    return found;
}

std::vector<Leftover> findRelatedFiles(const AppInfo& app) {
    std::vector<Leftover> found;
    if (app.bundleId.empty() || app.isApple) return found;

    std::vector<std::string> ids;
    ids.push_back(toLower(app.bundleId));
    for (const auto& n : app.nestedBundleIds) ids.push_back(toLower(n));
    const std::string lowerName = toLower(app.name);

    auto matches = [&](const std::string& candidate) {
        for (const auto& id : ids) {
            if (candidate == id) return true;
            if (startsWith(candidate, id + ".")) return true;
        }
        return false;
    };

    const std::string library = homeDirectory() + "/Library";
    for (const auto& loc : kLocations) {
        std::string dir = library + "/" + loc.subdir;
        bool nameMatchAllowed = loc.kind == Kind::Any && std::string_view(loc.subdir) != "Containers";
        forEachEntry(dir, [&](const std::string& name) {
            std::string id = candidateId(name, loc.kind);
            bool hit = matches(id) || (nameMatchAllowed && lowerName.size() >= 3 && toLower(name) == lowerName);
            if (!hit) return;
            Leftover item;
            item.path = dir + "/" + name;
            item.name = name;
            item.category = loc.category;
            item.ownerId = app.bundleId;
            item.selectByDefault = true;
            found.push_back(std::move(item));
        });
    }

    parallelFor(found.size(), [&](size_t i) { found[i].sizeBytes = allocatedSize(found[i].path); });
    return found;
}

}  // namespace broomservice
