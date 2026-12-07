# The real-process test for a killed RC server sometimes fails in the full test run

**Symptom**: `aKilledServerComesBackAndASecondRotaTakesItOver` in `Tests/RotaCoreTests/RemoteControlServerTests.swift`
failed once in a full `swift test` run: `second.serverPids() == [replacement]` and
`running.map(\.pid) == [replacement]` were false (lines 421 and 423).

**Observed evidence**: 2026-12-07, while implementing docs/specs/rota-agent-skill/. One failure in the first full run;
the test alone passed 4 of 4 runs and the next two full runs passed all 233 tests. The change being tested did not
touch `RCSupervisor.tick`, adoption, or the process table.

**Suspected cause**: The second supervisor gets five ticks 0.1 s apart to adopt the replacement server. Under the
parallel load of the full suite the replacement's process entry (its marker or start time) may not be readable in
that window, so the second supervisor either does not adopt it yet or starts another server.

**What was tried**: Re-running only. No change to the test or the supervisor.

**Proposed next step**: Run the full suite in a loop until it fails, print `second.views()` and the live process
snapshot at the failure, and decide whether the test should wait with `eventually` like the first half does or
whether adoption really misses a running server.
