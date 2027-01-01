// SPDX-License-Identifier: AGPL-3.0-or-later
#include "launcher_icon.h"

#include <flutter/standard_method_codec.h>

#include <variant>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

// What the system asks for in the data of an icon, since Windows 3.
constexpr DWORD kIconVersion = 0x00030000;

HICON IconOf(const std::vector<uint8_t>& png, int width, int height) {
  // Windows reads PNG in icons itself. It does not change the data.
  return CreateIconFromResourceEx(const_cast<BYTE*>(png.data()),
                                  static_cast<DWORD>(png.size()), TRUE,
                                  kIconVersion, width, height,
                                  LR_DEFAULTCOLOR);
}

}  // namespace

LauncherIcon::LauncherIcon(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "app/icon", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        const auto* values = std::get_if<EncodableMap>(call.arguments());
        if (call.method_name() != "choose" || values == nullptr) {
          result->NotImplemented();
          return;
        }
        std::vector<uint8_t> png;
        auto entry = values->find(EncodableValue("picture"));
        if (entry != values->end()) {
          if (auto* bytes = std::get_if<std::vector<uint8_t>>(&entry->second)) {
            png = *bytes;
          }
        }
        result->Success(EncodableValue(Show(png)));
      });
}

LauncherIcon::~LauncherIcon() {
  channel_->SetMethodCallHandler(nullptr);
  Show({});
}

bool LauncherIcon::Show(const std::vector<uint8_t>& png) {
  HICON big = nullptr;
  HICON small_one = nullptr;
  if (!png.empty()) {
    const UINT dpi = GetDpiForWindow(window_);
    big = IconOf(png, GetSystemMetricsForDpi(SM_CXICON, dpi),
                 GetSystemMetricsForDpi(SM_CYICON, dpi));
    small_one = IconOf(png, GetSystemMetricsForDpi(SM_CXSMICON, dpi),
                       GetSystemMetricsForDpi(SM_CYSMICON, dpi));
    if (big == nullptr || small_one == nullptr) {
      if (big != nullptr) DestroyIcon(big);
      if (small_one != nullptr) DestroyIcon(small_one);
      return false;
    }
  }
  // Null means the one of the window class, which is that of the program.
  SendMessage(window_, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(big));
  SendMessage(window_, WM_SETICON, ICON_SMALL,
              reinterpret_cast<LPARAM>(small_one));
  if (big_ != nullptr) DestroyIcon(big_);
  if (small_ != nullptr) DestroyIcon(small_);
  big_ = big;
  small_ = small_one;
  return true;
}
