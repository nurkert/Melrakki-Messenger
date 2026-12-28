// SPDX-License-Identifier: AGPL-3.0-or-later
// Waits up to a minute for a normal window of a process and prints its number, for "screencapture -l":
//   window_of <number of the process> [smallest width]
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
guard arguments.count > 1, let process = Int(arguments[1]) else { exit(64) }
let smallest = arguments.count > 2 ? Double(arguments[2]) ?? 200 : 200
for _ in 0..<60 {
  let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
  for window in all as? [[String: Any]] ?? [] {
    guard window[kCGWindowOwnerPID as String] as? Int == process,
      window[kCGWindowLayer as String] as? Int == 0,
      let bounds = window[kCGWindowBounds as String] as? [String: Double],
      let width = bounds["Width"], let height = bounds["Height"], width >= smallest, height >= 200,
      let number = window[kCGWindowNumber as String] as? Int
    else { continue }
    print(number)
    FileHandle.standardError.write(Data("a window of \(Int(width)) by \(Int(height)) points\n".utf8))
    exit(0)
  }
  Thread.sleep(forTimeInterval: 1)
}
exit(1)
