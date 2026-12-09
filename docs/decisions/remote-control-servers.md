# RC 서버

## Decisions

- 메뉴 막대 앱 rota가 RC 폴더 목록의 폴더마다 RC 서버를 띄우고 지켜보며, 멈춘 서버를 다시 띄운다. 별도 스크립트, LaunchAgent, Robo가 맡지 않는다.
- RC 폴더 목록은 하나이고 처음에는 비어 있다. 사용자가 "폴더 추가…"나 `rota rc on <경로>`로 넣은 폴더만 담고, 정해 둔 폴더(`~/code` 등)에서 저절로 채우지 않는다. 폴더마다 켜고 끄는 스위치가 있고, 끈 폴더는 목록에 남는다. 빼기는 설정 창의 "빼기"나 `rota rc remove <폴더>`로 하고, rota가 띄운 서버를 멈춘다. 폰이나 Slack에서 "dearly RC 켜 줘 / 꺼 줘"라고 하면 같은 목록이 바뀐다. 목록은 재시동과 전환 뒤에도 유지된다.
- RC 서버는 늘 CLI 계정으로 돈다. 전환이 끝나면 rota가 서버를 새 계정으로 다시 띄운다. 이전 계정에 서버를 남겨 두거나, 저장된 계정마다 서버를 따로 띄우지 않는다.
- rota는 지금 계정이 5H나 WK 한도에 닿았을 때만 스스로 전환한다. 대상은 CLI 로그인이 저장돼 있고 한도에 닿지 않은 저장된 계정이다. 이전 계정의 한도가 풀려도 저절로 돌아가지 않는다.
- 전환으로 끊긴 RC 대화는 이어 붙인다. 이 맥에 남은 대화 기록으로 새 계정의 RC 세션을 같은 폴더에 다시 열고, Claude 데스크톱에서는 열지 않는다.
- RC 서버는 `--no-create-session-in-dir`로 띄운다. 그래서 서버를 다시 띄워도 그 서버가 맡던 세션은 돌아오지 않고, 원래 checkout에서 바로 일하는 세션도 생기지 않는다.
- 맥이 어느 계정으로 넘어갔는지는 밖에서 Slack의 Robo에게 물어서 안다. rota는 지금 계정, 서버 상태, 마지막 자동 전환을 명령줄로 알려 준다.

## Boundaries

- rota의 RC 서버가 돌리지 않는 RC 세션(터미널의 `claude --remote-control`, Robo의 원격 대화, Claude 데스크톱)은 [session-sync](session-sync.md)의 넘기기를 따르고 이어 붙이지 않는다.
- rota가 띄우지 않은 RC 서버는 목록의 폴더를 맡고 있어도 건드리지 않는다.
- rota는 Claude Code의 신뢰 확인, "Enable Remote Control?", 로그인 질문에 스스로 대신 답하지 않고, 로그인하거나 로그아웃하지 않으며, 한도 초기화나 사용 크레딧을 스스로 쓰지 않는다.
- 하나의 예외로, 사람이 폴더를 골라 켜 달라고 한 요청에서는 rota가 그 폴더의 신뢰를 Claude Code의 설정(`~/.claude.json`)에 Claude Code와 같은 잠금을 지키며 적는다. 폴더를 이름으로 지정한 `rota rc on <폴더> --trust`와, 패널이나 설정 창의 "폴더 추가…"로 고른 폴더가 여기에 든다. 질문 화면에 답을 넣지 않고, "Enable Remote Control?"과 로그인은 여전히 사람이 한다. `--trust` 없는 `rota rc on`과 목록에 있는 폴더의 스위치는 신뢰를 적지 않는다(2026-12-07).

## Why

Claude는 RC 서버와 그 세션을 서버를 띄운 계정에서만 보여 주고, Claude Code는 맥의 로그인 계정이 바뀌면 RC를 멈춘다. 그래서 전환은 늘 서버의 일을 끊는다. 전환을 하는 앱이 언제 어떤 계정으로 서버를 다시 띄울지 아는 유일한 곳이다. 이 앱은 데스크톱 로그인 세션에서 돌아서 로그인 키체인을 읽을 수 있다. SSH 셸에서 태어난 프로세스는 따로 로그인한다.

바뀐 계정을 따라가면 CLI 로그인과 대화 기록이 하나로 남는다([cli-sign-in](cli-sign-in.md)). 대가로 폰도 맥이 넘어간 계정으로 들어가야 한다. 사용자는 2026-12-05에 계정마다 서버를 띄우는 안 대신 이 방식을 골랐다. 한도 때문에 하는 전환은 원격으로 일하던 중에 일어나고 대화 자체는 맥에 남아 있으므로, 새 계정에서 이어 연다. 사람이 없는 맥에서 데스크톱은 이어 갈 곳이 아니다.

서버를 다시 띄울 때 세션이 돌아오게 하려면 이 옵션을 빼야 하는데, 그러면 Claude Code가 서버를 띄울 때마다 원래 checkout(예: `~/code/nexus` 자체)에서 일하는 세션을 하나 미리 만든다. 사용자는 2026-12-06에 원래 checkout을 직접 고치는 세션이 생기는 쪽이 더 위험하다고 보고, 재시작 뒤 세션이 돌아오는 것을 포기했다. 전환으로 끊긴 대화는 이어 붙이기가 따로 살린다.

처음에는 패널이 `~/code` 바로 아래 저장소마다 스위치를 보였다. 사용자는 2026-12-07에 목록을 미리 채우지 말고 정해 둔 경로도 쓰지 말라고 정했다. 폴더 배치는 맥마다 다르고, 켤 폴더는 사용자가 직접 고른다.

폰에서 처음 켜는 폴더는 Claude Code가 폴더를 믿는지 묻고 멈춘다. 이 질문은 맥 앞의 터미널에서만 답할 수 있고, Claude Code는 질문 직후 들어온 답을 버려서 프로그램이 대신 누를 수 없다. 사용자는 2026-12-07에 "○○ RC 켜 줘"처럼 폴더를 직접 말한 요청을 그 폴더를 믿는다는 뜻으로 보고, rota 명령이 신뢰를 적게 했다. 같은 날 "폴더 추가…"에서 폴더를 고른 것도 같은 뜻으로 보기로 넓혔다. 맥 앞에서 고른 폴더도 신뢰 질문에 멈추면 터미널을 따로 열어야 해서, 서버가 신뢰 때문에 뜨지 못하는 일을 거의 없애려는 것이다. Claude Code 2.1.335는 신뢰를 `projects[<폴더>].hasTrustDialogAccepted`에 두고, 이 파일을 쓸 때마다 `~/.claude.json.lock` 잠금을 잡고 최신 내용을 다시 읽어 합친다. 같은 잠금을 지키면 돌고 있는 Claude 프로세스와 서로 덮어쓰지 않는다. 기록은 앱 밖 스크립트가 아니라 rota가 해서, 형식이 바뀌면 한 곳만 고친다. "Enable Remote Control?"은 맥마다 한 번이고 Claude Code가 동의를 따로 남기므로 적지 않는다.

돌아가지 않는 이유는 돌아갈 때마다 RC가 한 번 더 끊기기 때문이다. 다섯 계정이 모두 ODD 팀 플랜 좌석이라 어느 계정으로 일하든 같은 조직의 일이다.

## Reconsider when

- Claude Code가 로그인 계정이 바뀐 뒤에도 RC 서버나 세션을 이어 가거나, 서버 하나를 여러 계정에 보여 줄 때.
- 한 계정으로 시작한 대화를 다른 계정에서 Remote Control로 이어 열 수 없게 될 때.
- Claude Code가 `claude remote-control`을 계속 띄워 두는 방법을 스스로 제공할 때.
- 맥이 넘어간 계정을 몰라서 폰에서 맥을 못 찾는 일이 생길 때(전환 알림을 다시 본다).
- Claude Code가 신뢰를 다른 곳에 두거나, `~/.claude.json`의 잠금 방식을 바꾸거나, RC에 신뢰를 주는 공식 옵션을 낼 때(`--trust`를 그쪽으로 옮긴다).

## Still-rejected alternatives

- 저장된 계정마다 `CLAUDE_CONFIG_DIR`을 따로 두고 서버를 동시에 띄우기: 폴더마다 대화 기록과 설정이 나뉘고 [cli-sign-in](cli-sign-in.md)이 거절한 방식을 다시 연다. 폰의 계정을 바꾸지 않고 어느 계정에서든 맥을 봐야 할 때 다시 본다.
- 서버를 한 계정에 고정하고 전환하지 않기: 그 계정이 한도에 닿으면 서버가 쓸모없어진다.
- `claude-rc` 스킬의 tmux 재시작 루프나 LaunchAgent만 쓰기: 전환을 몰라서 어느 계정으로든 서버를 계속 다시 띄우고, SSH로 띄운 사본은 따로 로그인한다.
- 전환 뒤 빈 서버만 다시 띄우기: 한도에 걸릴 때마다 폰에서 처음부터 다시 설명해야 한다. 이어 붙이기가 믿을 수 없다고 드러나면 다시 본다.
- `--no-create-session-in-dir` 없이 서버 띄우기: 재시작 뒤 세션은 돌아오지만, 서버가 뜰 때마다 원래 checkout에서 일하는 세션이 생긴다. 서버가 자주 죽어서 폰에서 하던 일을 자꾸 잃게 되면 다시 본다. 실측 때는 `defaults write com.toycrane.rota rcCreateSessionInDir -bool YES`로 이쪽을 시험할 수 있다.
- 신뢰 질문 화면에 에이전트가 시간차를 두고 y를 넣기(`claude-rc` 방식): Claude Code가 사람이 아닌 답을 막으려고 둔 장치를 피해 가는 일이다.
- 신뢰를 스킬의 스크립트가 적기: 잠금 처리가 앱 밖에 하나 더 생겨 테스트와 관리가 나뉜다.
- 끊긴 대화를 Claude 데스크톱에서 열기: 사람이 없는 맥의 데스크톱은 이어 갈 곳이 아니고, 두 프로그램이 한 대화를 함께 쓰면 기록이 망가질 수 있다.
- 사람이 고른 때에 이어 붙인 대화를 데스크톱으로 넘기기(rota가 그 대화의 프로세스를 먼저 내리고 `claude://resume`으로 열기): 사용자는 2026-12-09에 만들지 않기로 했다. 맥 미니는 그날부터 한 계정에 고정하고 자동 전환을 꺼서 이어 붙인 대화가 생기지 않고, 계정은 맥북에서 돌린다. 사용자는 맥 미니 앞이 아니라 맥북에서 일하는데, 넘기기는 맥 미니의 데스크톱에만 열 수 있다. 맥북에서는 맥 미니의 RC 세션에 그 계정으로 Remote Control로 들어가면 된다. 맥북 데스크톱의 SSH 세션은 맥 미니에 있던 CLI 대화를 이어 열지 못한다. 맥 미니에서 다시 계정을 돌리거나, 맥 미니 앞에서 이어 붙인 대화를 이전 기록까지 보며 이어 가야 할 일이 생기면 다시 본다. 다시 만든다면 그 대화의 프로세스가 끝난 것을 확인한 뒤에만 연다.

## Evidence worth preserving

- Claude Code 2.1.335(2026-12-05에 바이너리 문자열로 읽었고 실행으로 보지는 않았다): 대화형 RC 세션은 호스트 계정이 바뀌면 "Remote Control stopped — the app running this session is now signed in to a different Claude account"나 "signed-in claude.ai account or organization changed on this machine — run /remote-control to start a session for the current account"로 멈춘다. 다른 계정으로 다시 붙이면 "Reattach stash owner differs from current credential account — dropping stash, minting fresh (history not uploaded)"를 남긴다. 폴링이 401을 받은 서버는 환경을 다시 등록하고 "could not renew this environment's credential: the server issued a new environment instead. Restart `claude remote-control` to start fresh."로 멈춘다. 이는 [cli-sign-in](cli-sign-in.md)의 "실행 중인 `claude`도 따라간다"가 RC에는 맞지 않는다는 뜻이다.
- [Remote Control 문서](https://code.claude.com/docs/en/remote-control)(2026-12-05): 세션은 시작한 계정의 Claude 앱에만 보인다. 서버는 네트워크가 10분쯤 끊기면 종료한다. 같은 폴더에서 `claude remote-control`을 다시 띄우면 4시간 안의 세션이 돌아온다. 단, `--no-create-session-in-dir`로 띄웠거나 그사이 같은 폴더에 다른 서버가 돌았으면 돌아오지 않는다.
- Claude Code 2.1.335(2026-12-05 rota-keeper 구현 중 바이너리로 읽음): 이 옵션을 주면 서버가 시작할 때 폴더의 bridge pointer를 읽지 않는다(`createSessionInDir??true`가 거짓이면 `readBridgePointer`를 건너뜀).
- 2026-12-05 맥 미니의 RC 서버는 터미널에서 손으로 띄운 `~/code/nexus`의 `claude rc` 하나였다.
- 2026-12-09 맥 미니에서 rota가 이어 붙인 대화를 `claude://resume?session=<id>`로 열자 Claude 데스크톱이 확인 창 없이 받았고, 데스크톱의 세션 기록에 `adoptedFromOtherSurface: true`가 붙었다. rota의 이어 붙이기 프로세스는 그 대화를 계속 잡고 있어서 두 프로세스가 한 기록을 쓰게 됐고, 사람이 그 프로세스를 직접 내렸다. 데스크톱의 "Connect new sessions to Remote Control"은 데스크톱에서 새로 시작한 세션에만 적용되어, 불러온 대화는 RC가 꺼진 채 남았다. 33.8MB 기록도 경고는 떴지만 잘 이어졌다.
