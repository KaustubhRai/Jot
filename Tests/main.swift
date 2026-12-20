import AppKit

// Usage: JotTests [features|perf]   (test.sh runs each in its own empty data folder)
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)

let suite = CommandLine.arguments.dropFirst().first ?? "features"
switch suite {
case "perf": performanceTests()
default: featureTests(); moreFeatureTests()
}
print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
