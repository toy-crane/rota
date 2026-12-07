# 릴리스

## Decisions

- 릴리스는 사람이 연 릴리스 PR에서 시작한다. 릴리스 PR은 `scripts/build-app.sh`의 `VERSION`을 새 값으로 올리고 `release-notes/<버전>.md`를 함께 넣는다. 버전과 노트는 사람이 정하고 쓴다.
- main에 들어온 커밋의 `VERSION`에 맞는 `v<버전>` 태그가 아직 없으면, GitHub Actions가 서명, 공증, zip, DMG, appcast를 만들고 그 태그로 GitHub Release를 낸다. 태그가 이미 있으면 아무것도 하지 않는다. 기능 PR 머지는 릴리스를 만들지 않는다.
- 빌드는 GitHub 호스팅 macOS 러너에서 돈다. Developer ID 인증서, 공증 자격, Sparkle 개인 키는 GitHub Secrets에 둔다.

## Boundaries

- 맥 미니에서 `scripts/release.sh`로 손으로 내는 길은 CI가 막혔을 때의 대비로 남긴다.
- 서명 재료는 main 브랜치에서 도는 릴리스 작업만 쓴다. 포크 PR이나 다른 브랜치의 작업은 쓰지 못한다.

## Why

릴리스 노트는 Sparkle 업데이트 창에 그대로 뜨는 한국어 글이라서 커밋 제목에서 만들 수 없다. 커밋에서 버전과 노트를 만드는 도구를 쓰면 노트를 매번 다시 고쳐 써야 하고, 머지할 때마다 내는 도구는 기능 PR마다 사용자에게 업데이트를 보낸다. 지금도 릴리스는 `VERSION`과 노트를 함께 올리는 PR로 하고 있어서, 그 PR의 머지를 신호로 삼으면 습관이 바뀌지 않는다. 저장소가 공개라 호스팅 macOS 러너는 무료이고 맥 미니가 꺼져 있어도 된다. 공개 저장소에 셀프 호스트 러너를 달면 포크 PR의 코드가 서명 키가 있는 맥에서 돌 수 있다.

## Reconsider when

- 저장소가 비공개로 바뀌어 macOS 러너 시간이 돈이 될 때.
- 릴리스 노트를 사용자에게 보이지 않거나 커밋에서 만들어도 되게 될 때.
- 호스팅 러너에 rota가 쓰는 Xcode 세대가 한동안 없을 때.

## Still-rejected alternatives

- release-please: 노트가 커밋 제목에서 나와 한국어 업데이트 노트와 맞지 않는다. 노트를 커밋과 따로 쓰게 지원하면 다시 본다.
- semantic-release: 기능 PR 머지마다 사용자에게 업데이트가 나간다.
- 맥 미니 셀프 호스트 러너: 공개 저장소에서 포크 PR 코드가 서명 키가 있는 맥에서 돌 수 있고, 맥이 꺼져 있으면 릴리스가 멈춘다.

## Evidence worth preserving

- `Package.swift`에 고정한 Sparkle 2.10.1의 `generate_appcast`는 `--ed-key-file -`로 secret 환경 변수에서 개인 키를 받는다(2026-12-07, 로컬 `--help`로 확인).
- `actions/runner-images`에 macOS 26과 Xcode 27 arm64 러너 이미지가 있다(2026-12-07 확인). 이 맥은 Xcode 27.2, Swift 6.4.2다.
