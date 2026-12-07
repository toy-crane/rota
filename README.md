# rota

맥 메뉴 막대에서 Claude 계정을 교대로 돌리는 앱입니다. 지금 계정의 사용량이 바닥나면 여유 있는 계정으로 알아서 넘어가고, Claude Code Remote Control 서버를 계속 띄워 두어 맥을 언제든 원격으로 쓸 수 있게 합니다. 이름은 영어로 "교대 순번표"라는 뜻입니다.

> **비공식 앱입니다.** rota는 Anthropic과 관계가 없고 Anthropic이 보증하지 않습니다. Claude 데스크톱과 Claude Code가 데이터를 저장하는 방식에 기대며, 그 방식은 문서화돼 있지 않아 업데이트마다 바뀔 수 있습니다.

계정 저장과 전환, 사용량 표시는 [rota-foundation](docs/specs/rota-foundation/spec.md)이, 사람이 없는 맥을 위한 자동 전환과 Remote Control 서버 지키기는 [rota-keeper](docs/specs/rota-keeper/spec.md)가 정합니다.

## 하는 일

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-keeper-dark.png">
    <img src="docs/images/panel-keeper-light.png" alt="메뉴 막대 패널: 맨 위에 자동 전환 스위치와 마지막 자동 전환 줄, 그 아래 지금 계정 ODD · toycrane1과 5H, WK 막대, 다른 계정 두 개의 사용률. toycrane2에 다음 배지가 붙고, 한도에 닿은 toycrane3은 흐리며 100%만 빨강이다. Remote Control 칸에 사용자가 넣은 nexus가 실행 중으로, arrowly가 꺼진 채 스위치와 함께 보이고, 그 아래 폴더 추가…가 있다. 맨 아래에 rota 설정…과 rota 종료가 있다." width="300">
  </picture>
</p>

- **메뉴 막대**: 흑백 rota 아이콘과 지금 계정의 5H 사용률을 보입니다. 누르면 지금 계정의 5H와 WK 사용률, 초기화까지 남은 시간, 다른 계정의 사용률이 보입니다.
- **한 번에 전환**: 다른 계정을 누르면 Claude 데스크톱을 닫고 Code 세션 기록을 맞춘 뒤 그 계정으로 다시 엽니다. 그 계정의 CLI 로그인이 저장돼 있으면 Claude Code CLI도 함께 넘어갑니다. 2분 안에 일한 세션이 있으면 먼저 묻고, 실패하면 알림에서 이전 계정으로 되돌릴 수 있습니다.
- **계정 추가**: 설정 창의 계정 탭에서 "+ 계정 추가"를 누르면 Claude 데스크톱이 이 맥에서만 로그아웃된 채 다시 열립니다. 로그인하면 이어서 브라우저가 그 계정 이메일이 채워진 채 열리고, 허용하면 CLI 로그인까지 저장됩니다. CLI 로그인은 rota가 만든 임시 설정 폴더에서 받으므로 지금 쓰는 CLI 로그인, Remote Control 서버, Robo는 그대로입니다.
- **자동 전환**(맥마다 켜고, 처음에는 꺼져 있습니다): 지금 계정의 5H나 WK가 100%가 되면 CLI 로그인이 저장된 계정 가운데 한도에 닿지 않고 5H가 가장 낮은 계정으로 스스로 넘어갑니다. 그 계정에 "다음" 배지가 붙습니다. 2분 안에 일한 세션이 있으면 최대 10분 기다리고, 실패하면 클릭 없이 이전 계정으로 되돌린 뒤 30분 쉽니다. 이전 계정의 한도가 풀려도 저절로 돌아가지 않습니다.
- **Remote Control 서버 지키기**: 목록은 비어 있다가 사용자가 "폴더 추가…"나 `rota rc on <경로>`로 넣은 git 저장소만 담고, 설정 창의 "빼기"나 `rota rc remove <폴더>`로 뺍니다. 켜 둔 폴더마다 `claude remote-control`(세션마다 새 worktree, `auto` 권한 모드)을 띄우고, 1분에 한 번 이상 확인해 멈추면 10초부터 5분까지 늘려 가며 다시 띄웁니다. 서버는 rota를 꺼도 계속 돌고, rota는 다시 켜질 때 자기 서버를 다시 맡습니다. "폴더 추가…"로 고른 폴더는 그 폴더의 신뢰를 Claude Code 설정에 적고 켭니다. Claude Code가 "Enable Remote Control?"이나 로그인을 물으면 대신 답하지 않고 "확인 필요"로 보이며, 손으로 띄운 서버는 "다른 곳에서 실행 중"으로 두고 건드리지 않습니다. 폴더가 켜져 있는 동안 맥이 한가해도 잠들지 않습니다.
- **전환 뒤 이어 붙이기**: 전환으로 CLI가 새 계정으로 넘어가면 rota의 서버를 새 계정으로 다시 띄우고, 그 서버가 돌리던 대화를 같은 폴더에서 새 계정의 Remote Control 세션으로 다시 엽니다(제목은 그대로, Claude 데스크톱에서는 열지 않음).
- **문제 표시**: 확인이 필요한 폴더, 실패한 자동 전환, 다음 순번이 없을 때 메뉴 막대 아이콘에 작은 점이 붙고 패널 맨 위에 무슨 일이 있었는지 보입니다.
- **에이전트용 명령**: `rota accounts | status | usage | switch <계정> | switch --best | rc list | rc on <폴더> [--trust] | rc off <폴더> | rc remove <폴더> | auto on|off | help`, 모든 명령은 `--json`을 받습니다. `rc on`에 `--trust`를 붙이면 서버를 띄우기 전에 그 폴더의 폴더 신뢰를 Claude Code 설정에 적어서, 처음 켜는 폴더도 "확인 필요"에 멈추지 않습니다. Claude Code와 같은 잠금(`~/.claude.json.lock`)을 지키고 그 폴더의 값 하나만 바꿉니다.
- **에이전트용 스킬**: 설정 창 일반 탭의 "명령줄 도구 설치"가 `~/.local/bin/rota`와 함께 Claude Code 스킬 `~/.claude/skills/rota`를 깝니다. 둘 다 앱 안을 가리키는 링크라서 앱을 업데이트하면 따라 바뀝니다. 폰의 Remote Control 세션이나 Slack에서 "지금 어느 계정이야", "한도 찼어, 바꿔 줘", "dearly RC 켜 줘"라고 하면 에이전트가 이 스킬로 명령을 돌리고 짧게 답합니다. 전환이 거절되면 이유를 전하고, 그래도 하라고 해야만 `--force`를 붙입니다. 계정 추가와 삭제, 로그인과 로그아웃, 한도 초기화, `claude remote-control`이나 tmux로 서버 띄우기, Claude Code의 질문 화면에 답하기, 로그인 정보 읽기는 하지 않고 설정 창이나 맥 앞에서 하라고 알립니다.
- **자동 업데이트**: 하루에 한 번쯤 새 버전을 확인하고, 있으면 패널에 한 줄로 알립니다.

## 요구 사항

- macOS 26 이상, Apple silicon
- [Claude 데스크톱](https://claude.ai/download)과 Claude Code CLI

## 손대는 것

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
| `~/Library/Application Support/rota/` | 저장된 계정(Claude의 키로 암호화된 그대로), 이전 로그인, 휴지통, 사용량 캐시, 명령이 말을 거는 소켓, CLI 로그인을 받는 임시 설정 폴더, RC 폴더 목록과 서버 기록(`rc-*.json`, `rc-logs/`), 자동 전환 설정과 기록(`keeper.json`) |
| `https://claude.ai/api/organizations/<org>/usage`, `/api/account` | 사용량과 계정 이름 |

Claude.app 자체는 바꾸지 않고, 복호화한 값은 디스크나 로그에 쓰지 않습니다. 사용자가 정한 `CLAUDE_CONFIG_DIR` 폴더는 건드리지 않습니다.

## 소스에서 빌드하기

```bash
swift test --disable-keychain   # 단위 테스트
scripts/build-app.sh            # build/rota.app을 만듭니다 (Apple Development 인증서가 없으면 임시 서명)
build/rota.app/Contents/MacOS/RotaApp --snapshot /tmp/rota-snap   # 견본 계정으로 화면을 그려 봅니다
scripts/release.sh              # Developer ID 서명, 공증, zip, DMG, 업데이트 피드
```

`--disable-keychain`은 SwiftPM이 github.com 로그인 정보를 키체인에서 찾다가 보이지 않는 확인 창에서 멈추는 일을 막습니다. Sparkle 공개 키는 `scripts/build-app.sh`의 `SPARKLE_PUBLIC_KEY` 기본값에 들어 있고, 비우면 그 빌드는 업데이트를 확인하지 않습니다.

`ROTA_HOME=<폴더>`를 주면 rota가 읽고 쓰는 파일 경로가 그 폴더 아래로 옮겨 가서, 견본 계정으로 `rota accounts`와 `rota status`를 시험할 수 있습니다. `ROTA_CLAUDE=<실행 파일>`을 함께 주면 RC 서버와 이어 붙이기가 진짜 Claude Code 대신 그 대역을 띄우므로, 견본 홈의 git 저장소로 `rota rc on|off|remove|list`를 시험할 수 있습니다. 키체인 항목은 옮겨 가지 않아 `rota usage`는 실제 "Claude Safe Storage"를 읽고, `rota switch`는 설치된 앱을 켭니다.

## 릴리스

`scripts/build-app.sh`의 `VERSION`을 올리고 `release-notes/<버전>.md`를 쓴 릴리스 PR을 main에 머지하면, GitHub Actions(`.github/workflows/release.yml`)가 서명, 공증, zip, DMG, `appcast.xml`을 만들고 `rota <버전>` 릴리스를 냅니다. 노트는 업데이트 창과 릴리스 설명에 그대로 쓰입니다. `VERSION`의 태그가 이미 있으면 아무것도 하지 않고, 노트가 없으면 실패합니다. 실패한 릴리스는 고친 뒤 Actions의 Release 워크플로를 main에서 다시 실행합니다.

서명 재료는 main에서만 쓸 수 있는 `release` environment의 Secrets에 있습니다. Developer ID 인증서(`DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`), 공증용 App Store Connect API 키(`NOTARY_API_KEY_P8`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER_ID`), Sparkle 개인 키(`SPARKLE_ED_PRIVATE_KEY`)입니다. 원본은 1Password와 맥 미니의 로그인 키체인에 있습니다.

CI가 막혔을 때는 맥 미니에서 `scripts/release.sh`로 같은 파일을 만들고, 스크립트가 마지막에 알려 주는 `gh release create` 명령으로 냅니다. 이때는 Developer ID Application 인증서, `xcrun notarytool store-credentials rota`로 만든 공증 프로필, 로그인 키체인의 Sparkle 업데이트 서명 키를 씁니다.

## 라이선스

MIT. Claude는 Anthropic, PBC의 상표입니다.
