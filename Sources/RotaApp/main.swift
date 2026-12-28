import AppKit
import RotaCore

let arguments = CommandLine.arguments

// rota run <account> -- <command>: first, because the command's own arguments may hold any of the flags below.
if arguments.dropFirst().first == "run" { LiveAgent.run(Array(arguments.dropFirst(2))) }

// rota --rc-carry <claude> …: holds the terminal of a conversation reopened after a switch (docs/specs/rota-keeper).
if let index = arguments.firstIndex(of: CarryOptions.holderFlag) {
    exit(CarryHolder.run(Array(arguments[(index + 1)...])))
}

// --snapshot <dir>: draws the panel, the settings window and the menu bar item with sample accounts, for review.
if let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count {
    MainActor.assumeIsolated { renderSnapshots(to: URL(fileURLWithPath: arguments[index + 1])) }
    exit(0)
}

// --iconset <dir>: writes the app icon for the build script.
if let index = arguments.firstIndex(of: "--iconset"), index + 1 < arguments.count {
    MainActor.assumeIsolated { AppIcon.writeIconset(to: URL(fileURLWithPath: arguments[index + 1])) }
    exit(0)
}

// The command line for agents and scripts: `rota <command>` through the PATH link, or the app's
// executable with any argument.
if AgentCommand.isCommandLine(arguments) {
    let commandArguments = arguments.dropFirst().map { $0 == "--status" ? "status" : $0 }
    let finished = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var output = AgentOutput(text: "", code: AgentCommand.Exit.error)
    Task.detached {
        output = await AgentCommand.run(Array(commandArguments), LiveAgent.context())
        finished.signal()
    }
    finished.wait()
    let text = output.text.hasSuffix("\n") || output.text.isEmpty ? output.text : output.text + "\n"
    // JSON always goes to stdout so agents can parse it; plain-text errors go to stderr.
    let toStdout = output.code == 0 || commandArguments.contains("--json")
    FileHandle(fileDescriptor: toStdout ? STDOUT_FILENO : STDERR_FILENO).write(Data(text.utf8))
    exit(output.code)
}

RotaApp.main()
