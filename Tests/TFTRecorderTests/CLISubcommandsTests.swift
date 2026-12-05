import Foundation
import Testing
import TFTRecorder

// Pin the CLI's subcommand registry. The dispatch table +
// knownSubcommands + printUsage trio used to drift — this is the
// regression guard that catches the next time someone adds a
// subcommand and forgets a spot.

struct CLISubcommandsTests {
    @Test("subcommand names are unique") func subcommandNamesAreUnique() {
        let names = CLI.subcommands.map { $0.name }
        #expect(Set(names).count == names.count, "duplicate subcommand name in registry")
    }

    @Test("every registered subcommand is reachable via knownSubcommands") func everyRegisteredSubcommandIsReachableViaKnownSubcommands() throws {
        for cmd in CLI.subcommands {
            #expect(CLI.knownSubcommands.contains(cmd.name), "registry entry \(cmd.name) missing from knownSubcommands")
        }
    }

    @Test("knownSubcommands exposes the help aliases") func knownSubcommandsExposesTheHelpAliases() {
        #expect(CLI.knownSubcommands.contains("help"))
        #expect(CLI.knownSubcommands.contains("--help"))
        #expect(CLI.knownSubcommands.contains("-h"))
    }

    @Test("the registry is exactly the recording subcommands") func theRegistryIsExactlyTheRecordingSubcommands() throws {
        // This binary only records; analysis is a separate tool.
        #expect(Set(CLI.subcommands.map { $0.name }) == Set(["list", "record", "watch-log"]))
    }

    @Test("every subcommand has a non-empty summary") func everySubcommandHasANonEmptySummary() {
        for cmd in CLI.subcommands {
            #expect(!cmd.summary.isEmpty, "subcommand \(cmd.name) missing summary")
        }
    }

    @Test("a mistyped subcommand goes to the CLI, which prints usage, not a second app")
    func aMistypedSubcommandGoesToTheCLI() {
        #expect(CLI.handles(["recrod"]))
    }

    @Test("defaults overrides and no arguments launch the app") func defaultsOverridesAndNoArgumentsLaunchTheApp() {
        #expect(!CLI.handles([]))
        #expect(!CLI.handles(["-tftLogPath", "/tmp/fake.log"]))
    }
}
