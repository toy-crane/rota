# CLI 로그인

## Decisions

- 전환은 CLI 로그인을 제자리에서 바꿔 CLI도 새 계정으로 옮긴다. 기본 키체인 항목(`Claude Code-credentials`, 설정 폴더 접미사 없음)의 `claudeAiOauth`와 `~/.claude.json`의 계정 정보를 바꾼다. `CLAUDE_CONFIG_DIR` 없이 시작한 `claude`는 모두 따라간다. 단, RC 서버와 RC 세션은 따라가지 못하고 멈춘다([remote-control-servers](remote-control-servers.md)).
- 계정마다 CLI 로그인은 그 계정 자체의 로그인이다. 데스크톱 로그인에서 만들어 내지 않는다.
- 계정을 추가할 때 rota는 데스크톱 로그인이 끝나면 이어서 `claude auth login --claudeai --email <그 계정 이메일>`을 rota가 만든 임시 설정 폴더(`CLAUDE_CONFIG_DIR`)에서 실행해 CLI 로그인을 받는다. 받은 로그인을 저장하고 임시 폴더를 지운다. 지금 쓰는 CLI 로그인은 건드리지 않는다.
- 사용자가 터미널에서 `/login`으로 저장된 계정에 로그인하면 그 CLI 로그인도 저장한다.
- 전환할 때마다 나가는 계정의 CLI 로그인을 다시 저장한다. 그사이 CLI가 토큰을 갱신했을 수 있다.
- 대상 계정의 CLI 로그인이 없으면 CLI는 그대로 두고 알린다. rota는 CLI를 로그아웃시키지 않는다.
- 명령 하나만 다른 계정으로 돌릴 때(`rota run`)는 CLI 로그인을 옮기지 않는다. 계정마다 rota의 전용 설정 폴더에 실행용 로그인을 따로 받아 쓴다. 저장된 CLI 로그인을 복사해 쓰지 않는다(2026-12-29).
- `rota run`은 `PATH` 맨 앞에 둔 `claude` 스크립트에서 계정을 정한다. 실행용 로그인을 쓸 수 없으면 멈추고, 맥의 CLI 로그인을 대신 쓰지 않는다.

## Boundaries

- 사용자가 정한 `CLAUDE_CONFIG_DIR` 폴더와 그 키체인 항목은 건드리지 않는다. 계정을 추가할 때 rota가 만들고 지우는 임시 폴더와 `rota run`의 전용 폴더만 예외다.
- 서버 쪽 세션을 끝내는 일은 하지 않는다.

## Why

전환은 한 번의 클릭이나 자동 전환으로 일을 다른 계정에 넘기려고 있다. 제자리에서 바꾸면 열려 있는 터미널에도 닿고(CLI는 30초쯤 안에 키체인을 다시 읽는다) 대화 기록이 하나로 남는다. 데스크톱이 들고 있는 토큰에는 갱신 토큰이 없어서 오래가는 CLI 로그인이 될 수 없다.

맥 미니에서 터미널 `/login`으로 계정을 추가하면 지금 쓰는 CLI 로그인 자체가 새 계정으로 바뀌어, RC 서버와 Robo가 함께 넘어가고 RC가 끊긴다. 임시 설정 폴더에서 받으면 지금 쓰는 로그인을 건드리지 않고, 사용자는 터미널을 열지 않고 브라우저에서 허용 한 번으로 끝낸다(2026-12-05 사용자 결정).

사람이 대화하는 세션은 한 계정에 두고 토큰이 많이 드는 평가만 다른 계정으로 보내려면 두 계정을 동시에 써야 한다. 전환은 맥 전체를 옮기므로 맞지 않는다. 같은 로그인을 두 곳에 두면 한쪽이 토큰을 갱신할 때 다른 쪽이 풀릴 수 있어서 따로 받는다. 이 위험은 추측이고 시험하지 않았다. 평가 실행기는 부모의 `CLAUDE*` 변수를 지우고 맥의 기본 로그인을 찾으므로, 환경 변수만 정하면 조용히 다른 계정의 한도를 쓴다. `claude`를 부르는 순간에 정하면 실행기를 고치지 않아도 된다.

## Reconsider when

- Claude Code가 실행 중에 키체인 로그인을 다시 읽지 않거나, 항목 이름, `oauthAccount` 필드, 갱신 잠금 방식이 바뀔 때.
- Claude Code가 계정 전환을 스스로 제공할 때.
- 임시 설정 폴더에서 받은 로그인이 기본 항목과 같은 모양으로 남지 않을 때.
- 사람이 대화하는 터미널 세션을 두 계정으로 동시에 써야 할 때. `rota run`은 대화 기록을 나눈다.
- `claude setup-token`의 토큰이 어느 계정의 것인지 확인할 수 있게 될 때(1년짜리라 매달 로그인하지 않아도 된다).

## Still-rejected alternatives

- 계정마다 `CLAUDE_CONFIG_DIR`을 두고 셸에서 골라 쓰기: 새로 시작한 `claude`만 바뀌고 기록이 폴더마다 나뉜다. 평소 쓰는 터미널에는 맞지 않는다. 명령 하나만 돌리는 `rota run`은 이 방식을 쓴다.
- `claude setup-token`의 장기 토큰: Remote Control과 claude.ai 커넥터를 쓸 수 없다. `rota run`에도 쓰지 않는다. 명령에 이메일을 줄 수 없고 받은 토큰이 어느 계정의 것인지 알 수 없어서, 브라우저가 다른 계정으로 로그인해 있으면 엉뚱한 한도를 쓴다.
- 데스크톱의 토큰 캐시를 CLI에 쓰기: 갱신 토큰이 없는 짧은 토큰이다.
- 계정 추가 때 터미널 `/login`을 그대로 쓰기: 지금 쓰는 로그인이 바뀌어 RC와 Robo가 끊긴다.

## Evidence worth preserving

- Claude Code 2.1.335(2026-12-05)의 `claude auth login`에는 `--claudeai`, `--console`, `--email <email>`, `--sso` 옵션이 있다. 브라우저가 돌려줄 수 없을 때는 "After you sign in, paste the code shown." 흐름으로 코드를 붙여 넣는다.
- 키체인 항목 이름에는 `CLAUDE_CONFIG_DIR`이 있으면 그 경로의 sha256 앞 8자리가 붙는다. Claude Code는 이 항목을 30초 캐시하고 갱신할 때 잠금 파일을 쓰며, MCP 토큰도 같은 항목에 있다.
- 임시 설정 폴더에서 받은 로그인이 같은 모양(`claudeAiOauth`, `oauthAccount`)으로 남는지는 아직 확인하지 않았다.
- Claude Code 2.1.358(2026-12-29)에서 `CLAUDE_SECURESTORAGE_CONFIG_DIR`는 `CLAUDE_CONFIG_DIR`와 다른 폴더의 로그인을 읽게 한다. 로그인이 없는 폴더를 가리키면 기본 로그인을 쓰지 않고 "Not logged in"으로 끝난다.
