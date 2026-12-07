# rota

맥 메뉴 막대에서 Claude 계정 여러 개를 교대로 돌리는 앱입니다. 지금 계정이 사용량 한도에 닿으면 여유 있는 계정으로 넘어가고, 하던 Claude Code 세션과 Remote Control 대화를 새 계정에서 이어 갑니다. 이름은 영어로 "교대 순번표"라는 뜻입니다.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-keeper-dark.png">
    <img src="docs/images/panel-keeper-light.png" alt="rota 메뉴 막대 패널: 자동 전환 스위치, 지금 계정의 5H와 WK 사용률, 다른 계정들의 사용률, Remote Control 폴더 목록" width="300">
  </picture>
</p>

> **비공식 앱입니다.** Anthropic과 관계가 없고, Claude 데스크톱과 Claude Code의 문서화되지 않은 저장 방식에 기대므로 업데이트마다 깨질 수 있습니다.

## 하는 일

- **사용량 보기**: 저장된 계정마다 5H와 WK 사용률을 메뉴 막대와 패널에 보입니다.
- **한 번에 전환**: 계정을 누르면 Claude 데스크톱과 Claude Code CLI가 함께 넘어가고, Code 세션 기록도 따라옵니다.
- **자동 전환**: 켜 두면 한도에 닿았을 때 여유 있는 계정으로 스스로 넘어갑니다.
- **Remote Control 지키기**: 넣어 둔 폴더마다 Remote Control 서버를 계속 띄우고, 전환 뒤에는 끊긴 대화를 새 계정에서 다시 엽니다.
- **에이전트용 명령과 스킬**: `rota` 명령과 Claude Code 스킬로 폰이나 Slack에서도 상태를 묻고 계정을 바꿀 수 있습니다.
- **자동 업데이트**: 새 버전이 나오면 패널에서 알립니다.

## 받기

[최신 릴리스](https://github.com/toy-crane/rota/releases/latest)에서 DMG를 받습니다. macOS 26 이상과 Apple silicon 맥, [Claude 데스크톱](https://claude.ai/download)과 Claude Code CLI가 필요합니다.

## 더 보기

[rota가 손대는 것](docs/privacy.md) · [개발](docs/development.md) · [릴리스](docs/releasing.md) · [제품](PRODUCT.md) · [용어](GLOSSARY.md) · [결정](docs/decisions/README.md) · [스펙](docs/specs/)

## 라이선스

MIT. Claude는 Anthropic, PBC의 상표입니다.
