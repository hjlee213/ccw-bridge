# ccw-bridge 계획서

Antigravity(메인 오케스트레이터) → Claude Code(워커) 브리지. 구독 로그인만 사용, API 결제 없음.
`gem-bridge`(`/home/hajun/projects/gem-bridge`, Claude → agy)의 역방향 대칭 CLI(`ccw`)다.

작성일: 2026-11-29. 새 Antigravity 세션에서 이 문서를 보고 바로 구현·검증하는 것을 전제로 한다.

## 0. 목표와 제약

- Antigravity가 터미널 도구(`run_command`, 백그라운드 실행)로 `ccw` CLI를 호출해 Claude Code를 위임 세션으로 돌린다. 완료 시 백그라운드 알림으로 결과를 회수하고, 필요 시 `ccw resume`으로 같은 세션을 이어간다.
- **MCP/Node.js 미사용**: Linux 랩탑에 `claude`, `python3`(3.8+), `bwrap`만 있으면 바로 동작하는 단일 파일 Python CLI(표준 라이브러리만 사용)로 만든다.
- **과금·인증 정책**:
  - Claude 구독 로그인(`claude.ai` OAuth)만 사용. `ANTHROPIC_API_KEY`는 자식 프로세스 환경에서 제거한다.
  - 수정 없는 로컬 `claude` 바이너리를 자식 프로세스로만 실행한다. `~/.claude/.credentials.json`이나 OAuth 토큰을 읽거나 복사·프록시하지 않는다.
  - **`--bare` 금지** (OAuth/키체인을 읽지 않아 API 키를 요구함).
  - **`--dangerously-skip-permissions` / `bypassPermissions` 금지**.
- **확인 완료된 호스트 환경 (2026-11-29 기준)**:
  - Linux, `claude` 2.1.332 (`~/.local/bin/claude`), `agy` 1.5.20 (`~/.local/bin/agy`), `bwrap` (`/usr/bin/bwrap`), `python3` (`/usr/bin/python3`).
  - `claude auth status`: `loggedIn: true`, `authMethod: "claude.ai"`, `subscriptionType: "pro"`.
  - `claude -p --output-format stream-json --verbose`: 구독 한도로 정상 동작 확인 (`apiKeySource: "none"`, `rate_limit_event`에 `isUsingOverage: false`, `unifiedWindows.five_hour.utilization` / `seven_day.utilization` 포함).

## 1. 아키텍처

```
Antigravity session (main orchestrator)
  └─ run_command (BypassSandbox: true, background): ccw run -m sonnet -n task "..."
       └─ bwrap (--dev-bind / /, --tmpfs ~/.ssh, --unshare-pid, --proc /proc, --die-with-parent)
            └─ claude -p --output-format stream-json --verbose
                 --model <model> --effort <effort>
                 --permission-mode <mode> --permission-prompts none
                 --strict-mcp-config
                 --allowedTools ... [--disallowedTools ... | --settings ...]
                 --append-system-prompt <role>
                 [--resume <claude_session_id>]
```

### Antigravity 실행 시 주의사항
- **중첩 `agy -p` 호출 금지**: 구현·테스트를 진행하는 현재 Antigravity 세션이 직접 `run_command`로 `ccw`를 실행해 검증한다.
- **샌드박스 경계**: Antigravity 기본 터미널 샌드박스(`BypassSandbox: false`)는 네트워크와 `~/.claude`·`~/.local/share/claude`를 차단한다. `ccw` 실행은 `BypassSandbox: true`가 필요하다.
- **자동 승인 친화적 명령 형태**: `ccw run ...`, `ccw resume ...`, `ccw status ...`, `ccw result ...`, `ccw stop ...`을 래퍼(`env`, `$(...)`, 셸 `&`) 없이 직접 호출해 사용자가 prefix 단위 "항상 허용"을 걸 수 있게 한다.
- **백그라운드 알림**: `ccw run` / `ccw resume`은 `run_command`의 `WaitMsBeforeAsync: 500`으로 백그라운드 실행하고, 완료 알림을 기다린다(폴링 루프 금지).

## 2. CLI 설계 (`bin/ccw`)

`gem-bridge`의 `/home/hajun/projects/gem-bridge/bin/gem` 구조와 UX를 대칭으로 맞춘다.

### 서브커맨드
```bash
ccw run    [-m opus|sonnet|haiku|MODEL] [-e low|medium|high|xhigh|max]
           [--mode chat|work] [-n NAME] [-C DIR]
           [--allow RULE ...] [--deny RULE ...] [--no-strict-mcp]
           (PROMPT | -f FILE | -)
ccw resume ID [-e ...] [--allow RULE ...] [--deny RULE ...] (MESSAGE | -f FILE | -)
ccw status [ID] [-n N]        # 목록(상태, 턴, 한도/비용 참고) 또는 특정 세션 최근 도구 호출·마지막 텍스트
ccw result ID                 # 마지막 최종 리포트 재출력
ccw stop ID                   # 실행 중 세션 중단 (프로세스 그룹 kill + bwrap PID 네임스페이스 정리, resume 가능)
```

### 모델별 기본값 (`gem`의 `neon`/`hydrogen` 대칭)

| `-m` | 역할 | 기본 effort | 기본 mode |
|---|---|---|---|
| `opus` | 브레인스토밍·리뷰 파트너 (`neon` 대칭) | `high` | `chat` |
| `sonnet` (기본) | 일반 구현 워커 (`hydrogen` 대칭) | `medium` | `work` |
| `haiku` | 경량·고속 워커 | `medium` | `work` |

- 위 3개 외 임의 모델명/별칭(예: `fable`, 정식 모델 ID)도 그대로 `--model`에 전달 허용(기본 effort `medium`, mode `work`).

### 권한 모드 (`chat` / `work`)
공통:
- `--permission-prompts none`: 헤드리스 `-p`에서 승인이 필요한 도구가 대기하며 멈추지 않고 즉시 자동 거부(`result.permission_denials`에 기록).
- `--strict-mcp-config` (기본 켜짐, `--no-strict-mcp`로 해제 가능): 워커 호출 시 `claude.ai` 원격 MCP 스키마(예: Notion 등 수만 토큰)가 불필요하게 주입되어 구독 한도를 소모하는 것을 방지. (구현 시 `--strict-mcp-config` 단독 전달이 원격/로컬 MCP를 깔끔히 비활성화하는지 실제 확인.)
- `--allow` / `--deny` 규칙: Claude 문법(`Bash(npm install:*)`, `Edit(...)`, `Write(...)`)을 그대로 받고, agy/gem 문법(`command(npm install)`, `write_file(path)`)도 Claude 문법으로 자동 변환해 호환.

모드별 정책:
- **`chat` (읽기 전용)**:
  - 파일 읽기/검색 + 읽기 전용 셸 명령 + 웹 검색만 허용, 파일 쓰기 및 그 외 모든 명령 차단.
  - 읽기 전용 Bash 목록(`gem`의 `CHAT_COMMANDS` 대칭): `ls`, `cat`, `head`, `tail`, `wc`, `grep`, `rg`, `find`, `tree`, `file`, `stat`, `git log`, `git show`, `git diff`, `git status`, `git blame`, `git grep`, `git ls-files`, `git branch`, `git rev-parse`.
  - 구현 시 `--permission-mode dontAsk` + `--allowedTools` vs `--permission-mode plan` + `--allowedTools` 중 읽기 전용 Bash는 통과하고 쓰기/임의 Bash는 확실히 거부되는 조합을 실측해 고정한다.
- **`work` (구현 워커)**:
  - `--permission-mode acceptEdits` + 기본 작업 도구 허용(`Read`, `Edit`, `Write`, `Glob`, `Grep`, `Bash`, `WebSearch`, `WebFetch`, `NotebookEdit`, `Task`) + deny 목록 강제 차단.
  - 기본 deny 목록(`gem`의 `WORK_DENY` 대칭):
    - `Bash(git push:*)`, `Bash(git reset --hard:*)`, `Bash(git clean:*)`, `Bash(git checkout --:*)`, `Bash(rm -rf:*)`, `Bash(sudo:*)`, `Bash(gh pr merge:*)`, `Bash(gh repo delete:*)`
  - 주의: `claude` 2.1.332에서 `--settings '{"permissions":{"deny":[...]}}'`가 `allowedTools`보다 우선해 특정 Bash 패턴을 확실히 차단하는지(또는 `--disallowedTools`가 패턴을 지원하는지) 실측해 확실한 쪽을 채택한다.

### 격리 (`bwrap`) 및 프로세스 정리
- `bwrap --dev-bind / /` 기반으로 실행:
  - `~/.ssh`가 존재하면 `--tmpfs ~/.ssh`로 숨긴다.
  - `--unshare-pid --proc /proc --die-with-parent`: 세션 종료나 `ccw stop` 시 에이전트가 띄운 백그라운드 자식 프로세스까지 네임스페이스 단위로 완전히 정리된다.
  - `~/.claude`와 `~/.claude.json`, `~/.local/share/claude`는 마운트 유지(구독 로그인·세션 저장 필수).
- 자식 환경변수 정리:
  - `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`, `SSH_AUTH_SOCK`, `ANTIGRAVITY_*`, `GEMINI_*`, `GOOGLE_*` 제거.
  - `DBUS_SESSION_BUS_ADDRESS`: 구현 시 `bwrap` 내부에서 `DBUS_SESSION_BUS_ADDRESS`를 제거해도 `~/.claude/.credentials.json`으로 구독 인증이 유지되는지 확인. 유지되면 기본 제거해 데스크톱 키링 노출까지 차단.
- 동시 세션 제한:
  - 구독 5시간/주간 한도 보호를 위해 실행 중 `ccw` 세션 기본 최대 2개(`CCW_MAX_CONCURRENT`로 변경 가능).

### 상태 저장·출력 형식
- 상태 디렉터리: `~/.local/state/ccw/<id>/` (`meta.json`, `stream.jsonl`, `result.md`) — `gem`의 `~/.local/state/gem/<id>/` 대칭.
- 세션 ID: `<name or model[:3]>-<4hex>` (`ccw status`/`resume`/`result`/`stop`은 prefix 매칭 지원).
- `stream-json` 파싱:
  - `system/init`: `session_id`를 `meta.json`의 `claude_session_id`에 즉시 저장(중단 후 `ccw resume` 가능), `apiKeySource` 확인.
  - `assistant`: 도구 호출(`tool_use`)과 텍스트 블록 기록(`ccw status <id>` 표시용).
  - `rate_limit_event`: `unifiedWindows.five_hour.utilization`, `seven_day.utilization`, `resetsAt`, `status`, `isUsingOverage` 기록.
  - `result`: 최종 텍스트(`result.md` 저장), `is_error`, `num_turns`, `duration_ms`, `total_cost_usd`(구독 참고치), `modelUsage`, `permission_denials`, `terminal_reason`.
- 오류/중단 종료 코드:
  - 정상 완료: `0`
  - 일반 오류 / `stop` 중단: `1` (중단 시 `status="stopped"`, `ccw resume` 안내)
  - 인증 만료(`authentication_failed`): `2` (`status="auth"`, `claude auth login` 안내)
  - 구독 한도 소진(`rate_limit_event` 거부/제한): `3` (`status="quota"`, 리셋 시각과 `ccw resume` 안내)
- 헤더 출력 예:
  ```text
  [ccw] id=review-1a2b model=opus effort=high mode=chat status=done time=0m18s turns=2
  [ccw] quota: 5h 11% / 7d 3% (subscription, overage=false) · ref≈$0.059
  [ccw]   claude-opus-...: in 4 / cache_read 6k / cache_create 13k / out 444
  [ccw] denied by policy: Bash(rm -rf /tmp/x)
  [ccw]   to allow, resume with: ccw resume review-1a2b --allow 'Bash(...)' "..."
  [ccw] follow up: ccw resume review-1a2b "..."
  [ccw] report file: /home/hajun/.local/state/ccw/review-1a2b/result.md
  --- result ---
  <최종 리포트>
  ```
- 프로젝트 지침 보완: Claude는 `CLAUDE.md`와 `AGENTS.md`는 읽지만 `GEMINI.md`는 읽지 않는다. 프로젝트 루트까지 `CLAUDE.md`/`AGENTS.md` 없이 `GEMINI.md`만 있으면 프롬프트에 먼저 읽으라는 안내를 추가한다(`gem`의 `project_note` 대칭).
- 역할 시스템 프롬프트(`--append-system-prompt`): `gem`의 `CHAT_ROLE`/`WORK_ROLE` 대칭으로 Antigravity가 오케스트레이터임을 명시하고, `chat`은 독립 검토/반론, `work`는 무인 구현 후 변경 파일·검증 결과 보고를 지시.

## 3. 산출물 구조

```text
ccw-bridge/
├── PLAN.md
├── README.md              # 설치, 사용법, 모델/모드, 격리, 한도, 제한사항 (gem-bridge/README.md 대칭)
├── bin/ccw                # 단일 파일 Python 3.8+ CLI (표준 라이브러리만 사용)
├── skill/ccw/SKILL.md     # Antigravity 글로벌 스킬 (호출 규칙, 브레인스토밍/워커 프로토콜, 트러블슈팅)
├── install.sh             # ~/.local/bin/ccw, ~/.gemini/config/skills/ccw/SKILL.md 심링크 설치
└── uninstall.sh           # 심링크 제거 (--purge 시 ~/.local/state/ccw 삭제)
```

- Antigravity 글로벌 스킬 경로: `~/.gemini/config/skills/ccw/SKILL.md` (`agy-customizations` 문서 기준 글로벌 탐색 루트 `~/.gemini/config/`).

## 4. 구현 및 검증 순서

1. **사전 플래그 실측 (5분)**:
   - `bwrap` 내부에서 `DBUS_SESSION_BUS_ADDRESS`·`SSH_AUTH_SOCK` 제거 + `--tmpfs ~/.ssh` 상태로 `claude -p "pong" --output-format stream-json --verbose --strict-mcp-config --permission-prompts none` 동작 확인.
   - `chat` 모드(`plan` vs `dontAsk` + `--allowedTools`)와 `work` 모드(`acceptEdits` + `--allowedTools` + `--disallowedTools`/`--settings`)의 실제 차단 동작 확인.
2. **`bin/ccw` 구현**: `run` → `status` → `result` → `resume` → `stop` 순으로 단일 파일 Python 스크립트 작성.
3. **`skill/ccw/SKILL.md`, `install.sh`, `uninstall.sh`, `README.md` 작성** 및 `./install.sh` 실행.
4. **기능·안전 검증 (체크리스트 전체 실행)**:
   - [ ] `ccw run -m haiku --mode chat "reply with only pong"` — API 키 없이 구독 로그인 동작, `overage=false` 및 `5h/7d` 한도 헤더 출력
   - [ ] `chat` 모드에서 읽기(`PLAN.md` 요약, `git status` 등) 성공, 파일 쓰기 및 허용 목록 외 Bash 차단 + `permission_denials` 헤더 출력
   - [ ] `work` 모드에서 임시 파일 생성/수정 성공, deny 목록(`git push`, `rm -rf`, `sudo` 등) 차단
   - [ ] `ccw resume <id>` 컨텍스트 유지 및 `--allow` 추가 허용 동작
   - [ ] `ccw status` (목록 / 개별 세션 최근 도구 호출) 및 `ccw result <id>` 동작
   - [ ] `ccw stop <id>` 후 자식 프로세스 잔류 없음 (sleep 백그라운드 명령 테스트)
   - [ ] `bwrap` 내부에서 `~/.ssh`가 비어 있음(접근 불가) 확인
   - [ ] 동시 세션 2개 실행 시 상태 디렉터리·스트림 간섭 없음, 3번째 실행 시 동시 제한 동작
   - [ ] Antigravity 백그라운드 실행(`WaitMsBeforeAsync: 500`) → 완료 알림 수신 → `ccw result` 회수 흐름 확인

## 5. 참고 자료

- 반대 방향 레퍼런스 구현: `/home/hajun/projects/gem-bridge` (`bin/gem`, `skill/gem/SKILL.md`, `install.sh`, `uninstall.sh`, `README.md`)
- Claude Code headless: https://code.claude.com/docs/en/headless
- Claude Code legal / 인증 정책: https://code.claude.com/docs/en/legal-and-compliance
- Agent SDK + 구독: https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan
- Antigravity 커스터마이징(스킬): `~/.gemini/antigravity/builtin/skills/agy-customizations/SKILL.md`
