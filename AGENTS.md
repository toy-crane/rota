# rota

rota는 macOS 메뉴 막대 앱이다. 한 사람의 Claude 계정 여러 개를 Claude 데스크톱과 Claude Code CLI에서 교대로 돌리고, 지금 계정이 사용량 한도에 닿으면 여유 있는 계정으로 넘어가며, Claude Code Remote Control 서버를 계속 띄워 둔다. Swift(SwiftUI) 네이티브 앱이고 Apple 시스템 스타일을 따른다. Claude Desktop Baton을 대신한다.

## 먼저 읽을 것

- 용어는 [GLOSSARY.md](GLOSSARY.md), 정해 둔 결정은 [docs/decisions/README.md](docs/decisions/README.md), 만들 것은 [docs/specs/](docs/specs/)에 있다.

## 커밋 정책

- 논리적인 작업 단위를 마칠 때마다 자동으로 커밋한다.
- 하나의 커밋에는 하나의 논리적 변경만 담는다.
- Conventional Commits 형식의 메시지를 쓴다.
- `main`에 직접 push하지 않는다. 작업 브랜치에서 커밋하고 검토 준비 상태로 PR을 연다.

## 한국어 글쓰기

- 문서와 사용자에게 보이는 글은 쉬운 한국어로 쓴다. 결정 문서와 스펙은 간결한 한다체, README와 앱 문구는 합니다체로 쓴다.
- 코드 식별자, CLI 명령, 파일 경로, 제품의 공식 이름은 원문 표기를 그대로 쓴다.
- 문장을 줄표로 잇지 않는다.
