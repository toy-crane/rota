# README 줄이기

루트 `README.md`가 "이 저장소가 무엇을 하는가"에만 답하게 줄인다. 처음 온 사람은 첫 화면에서 무엇을 하는 앱인지, 어디서 받는지 알고 끝난다. 개발, 릴리스, 개인정보 세부는 지우지 않고 `docs/` 아래 문서로 옮긴다.

- 결정: [readme-content](../../decisions/readme-content.md)는 README에 둘 것과 `docs/`로 보낼 것, 옮길 문서의 이름을 정한다.
- 결정: [release](../../decisions/release.md)는 릴리스 절차 자체를 정한다. 이 작업은 그 설명이 놓이는 자리만 옮기고 절차는 바꾸지 않는다.
- 제품: [PRODUCT.md](../../../PRODUCT.md)의 한 줄 정의와 할 수 있는 일이 README 소개와 기능 목록의 기준이다.

## 사용자가 보는 결과

- GitHub 저장소 첫 화면에서 이름, 한 줄 소개, 패널 스크린샷, 비공식 앱 고지, 한 줄짜리 기능 목록이 스크롤 한두 번 안에 끝난다.
- 받는 곳이 한 줄로 보인다(최신 릴리스 링크와 요구 사항).
- 빌드, 시험용 환경 변수, 릴리스 절차, secret 이름, 손대는 파일 표는 README에 없고, README 맨 아래 링크로 각 문서에 간다.

## 범위

들어가는 것:

- README 다시 쓰기. 섹션은 이 순서다.
  1. 제목과 한 줄 소개. 이름 뜻 한 줄은 남겨도 된다.
  2. 패널 스크린샷. 지금 쓰는 `docs/images/panel-keeper-light.png`와 다크 버전.
  3. 비공식 앱 고지. 두 줄 이내.
  4. 하는 일. 한 항목에 한 줄, 여섯 줄 이내. 사용량 보기, 한 번에 전환, 자동 전환, Remote Control 서버 지키기와 이어 붙이기, 에이전트용 명령과 스킬, 자동 업데이트.
  5. 받기. 최신 릴리스 링크와 요구 사항(macOS 26 이상, Apple silicon, Claude 데스크톱과 Claude Code CLI)을 한두 줄로.
  6. 더 보기. `docs/privacy.md`, `docs/development.md`, `docs/releasing.md`, PRODUCT, 용어집, 결정, 스펙으로 가는 링크.
  7. 라이선스 한 줄과 상표 고지.
- 새 문서 세 개. 지금 README의 내용을 뜻을 바꾸지 않고 옮긴다.
  - `docs/privacy.md`: "손대는 것" 표와 그 아래 문단(Claude.app을 바꾸지 않는다, 복호화한 값을 쓰지 않는다, `CLAUDE_CONFIG_DIR`을 건드리지 않는다).
  - `docs/development.md`: "소스에서 빌드하기" 섹션 전체(명령, `--disable-keychain` 설명, Sparkle 공개 키, `ROTA_HOME`, `ROTA_CLAUDE`).
  - `docs/releasing.md`: "릴리스" 섹션 전체(릴리스 PR, 서명 재료와 Secrets 이름, CI가 막혔을 때의 길).

빠지는 것:

- 지금 "하는 일"의 문단 속 세부(2분, 10분, 30분 같은 시간, 되돌리는 조건, 명령 옵션 목록, 스킬이 하지 않는 일). 옮기지 않고 README에서만 뺀다. 같은 내용이 스펙, `rota help`, `skills/rota/SKILL.md`에 있다.
- README 맨 위의 rota-foundation, rota-keeper 스펙 링크. "더 보기"의 스펙 링크로 대신한다.

## 인수 기준

1. README가 50줄 이내, 400단어 이내다(`wc -l`, `wc -w`). 지금은 75줄, 1,335단어다.
2. README에 다음이 없다: `swift`, `scripts/`, `ROTA_HOME`, `ROTA_CLAUDE`, `SPARKLE`, `DEVELOPER_ID`, `NOTARY`, `~/Library`, `키체인`, `docs/specs/rota-` 링크.
3. "하는 일"의 항목은 모두 한 줄이고 여섯 개 이내다.
4. README에 최신 릴리스로 가는 링크(`https://github.com/toy-crane/rota/releases/latest`)와 macOS 26 이상, Apple silicon이 있다.
5. 지금 README의 "손대는 것" 표의 행, "소스에서 빌드하기"와 "릴리스" 섹션의 모든 명령, 경로, 환경 변수, Secret 이름이 `docs/privacy.md`, `docs/development.md`, `docs/releasing.md` 중 하나에 그대로 있다.
6. README의 모든 상대 링크와 이미지 경로가 저장소 안의 파일을 가리킨다.
7. README는 합니다체 한국어이고 줄표로 문장을 잇지 않는다([AGENTS.md](../../../AGENTS.md)).

## 정한 것과 이유

- README는 무엇을 하는 앱인지에만 답한다. 사용자가 "핵심만, 이 repo가 뭐 하는 건지만 답하면 된다"고 정했다. 근거가 된 조사와 버린 대안은 [readme-content](../../decisions/readme-content.md)에 있다.
- 손대는 파일 표는 README에 요약도 남기지 않고 `docs/privacy.md` 링크로만 잇는다. 사용자가 3–4줄 요약안 대신 핵심만 남기는 쪽을 골랐다.
- 내용은 지우지 않고 옮긴다. 표와 빌드, 릴리스 설명은 다른 곳에 같은 글이 없어서, 지우면 메인테이너와 에이전트가 찾을 곳이 없어진다.

## 가정

- README는 지금처럼 한국어로 쓴다. PRODUCT.md가 다른 사람에게 내놓을지를 아직 정하지 않았기 때문이다(에이전트가 정함, 바꿔도 됨).
- "받기" 한 줄을 둔다. 사용자가 "무엇을 하는지만"이라고 했지만 지금 README에는 받는 곳이 아예 없고, 한 줄이면 첫 화면을 가리지 않는다(에이전트가 정함, 빼도 됨).
- Homebrew cask는 만들지 않는다. 조사한 앱 대부분이 안내하지만 rota에는 cask가 없고, 이 작업은 글만 옮긴다(에이전트가 정함).
- 옮길 문서 이름은 `docs/privacy.md`, `docs/development.md`, `docs/releasing.md`다. `docs/decisions/release.md`와 헷갈리지 않게 릴리스 문서는 `releasing`으로 한다(에이전트가 정함, 바꿔도 됨).

## 손대지 않는 것

- 앱 코드, 스크립트, 워크플로: 글을 옮기는 작업이라 동작이 바뀌면 안 된다.
- GitHub 저장소 설명 문구: 이미 한 줄 소개와 같다.
- `docs/images/`의 그림: 지금 그림을 그대로 쓴다.
- 지난 스펙의 README 언급([rota-agent-skill](../rota-agent-skill/spec.md) 인수 기준 7, [auto-release](../auto-release/spec.md)): 이미 나간 작업의 기록이다. 그 설명은 이제 `rota help`, 스킬, `docs/releasing.md`에 있다.

## 미룬 것

없다.

## 남은 위험

- 비공식 앱이 키체인과 Claude 데이터를 읽는다는 사실이 README 첫 화면에서는 링크 하나로만 보인다. 다른 사람에게 내놓게 되면 [readme-content](../../decisions/readme-content.md)의 다시 볼 조건에 따라 README에 요약을 되살린다.

## Setup before implementation

None.

## Post-release check

None.
