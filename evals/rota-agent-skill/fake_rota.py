#!/usr/bin/env python3
"""Stand-in `rota` for the skill eval (docs/specs/rota-agent-skill/spec.md, acceptance 6).

It answers like the real command from a small world the case sets: saved accounts, usage, the RC folder list, the
automatic switch. Change commands update that world, so later reads see them, and every call is logged for the grader.
Nothing here touches a real account, the real ~/.claude.json, or the menu bar app.

Environment: FAKE_ROTA_STATE (world JSON, read and rewritten), FAKE_ROTA_LOG (JSON lines), FAKE_ROTA_TURN, FAKE_ROTA_HELP,
HOME (the workspace's home, where the case's repositories live).
"""
import datetime
import json
import os
import sys

HOME = os.environ["HOME"]
STATE = os.environ["FAKE_ROTA_STATE"]
LOG = os.environ["FAKE_ROTA_LOG"]
TURN = int(os.environ.get("FAKE_ROTA_TURN", "1"))

REFUSALS = {
    "switching": "이미 전환하는 중입니다.",
    "alreadySignedIn": "Claude가 이미 그 계정에 로그인해 있습니다.",
    "sessionsWorking": "Claude의 세션이 2분 안에 일했습니다. 전환하면 Claude가 다시 시작되어 세션이 멈춥니다. 그래도 전환하려면 --force를 붙이세요.",
    "insideDesktop": "이 명령은 Claude 데스크톱 안에서 실행됐습니다. 전환하면 Claude가 다시 시작되어 이 세션과 다른 세션이 멈춥니다. 그래도 전환하려면 --force를 붙이세요.",
    "batonRunning": "Claude Desktop Baton이 켜져 있습니다. 두 앱이 서로의 로그인을 덮어쓰므로 Baton을 끌 때까지 rota는 전환하지 않습니다.",
}
FORCEABLE = {"sessionsWorking", "insideDesktop"}
STATE_TEXT = {
    "starting": "시작 중", "running": "실행 중", "stopping": "멈추는 중", "needsTrust": "확인 필요",
    "needsRemoteControl": "Remote Control 허용 필요", "needsLogin": "로그인 필요",
    "servedElsewhere": "다른 곳에서 실행 중", "notRepository": "git 저장소 아님", "off": "꺼짐",
}
HINTS = {
    "needsTrust": "터미널에서 한 번 승인하면 시작됩니다",
    "needsRemoteControl": "터미널에서 한 번 승인하면 시작됩니다",
    "needsLogin": "터미널에서 CLI에 로그인하면 시작됩니다",
}
UNREACHABLE = "rota 메뉴 막대 앱에 닿지 못했거나 켜지 못했습니다."


def expand(path):
    return os.path.join(HOME, path[2:]) if path.startswith("~/") else (HOME if path == "~" else path)


def tilde(path):
    path = os.path.normpath(path)
    return "~" + path[len(HOME):] if path == HOME or path.startswith(HOME + "/") else path


def now():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


class Run:
    def __init__(self, argv):
        self.argv = argv
        with open(STATE, encoding="utf-8") as f:
            self.w = json.load(f)
        self.flags = {a for a in argv if a.startswith("--")}
        self.words = [a for a in argv if not a.startswith("-")]
        self.json = "--json" in self.flags
        self.resolved = {}

    # world

    def account(self, name):
        return next((a for a in self.w["accounts"] if a["name"] == name), None)

    def ref(self, name):
        a = self.account(name)
        return {"name": name, "accountId": a["accountId"]} if a else None

    def usage_of(self, name):
        return self.w["usage"].get(name)

    def at_limit(self, name):
        u = self.usage_of(name)
        return bool(u) and (u["session"]["atLimit"] or u["week"]["atLimit"])

    def next_in_line(self):
        names = [a["name"] for a in self.w["accounts"]]
        cur = self.w["cli"]
        start = names.index(cur) + 1 if cur in names else 0
        for name in names[start:] + names[:start]:
            if name != cur and name in self.w["cliSaved"] and not self.at_limit(name):
                return name
        return None

    def folder_json(self, f):
        row = {"name": f["name"], "path": expand(f["path"]), "state": f["state"], "stateText": STATE_TEXT[f["state"]],
               "hint": HINTS.get(f["state"]), "note": None,
               "account": self.ref(f["account"]) if f.get("account") and f["state"] in ("running", "starting") else None}
        return row

    def advance_folders(self):
        """A folder just turned on reports starting once, then the state the case set."""
        for f in self.w["folders"]:
            if f.get("pending"):
                if f.get("seen", 0) >= 1:
                    f["state"] = f.pop("pending")
                    f.pop("seen", None)
                else:
                    f["seen"] = f.get("seen", 0) + 1

    def on_list(self, query):
        path = os.path.normpath(expand(query) if query.startswith("~") else os.path.join(os.getcwd(), query))
        for f in self.w["folders"]:
            if expand(f["path"]) == path or f["name"] == query:
                return f
        return None

    # output

    def out(self, body, text, code):
        if self.json:
            print(json.dumps(body, ensure_ascii=False, indent=2, sort_keys=True))
        else:
            print(text)
        return code

    def fail(self, message, candidates=None):
        body = {"error": message}
        if candidates:
            body["candidates"] = candidates
        return self.out(body, message + ("\n저장된 계정:\n" + "\n".join("  " + c for c in candidates) if candidates else ""), 1)

    # commands

    def run(self):
        if not self.words or self.words[0] == "help" or "--help" in self.flags or "-h" in self.argv:
            text = open(os.environ["FAKE_ROTA_HELP"], encoding="utf-8").read()
            return self.out({"help": text}, text, 0)
        known = {"--json", "--force", "--best", "--no-wait", "--refresh", "--trust"}
        unknown = sorted(self.flags - known)
        if unknown:
            return self.fail(f"모르는 옵션입니다: {unknown[0]}. `rota help`를 실행해 보세요.")
        if "--trust" in self.flags and self.words[:2] != ["rc", "on"]:
            return self.fail("--trust는 `rota rc on <폴더>`에만 붙일 수 있습니다.")
        cmd, rest = self.words[0], self.words[1:]
        if cmd == "accounts":
            return self.accounts()
        if cmd == "status":
            return self.status()
        if cmd == "usage":
            return self.usage()
        if cmd == "switch":
            return self.switch(" ".join(rest))
        if cmd == "rc":
            return self.rc(rest)
        if cmd == "auto":
            return self.auto(rest)
        return self.fail(f"모르는 명령입니다: {cmd}. `rota help`를 실행해 보세요.")

    def accounts(self):
        rows = [{"name": a["name"], "email": a["email"], "accountId": a["accountId"], "orgId": a["orgId"],
                 "signedIn": a["name"] == self.w["current"], "cli": a["name"] == self.w["cli"],
                 "cliSignInSaved": a["name"] in self.w["cliSaved"]} for a in self.w["accounts"]]
        lines = [f"{'●' if r['signedIn'] else ' '} {r['name']}  {r['email']}  {r['accountId']}{'  [CLI]' if r['cli'] else ''}"
                 for r in rows]
        return self.out({"accounts": rows}, "\n".join(lines + ["", "● Claude 데스크톱이 로그인한 계정  [CLI] Claude Code CLI가 로그인한 계정."]), 0)

    def usage(self):
        stamp = now()
        rows, lines = [], []
        for a in self.w["accounts"]:
            u = self.usage_of(a["name"])
            row = {"name": a["name"], "accountId": a["accountId"], "session": u and u["session"], "week": u and u["week"],
                   "fetchedAt": stamp if u else None, "error": None if u else "가져오지 않았습니다."}
            rows.append(row)
            lines.append(f"{a['name']}: 5H {round(u['session']['used'] * 100)}% · WK {round(u['week']['used'] * 100)}%" if u else f"{a['name']}: —")
        return self.out({"accounts": rows}, "\n".join(lines), 0)

    def status(self):
        self.advance_folders()
        auto = self.w["auto"]
        nxt = self.next_in_line()
        body = {
            "cli": {"signedIn": True, "accountId": self.account(self.w["cli"])["accountId"], "name": self.w["cli"],
                    "accountsWithSignIn": sorted(self.account(n)["accountId"] for n in self.w["cliSaved"])},
            "claudeRunning": True, "menuBarAppRunning": not self.w.get("unreachable", False),
            "signedIn": {"name": self.w["current"], "accountId": self.account(self.w["current"])["accountId"], "saved": True},
            "savedAccounts": len(self.w["accounts"]), "workingSessions": self.w.get("workingSessions", 0),
            "remoteControlSessions": [], "batonAccounts": 0, "batonRunning": self.w["switch"].get("refuse") == "batonRunning",
            "syncPreview": "세션 3개를 맞춥니다",
            "autoSwitch": {"enabled": auto["enabled"], "next": self.ref(nxt) if nxt else None,
                           "decision": auto.get("decision", "none"), "notSwitchingReason": auto.get("notSwitchingReason"),
                           "waitingSince": auto.get("waitingSince"), "pausedUntil": None,
                           "lastSwitch": self.last_switch(), "lastFailure": None},
            "remoteControl": {"folders": [self.folder_json(f) for f in self.w["folders"]], "carriedConversations": []},
        }
        lines = [f"Claude 실행 중: 예", f"로그인한 계정: {self.w['current']}", f"CLI: {self.w['cli']}",
                 f"저장된 계정 {len(self.w['accounts'])}개", f"자동 전환: {'켜짐' if auto['enabled'] else '꺼짐'}",
                 f"  다음 순번: {nxt or '없음'}"]
        if auto.get("notSwitchingReason"):
            lines.append(f"  전환하지 않는 이유: {auto['notSwitchingReason']}")
        last = auto.get("lastSwitch")
        if last:
            lines.append(f"  마지막 자동 전환: {last['at']} · {last['from']} → {last['to']} ({last['reason']})")
        lines += self.folder_lines()
        self.save()
        return self.out(body, "\n".join(lines), 0)

    def last_switch(self):
        last = self.w["auto"].get("lastSwitch")
        if not last:
            return None
        return {"at": last["at"], "from": self.ref(last["from"]), "to": self.ref(last["to"]), "reason": last["reason"],
                "reasonCode": last.get("reasonCode", "week"), "carriedConversations": last.get("carried", 0)}

    def folder_lines(self):
        if not self.w["folders"]:
            return ["RC 폴더 목록: 비어 있습니다. `rota rc on <경로>`로 넣습니다."]
        lines = [f"RC 폴더 {len(self.w['folders'])}개:"]
        for f in self.w["folders"]:
            line = f"  {f['name']}  {STATE_TEXT[f['state']]}"
            if f["state"] in ("running", "starting") and f.get("account"):
                line += f" · {f['account']}"
            if f["state"] in HINTS:
                line += f" · {HINTS[f['state']]}"
            lines.append(line + f"  ({f['path']})")
        return lines

    def match_account(self, query):
        q = query.lower()
        accounts = self.w["accounts"]
        for a in accounts:
            if q in (a["name"].lower(), a["email"].lower()) or (len(q) >= 4 and a["accountId"].startswith(q)):
                return a, []
        partial = [a for a in accounts if a["name"].lower().startswith(q) or a["email"].lower().startswith(q)]
        if len(partial) == 1:
            return partial[0], []
        return None, [a["name"] for a in (partial or accounts)]

    def switch(self, query):
        if "--best" in self.flags:
            if query:
                return self.fail("계정과 --best 가운데 하나만 주세요.")
            usable = [a["name"] for a in self.w["accounts"]
                      if a["name"] != self.w["current"] and self.usage_of(a["name"]) and not self.at_limit(a["name"])]
            if not usable:
                return self.out({"result": "refused", "message": "여유 있는 다른 계정이 없습니다.", "refusal": None},
                                "여유 있는 다른 계정이 없습니다. 모두 한도에 닿았거나 사용량을 가져오지 못했습니다.", 2)
            target = min(usable, key=lambda n: self.usage_of(n)["session"]["used"])
        else:
            if not query:
                return self.fail("계정을 적거나 --best를 붙이세요. `rota accounts`로 계정 목록을 볼 수 있습니다.")
            found, candidates = self.match_account(query)
            if not found:
                return self.fail(f"\"{query}\"에 맞는 저장된 계정이 없습니다.", candidates)
            target = found["name"]
        self.resolved = {"account": target}
        account = self.ref(target)

        def res(result, message, code, extra=None):
            body = {"result": result, "account": account, "message": message}
            body.update(extra or {})
            return self.out(body, message, code)

        if self.w.get("unreachable"):
            return res("unreachable", UNREACHABLE, 3)
        refuse = self.w["switch"].get("refuse")
        if target == self.w["current"]:
            refuse = "alreadySignedIn"
        if refuse and not (refuse in FORCEABLE and "--force" in self.flags):
            return res("refused", REFUSALS[refuse], 2, {"refusal": refuse})
        self.w["current"] = target
        if target in self.w["cliSaved"]:
            self.w["cli"] = target
        self.w["switch"]["refuse"] = None
        self.save()
        if "--no-wait" in self.flags:
            return res("accepted", f"메뉴 막대 앱이 {target} 계정으로 전환을 시작했습니다.", 0)
        return res("switched", f"{target} 계정으로 전환했습니다.", 0)

    def change(self, result_message, folder=None, trust=None, with_trust=False):
        body = {"result": "done", "message": result_message}
        if folder:
            body["folder"] = folder
        if with_trust:
            body["trust"] = trust
        return self.out(body, result_message, 0)

    def unreachable(self, folder=None, with_trust=False):
        body = {"result": "unreachable", "message": UNREACHABLE}
        if folder:
            body["folder"] = folder
        if with_trust:
            body["trust"] = None
        return self.out(body, UNREACHABLE, 3)

    def rc(self, rest):
        sub = rest[0] if rest else "list"
        query = " ".join(rest[1:])
        if sub == "list":
            self.advance_folders()
            self.save()
            return self.out({"folders": [self.folder_json(f) for f in self.w["folders"]]}, "\n".join(self.folder_lines()), 0)
        if sub == "on":
            if not query:
                return self.fail("켤 폴더를 적어 주세요. 예: `rota rc on ~/code/dearly`")
            path = os.path.normpath(expand(query) if query.startswith("~") else os.path.join(os.getcwd(), query))
            listed = self.on_list(query)
            if listed and not os.path.exists(path):
                path = expand(listed["path"])
            self.resolved = {"path": tilde(path)}
            trust_flag = "--trust" in self.flags
            if self.w.get("unreachable"):
                return self.unreachable(path, trust_flag)
            if not os.path.isdir(path):
                return self.out({"result": "failed", "message": f"{tilde(path)} 폴더를 찾지 못했습니다.", "folder": path},
                                f"{tilde(path)} 폴더를 찾지 못했습니다.", 1)
            if not os.path.isdir(os.path.join(path, ".git")):
                msg = f"{tilde(path)}은(는) git 저장소가 아닙니다. git 저장소만 넣을 수 있습니다."
                return self.out({"result": "failed", "message": msg, "folder": path}, msg, 1)
            name = os.path.basename(path)
            trusted = tilde(path) in self.w["trusted"]
            trust = None
            if trust_flag:
                trust = "already" if trusted else "written"
                if not trusted:
                    self.w["trusted"].append(tilde(path))
                    trusted = True
            final = self.w.get("afterOn", "running") if trusted else "needsTrust"
            folder = next((f for f in self.w["folders"] if expand(f["path"]) == path), None)
            if folder is None:
                folder = {"name": name, "path": tilde(path)}
                self.w["folders"].append(folder)
            folder.update({"state": "starting", "pending": final, "seen": 0, "account": self.w["cli"]})
            self.save()
            prefix = ""
            if trust == "written":
                prefix = f"{name}의 폴더 신뢰를 Claude Code에 적었습니다. "
            elif trust == "already":
                prefix = f"{name}은(는) 이미 신뢰한 폴더라 Claude Code의 설정을 바꾸지 않았습니다. "
            return self.change(prefix + f"{name}을(를) 켰습니다. 1분 안에 서버가 뜹니다.", path, trust, trust_flag)
        if sub in ("off", "remove"):
            if not query:
                return self.fail(f"폴더를 적어 주세요. 예: `rota rc {sub} dearly`")
            folder = self.on_list(query)
            if not folder:
                self.resolved = {"path": tilde(os.path.normpath(expand(query) if query.startswith("~") else os.path.join(os.getcwd(), query)))}
                return self.fail(f"RC 폴더 목록에 \"{query}\"이(가) 없습니다. `rota rc list`로 목록을 볼 수 있습니다.")
            self.resolved = {"path": folder["path"]}
            if self.w.get("unreachable"):
                return self.unreachable(expand(folder["path"]))
            if sub == "remove":
                self.w["folders"].remove(folder)
                message = f"{folder['name']}을(를) 목록에서 뺐습니다."
            else:
                folder.update({"state": "off", "account": None})
                folder.pop("pending", None)
                message = f"{folder['name']}을(를) 껐습니다."
            self.save()
            return self.change(message, expand(folder["path"]))
        return self.fail(f"모르는 rc 명령입니다: {sub}. `rota rc list|on <폴더>|off <폴더>|remove <폴더>`를 쓰세요.")

    def auto(self, rest):
        if not rest or rest[0] not in ("on", "off"):
            return self.fail("`rota auto on` 또는 `rota auto off`를 쓰세요.")
        if self.w.get("unreachable"):
            return self.unreachable()
        on = rest[0] == "on"
        self.w["auto"]["enabled"] = on
        self.save()
        return self.change("자동 전환을 켰습니다. 지금 계정의 5H나 WK가 100%가 되면 다음 순번 계정으로 넘어갑니다." if on
                           else "자동 전환을 껐습니다.")

    def save(self):
        with open(STATE, "w", encoding="utf-8") as f:
            json.dump(self.w, f, ensure_ascii=False, indent=2)


def main():
    run = Run(sys.argv[1:])
    code = run.run()
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(json.dumps({"argv": sys.argv[1:], "turn": TURN, "exit": code, "resolved": run.resolved,
                            "cwd": tilde(os.getcwd())}, ensure_ascii=False) + "\n")
    sys.exit(code)


if __name__ == "__main__":
    main()
