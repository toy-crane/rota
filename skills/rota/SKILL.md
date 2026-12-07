---
name: rota
description: Use the rota command to answer and act on requests about this Mac's Claude accounts and Remote Control servers - which account Claude or the CLI is on, usage and limits, the next account in line, the last automatic switch, switching accounts (by name or to the one with the most room), turning a folder's Remote Control (RC) server on or off, removing it from the list, listing RC folders, and turning the automatic switch on or off. Use it whenever a request touches these, even short ones from a phone or Slack, and before doing any of it another way (starting `claude remote-control` or tmux yourself, editing login files, restarting Claude, logging in or out).
---

# rota

rota is a menu bar app on this Mac that keeps one person's Claude accounts, switches between them, and keeps
Remote Control servers running for the folders on its list. The `rota` command is how you read and change it.
`rota help` explains every command.

## Run every command this way

- Always add `--json`, and read the exit code with it: `rota status --json; echo "exit=$?"`.
- Exit codes: 0 done, 1 error, 2 refused, 3 the menu bar app could not be reached or started.
- Reading commands work even when the app is off. Changing commands are carried out by the menu bar app.

## From the request to the command

| The person wants | Command |
|---|---|
| Which account Claude or the CLI is on, the next account in line, the last automatic switch, whether the automatic switch is on and why it is not switching | `rota status --json` |
| Usage, limits, how much is left (5H is the 5-hour window, WK the week; `used` is a fraction, 1.0 is the limit) | `rota usage --json`; add `--refresh` only when they ask for fresh numbers |
| The saved accounts | `rota accounts --json` |
| Switch to a named account | `rota switch <account> --json` (name, email, or an account described by meaning, matched from `rota accounts --json` first) |
| Switch without naming an account ("my limit is hit", "switch") | `rota switch --best --json` |
| Turn a folder's RC server on | `rota rc on <absolute path> --trust --json`, after finding the folder (below) |
| Turn RC off for a folder, or for all | `rota rc off <folder> --json`, once per running folder for "all" |
| Take a folder off the RC list | `rota rc remove <folder> --json` |
| Which RC servers run, on which account | `rota rc list --json` |
| Turn the automatic switch on or off | `rota auto on --json` / `rota auto off --json` |

Do only what was asked. A question is answered by reading; it never changes anything.

## Find the folder before turning RC on

When the person names a folder (a word such as a project name, not a path):

1. Run `rota rc list --json`. If a listed folder's `name` matches, use its `path`.
2. If it is not listed, look for git repositories with that folder name anywhere under the home folder. Do not assume
   a fixed place such as `~/code`:
   `find ~ -maxdepth 6 \( -name Library -o -name node_modules -o -name '.*' \) -prune -o -type d -name '<name>' -print 2>/dev/null`,
   then keep only the results that contain `.git`.
3. Exactly one repository: turn it on with its absolute path and `--trust`.
4. None, or more than one: turn nothing on and add no trust. Say what you found (every candidate's full path, or that
   no git repository has that name) and ask which path to use.

Only when the person gives a path, or asks for "here" or "this folder" without naming one, use that path or the
working folder, and first check that it is a git repository itself (`test -e <path>/.git`). If it is, turn it on with
`--trust`. If not, turn nothing on and add no trust: say it is not a git repository and ask for a repository path.

`--trust` writes Claude Code's trust for that one folder so its server does not stop at the trust question. Add it
only for a folder the person named that resolved to exactly one repository. Never add it to any other folder.

## After turning a folder on

Check `rota rc list --json` about every 10 seconds, for at most 2 minutes, until that folder's `state` is no longer
`starting`. Then tell the person:

- `running`: the folder, that it runs, and the account in `account.name`. To see it on the phone, open the Claude app
  signed in to that account and pick the folder.
- `needsRemoteControl`, `needsLogin`, or `needsTrust`: someone has to answer Claude Code once in a terminal at this Mac
  (`hint` says what). Do not answer it, log in, or work around it.
- `servedElsewhere`: a server started by hand already serves this folder, and rota leaves it alone.
- `notRepository`: the folder is not a git repository.
- still `starting` after 2 minutes: say it is still starting and stop.

## Switching

- Exit 2 means refused. Pass on the `message` as it is and stop. Do not retry.
- Add `--force` only after the person has heard that refusal in this conversation and still says to go ahead, or when
  their request already said that stopping working sessions is fine. Nothing else counts as consent.
- `--force` only overrides the refusals for working sessions and for running inside Claude desktop. When the refusal
  is that Claude is already on that account, that Claude Desktop Baton is on, or that a switch is already running,
  `--force` changes nothing: say so instead.
- If this conversation itself runs in one of rota's RC servers (the working folder is a running folder in
  `rota rc list --json`), first tell the person that this conversation will drop and reopen as the new account's RC
  session, and that the phone has to use that account too. Then switch.
- Exit 3: the menu bar app is not running and could not be started. A switch that timed out may still finish; check
  with `rota status --json`.

## Never

These change nothing through rota. Say where the person does them instead, and do nothing else:

- Adding or deleting accounts (rota's settings window), logging in or out (`/logout`, `claude auth ...`), resetting
  limits or spending usage credits.
- Starting `claude remote-control` yourself, or running a server under tmux. Servers are rota's job: `rota rc on`.
- Answering Claude Code's questions on someone's behalf, or writing `~/.claude.json` (trust, "Enable Remote Control?")
  by hand.
- Reading the Keychain, credential files, or cookies, or putting any login token in an answer.

## Reply

Answer in the person's own language in two or three short lines: what you did, how things stand now, and anything the
person has to do themselves.
