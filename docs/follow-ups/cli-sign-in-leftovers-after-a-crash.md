# A CLI sign-in interrupted by a crash leaves its temporary folder and Keychain item

**Symptom**: If rota quits abnormally (crash, force quit, power loss) while it is receiving an added
account's CLI sign-in, `~/Library/Application Support/rota/cli-sign-in/<uuid>/` and its Keychain item
`Claude Code-credentials-<8 hex>` can stay behind. After the browser approval that item holds a live
OAuth login. Nothing removes it later.

**Observed evidence**: Code review of the rota-foundation branch (2026-12-05). `CLISignInRunner`
removes the folder and item only when its `claude auth login` process ends (`cleanUp`); cancel, the
update relaunch, and a normal finish all reach that path, an abnormal exit does not.

**Suspected cause**: There is no sweep of `cli-sign-in/` at launch.

**What was tried**: Cancel and update relaunch were fixed to always clean up. No live run of the
interrupted case.

**Proposed next step**: At launch, for each folder under `cli-sign-in/`, delete the Keychain item named
by `TemporaryCLIConfig(dir:).keychainService` and remove the folder; add a test with a fake credential store.
