import Darwin
import Foundation

nonisolated(unsafe) private var holderChild: pid_t = 0

/// The small process that keeps one reopened conversation running (`rota --rc-carry <claude> …`). Claude Code's
/// interactive session needs a terminal, so this gives it one, copies what it draws to standard output (the
/// conversation's log) and never types into it. rota never sends the conversation anything.
public enum CarryHolder {
    /// Runs `command` on a new terminal until it ends. SIGTERM, SIGHUP or SIGINT hang the terminal up, which ends
    /// Claude Code the way closing a terminal window does. Returns the command's exit status.
    public static func run(_ command: [String]) -> Int32 {
        guard let program = command.first else { return 64 }
        var master: Int32 = -1
        var size = winsize(ws_row: 50, ws_col: 200, ws_xpixel: 0, ws_ypixel: 0)
        // Prepared before the fork: the child only calls exec.
        let argv = command.map { strdup($0) } + [nil]
        let pid = forkpty(&master, nil, nil, &size)
        if pid < 0 { return 71 }
        if pid == 0 {
            execv(program, argv)
            _exit(127)
        }
        holderChild = pid
        for signalNumber in [SIGTERM, SIGHUP, SIGINT] {
            signal(signalNumber) { _ in if holderChild > 0 { kill(holderChild, SIGHUP) } }
        }
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = read(master, &buffer, buffer.count)
            if count > 0 {
                _ = buffer.withUnsafeBytes { write(STDOUT_FILENO, $0.baseAddress, count) }
                continue
            }
            if count < 0, errno == EINTR { continue }
            break // the command closed its terminal
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        close(master)
        return (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
    }
}
