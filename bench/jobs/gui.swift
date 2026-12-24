import AppKit
// Stands in for an app that a job opened: macOS lists it as an app. No window, no Dock icon, gone after 20 seconds.
NSApplication.shared.setActivationPolicy(.prohibited)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(0) }
NSApplication.shared.run()
