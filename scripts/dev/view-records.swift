// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Does this macOS keep a record for each view that comes and goes in a window
// that stays? No line of MONO is in here. See "Endurance, and a memory that
// grew" in docs/performance.md.
//
// `appkit`: one plain NSView is added, its safeAreaInsets read, and it is
// removed, <rounds> times. `swiftui`: one of two controls gives way to the
// other, with a transition. The window is then destroyed.
//
// Run it, and count from another terminal at each of the three words it says
// (it waits 6 to 8 seconds after each):
//
//   swiftc scripts/dev/view-records.swift -o build/view-records
//   build/view-records appkit 100
//   heap <pid> | grep NSKeyValueDependencyContext
//
// `ready <pid>` before the rounds, `played` after them, `window gone` once the
// window is destroyed. It shows a window of 200 by 100 points, nearly
// transparent, that takes no click, and stores nothing.
//
// Read on macOS 26 (2026-12-26): appkit 1, then 103 after 100 rounds and 403
// after 400; swiftui 15, then 66 after 100 and 216 after 400; the same count
// once the window is gone. Nothing here says how much of a real application's
// memory that explains.
import AppKit
import SwiftUI

let arguments = CommandLine.arguments
guard arguments.count == 3, ["appkit", "swiftui"].contains(arguments[1]), let rounds = Int(arguments[2]), rounds > 0 else {
    FileHandle.standardError.write(Data("usage: view-records appkit|swiftui <rounds>\n".utf8))
    exit(2)
}
let mode = arguments[1]

final class Box: ObservableObject { @Published var isOn = false }
struct Swap: View {
    @ObservedObject var box: Box
    var body: some View {
        ZStack { if box.isOn { Button("One") {}.transition(.opacity) } else { ProgressView(value: 0.4).transition(.opacity) } }
            .frame(width: 200, height: 100)
    }
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
func makeWindow(_ view: NSView) -> NSWindow {
    let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.alphaValue = 0.02; w.ignoresMouseEvents = true; w.contentView = view; w.orderFrontRegardless(); return w
}
let box = Box()
var window: NSWindow? = makeWindow(mode == "appkit" ? NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100)) : NSHostingView(rootView: Swap(box: box)))
func say(_ t: String) { print(t); fflush(stdout) }
Task { @MainActor in
    try? await Task.sleep(for: .seconds(1)); say("ready \(getpid())"); try? await Task.sleep(for: .seconds(6))
    for _ in 0..<rounds {
        switch mode {
        case "appkit": // views only, no SwiftUI
            autoreleasepool { let v = NSView(frame: CGRect(x: 0, y: 0, width: 50, height: 50)); window!.contentView!.addSubview(v); _ = v.safeAreaInsets; v.removeFromSuperview() }
            try? await Task.sleep(for: .milliseconds(5))
        default: withAnimation(.easeOut(duration: 0.05)) { box.isOn.toggle() }; try? await Task.sleep(for: .milliseconds(90))
        }
    }
    try? await Task.sleep(for: .seconds(1)); say("played"); try? await Task.sleep(for: .seconds(8))
    window!.orderOut(nil); window!.contentView = nil; window!.close(); window = nil
    try? await Task.sleep(for: .seconds(2)); say("window gone"); try? await Task.sleep(for: .seconds(8)); exit(0)
}
app.run()
