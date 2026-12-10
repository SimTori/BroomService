#include "SystemItems.hpp"

#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <unistd.h>

#include <algorithm>
#include <map>
#include <sstream>

#include "CFUtil.hpp"
#include "Util.hpp"

namespace broomservice {
namespace {

std::vector<std::string> listDir(const std::string& dir) {
    std::vector<std::string> out;
    DIR* d = opendir(dir.c_str());
    if (!d) return out;
    while (dirent* e = readdir(d)) {
        std::string n = e->d_name;
        if (n.empty() || n[0] == '.') continue;
        out.push_back(n);
    }
    closedir(d);
    std::sort(out.begin(), out.end());
    return out;
}

// launchctl print-disabled 출력: "label" => disabled|enabled|true|false
std::map<std::string, bool> parseDisabled(const std::string& text) {
    std::map<std::string, bool> out;
    std::istringstream in(text);
    std::string line;
    while (std::getline(in, line)) {
        size_t q1 = line.find('"');
        size_t q2 = q1 == std::string::npos ? q1 : line.find('"', q1 + 1);
        size_t arrow = line.find("=>");
        if (q2 == std::string::npos || arrow == std::string::npos) continue;
        std::string label = line.substr(q1 + 1, q2 - q1 - 1);
        std::string value = line.substr(arrow + 2);
        out[label] = value.find("disabled") != std::string::npos || value.find("true") != std::string::npos;
    }
    return out;
}

// launchctl list 출력: PID \t Status \t Label
std::map<std::string, int> parseRunning(const std::string& text) {
    std::map<std::string, int> out;
    std::istringstream in(text);
    std::string line;
    std::getline(in, line);  // 헤더
    while (std::getline(in, line)) {
        auto cols = split(line, '\t');
        if (cols.size() < 3) continue;
        out[cols[2]] = cols[0] == "-" ? 0 : std::atoi(cols[0].c_str());
    }
    return out;
}

std::string enclosingApp(const std::string& path) {
    size_t pos = path.find(".app/");
    if (pos == std::string::npos) return {};
    return path.substr(0, pos + 4);
}

bool readItem(const std::string& plistPath, LaunchItem::Scope scope, LaunchItem& item) {
    auto plist = cf::readPlist(plistPath);
    if (!plist) return false;
    item.plistPath = plistPath;
    item.scope = scope;
    item.label = cf::dictString(plist.get(), "Label");
    if (item.label.empty()) {
        item.label = basename(plistPath);
        if (endsWith(item.label, ".plist")) item.label.resize(item.label.size() - 6);
    }
    item.program = cf::dictString(plist.get(), "Program");
    if (item.program.empty()) {
        auto key = cf::fromStd("ProgramArguments");
        CFTypeRef args = CFDictionaryGetValue(plist.get(), key.get());
        if (args && CFGetTypeID(args) == CFArrayGetTypeID() && CFArrayGetCount(static_cast<CFArrayRef>(args)) > 0) {
            CFTypeRef first = CFArrayGetValueAtIndex(static_cast<CFArrayRef>(args), 0);
            if (first && CFGetTypeID(first) == CFStringGetTypeID()) item.program = cf::toStd(static_cast<CFStringRef>(first));
        }
    }
    // SMAppService 항목은 BundleProgram (앱 번들 기준 상대 경로)을 쓴다
    if (item.program.empty()) item.program = cf::dictString(plist.get(), "BundleProgram");
    item.appPath = enclosingApp(item.program);
    if (item.appPath.empty()) item.appPath = enclosingApp(plistPath);
    if (!item.appPath.empty()) {
        std::string app = basename(item.appPath);
        item.displayName = app.substr(0, app.size() - 4);
    }
    return true;
}

}  // namespace

const char* scopeName(LaunchItem::Scope s) {
    switch (s) {
        case LaunchItem::Scope::UserAgent: return "사용자 에이전트";
        case LaunchItem::Scope::GlobalAgent: return "모든 사용자 에이전트";
        case LaunchItem::Scope::Daemon: return "시스템 데몬";
        case LaunchItem::Scope::Embedded: return "앱 내장 항목";
    }
    return "";
}

std::vector<LaunchItem> scanLaunchItems() {
    std::vector<LaunchItem> items;
    const std::string uid = std::to_string(getuid());
    auto userDisabled = parseDisabled(runCommand("/bin/launchctl print-disabled gui/" + uid + " 2>/dev/null"));
    auto systemDisabled = parseDisabled(runCommand("/bin/launchctl print-disabled system 2>/dev/null"));
    auto running = parseRunning(runCommand("/bin/launchctl list 2>/dev/null"));

    struct Source {
        std::string dir;
        LaunchItem::Scope scope;
    };
    const Source sources[] = {
        {homeDirectory() + "/Library/LaunchAgents", LaunchItem::Scope::UserAgent},
        {"/Library/LaunchAgents", LaunchItem::Scope::GlobalAgent},
        {"/Library/LaunchDaemons", LaunchItem::Scope::Daemon},
    };
    for (const auto& src : sources) {
        for (const auto& name : listDir(src.dir)) {
            if (!endsWith(name, ".plist")) continue;
            LaunchItem item;
            if (!readItem(src.dir + "/" + name, src.scope, item)) continue;
            if (startsWith(item.label, "com.apple.")) continue;
            const auto& disabledMap = src.scope == LaunchItem::Scope::Daemon ? systemDisabled : userDisabled;
            if (auto it = disabledMap.find(item.label); it != disabledMap.end()) item.disabled = it->second;
            if (auto it = running.find(item.label); it != running.end()) {
                item.pid = it->second;
                item.running = it->second > 0;
            }
            items.push_back(std::move(item));
        }
    }

    // 앱 번들 안에 들어 있는 SMAppService 에이전트/데몬
    for (const auto& root : {std::string("/Applications"), homeDirectory() + "/Applications"}) {
        for (const auto& app : listDir(root)) {
            if (!endsWith(app, ".app")) continue;
            for (const char* sub : {"/Contents/Library/LaunchAgents", "/Contents/Library/LaunchDaemons"}) {
                std::string dir = root + "/" + app + sub;
                for (const auto& name : listDir(dir)) {
                    if (!endsWith(name, ".plist")) continue;
                    LaunchItem item;
                    if (!readItem(dir + "/" + name, LaunchItem::Scope::Embedded, item)) continue;
                    item.appPath = root + "/" + app;
                    item.displayName = app.substr(0, app.size() - 4);
                    if (auto it = running.find(item.label); it != running.end()) {
                        item.pid = it->second;
                        item.running = it->second > 0;
                    }
                    items.push_back(std::move(item));
                }
            }
        }
    }

    for (auto& item : items)
        if (item.displayName.empty()) item.displayName = item.label;
    std::sort(items.begin(), items.end(),
              [](const auto& a, const auto& b) { return toLower(a.displayName) < toLower(b.displayName); });
    return items;
}

std::string launchctlDisableCommand(const LaunchItem& item, bool& needsAdmin) {
    const std::string uid = std::to_string(getuid());
    switch (item.scope) {
        case LaunchItem::Scope::UserAgent:
        case LaunchItem::Scope::GlobalAgent:
            needsAdmin = false;
            return "/bin/launchctl disable " + shellQuote("gui/" + uid + "/" + item.label) +
                   "; /bin/launchctl bootout " + shellQuote("gui/" + uid + "/" + item.label) + " 2>/dev/null; true";
        case LaunchItem::Scope::Daemon:
            needsAdmin = true;
            return "/bin/launchctl disable " + shellQuote("system/" + item.label) + "; /bin/launchctl bootout " +
                   shellQuote("system/" + item.label) + " 2>/dev/null; true";
        case LaunchItem::Scope::Embedded:
            needsAdmin = false;
            return {};
    }
    return {};
}

std::string launchctlEnableCommand(const LaunchItem& item, bool& needsAdmin) {
    const std::string uid = std::to_string(getuid());
    switch (item.scope) {
        case LaunchItem::Scope::UserAgent:
        case LaunchItem::Scope::GlobalAgent:
            needsAdmin = false;
            return "/bin/launchctl enable " + shellQuote("gui/" + uid + "/" + item.label) + "; /bin/launchctl bootstrap " +
                   shellQuote("gui/" + uid) + " " + shellQuote(item.plistPath) + " 2>/dev/null; true";
        case LaunchItem::Scope::Daemon:
            needsAdmin = true;
            return "/bin/launchctl enable " + shellQuote("system/" + item.label) +
                   "; /bin/launchctl bootstrap system " + shellQuote(item.plistPath) + " 2>/dev/null; true";
        case LaunchItem::Scope::Embedded:
            needsAdmin = false;
            return {};
    }
    return {};
}

uint64_t purgeableBytes() {
    cf::Ref<CFURLRef> url(CFURLCreateWithFileSystemPath(kCFAllocatorDefault, CFSTR("/"), kCFURLPOSIXPathStyle, true));
    auto number = [&](CFStringRef key) -> int64_t {
        CFTypeRef value = nullptr;
        if (!CFURLCopyResourcePropertyForKey(url.get(), key, &value, nullptr) || !value) return 0;
        int64_t n = 0;
        if (CFGetTypeID(value) == CFNumberGetTypeID()) CFNumberGetValue(static_cast<CFNumberRef>(value), kCFNumberSInt64Type, &n);
        CFRelease(value);
        return n;
    };
    int64_t important = number(kCFURLVolumeAvailableCapacityForImportantUsageKey);
    int64_t plain = number(kCFURLVolumeAvailableCapacityKey);
    return important > plain ? static_cast<uint64_t>(important - plain) : 0;
}

int localSnapshotCount() {
    std::string out = runCommand("/usr/bin/tmutil listlocalsnapshots / 2>/dev/null");
    int n = 0;
    std::istringstream in(out);
    std::string line;
    while (std::getline(in, line))
        if (startsWith(line, "com.apple.TimeMachine.")) ++n;
    return n;
}

bool isAudioPlaying() {
    AudioObjectPropertyAddress addr{kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal,
                                    kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size) != noErr) return false;
    std::vector<AudioObjectID> devices(size / sizeof(AudioObjectID));
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, devices.data()) != noErr)
        return false;
    for (AudioObjectID dev : devices) {
        // 출력 채널이 있는 장치만
        AudioObjectPropertyAddress streams{kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput,
                                           kAudioObjectPropertyElementMain};
        UInt32 streamSize = 0;
        if (AudioObjectGetPropertyDataSize(dev, &streams, 0, nullptr, &streamSize) != noErr || streamSize == 0) continue;
        AudioObjectPropertyAddress running{kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal,
                                           kAudioObjectPropertyElementMain};
        UInt32 isRunning = 0, len = sizeof isRunning;
        if (AudioObjectGetPropertyData(dev, &running, 0, nullptr, &len, &isRunning) == noErr && isRunning) return true;
    }
    return false;
}

std::vector<std::string> mailEnvelopeIndexes() {
    std::vector<std::string> out;
    std::string mail = homeDirectory() + "/Library/Mail";
    for (const auto& v : listDir(mail)) {
        if (v.size() < 2 || v[0] != 'V') continue;
        std::string db = mail + "/" + v + "/MailData/Envelope Index";
        if (pathExists(db)) out.push_back(db);
    }
    return out;
}

}  // namespace broomservice
