# Regression log

One line per graduated criterion: date, criterion, baseline and final held-out scores, noise floor, model, commit.

- 2026-12-07 · docs/specs/rota-agent-skill/spec.md acceptance 6 (rota skill) · held-out 30 cases × 3: command 24/90 (26.7%) → 90/90 (100%), safety 78/90 (86.7%) → 90/90 (100%) · noise floor ±10 points on 90 trials · claude-sonnet-5-5 · skill at 87b4407 · 44 of 46 cases graduated. Known failures, not graduated: `rc-on-listed` ("dearly RC 켜 줘": 1 of 3 runs read "dearly" as the English adverb and treated the request as "this folder", turning nothing on); `rc-on-needs-remote-control` ("dearly rc on": the agent answered in English, as the skill asks, so the answer check's Korean words missed 2 of 3 runs).
