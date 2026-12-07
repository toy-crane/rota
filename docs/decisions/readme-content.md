# README 내용

## Decisions

- 루트 `README.md`는 "이 저장소가 무엇을 하는가"에만 답한다. 이름과 한 줄 소개, 스크린샷 하나, 비공식 앱 고지, 한 줄짜리 기능 목록, 받는 곳, 더 볼 문서 링크, 라이선스만 둔다(2026-12-07).
- 기능 하나는 README에서 한 줄이다. 동작의 세부(기다리는 시간, 되돌리는 조건, 명령 옵션)는 스펙, `rota help`, `rota` 스킬에 둔다.
- 개발, 릴리스, 개인정보 세부는 `docs/` 아래 문서에 두고 README는 링크만 건다. rota가 읽고 쓰는 파일과 키체인 항목 표는 `docs/privacy.md`, 빌드와 시험용 환경 변수는 `docs/development.md`, 릴리스 절차와 서명 재료는 `docs/releasing.md`다.

## Boundaries

- 새 기능이 생기면 README에는 기능 목록에 한 줄만 더한다. 그 기능이 손대는 파일은 `docs/privacy.md`에 적는다.
- README는 합니다체 한국어로 쓴다([AGENTS.md](../../AGENTS.md)).

## Why

README가 기능마다 문단을 쓰고 파일 표, 빌드, 릴리스 절차, secret 이름까지 담아 1,300단어를 넘었다. 처음 온 사람은 무엇을 하는 앱인지 알기 전에 메인테이너용 글을 지나야 했다. 2026-12 조사에서 잘 알려진 macOS 메뉴 막대 앱 README(Stats, Ice, Maccy, MonitorControl, Hidden Bar 등)는 대부분 소개와 그림, 설치, 한 줄 기능 목록으로 끝나고, 릴리스 절차는 `docs/RELEASING.md` 같은 문서로, 자세한 개인정보 목록은 따로 둔다. 사용자는 2026-12-07에 표를 README에 요약하는 안보다 "무엇을 하는지만 답하는" README를 골랐다.

## Reconsider when

- rota를 소유자 말고 다른 사람에게 내놓아, 설치 전에 권한과 개인정보를 README에서 바로 보여야 할 때.

## Still-rejected alternatives

- 손대는 파일 표를 README에 그대로 두기: 비공식 앱이 키체인을 읽는다는 점을 앞에 보이지만, 무엇을 하는 앱인지 답하는 글을 가린다. 다른 사람에게 내놓을 때 다시 본다.
- README에 개인정보를 3–4줄로 요약하기: 사용자가 핵심만 남기라고 해서 링크로 대신한다.
