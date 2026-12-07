# 자동 릴리스

릴리스 PR이 main에 머지되면 사람 손 없이 새 버전이 나간다. 지금은 맥 미니에서 `scripts/release.sh`를 돌리고 `gh release create`를 손으로 친다. 앞으로는 GitHub Actions가 서명, 공증, zip, DMG, appcast를 만들고 GitHub Release를 낸다. 설치된 rota는 지금처럼 Sparkle로 그 릴리스를 받는다.

- 결정: [release](../../decisions/release.md)는 무엇이 릴리스를 시작하는지(릴리스 PR의 `VERSION` 변경), 버전과 노트를 누가 쓰는지, 빌드가 어디서 도는지, 서명 재료를 어디에 두는지를 정한다.
- 용어: [GLOSSARY.md](../../../GLOSSARY.md)

## 사용자가 보는 결과

- 개발자는 지금처럼 `VERSION`을 올리고 `release-notes/<버전>.md`를 쓴 릴리스 PR을 연다. 그 PR을 머지하면 끝이다. 맥 미니를 켜거나 명령을 칠 일이 없다.
- 머지 뒤 얼마 지나면 GitHub에 `rota <버전>` 릴리스가 Latest로 올라온다. 노트는 `release-notes/<버전>.md` 그대로이고, `rota-<버전>.zip`, `rota-<버전>.dmg`, `appcast.xml`이 붙는다.
- rota를 쓰는 사람은 지금과 똑같이 하루 안에 패널에서 새 버전 알림을 보고, 업데이트 창에서 같은 한국어 노트를 읽는다.
- 기능 PR을 머지해도 릴리스는 나가지 않는다.
- 릴리스가 실패하면 GitHub Actions 실행이 실패로 남고, GitHub의 기본 알림으로 개발자가 안다. 반쯤 만든 릴리스나 태그는 남지 않는다.

## 범위

들어가는 것:

- main에 커밋이 들어올 때 `VERSION`에 맞는 태그가 없으면 릴리스를 내는 GitHub Actions 작업.
- 그 작업이 맥 미니 키체인 대신 GitHub Secrets의 서명 재료로 서명, 공증, appcast 서명을 하는 것.
- 같은 커밋으로 릴리스를 손으로 다시 시도하는 길.
- README의 배포 설명을 새 흐름에 맞추는 것.

들어가지 않는 것:

- 버전을 자동으로 올리거나 노트를 커밋에서 만드는 것.
- PR마다 빌드와 테스트를 돌리는 CI.
- 앱 동작, Sparkle 피드 주소, Sparkle 공개 키를 바꾸는 것.

## 동작

- main에 커밋이 들어올 때마다 그 커밋의 `scripts/build-app.sh`에서 `VERSION`을 읽는다. 저장소에 `v<버전>` 태그가 이미 있으면 작업은 아무것도 하지 않고 성공으로 끝난다.
- 태그가 없고 `release-notes/<버전>.md`가 비어 있거나 없으면, 작업은 그 파일 경로를 말하며 실패하고 아무것도 내지 않는다.
- 태그가 없고 노트가 있으면, 지금 `scripts/release.sh`가 하는 것과 같은 결과물을 만든다. Developer ID로 서명하고 공증하고 스테이플한 앱의 zip, 같은 앱을 담아 서명, 공증, 스테이플한 DMG, Sparkle 개인 키로 서명하고 노트를 넣은 `appcast.xml`이다. appcast의 내려받기 주소는 `https://github.com/toy-crane/rota/releases/download/v<버전>/`이다.
- 결과물이 모두 만들어지고 지금 스크립트와 같은 확인(스테이플 확인, Gatekeeper 평가, appcast의 EdDSA 서명 확인)을 모두 통과한 뒤에만, `v<버전>` 태그를 그 커밋에 달고 `rota <버전>` 릴리스를 세 파일과 함께 Latest로 낸다.
- 어느 단계에서든 실패하면 태그와 릴리스를 만들지 않는다. 같은 커밋으로 작업을 손으로 다시 돌릴 수 있고, 다시 돌려도 위 규칙을 그대로 따른다.
- 릴리스 작업이 한꺼번에 두 번 돌지 않는다. 릴리스 PR 두 개가 잇달아 머지되면 차례로 처리한다.
- 서명 재료는 main 브랜치에서 도는 릴리스 작업만 쓸 수 있다. 실행 기록에 그 값이 찍히지 않는다.
- 맥 미니에서 `scripts/release.sh`로 손으로 내는 길은 그대로 쓸 수 있다.

## 인수 기준

- `VERSION`을 태그가 없는 새 값으로 올리고 노트를 넣은 PR을 main에 머지하면, 누구도 맥 미니를 건드리지 않은 채 `v<버전>` 태그와 `rota <버전>` 릴리스가 생기고, 릴리스가 Latest이며 zip, DMG, `appcast.xml` 세 파일이 붙어 있고 노트가 `release-notes/<버전>.md`와 같다.
- 그 릴리스에서 받은 zip의 앱과 DMG는 다른 맥에서 Gatekeeper 경고 없이 열린다(`spctl --assess`가 통과하고 `stapler validate`가 통과한다).
- `https://github.com/toy-crane/rota/releases/latest/download/appcast.xml`이 새 버전 항목을 돌려주고, 그 항목에 `sparkle:edSignature`가 있으며 내려받기 주소가 새 릴리스의 zip을 가리킨다.
- 이전 버전 rota에서 "업데이트 확인"을 하면 새 버전을 찾고, 업데이트 창에 노트가 보이며, 설치까지 끝난다.
- `VERSION`을 바꾸지 않은 PR을 머지하면 태그도 릴리스도 생기지 않고 작업은 성공으로 끝난다.
- `VERSION`만 올리고 노트를 빠뜨린 PR을 머지하면 작업이 노트 파일 경로를 말하며 실패하고, 태그도 릴리스도 생기지 않는다.
- 공증이 실패하는 경우(예: 공증 자격을 일부러 틀리게 둔 시험 실행) 태그도 릴리스도 생기지 않는다.
- 실패한 실행을 고친 뒤 같은 커밋으로 다시 돌리면 릴리스가 정상으로 나간다.
- 포크에서 온 PR이나 main이 아닌 브랜치의 실행은 서명 재료를 읽지 못한다.
- 실행 기록 어디에도 인증서, 비밀번호, 공증 키, Sparkle 개인 키 값이 나오지 않는다.
- 맥 미니에서 `scripts/release.sh`를 돌리면 지금처럼 세 파일이 만들어진다.

## 정한 제약과 이유

- 릴리스는 릴리스 PR의 `VERSION` 변경으로만 시작하고, 버전과 노트는 사람이 쓴다. 노트가 Sparkle 업데이트 창에 그대로 뜨는 한국어 글이라 커밋에서 만들 수 없고, 기능 PR마다 업데이트를 내지 않기 위해서다([release](../../decisions/release.md)).
- 빌드는 GitHub 호스팅 macOS 러너에서 돈다. 저장소가 공개라 무료이고, 맥 미니가 꺼져 있어도 되며, 셀프 호스트 러너처럼 포크 PR 코드가 서명 키가 있는 맥에서 돌 위험이 없다([release](../../decisions/release.md)).
- 결과물의 모양(파일 이름, 노트, appcast 주소, 서명 방식)은 지금 `scripts/release.sh`와 같다. 설치된 0.1.0, 0.1.1이 같은 피드 주소와 공개 키로 업데이트를 받기 때문이다.

## 가정(바꿀 수 있음)

- 릴리스는 초안 없이 바로 Latest로 낸다. 지금 손으로 내는 방식과 같고, 확인을 모두 통과한 뒤에만 내므로 그대로 둔다.
- 실패 알림은 GitHub의 기본 실패 메일로 충분하다. Slack 알림은 따로 만들지 않는다.
- 서명 재료는 main 브랜치로만 쓸 수 있게 묶은 GitHub environment에 둔다.
- 러너의 Xcode 버전은 이 맥과 같은 세대로 고정해, 러너 이미지의 기본값이 바뀌어도 빌드가 흔들리지 않게 한다.
- 손으로 다시 돌리는 길은 GitHub Actions의 수동 실행으로 한다.

## 손대지 않는 것

- Sparkle 피드 주소와 `SPARKLE_PUBLIC_KEY`: 바꾸면 이미 설치된 rota가 업데이트를 받지 못한다.
- 앱 코드와 앱의 업데이트 확인 동작: 이 일은 배포 방식만 바꾼다.
- 릴리스 노트의 언어와 쓰는 방식: 사람이 쓰는 한국어 노트가 이 결정의 전제다.

## 미룬 것

없음.

## 남은 위험

- Developer ID 인증서와 Sparkle 개인 키가 GitHub에 올라간다. 저장소 관리자 계정이 털리면 누군가 rota 이름으로 서명한 업데이트를 낼 수 있다. main 전용 environment로 범위를 좁히지만 없애지는 못한다.
- Sparkle 개인 키를 잃으면 설치된 rota가 앞으로의 업데이트를 받지 못한다. 맥 미니 키체인의 원본과 따로 둔 백업은 그대로 지켜야 한다.
- GitHub 호스팅 러너 이미지에서 쓰던 Xcode 세대가 빠지면 릴리스가 멈춘다. 그때는 맥 미니에서 손으로 낸다.
- Developer ID 인증서는 기한이 있다. 기한이 지나면 Secrets를 새 인증서로 바꿔야 한다.

## Setup before implementation

- Developer ID Application 인증서를 비밀번호를 건 `.p12`로 내보내 GitHub Secrets에 넣기. 서명 재료를 러너가 받기 위함. 완료: `gh secret list -R toy-crane/rota --env <환경>`에 인증서와 그 비밀번호 항목이 보인다.
- 공증용 App Store Connect API 키(.p8, Key ID, Issuer ID)를 발급해 GitHub Secrets에 넣기. 러너가 키체인 프로필 없이 공증하기 위함. 완료: 맥에서 `xcrun notarytool history --key <p8> --key-id <ID> --issuer <Issuer>`가 오류 없이 기록을 보여 주고, `gh secret list`에 세 항목이 보인다.
- 맥 미니 키체인의 Sparkle 개인 키를 `generate_keys -x`로 내보내 GitHub Secrets에 넣기. 러너가 appcast에 서명하기 위함. 완료: `gh secret list`에 그 항목이 보이고, 맥 미니에서 `generate_keys -p`가 `scripts/build-app.sh`의 `SPARKLE_PUBLIC_KEY`와 같은 값을 출력한다.
- main 브랜치만 쓸 수 있는 GitHub environment 만들기. 서명 재료를 main 릴리스 작업으로만 묶기 위함. 완료: 저장소 Settings의 Environments에서 그 환경의 배포 브랜치 규칙이 `main`만 허용한다.

## Post-release check

None.
