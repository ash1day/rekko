import Foundation
import TFTRecorder

// Pin the CLI's subcommand registry. The dispatch table +
// knownSubcommands + printUsage trio used to drift — this is the
// regression guard that catches the next time someone adds a
// subcommand and forgets a spot.

enum CLISubcommandsTests {
    static let tests: [TestCase] = [
        TestCase(name: "subcommand names are unique") {
            let names = CLI.subcommands.map { $0.name }
            try expectEqual(Set(names).count, names.count,
                "duplicate subcommand name in registry")
        },

        TestCase(name: "every registered subcommand is reachable via knownSubcommands") {
            for cmd in CLI.subcommands {
                try expectTrue(
                    CLI.knownSubcommands.contains(cmd.name),
                    "registry entry \(cmd.name) missing from knownSubcommands"
                )
            }
        },

        TestCase(name: "knownSubcommands exposes the help aliases") {
            try expectTrue(CLI.knownSubcommands.contains("help"))
            try expectTrue(CLI.knownSubcommands.contains("--help"))
            try expectTrue(CLI.knownSubcommands.contains("-h"))
        },

        TestCase(name: "the registry is exactly the recording subcommands") {
            // Round analysis moved to the tft-analyzer repo. If an
            // analyze/chapters/upload entry ever reappears here it means
            // the split leaked back in.
            try expectEqual(Set(CLI.subcommands.map { $0.name }), Set(["list", "record", "watch-log"]))
        },

        TestCase(name: "every subcommand has a non-empty summary") {
            for cmd in CLI.subcommands {
                try expectTrue(
                    !cmd.summary.isEmpty,
                    "subcommand \(cmd.name) missing summary"
                )
            }
        },
    ]
}
