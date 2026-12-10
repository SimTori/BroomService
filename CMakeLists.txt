cmake_minimum_required(VERSION 3.20)
project(BroomService VERSION 1.0.0 LANGUAGES C CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 20)
set(CMAKE_OSX_DEPLOYMENT_TARGET "13.0" CACHE STRING "")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "")
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

# ---- C++ 코어 엔진 ----
add_library(broomservice_core STATIC
  src/core/Util.cpp
  src/core/CFUtil.cpp
  src/core/Json.cpp
  src/core/AppScanner.cpp
  src/core/LeftoverScanner.cpp
  src/core/UpdateChecker.cpp
  src/core/DiskScanner.cpp
  src/core/Treemap.cpp
  src/core/MemoryMonitor.cpp
  src/core/Spotlight.cpp
  src/core/FileWalker.cpp
  src/core/ClutterScanner.cpp
  src/core/DevCaches.cpp
  src/core/SystemItems.cpp
)
target_include_directories(broomservice_core PUBLIC src/core)
target_compile_options(broomservice_core PRIVATE -Wall -Wextra)
target_link_libraries(broomservice_core PUBLIC
  "-framework CoreFoundation"
  "-framework CoreServices"
  "-framework ImageIO"
  "-framework CoreGraphics"
  "-framework CoreAudio"
  curl
)

# ---- 터미널 도구 ----
add_executable(broomservice-cli tools/cli.cpp)
target_link_libraries(broomservice-cli PRIVATE broomservice_core)

# ---- macOS 앱 (AppKit UI, Objective-C++) ----
set(APP_SOURCES
  src/app/main.mm
  src/app/AppDelegate.mm
  src/app/MainWindowController.mm
  src/app/UIHelpers.mm
  src/app/AppsViewController.mm
  src/app/DiskViewController.mm
  src/app/TreemapView.mm
  src/app/MemoryViewController.mm
  src/app/MemoryViews.mm
  src/app/ReviewPanel.mm
  src/app/Permissions.mm
  src/app/ClutterViewController.mm
  src/app/PerformanceViewController.mm
  src/app/CleanupHistory.mm
  src/app/HistoryViewController.mm
  src/app/IgnoreList.mm
  src/app/AppUpdate.mm
  src/app/StatusMenu.mm
  src/app/CheckupReminder.mm
  src/app/ScanCompare.mm
)
set(APP_STRINGS_EN resources/en.lproj/Localizable.strings resources/en.lproj/InfoPlist.strings)
set(APP_STRINGS_KO resources/ko.lproj/Localizable.strings)
add_executable(BroomService MACOSX_BUNDLE ${APP_SOURCES} resources/AppIcon.icns ${APP_STRINGS_EN} ${APP_STRINGS_KO})
set_source_files_properties(resources/AppIcon.icns PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
set_source_files_properties(${APP_STRINGS_EN} PROPERTIES MACOSX_PACKAGE_LOCATION Resources/en.lproj)
set_source_files_properties(${APP_STRINGS_KO} PROPERTIES MACOSX_PACKAGE_LOCATION Resources/ko.lproj)
set_target_properties(BroomService PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST ${CMAKE_SOURCE_DIR}/resources/Info.plist
)
target_compile_options(BroomService PRIVATE -fobjc-arc -Wall)
target_link_libraries(BroomService PRIVATE broomservice_core
  "-framework AppKit"
  "-framework QuartzCore"
  "-framework UniformTypeIdentifiers"
  "-framework QuickLookThumbnailing"
  "-framework UserNotifications"
)

# 로컬 실행용 ad-hoc 서명
add_custom_command(TARGET BroomService POST_BUILD
  COMMAND codesign --force --deep --sign - $<TARGET_BUNDLE_DIR:BroomService>
  COMMENT "Ad-hoc signing BroomService.app"
)
