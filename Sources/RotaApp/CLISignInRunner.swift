import Foundation
import RotaCore

/// Runs `claude auth login --claudeai --email <email>` in a temporary config folder, the second step of
/// adding an account (docs/decisions/cli-sign-in.md). The browser opens on its own; when it cannot hand
/// the sign-in back, the person pastes the code shown there, which goes to the process's stdin.
/// The CLI sign-in in use (`Claude Code-credentials`, `~/.claude.json`) is never read or written here.
@MainActor
final class CLISignInRunner {
    private let account: SavedAccount
    private let email: String?
    private let cli: CLIAccounts
    private let parent: URL
    private let update: (CLISignInStage) -> Void
    private var process: Process?
    private var input: FileHandle?
    private var folder: TemporaryCLIConfig?
    private var output = ""
    private var cancelled = false
    private var codeSent = false

    init(account: SavedAccount, email: String?, cli: CLIAccounts, parent: URL, update: @escaping (CLISignInStage) -> Void) {
        self.account = account; self.email = email; self.cli = cli; self.parent = parent; self.update = update
    }

    func start() {
        update(.starting)
        guard let claude = ClaudeCodeLocator.find() else {
            update(.failed("claude 명령을 찾지 못했습니다. Claude Code를 설치한 뒤 다시 시도해 주세요."))
            return
        }
        let folder: TemporaryCLIConfig
        do { folder = try TemporaryCLIConfig.make(in: parent) } catch {
            update(.failed("임시 설정 폴더를 만들지 못했습니다."))
            return
        }
        self.folder = folder
        let process = Process()
        process.executableURL = claude
        process.arguments = TemporaryCLIConfig.loginArguments(email: email)
        process.environment = folder.environment(base: ProcessInfo.processInfo.environment)
        process.currentDirectoryURL = folder.dir
        let out = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardError = out
        process.standardInput = inPipe
        // Tokens never reach this text: Claude Code prints only prompts, the address and the outcome.
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.received(text) }
        }
        // Held strongly until the process exits, so a cancelled sign-in still removes its folder and Keychain item;
        // `cleanUp` drops the process, which ends the cycle.
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            Task { @MainActor in self.finished(status) }
        }
        do { try process.run() } catch {
            folder.remove(credentials: SecurityCLICredentials(service: folder.keychainService))
            update(.failed("claude 명령을 실행하지 못했습니다."))
            return
        }
        self.process = process
        input = inPipe.fileHandleForWriting
        update(.waiting(url: nil))
    }

    /// The code shown by the sign-in page when the browser could not hand the sign-in back.
    func submit(code: String) {
        guard let line = CLILoginOutput.codeLine(code), let input else { return }
        try? input.write(contentsOf: Data(line.utf8))
        codeSent = true
        update(.saving)
    }

    func cancel() {
        cancelled = true
        process?.terminate()
        if process == nil { cleanUp() }
    }

    private func received(_ text: String) {
        output += text
        // A code Claude Code could not read is answered with a line on stderr while it keeps waiting.
        let line = CLILoginOutput.plain(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if codeSent, !line.isEmpty, !line.contains("Login successful"), !line.contains("Signing in") { codeSent = false }
        if !codeSent, let url = CLILoginOutput.signInURL(in: output), process?.isRunning == true { update(.waiting(url: url)) }
    }

    private func finished(_ status: Int32) {
        defer { cleanUp() }
        guard !cancelled else { return }
        guard status == 0, let folder else {
            let reason = CLILoginOutput.failure(in: output).map { "CLI 로그인을 받지 못했습니다: \($0)" } ?? "CLI 로그인을 받지 못했습니다."
            update(.failed(reason))
            return
        }
        update(.saving)
        do {
            let data = try folder.harvest(credentials: SecurityCLICredentials(service: folder.keychainService), expected: account)
            try cli.saveReceived(account.accountId, data)
            update(.done)
        } catch {
            update(.failed((error as? RotaError)?.message ?? error.localizedDescription))
        }
    }

    /// The folder and its Keychain item go once the sign-in is saved or abandoned.
    private func cleanUp() {
        try? input?.close()
        input = nil
        process = nil
        if let folder { folder.remove(credentials: SecurityCLICredentials(service: folder.keychainService)) }
        folder = nil
    }
}
