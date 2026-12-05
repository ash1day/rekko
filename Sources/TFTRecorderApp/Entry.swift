import Foundation
import TFTRecorder

@main
struct Entry {
    static func main() async {
        AppLogger.enableFileLogging()
        let args = Array(CommandLine.arguments.dropFirst())

        // CLI subcommands run then exit; a mistyped one prints usage. The menu
        // bar app is the default when launched with no arguments (or via
        // Finder/Login Items) — App.main() blocks via NSApplicationMain and runs
        // the main runloop.
        if CLI.handles(args) {
            await CLI.run(args)
            return
        }

        MenuBarApp.main()
    }
}
