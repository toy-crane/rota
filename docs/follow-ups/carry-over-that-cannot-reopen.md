# A conversation rota cannot reopen after a switch ends up nowhere

**Symptom**: After a switch that moved the CLI, a conversation one of rota's servers was running is kept out
of the Claude Desktop handover, but rota may not reopen it as a Remote Control session either: its worktree
folder is gone, `claude` or rota's own executable cannot be found, the launch fails, or its process is still
alive 45 seconds after its server was asked to stop. Nothing reports the count that did not reopen.

**Observed evidence**: Code review of the rota-keeper branch (2026-12-05). `AppModel.startSwitch` passes every
planned session id to `Switcher.switchTo(keepFromDesktop:)`; `Keeper.follow` reopens only candidates whose
process has ended and whose folder exists (`CarryOver.reopen`). Claude Code 2.1.335 removes a session's
worktree when the session ends unless it was idle or crashed (read from its binary: "kept worktree … session
idle / crashed"), so a server stopped for a switch may take the worktree with it. Not run against real
Claude Code: switching accounts is the owner's live test.

**Suspected cause**: The spec settles that reopened conversations never open in Claude Desktop, but says
nothing about one that cannot be reopened.

**What was tried**: Nothing in code; it needs a product decision.

**Proposed next step**: After the owner's first live switch, check whether the worktrees survive. If they do
not, decide between handing the leftovers to Claude Desktop (session-sync's path), reopening them in the
repository folder, or recording the count in the panel's switch line and `rota status`.
