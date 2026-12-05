# CLI 로그인

## Decisions

- 전환은 CLI 로그인을 제자리에서 바꿔 CLI도 새 계정으로 옮긴다. 기본 키체인 항목(`Claude Code-credentials`, 설정 폴더 접미사 없음)의 `claudeAiOauth`와 `~/.claude.json`의 계정 정보를 바꾼다. `CLAUDE_CONFIG_DIR` 없이 시작한 `claude`는 모두 따라간다. 단, RC 서버와 RC 세션은 따라가지 못하고 멈춘다([remote-control-servers](remote-control-servers.md)).
- 계정마다 CLI 로그인은 그 계정 자체의 로그인이다. 데스크톱 로그인에서 만들어 내지 않는다.
- 계정을 추가할 때 rota는 데스크톱 로그인이 끝나면 이어서 `claude auth login --claudeai --email <그 계정 이메일>`을 rota가 만든 임시 설정 폴더(`CLAUDE_CONFIG_DIR`)에서 실행해 CLI 로그인을 받는다. 받은 로그인을 저장하고 임시 폴더를 지운다. 지금 쓰는 CLI 로그인은 건드리지 않는다.
- 사용자가 터미널에서 `/login`으로 저장된 계정에 로그인하면 그 CLI 로그인도 저장한다.
- 전환할 때마다 나가는 계정의 CLI 로그인을 다시 저장한다. 그사이 CLI가 토큰을 갱신했을 수 있다.
- 대상 계정의 CLI 로그인이 없으면 CLI는 그대로 두고 알린다. rota는 CLI를 로그아웃시키지 않는다.

## Boundaries

- 사용자가 정한 `CLAUDE_CONFIG_DIR` 폴더와 그 키체인 항목은 건드리지 않는다. 계정을 추가할 때 rota가 만들고 지우는 임시 폴더만 예외다.
- 서버 쪽 세션을 끝내는 일은 하지 않는다.

## Why

전환은 한 번의 클릭이나 자동 전환으로 일을 다른 계정에 넘기려고 있다. 제자리에서 바꾸면 열려 있는 터미널에도 닿고(CLI는 30초쯤 안에 키체인을 다시 읽는다) 대화 기록이 하나로 남는다. 데스크톱이 들고 있는 토큰에는 갱신 토큰이 없어서 오래가는 CLI 로그인이 될 수 없다.

맥 미니에서 터미널 `/login`으로 계정을 추가하면 지금 쓰는 CLI 로그인 자체가 새 계정으로 바뀌어, RC 서버와 Robo가 함께 넘어가고 RC가 끊긴다. 임시 설정 폴더에서 받으면 지금 쓰는 로그인을 건드리지 않고, 사용자는 터미널을 열지 않고 브라우저에서 허용 한 번으로 끝낸다(2026-12-05 사용자 결정).

## Reconsider when

- Claude Code가 실행 중에 키체인 로그인을 다시 읽지 않거나, 항목 이름, `oauthAccount` 필드, 갱신 잠금 방식이 바뀔 때.
- Claude Code가 계정 전환을 스스로 제공할 때.
- 임시 설정 폴더에서 받은 로그인이 기본 항목과 같은 모양으로 남지 않을 때.
- 두 계정을 동시에 다른 터미널에서 써야 할 때.

## Still-rejected alternatives

- 계정마다 `CLAUDE_CONFIG_DIR`을 두고 셸에서 골라 쓰기 — 새로 시작한 `claude`만 바뀌고 기록이 폴더마다 나뉜다. 계정을 동시에 써야 할 때 다시 본다.
- `claude setup-token`의 장기 토큰 — 추론만 되고 Remote Control과 claude.ai 커넥터를 쓸 수 없다.
- 데스크톱의 토큰 캐시를 CLI에 쓰기 — 갱신 토큰이 없는 짧은 토큰이다.
- 계정 추가 때 터미널 `/login`을 그대로 쓰기 — 지금 쓰는 로그인이 바뀌어 RC와 Robo가 끊긴다.

## Evidence worth preserving

- Claude Code 2.1.335(2026-12-05)의 `claude auth login`에는 `--claudeai`, `--console`, `--email <email>`, `--sso` 옵션이 있다. 브라우저가 돌려줄 수 없을 때는 "After you sign in, paste the code shown." 흐름으로 코드를 붙여 넣는다.
- 키체인 항목 이름 규칙(`CLAUDE_CONFIG_DIR`이 있으면 그 경로의 sha256 앞 8자리가 붙는다), 30초 캐시, 갱신 잠금 파일, MCP 토큰이 같은 항목에 있다는 사실은 [Baton의 cli-sign-in 결정](https://github.com/toy-crane/claude-desktop-baton/blob/main/docs/decisions/cli-sign-in.md)에 있다.
- 임시 설정 폴더에서 받은 로그인이 같은 모양(`claudeAiOauth`, `oauthAccount`)으로 남는지는 아직 확인하지 않았다.
