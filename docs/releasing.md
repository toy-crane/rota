# 릴리스

`scripts/build-app.sh`의 `VERSION`을 올리고 `release-notes/<버전>.md`를 쓴 릴리스 PR을 main에 머지하면, GitHub Actions(`.github/workflows/release.yml`)가 서명, 공증, zip, DMG, `appcast.xml`을 만들고 `rota <버전>` 릴리스를 냅니다. 노트는 업데이트 창과 릴리스 설명에 그대로 쓰입니다. `VERSION`의 태그가 이미 있으면 아무것도 하지 않고, 노트가 없으면 실패합니다. 실패한 릴리스는 고친 뒤 Actions의 Release 워크플로를 main에서 다시 실행합니다.

서명 재료는 main에서만 쓸 수 있는 `release` environment의 Secrets에 있습니다. Developer ID 인증서(`DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`), 공증용 App Store Connect API 키(`NOTARY_API_KEY_P8`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER_ID`), Sparkle 개인 키(`SPARKLE_ED_PRIVATE_KEY`)입니다. 원본은 1Password와 맥 미니의 로그인 키체인에 있습니다.

CI가 막혔을 때는 맥 미니에서 `scripts/release.sh`로 같은 파일을 만들고, 스크립트가 마지막에 알려 주는 `gh release create` 명령으로 냅니다. 이때는 Developer ID Application 인증서, `xcrun notarytool store-credentials rota`로 만든 공증 프로필, 로그인 키체인의 Sparkle 업데이트 서명 키를 씁니다.
