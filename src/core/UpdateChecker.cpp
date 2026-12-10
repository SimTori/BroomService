#include "UpdateChecker.hpp"

#include <curl/curl.h>

#include <cctype>
#include <cstdio>
#include <mutex>
#include <optional>
#include <unordered_map>

#include "Json.hpp"
#include "Util.hpp"

namespace broomservice {
namespace {

size_t writeToString(char* data, size_t size, size_t count, void* user) {
    auto* out = static_cast<std::string*>(user);
    if (out->size() > 8 * 1024 * 1024) return 0;  // 비정상적으로 큰 응답은 중단
    out->append(data, size * count);
    return size * count;
}

std::optional<std::string> httpGet(const std::string& url) {
    static std::once_flag once;
    std::call_once(once, [] { curl_global_init(CURL_GLOBAL_DEFAULT); });

    CURL* curl = curl_easy_init();
    if (!curl) return std::nullopt;
    std::string body;
    curl_easy_setopt(curl, CURLOPT_URL, url.c_str());
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_MAXREDIRS, 5L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 15L);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 8L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_ACCEPT_ENCODING, "");
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "BroomService/1.0 Sparkle/2");
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, writeToString);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &body);
    CURLcode rc = curl_easy_perform(curl);
    long status = 0;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);
    curl_easy_cleanup(curl);
    if (rc != CURLE_OK || status < 200 || status >= 300) return std::nullopt;
    return body;
}

// <tag ...>text</tag> 의 text
std::string elementText(std::string_view block, std::string_view tag) {
    std::string open = "<" + std::string(tag);
    size_t pos = 0;
    while ((pos = block.find(open, pos)) != std::string_view::npos) {
        size_t after = pos + open.size();
        if (after < block.size() && (block[after] == '>' || std::isspace(static_cast<unsigned char>(block[after])))) {
            size_t gt = block.find('>', after);
            if (gt == std::string_view::npos) return {};
            if (block[gt - 1] == '/') return {};
            size_t end = block.find("</" + std::string(tag), gt);
            if (end == std::string_view::npos) return {};
            std::string text(block.substr(gt + 1, end - gt - 1));
            size_t b = text.find_first_not_of(" \t\r\n");
            size_t e = text.find_last_not_of(" \t\r\n");
            return b == std::string::npos ? std::string() : text.substr(b, e - b + 1);
        }
        pos = after;
    }
    return {};
}

// <enclosure ... name="value"> 의 value
std::string attribute(std::string_view block, std::string_view tag, std::string_view name) {
    size_t pos = block.find("<" + std::string(tag));
    if (pos == std::string_view::npos) return {};
    size_t end = block.find('>', pos);
    std::string_view element = block.substr(pos, end == std::string_view::npos ? std::string_view::npos : end - pos);
    std::string key = std::string(name) + "=";
    size_t k = 0;
    while ((k = element.find(key, k)) != std::string_view::npos) {
        if (k > 0 && !std::isspace(static_cast<unsigned char>(element[k - 1]))) {
            k += key.size();
            continue;
        }
        size_t q = k + key.size();
        if (q >= element.size()) return {};
        char quote = element[q];
        if (quote != '"' && quote != '\'') return {};
        size_t close = element.find(quote, q + 1);
        if (close == std::string_view::npos) return {};
        return std::string(element.substr(q + 1, close - q - 1));
    }
    return {};
}

struct AppcastItem {
    std::string version;
    std::string shortVersion;
    std::string url;
};

std::optional<AppcastItem> latestAppcastItem(const std::string& xml) {
    std::optional<AppcastItem> best;
    size_t pos = 0;
    while ((pos = xml.find("<item", pos)) != std::string::npos) {
        size_t end = xml.find("</item>", pos);
        if (end == std::string::npos) break;
        std::string_view block(xml.data() + pos, end - pos);
        pos = end;
        if (!elementText(block, "sparkle:channel").empty()) continue;  // 베타 채널 제외

        AppcastItem item;
        item.version = elementText(block, "sparkle:version");
        if (item.version.empty()) item.version = attribute(block, "enclosure", "sparkle:version");
        item.shortVersion = elementText(block, "sparkle:shortVersionString");
        if (item.shortVersion.empty()) item.shortVersion = attribute(block, "enclosure", "sparkle:shortVersionString");
        item.url = attribute(block, "enclosure", "url");
        if (item.version.empty() && item.shortVersion.empty()) continue;

        const std::string& key = item.version.empty() ? item.shortVersion : item.version;
        const std::string bestKey = best ? (best->version.empty() ? best->shortVersion : best->version) : std::string();
        if (!best || compareVersions(key, bestKey) > 0) best = item;
    }
    return best;
}

std::string displayVersion(const std::string& v) {
    // Homebrew 버전은 "7.2.22,175245" 같은 형식이 있다.
    size_t comma = v.find(',');
    return comma == std::string::npos ? v : v.substr(0, comma);
}

struct BrewCask {
    std::string token, installed, latest;
    bool outdated = false;
    std::vector<std::string> apps;  // Foo.app
};

std::vector<BrewCask> installedCasks() {
    std::vector<BrewCask> casks;
    std::string brew = findBrew();
    if (brew.empty()) return casks;
    std::string out = runCommand("HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 '" + brew +
                                 "' info --cask --installed --json=v2 2>/dev/null");
    auto root = json::parse(out);
    if (!root) return casks;
    const json::Value* list = root->get("casks");
    if (!list || !list->isArray()) return casks;
    for (const auto& c : list->array) {
        BrewCask cask;
        cask.token = c.str("token");
        cask.latest = c.str("version");
        cask.installed = c.str("installed");
        if (const auto* o = c.get("outdated")) cask.outdated = o->boolean;
        if (const auto* artifacts = c.get("artifacts"); artifacts && artifacts->isArray()) {
            for (const auto& a : artifacts->array) {
                const json::Value* apps = a.get("app");
                if (!apps || !apps->isArray()) continue;
                for (const auto& app : apps->array)
                    if (app.isString()) cask.apps.push_back(app.string);
            }
        }
        casks.push_back(std::move(cask));
    }
    return casks;
}

}  // namespace

std::string findBrew() {
    for (const char* p : {"/opt/homebrew/bin/brew", "/usr/local/bin/brew"})
        if (pathExists(p)) return p;
    return {};
}

const char* sourceName(UpdateInfo::Source s) {
    switch (s) {
        case UpdateInfo::Source::Sparkle: return "앱 자체 업데이트";
        case UpdateInfo::Source::AppStore: return "App Store";
        case UpdateInfo::Source::Homebrew: return "Homebrew";
    }
    return "";
}

int compareVersions(const std::string& a, const std::string& b) {
    auto tokenize = [](const std::string& s) {
        std::vector<std::string> parts;
        std::string cur;
        auto flush = [&] {
            if (!cur.empty()) parts.push_back(cur);
            cur.clear();
        };
        for (char c : s) {
            if (std::isdigit(static_cast<unsigned char>(c))) {
                if (!cur.empty() && !std::isdigit(static_cast<unsigned char>(cur.back()))) flush();
                cur += c;
            } else if (std::isalpha(static_cast<unsigned char>(c))) {
                if (!cur.empty() && std::isdigit(static_cast<unsigned char>(cur.back()))) flush();
                cur += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
            } else {
                flush();
            }
        }
        flush();
        return parts;
    };
    auto pa = tokenize(a), pb = tokenize(b);
    size_t n = std::max(pa.size(), pb.size());
    for (size_t i = 0; i < n; ++i) {
        std::string x = i < pa.size() ? pa[i] : "0";
        std::string y = i < pb.size() ? pb[i] : "0";
        bool xd = std::isdigit(static_cast<unsigned char>(x[0])), yd = std::isdigit(static_cast<unsigned char>(y[0]));
        if (xd && yd) {
            x.erase(0, std::min(x.find_first_not_of('0'), x.size() - 1));
            y.erase(0, std::min(y.find_first_not_of('0'), y.size() - 1));
            if (x.size() != y.size()) return x.size() < y.size() ? -1 : 1;
            if (int c = x.compare(y)) return c < 0 ? -1 : 1;
        } else if (xd != yd) {
            return xd ? 1 : -1;  // 1.0 > 1.0b1
        } else if (int c = x.compare(y)) {
            return c < 0 ? -1 : 1;
        }
    }
    return 0;
}

UpdateReport checkForUpdates(const std::vector<AppInfo>& apps, const std::atomic<bool>* cancel) {
    UpdateReport report;
    std::mutex mutex;

    // 1) Homebrew cask: 설치된 앱과 이름으로 연결한다.
    std::unordered_map<std::string, const AppInfo*> byFile;
    for (const auto& app : apps) byFile[basename(app.path)] = &app;
    std::unordered_map<std::string, bool> handled;  // app path
    for (const auto& cask : installedCasks()) {
        const AppInfo* app = nullptr;
        for (const auto& file : cask.apps)
            if (auto it = byFile.find(file); it != byFile.end()) app = it->second;
        if (app) handled[app->path] = true;
        ++report.checkedCount;
        if (!cask.outdated) continue;
        UpdateInfo u;
        u.source = UpdateInfo::Source::Homebrew;
        u.caskToken = cask.token;
        u.appName = app ? app->name : cask.token;
        u.appPath = app ? app->path : std::string();
        u.currentVersion = displayVersion(cask.installed);
        u.latestVersion = displayVersion(cask.latest);
        report.updates.push_back(std::move(u));
    }

    // 2) App Store / Sparkle: 네트워크로 확인
    std::vector<const AppInfo*> pending;
    for (const auto& app : apps) {
        if (app.isApple || handled.count(app.path) || app.bundleId.empty()) continue;
        if (app.fromAppStore || !app.sparkleFeed.empty()) pending.push_back(&app);
    }

    parallelFor(
        pending.size(),
        [&](size_t i) {
            if (cancel && cancel->load()) return;
            const AppInfo& app = *pending[i];
            std::optional<UpdateInfo> found;
            bool checked = false;

            if (app.fromAppStore) {
                if (auto body = httpGet("https://itunes.apple.com/lookup?bundleId=" + app.bundleId)) {
                    if (auto root = json::parse(*body)) {
                        const json::Value* results = root->get("results");
                        if (results && results->isArray() && !results->array.empty()) {
                            checked = true;
                            const auto& r = results->array.front();
                            std::string latest = r.str("version");
                            if (!latest.empty() && compareVersions(latest, app.version) > 0) {
                                UpdateInfo u;
                                u.source = UpdateInfo::Source::AppStore;
                                u.latestVersion = latest;
                                u.link = r.str("trackViewUrl");
                                found = u;
                            }
                        }
                    }
                }
            } else if (auto xml = httpGet(app.sparkleFeed)) {
                if (auto item = latestAppcastItem(*xml)) {
                    checked = true;
                    bool newer = (!item->version.empty() && !app.build.empty())
                                     ? compareVersions(item->version, app.build) > 0
                                     : compareVersions(item->shortVersion, app.version) > 0;
                    // 빌드 번호 체계가 다른 경우 표시 버전으로 한 번 더 확인
                    if (newer && !item->shortVersion.empty() && !app.version.empty() &&
                        compareVersions(item->shortVersion, app.version) < 0)
                        newer = false;
                    if (newer) {
                        UpdateInfo u;
                        u.source = UpdateInfo::Source::Sparkle;
                        u.latestVersion = item->shortVersion.empty() ? item->version : item->shortVersion;
                        u.link = item->url;
                        found = u;
                    }
                }
            }

            std::lock_guard<std::mutex> lock(mutex);
            if (checked) ++report.checkedCount;
            if (found) {
                found->appName = app.name;
                found->appPath = app.path;
                found->currentVersion = app.version.empty() ? app.build : app.version;
                report.updates.push_back(std::move(*found));
            }
        },
        12);

    std::sort(report.updates.begin(), report.updates.end(),
              [](const UpdateInfo& a, const UpdateInfo& b) { return toLower(a.appName) < toLower(b.appName); });
    return report;
}

}  // namespace broomservice
