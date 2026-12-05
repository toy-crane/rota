# A failed CLI sign-in can show only the generic reason

**Symptom**: When `claude auth login` fails, the Accounts tab may show "CLI 로그인을 받지 못했습니다."
without Claude Code's own reason ("Couldn't log in: …").

**Observed evidence**: Code review of the rota-foundation branch (2026-12-05). In
`Sources/RotaApp/CLISignInRunner.swift`, the pipe's `readabilityHandler` and the process's
`terminationHandler` each queue their own main-actor task, so `finished()` can parse the output before
the last chunk has been appended. Not reproduced in a live run.

**Suspected cause**: Termination is handled without waiting for the output pipe to reach end of file.

**What was tried**: Nothing in code; the sign-in still fails safely and can be retried.

**Proposed next step**: Handle termination only after the reading handle reports end of file (an empty
`availableData`), then parse the whole output; cover it with a test that feeds output after termination.
