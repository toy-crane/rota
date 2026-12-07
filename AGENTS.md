# rota

rota는 macOS 메뉴 막대 앱이다. 한 사람의 Claude 계정 여러 개를 Claude 데스크톱과 Claude Code CLI에서 교대로 돌리고, 지금 계정이 사용량 한도에 닿으면 여유 있는 계정으로 넘어가며, Claude Code Remote Control 서버를 계속 띄워 둔다. Swift(SwiftUI) 네이티브 앱이고 Apple 시스템 스타일을 따른다.

## 먼저 읽을 것

- 화면을 만들거나 검토하는 작업은 [DESIGN.md](DESIGN.md)를 먼저 읽는다.
- 제품이 무엇인지는 [PRODUCT.md](PRODUCT.md), 용어는 [GLOSSARY.md](GLOSSARY.md), 정해 둔 결정은 [docs/decisions/README.md](docs/decisions/README.md), 만들 것은 [docs/specs/](docs/specs/)에 있다.

## 커밋 정책

- 논리적인 작업 단위를 마칠 때마다 자동으로 커밋한다.
- 하나의 커밋에는 하나의 논리적 변경만 담는다.
- Conventional Commits 형식의 메시지를 쓴다.
- `main`에 직접 push하지 않는다. 작업 브랜치에서 커밋하고 검토 준비 상태로 PR을 연다.

## 한국어 글쓰기

- 문서와 사용자에게 보이는 글은 쉬운 한국어로 쓴다. 결정 문서와 스펙은 간결한 한다체, README와 앱 문구는 합니다체로 쓴다.
- 코드 식별자, CLI 명령, 파일 경로, 제품의 공식 이름은 원문 표기를 그대로 쓴다.
- 문장을 줄표로 잇지 않는다.

<!-- BEGIN stack-context: SwiftUI -->
## SwiftUI (Apple 플랫폼 UI)

rota의 화면은 SwiftUI로 만든다. Apple은 에이전트 스킬이나 `llms.txt`를 내지 않는다. 메뉴 막대, 패널, 설정 창, 재질과 색을 건드리는 작업을 시작할 때 Apple 공식 문서를 그때그때 읽는다. 문서 주소 끝에 `.md`를 붙이면 마크다운으로 받을 수 있다. 사본을 저장소에 두지 않는다.

- SwiftUI: https://developer.apple.com/documentation/swiftui.md, 심볼마다 `https://developer.apple.com/documentation/swiftui/<symbol>.md` (예: `menubarextra.md`)
- Liquid Glass: https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views.md
- Human Interface Guidelines: https://developer.apple.com/design/human-interface-guidelines/the-menu-bar.md, 같은 경로의 `materials.md`, `color.md`

읽은 내용은 이 맥에 설치된 Xcode와 Swift 버전(`xcodebuild -version`, `swift --version`)과 맞춰 보고, 문서의 `availability`가 앱의 최소 macOS와 맞는지 확인한다.

빌드, 테스트, 미리보기는 Xcode가 제공하는 MCP 서버(`xcrun mcpbridge`)로도 쓸 수 있다. 연결과 권한은 https://developer.apple.com/documentation/xcode/giving-external-agents-access-to-xcode.md 를 따른다. Xcode 설정의 Intelligence에서 외부 에이전트 접근을 허용하고, 프로젝트를 Xcode에서 연 뒤 쓴다.
<!-- END stack-context: SwiftUI -->

<!-- BEGIN stack-context: Sparkle -->
## Sparkle (앱 업데이트)

rota의 자동 업데이트는 Sparkle 2로 한다. 버전은 `Package.swift`에 고정돼 있다. Sparkle은 에이전트 스킬이나 `llms.txt`를 내지 않는다. 업데이트 확인, 업데이트 알림, appcast, 업데이트 서명, 배포 스크립트가 `Sparkle.framework`를 넣고 서명하는 방식을 건드리는 작업을 시작할 때 공식 문서를 그때그때 읽는다. 사본을 저장소에 두지 않는다.

- https://sparkle-project.org/documentation/ (설정, 배포, gentle reminders, 사용자 정의, API 참고)
- https://github.com/sparkle-project/Sparkle/releases (릴리스 노트)

읽은 내용은 `Package.swift`에 고정한 버전과 맞춰 보고, 둘이 다르면 그 태그의 헤더를 확인한다.
<!-- END stack-context: Sparkle -->

<!-- BEGIN stack-context: GitHub Actions -->
## GitHub Actions (릴리스 자동화)

rota의 릴리스는 GitHub Actions의 호스팅 macOS 러너에서 돈다([release](docs/decisions/release.md)). GitHub은 Actions용 공식 에이전트 스킬을 내지 않고, 문서를 `llms.txt`와 마크다운 API로 낸다. 워크플로, 러너 이미지, Secrets, environment, 릴리스 권한을 건드리는 작업을 시작할 때 그때그때 읽는다. 사본을 저장소에 두지 않는다.

- https://docs.github.com/llms.txt (문서 목록과 API 안내)
- `https://docs.github.com/api/article/body?pathname=<문서 경로>` 로 문서 한 편을 마크다운으로 받는다. 경로는 `https://docs.github.com/api/search/v1?query=<검색어>&language=en&version=free-pro-team@latest` 로 찾는다.
- https://github.com/actions/runner-images/tree/main/images/macos (macOS 러너 이미지별 Xcode, Swift 버전)

읽은 내용은 워크플로가 고른 러너 이미지의 Xcode 버전, 그리고 이 맥의 `xcodebuild -version`과 맞춰 본다.
<!-- END stack-context: GitHub Actions -->
## Evals

LLM 평가의 루트는 `evals/`다. 실행기는 `evals/run.py`이고, 회귀 묶음은 `evals/regression/`(기록 `log.md`, 칸 이력 `cell-history.json`, 기준마다 폴더)에 있다. 역량 평가는 `evals/<spec 폴더 이름>/`에 두고, 끝나면 졸업시켜 지운다.

- `rota` 스킬(`skills/rota/`)을 바꾸면 회귀 묶음을 돌린다. 모델 호출은 API 키로 하고, 키는 환경 변수나 저장소의 `.env`(`ANTHROPIC_API_KEY`)에서 읽는다. 한 번에 약 $3이 든다.
  `swift build --disable-keychain && python3 evals/run.py evals/regression/rota-agent-skill --variant runs --skill skills/rota --split test`
  돌리기 전에 지난 `runs/` 폴더를 지운다. 결과 폴더는 커밋하지 않는다.
