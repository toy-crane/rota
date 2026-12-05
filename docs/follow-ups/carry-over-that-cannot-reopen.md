# 전환 뒤 다시 열지 못한 대화가 어디에도 열리지 않는다

**증상**: CLI가 옮겨진 전환 뒤, rota의 서버가 돌리던 대화는 Claude 데스크톱 넘기기에서 빠진다. 그런데 rota가 그 대화를 Remote Control 세션으로 다시 열지 못할 수도 있다. worktree 폴더가 사라졌거나, `claude`나 rota 자신의 실행 파일을 찾지 못했거나, 띄우기가 실패했거나, 서버를 멈추라고 한 뒤 45초가 지나도 대화 프로세스가 살아 있는 경우다. 다시 열지 못한 수는 어디에도 보이지 않는다.

**관찰한 근거**: rota-keeper 브랜치 코드 리뷰(2026-12-05). `AppModel.startSwitch`는 계획한 세션 id를 모두 `Switcher.switchTo(keepFromDesktop:)`에 넘기고, `Keeper.follow`는 프로세스가 끝났고 폴더가 남은 대화만 다시 연다(`CarryOver.reopen`). Claude Code 2.1.335는 세션이 끝나면 쉬던 세션이나 죽은 세션이 아닌 한 worktree를 지운다(바이너리의 "kept worktree … session idle / crashed"). 그래서 전환 때문에 멈춘 서버가 worktree를 함께 지울 수 있다. 실제 Claude Code로는 돌려 보지 않았다. 계정 전환은 소유자의 실기 시험이다.

**짐작하는 원인**: 스펙은 이어 붙인 대화를 Claude 데스크톱에서 열지 않는다고 정했지만, 이어 붙이지 못한 대화를 어떻게 할지는 정하지 않았다.

**해 본 것**: 코드는 바꾸지 않았다. 제품 결정이 필요하다.

**다음에 할 일**: 소유자의 첫 실기 전환 뒤 worktree가 남는지 확인한다. 남지 않으면 남은 대화를 Claude 데스크톱에 넘길지(session-sync의 길), 저장소 폴더에서 다시 열지, 패널의 전환 줄과 `rota status`에 수만 보일지 정한다.
