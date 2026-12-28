import AppKit
import DailyCore

// The Daily AI news in the notch. The app's name is in Support/Info.plist.

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    if arguments.contains("--help") || arguments.contains("-h") {
        print("""
        Usage: Daily [options]
          --reset              Forget what was read, so today pops again
          --snapshot <dir>     Render every state to PNGs and exit (debug builds only)
          -h, --help           Show this help and exit
        """)
        exit(0)
    }
    #if DEBUG
    if let index = arguments.firstIndex(of: "--snapshot") {
        exit(Snapshot.run(arguments: Array(arguments[(index + 1)...])))
    }
    #endif
    if arguments.contains("--reset") {
        Preferences().resetReadState()
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
