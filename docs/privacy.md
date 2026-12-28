# rota가 손대는 것

rota가 읽고 쓰는 파일, 키체인 항목, 프로세스, 네트워크 요청입니다.

| 무엇 | 언제 |
|---|---|
| `~/Library/Application Support/Claude/config.json`, `Cookies`의 claude.ai 행 | 저장할 때 읽고, 전환 중 Claude가 닫혀 있을 때 바꿉니다 |
| `~/Library/Application Support/Claude/claude-code-sessions/` | 전환 중 Claude가 닫혀 있을 때 세션 기록을 복사하거나 rota의 휴지통으로 옮깁니다 |
| `~/Library/Logs/Claude/main.log`, `~/.claude/projects/`, `~/.claude/sessions/` | 읽기만 합니다 |
| `~/.claude.json`의 `projects[…].hasTrustDialogAccepted`, `remoteDialogSeen` | Claude Code의 질문에 사람이 답했는지 보려고 읽습니다. "폴더 추가…"와 `rota rc on <폴더> --trust`일 때만 그 폴더의 `hasTrustDialogAccepted`를 `~/.claude.json.lock` 잠금 아래에서 적습니다 |
| `~/.local/bin/rota`, `~/.claude/skills/rota` | "명령줄 도구 설치"가 앱 안을 가리키는 링크로 만듭니다. 그 자리에 rota가 만들지 않은 것이 있으면 그대로 둡니다 |
| `claude remote-control`, `claude --resume <id> --remote-control` 프로세스 | RC 폴더마다 띄우고, 전환 뒤 대화를 다시 엽니다. rota가 띄운 것만 멈추고, 띄우지 않은 서버에는 신호를 보내지 않습니다 |
| 키체인 "Claude Safe Storage" | 사용량을 보려고 쿠키를 메모리에서만 복호화합니다 |
| 키체인 "Claude Code-credentials", `~/.claude.json`의 `oauthAccount` | 계정마다 CLI 로그인을 저장하려고 읽고, 전환 중 Claude Code의 잠금 아래에서 바꿉니다 |
| 키체인 "rota CLI sign-in" | 계정마다 저장한 CLI 로그인 |
| `~/Library/Application Support/rota/run/<계정 ID>/`, 그 폴더의 키체인 항목(`Claude Code-credentials-<8자리>`) | `rota run`의 실행용 로그인과 대화 기록입니다. `~/.claude`의 설정과 스킬은 링크로 가리킵니다. 계정을 빼면 로그인만 지우고 대화 기록은 남깁니다 |
| `~/Library/Application Support/rota/` | 저장된 계정(Claude의 키로 암호화된 그대로), 이전 로그인, 휴지통, 사용량 캐시, 명령이 말을 거는 소켓, CLI 로그인을 받는 임시 설정 폴더, RC 폴더 목록과 서버 기록(`rc-*.json`, `rc-logs/`), 자동 전환 설정과 기록(`keeper.json`) |
| `https://claude.ai/api/organizations/<org>/usage`, `/api/account` | 사용량과 계정 이름 |

Claude.app 자체는 바꾸지 않고, 복호화한 값은 디스크나 로그에 쓰지 않습니다. 사용자가 정한 `CLAUDE_CONFIG_DIR` 폴더는 건드리지 않습니다. `rota run`이 돌리는 명령과 그 안의 Claude Code가 읽고 쓰는 것은 이 표에 없습니다.
