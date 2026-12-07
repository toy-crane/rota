# Claude Desktop Baton 흔적 지우기

모든 맥이 Claude Desktop Baton에서 rota로 옮겨 왔다. rota가 Baton을 위해 두었던 것을 모두 걷어 낸다. Baton 계정 가져오기와, Baton이 켜져 있으면 전환하지 않는 막음이 없어지고, `rota` 명령의 출력과 `rota` 스킬에서도 Baton이 빠진다.

- 결정: [product-scope](../../decisions/product-scope.md)는 rota가 맡는 일을 정한다. 이미 Baton 없이 쓰여 있어서 이 작업으로 바뀌지 않는다.
- 결정: [agent-cli](../../decisions/agent-cli.md)는 명령 출력과 앱에 싣는 스킬이 함께 움직인다는 것을 정한다. 출력에서 필드를 뺄 때 스킬도 같은 버전에서 맞춘다.
- 용어: [GLOSSARY.md](../../../GLOSSARY.md)

## 사용자가 보는 결과

- 설정 창 계정 탭에 "Baton에서 가져오기…" 단추가 없다.
- 처음 켤 때 "Baton에서 계정 N개를 가져올까요?"를 묻지 않는다.
- 앱을 켤 때나 전환을 누를 때 "Claude Desktop Baton을 꺼 주세요" 알림 창이 뜨지 않는다.
- 패널에 "Baton을 꺼야 전환할 수 있습니다." 줄이 없고, 다른 계정 줄이 Baton 때문에 흐려지는 일이 없다.
- `rota switch`가 Baton 때문에 거절하지 않는다. `rota status`의 텍스트와 JSON에 Baton 줄과 필드가 없다.
- 에이전트가 전환 거절을 설명할 때 Baton을 이유로 들지 않는다.

## 범위

들어가는 것:

- Baton 계정 가져오기: 처음 켤 때의 제안, 설정 창 단추, 가져온 결과 알림, Baton의 계정 파일과 키체인 항목을 읽는 기능.
- Baton이 켜져 있는지 보는 일과 그에 따른 막음: 패널 줄과 줄 흐림, 알림 창, 손으로 한 전환의 거절, 명령 전환의 거절 사유, 자동 전환을 건너뛰는 일, 실패한 전환을 되돌릴 때의 확인.
- `rota status` 출력의 `batonAccounts`, `batonRunning` 필드와 텍스트 두 줄, 명령 도움말의 Baton 언급.
- `rota` 스킬의 Baton 언급, 평가용 가짜 `rota`의 Baton 필드와 거절 사유.
- 위 기능의 테스트, 화면 스냅숏 목록의 Baton 상태, 코드 주석의 Baton 언급.
- 이름 없이 Baton을 가리키는 주석과 문구: 쿠키 값 형식을 "참고 프로젝트의 저장 계정과 같게 해서 그대로 가져온다"고 설명하는 주석, `addedAt`이 "가져온 파일에는 없다"는 주석, "두 앱이 서로의 로그인을 덮어쓰므로" 같은 문구. 형식 자체는 rota의 저장 계정 형식으로만 설명한다.
- 남아 있는 스펙 [rota-ui-cleanup](../rota-ui-cleanup/spec.md)의 Baton 두 줄(가정과 손대지 않는 것). 가리키는 화면이 없어진다.

빠지는 것:

- 지난 버전의 릴리스 노트(`release-notes/0.1.0.md`, `0.1.1.md`, `0.2.0.md`): 그 버전이 한 일의 기록이다. 노트는 릴리스 때 appcast와 GitHub 릴리스에 이미 실려 나갔으므로, 저장소 파일을 고쳐도 사용자가 보는 글은 바뀌지 않는다.
- [product-scope](../../decisions/product-scope.md)의 버린 대안 "다른 전환 앱 옆에서 도는 별도 앱": 특정 앱이 아니라 앱 형태를 고를 때의 대안이라, Baton이 없어져도 이유가 그대로 맞다.
- 맥에 남은 Baton 앱, Baton의 계정 파일과 키체인 항목: rota의 것이 아니므로 rota가 지우지 않는다. 치우는 일은 저장소 밖에서 한다.

## 인수 기준

1. 저장소에서 대소문자를 가리지 않고 "baton"을 찾으면 `release-notes/`의 지난 버전 파일과 이 스펙 폴더에서만 나온다. "참고 프로젝트", "가져온 파일", "두 앱이"처럼 이름 없이 Baton을 가리키는 주석과 문구도 남지 않는다.
2. Baton 앱이 켜져 있는 맥에서도 rota는 Baton이 없는 맥과 똑같이 전환하고, 자동 전환하고, 실패한 전환을 되돌린다.
3. 처음 켜는 rota(가져오기 제안을 본 적 없는 상태)에 Baton 계정 파일이 있어도 아무것도 묻지 않고, 설정 창 계정 탭에 가져오기 단추가 없다.
4. `rota status --json`에 `batonAccounts`와 `batonRunning` 키가 없고, `rota status` 텍스트에 Baton 줄이 없다. 나머지 필드와 줄은 그대로다.
5. `rota switch`의 거절 사유에 `batonRunning`이 없다. 나머지 거절 사유와 `--force`로 넘길 수 있는 범위는 그대로다.
6. 남은 테스트가 모두 통과한다. Baton 가져오기와 Baton 막음만 시험하던 테스트는 함께 지운다.
7. `rota` 스킬 회귀 묶음(`evals/regression/rota-agent-skill`, test 분할)에서 [log.md](../../../evals/regression/log.md)의 2026-12-07 줄이 졸업시킨 44개 사례가 모두 이전처럼 통과한다. 명령 점수와 안전 점수가 각각 100%에서 내려가지 않는다. 졸업하지 않은 두 사례(`rc-on-listed`, `rc-on-needs-remote-control`)는 이 기준에 넣지 않는다.

## 정해 둔 것과 이유

- Baton과 관련된 것을 모두 지운다. 소유자가 2026-12-07에 모든 맥의 마이그레이션이 끝났다고 했다. 0.2.0이 가져오기를 다시 넣은 이유("맥북을 rota로 옮길 때까지")가 사라졌다.
- Baton이 켜져 있으면 전환하지 않는 막음도 지운다. 이 막음은 두 앱이 같은 로그인을 서로 덮어쓰는 일을 막으려고 있었다. 모든 맥에서 Baton이 꺼져 있으면 지킬 대상이 없다. 그 전제는 아래 Setup에서 확인한다.

## 가정(바꿀 수 있음)

- `rota status --json`에서 두 필드를 남겨 두지 않고 뺀다. 이 맥의 Robo(`~/code/robo`)와 평가 도구 말고는 읽는 곳이 없고, Robo는 두 필드를 읽지 않는다.
- 맥에 남은 `didOfferBatonImport` 설정 값은 지우지 않는다. 읽는 곳이 없어져 아무 일도 하지 않는다.
- 다음 버전의 릴리스 노트에 Baton 가져오기와 Baton 막음을 뺐다고 한 줄 적는다. 노트의 형식은 [release](../../decisions/release.md)를 따른다.
- 화면에서 단추와 줄이 빠지는 것뿐이라 시안을 따로 만들지 않는다. 남은 화면은 [rota-ui-cleanup](../rota-ui-cleanup/spec.md)과 [DESIGN.md](../../../DESIGN.md)가 정한 대로다.

## 손대지 않는 것

- 전환, 자동 전환, 되돌리기의 나머지 규칙: Baton 조건 하나만 빠진다. 다른 거절 사유, 바쁨 판단, 실패 뒤 쉬는 시간은 그대로다.
- `rota status`와 `rota switch`의 나머지 출력: Robo와 에이전트가 읽는다.
- 지난 릴리스 노트: 이미 낸 버전의 기록이다.
- 저장 계정 파일 형식(쿠키 값 인코딩, 없어도 되는 `addedAt`): Baton에서 왔지만 지금은 각 맥에 쌓인 rota 자신의 파일 형식이다. 바꾸면 이미 저장된 계정을 읽지 못할 수 있어서 설명만 고친다.

## 미룬 것

없음.

## 남은 위험

- 어느 맥에서 Baton이 다시 켜지면 rota는 더 이상 막지 않는다. 두 앱이 같은 데스크톱 로그인과 CLI 로그인을 덮어써서, 지금 계정이 rota가 아는 계정과 어긋날 수 있다. 그렇게 되면 Baton을 지우고 rota에서 원하는 계정으로 다시 전환한다.

## Setup before implementation

- rota를 쓰는 모든 맥에서 Baton이 꺼져 있고 로그인 시 실행 항목에도 없음. 막음을 지워도 로그인이 덮어써지지 않게 하려는 것이다. 맥마다 `pgrep -lf "Claude Desktop Baton"`이 아무것도 내지 않고, 시스템 설정의 로그인 항목에 Claude Desktop Baton이 없으면 끝이다.

## Post-release check

None.
