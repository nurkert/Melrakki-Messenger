// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef RUNNER_LAUNCHER_ICON_H_
#define RUNNER_LAUNCHER_ICON_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <vector>

// Gives the window, and with it the taskbar, another icon while the app runs.
// Spoken to by LauncherIcon in the app.
class LauncherIcon {
 public:
  LauncherIcon(HWND window, flutter::BinaryMessenger* messenger);
  ~LauncherIcon();

  LauncherIcon(const LauncherIcon&) = delete;
  LauncherIcon& operator=(const LauncherIcon&) = delete;

 private:
  // |png| is a square picture. Empty brings back the icon of the program.
  bool Show(const std::vector<uint8_t>& png);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  // Null while the window has the icon of the program.
  HICON big_ = nullptr;
  HICON small_ = nullptr;
};

#endif  // RUNNER_LAUNCHER_ICON_H_
