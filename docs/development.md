# 개발

```bash
swift test --disable-keychain   # 단위 테스트
scripts/build-app.sh            # build/rota.app을 만듭니다 (Apple Development 인증서가 없으면 임시 서명)
build/rota.app/Contents/MacOS/RotaApp --snapshot /tmp/rota-snap   # 견본 계정으로 화면을 그려 봅니다
scripts/release.sh              # Developer ID 서명, 공증, zip, DMG, 업데이트 피드
```

`--disable-keychain`은 SwiftPM이 github.com 로그인 정보를 키체인에서 찾다가 보이지 않는 확인 창에서 멈추는 일을 막습니다. Sparkle 공개 키는 `scripts/build-app.sh`의 `SPARKLE_PUBLIC_KEY` 기본값에 들어 있고, 비우면 그 빌드는 업데이트를 확인하지 않습니다.

`ROTA_HOME=<폴더>`를 주면 rota가 읽고 쓰는 파일 경로가 그 폴더 아래로 옮겨 가서, 견본 계정으로 `rota accounts`와 `rota status`를 시험할 수 있습니다. `ROTA_CLAUDE=<실행 파일>`을 함께 주면 RC 서버와 이어 붙이기가 진짜 Claude Code 대신 그 대역을 띄우므로, 견본 홈의 git 저장소로 `rota rc on|off|remove|list`를 시험할 수 있습니다. 키체인 항목은 옮겨 가지 않아 `rota usage`는 실제 "Claude Safe Storage"를 읽고, `rota switch`는 설치된 앱을 켭니다.
