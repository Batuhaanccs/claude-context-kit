#!/usr/bin/env bash
# Tests for scripts/session-start.sh. Run: bash tests/test-session-start.sh
# Creates throwaway projects in a temp dir; touches nothing else.

HOOK="$(cd "$(dirname "$0")/.." && pwd)/scripts/session-start.sh"
CTL="$(cd "$(dirname "$0")/.." && pwd)/scripts/ctx.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export CONTEXT_KIT_HOME="$TMP/ck" GEMINI_HOME="$TMP/gem" XDG_CONFIG_HOME="$TMP/xdg" CODEX_HOME="$TMP/cxh"; unset CLAUDE_PROJECT_DIR
PASS=0; FAIL=0

run() { # run <project dir> <source> -> hook stdout
  printf '{"session_id":"t","hook_event_name":"SessionStart","source":"%s"}' "$2" |
    CLAUDE_PROJECT_DIR="$1" bash "$HOOK"
}
ok()   { PASS=$((PASS+1)); }
bad()  { echo "FAIL: $1"; FAIL=$((FAIL+1)); }
check() { # check <name> <output> <grep -E pattern> [absent]
  if [ "${4:-}" = absent ]; then
    printf '%s' "$2" | grep -Eq -- "$3" && { bad "$1 (unexpected: $3)"; return; }
  else
    printf '%s' "$2" | grep -Eq -- "$3" || { bad "$1 (missing: $3)"; return; }
  fi
  ok
}
silent() { [ -z "$2" ] && ok || bad "$1 should be silent"; }
mkproj() { mkdir -p "$TMP/$1/docs"; printf '# State\n<!-- context-kit -->\nUpdated: today\n- **Work A**: step 2. Next: do X.\n' > "$TMP/$1/docs/STATE.md"; echo "$TMP/$1"; }

# Activation
mkdir -p "$TMP/empty"; silent "no STATE" "$(run "$TMP/empty" startup)"
mkdir -p "$TMP/foreign/docs"; printf '# State machine\nIdle -> Running\n' > "$TMP/foreign/docs/STATE.md"
silent "STATE without marker" "$(run "$TMP/foreign" startup)"
P=$(mkproj link); mv "$P/docs/STATE.md" "$P/real.md"
if ln -s "$P/real.md" "$P/docs/STATE.md" 2>/dev/null && [ -L "$P/docs/STATE.md" ]; then
  silent "symlinked STATE" "$(run "$P" startup)"
fi

# Content and guidance per source
P=$(mkproj basic); OUT=$(run "$P" startup)
check "injects state" "$OUT" "Work A"
check "startup guidance" "$OUT" "starting hypothesis"
check "no git section outside git" "$OUT" "^--- Git:" absent
check "compact guidance" "$(run "$P" compact)" "summary is NEWER"
check "compact no confirm" "$(run "$P" compact)" "starting hypothesis" absent
check "resume guidance" "$(run "$P" resume)" "resumed conversation"
check "clear guidance" "$(run "$P" clear)" "starting hypothesis"

# Robustness
OUT=$(printf 'garbage' | CLAUDE_PROJECT_DIR="$P" bash "$HOOK"); RC=$?
check "garbage stdin default" "$OUT" "starting hypothesis"
[ $RC -eq 0 ] && ok || bad "exit code $RC"
if command -v cygpath >/dev/null 2>&1; then
  check "windows path" "$(run "$(cygpath -w "$P")" startup)" "Work A"
fi
P=$(mkproj utf8); echo "- Şu an: ağaç kaynağı kararı bekleniyor" >> "$P/docs/STATE.md"
check "utf8 content" "$(run "$P" startup)" "ağaç kaynağı"
P=$(mkproj nonl); printf -- '- LAST LINE' >> "$P/docs/STATE.md"
check "no-newline last line kept" "$(run "$P" startup)" "^- LAST LINE$"

# Age
P=$(mkproj old); touch -t "$(date -v-30d +%Y%m%d%H%M 2>/dev/null || date -d '30 days ago' +%Y%m%d%H%M)" "$P/docs/STATE.md"
check "age shown" "$(run "$P" startup)" "last modified 30 day"
P=$(mkproj future); touch -t "$(date -v+3d +%Y%m%d%H%M 2>/dev/null || date -d '3 days' +%Y%m%d%H%M)" "$P/docs/STATE.md"
check "future mtime clamped" "$(run "$P" startup)" "last modified 0 day"

# Budgets: over 40 -> hint; over 150 -> truncated with explicit note
P=$(mkproj long); for i in $(seq 1 60); do echo "- line $i" >> "$P/docs/STATE.md"; done
check "budget hint" "$(run "$P" startup)" "budget 40"
for i in $(seq 61 200); do echo "- line $i" >> "$P/docs/STATE.md"; done
OUT=$(run "$P" startup)
check "truncation note" "$OUT" "truncated at 150"
check "truncated content absent" "$OUT" "line 190" absent

# ---------- multi-agent (v0.3) ----------
gitproj() { mkdir -p "$TMP/$1" && git -C "$TMP/$1" init -q && echo a > "$TMP/$1/a.txt" &&
  git -C "$TMP/$1" add a.txt && git -C "$TMP/$1" -c user.name=T -c user.email=t@t commit -qm init; echo "$TMP/$1"; }
agrun() { # agrun <project dir> -> Antigravity-style hook stdout
  printf '{"conversationId":"ec33ebf9","workspacePaths":["%s"],"modelName":"m"}' "$1" | bash "$HOOK" --agent antigravity
}

# Offer to set up: only in folders that look like projects, only on startup, never after decline
P=$(gitproj offer)
check "offer in git project" "$(run "$P" startup)" "not set up in this project"
silent "no offer on compact" "$(run "$P" compact)"
bash "$CTL" decline "$P" >/dev/null
silent "no offer after decline" "$(run "$P" startup)"

# Machine install into the temp homes (never the real ones)
HOME="$TMP/home" bash "$CTL" install --name _tester >/dev/null 2>&1
[ -f "$TMP/ck/config" ] && grep -q '^CTX_DIR=_tester/ctx$' "$TMP/ck/config" && ok || bad "install writes config"
grep -Fxq '_tester/' "$TMP/xdg/git/ignore" && ok || bad "install adds global git exclude"
grep -q '"context-kit"' "$TMP/gem/config/hooks.json" && grep -q -- '--agent antigravity' "$TMP/gem/config/hooks.json" && ok || bad "install writes Antigravity hook"
[ -f "$TMP/gem/config/skills/handoff/SKILL.md" ] && ok || bad "install copies skills for Antigravity"
grep -q 'context-kit:start' "$TMP/gem/GEMINI.md" && ok || bad "install adds GEMINI.md fallback"
HOME="$TMP/home" bash "$CTL" install >/dev/null 2>&1
[ "$(grep -c '"context-kit"' "$TMP/gem/config/hooks.json")" = 1 ] && [ "$(grep -c 'context-kit:start' "$TMP/gem/GEMINI.md")" = 1 ] && ok || bad "install is idempotent"

# Private ledger
P=$(gitproj priv)
bash "$CTL" init "$P" >/dev/null
[ -f "$P/_tester/ctx/STATE.md" ] && [ -f "$P/_tester/ctx/journal.md" ] && ok || bad "init creates ledger"
[ -z "$(git -C "$P" status --porcelain)" ] && ok || bad "private ledger invisible to git"
grep -q "^Git-base: $(git -C "$P" rev-parse --short HEAD)$" "$P/_tester/ctx/STATE.md" && ok || bad "init sets Git-base"
grep -q '<work name>' "$P/_tester/ctx/STATE.md" && grep -q '^- \*\*<work name>\*\*' "$P/_tester/ctx/STATE.md" && bad "init leaves example lines" || ok
OUT=$(run "$P" startup)
check "private ledger injected" "$OUT" "_tester/ctx/STATE.md"
check "protocol injected" "$OUT" "Multi-agent protocol"
check "no unrequested git actions" "$OUT" "never push"
check "automatic task-done update" "$OUT" "Task done .automatic"
check "agent id" "$OUT" "You are claude#t"
check "private ledger note" "$OUT" "private, git-ignored"
check "no placeholder left" "$OUT" "\{\{" absent
check "docs ledger note" "$(run "$(mkproj docsnote)" startup)" "project docs folder"

# Claims, agent files, journal-annotated commits, uncommitted changes
L="$P/_tester/ctx"
OLD=$(date -d '6 hours ago' '+%Y-%m-%d %H:%M' 2>/dev/null || date -v-6H '+%Y-%m-%d %H:%M')
sed -i.bak "s|^## Claims.*|&\n- **Climb test** \| claude#ab12 \| $OLD \| paths: Assets/Climb/ \| resources: unity-editor \| test|" "$L/STATE.md"
printf '# Agent handoff: claude\n## Climb test\n- Next: OWNNOTE\n' > "$L/agents/claude.md"
printf '# Agent handoff: antigravity\n## UI\n- Next: AGNOTE\n' > "$L/agents/antigravity.md"
echo b > "$P/b.txt"; git -C "$P" add b.txt; git -C "$P" -c user.name=T -c user.email=t@t commit -qm "add ui"
echo "2026-01-01 10:00 | antigravity#ec33 | $(git -C "$P" rev-parse --short HEAD) | add ui" >> "$L/journal.md"
echo dirty > "$P/c.txt"
OUT=$(run "$P" startup)
check "stale claim flagged" "$OUT" "6h old: \*\*Climb test"
check "own agent file injected" "$OUT" "OWNNOTE"
check "other agent file only listed" "$OUT" "AGNOTE" absent
check "other agent listed" "$OUT" "antigravity \(updated"
check "commit since base, annotated" "$OUT" "add ui  \[antigravity#ec33\]"
check "uncommitted change listed" "$OUT" "\?\? c.txt"
check "no git delta on compact" "$(run "$P" compact)" "^--- Git:" absent

# Antigravity: JSON injectSteps on one line, own agent file is antigravity's
OUT=$(agrun "$P")
check "json shape" "$OUT" '^\{"injectSteps":\[\{"systemMessage":\{"systemMessage":"'
[ "$(printf '%s\n' "$OUT" | awk 'END { print NR }')" = 1 ] && ok || bad "json is a single line"
check "json own agent file" "$OUT" "AGNOTE"
check "json agent id" "$OUT" "You are antigravity#ec33"
if command -v cygpath >/dev/null 2>&1; then
  WP=$(cygpath -w "$P"); check "json windows workspace path" "$(agrun "${WP//\\/\\\\}")" "_tester/ctx/STATE.md"
fi
PY=""; for c in python3 python; do "$c" -c '' >/dev/null 2>&1 && { PY=$c; break; }; done
if [ -n "$PY" ]; then
  printf '%s' "$OUT" | "$PY" -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null && ok || bad "json parses"
fi

# Codex: plain text, cwd from the hook input (a subfolder resolves to the git top level), own agent file is codex's
cxrun() { # cxrun <cwd> [source] -> Codex-style hook stdout (no CLAUDE_PROJECT_DIR)
  printf '{"session_id":"01a27e81-b0d6-7003-965c-8588ab753021","transcript_path":null,"cwd":"%s","hook_event_name":"SessionStart","model":"m","source":"%s"}' \
    "$1" "${2:-startup}" | (cd "$TMP" && bash "$HOOK" --agent codex)
}
printf '# Agent handoff: codex\n## API\n- Next: CXNOTE\n' > "$L/agents/codex.md"
mkdir -p "$P/sub/dir"
OUT=$(cxrun "$P/sub/dir")
check "codex plain text" "$OUT" '^\{"injectSteps"' absent
check "codex ledger from cwd" "$OUT" "_tester/ctx/STATE.md"
check "codex agent id (random tail of UUIDv7)" "$OUT" "You are codex#3021"
check "codex own agent file" "$OUT" "CXNOTE"
check "codex other agents listed" "$OUT" "claude \(updated"
check "codex compact guidance" "$(cxrun "$P" compact)" "summary is NEWER"
if command -v cygpath >/dev/null 2>&1; then
  WP=$(cygpath -w "$P"); check "codex windows cwd" "$(cxrun "${WP//\\/\\\\}")" "_tester/ctx/STATE.md"
fi
rm -rf "$P/sub"

# Instruction bridge: other agents are pointed at files Claude Code loads by itself (never for Claude)
printf '# team
@docs-x.md
' > "$P/CLAUDE.md"; echo "# imported" > "$P/docs-x.md"
printf '@_tester/CLAUDE.md
' > "$P/CLAUDE.local.md"; echo "# personal" > "$P/_tester/CLAUDE.md"
OUT=$(cxrun "$P")
check "bridge: codex gets team file" "$OUT" "did not: CLAUDE.md docs-x.md _tester/CLAUDE.md\."
check "bridge: import-only CLAUDE.local.md not listed" "$OUT" "CLAUDE.local.md" absent
check "bridge: antigravity too" "$(agrun "$P")" "did not: CLAUDE.md docs-x.md _tester/CLAUDE.md\."
check "bridge: never for claude" "$(run "$P" startup)" "did not:" absent
mkdir -p "$CODEX_HOME"; echo 'project_doc_fallback_filenames = ["CLAUDE.md"]' > "$CODEX_HOME/config.toml"
check "bridge: codex fallback skips CLAUDE.md, keeps its imports" "$(cxrun "$P")" "did not: docs-x.md _tester/CLAUDE.md\."
rm -f "$CODEX_HOME/config.toml"
echo "# agents" > "$P/AGENTS.md"; echo "- local rule" >> "$P/CLAUDE.local.md"
OUT=$(cxrun "$P")
check "bridge: AGENTS.md project -> no team file" "$OUT" "did not: CLAUDE.md" absent
check "bridge: CLAUDE.local.md with own lines listed" "$OUT" "did not: CLAUDE.local.md _tester/CLAUDE.md\."
rm -f "$P/AGENTS.md" "$P/CLAUDE.md" "$P/docs-x.md" "$P/CLAUDE.local.md" "$P/_tester/CLAUDE.md"
silent_bridge=$(cxrun "$P"); check "bridge: nothing to point at" "$silent_bridge" "did not:" absent

# Control characters in ledger files (a "" turned into BEL by some tool) never break the output
printf -- '- [ctl] path _xabc done
' >> "$L/STATE.md"
OUT=$(agrun "$P")
LC_ALL=C printf '%s' "$OUT" | LC_ALL=C grep -q "$(printf '[-]')" && bad "json has control chars" || ok
check "control chars dropped, text kept" "$OUT" "path _xabc done"
if [ -n "$PY" ]; then printf '%s' "$OUT" | "$PY" -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null && ok || bad "json with control chars parses"; fi
LC_ALL=C printf '%s' "$(run "$P" startup)" | LC_ALL=C grep -q "$(printf '[-]')" && bad "text has control chars" || ok
sed -i.bak '/^- \[ctl\]/d' "$L/STATE.md"

# Two ledgers -> warning; linked worktree -> main worktree's ledger
mkdir -p "$P/docs"; printf '# State\n<!-- context-kit -->\n' > "$P/docs/STATE.md"
check "two ledgers warned" "$(run "$P" startup)" "two context-kit ledgers"
rm -rf "$P/docs"
git -C "$P" worktree add -q "$TMP/wt" -b side 2>/dev/null
check "worktree uses main ledger" "$(run "$TMP/wt" startup)" "linked git worktree"

# ---------- global rules (v0.5): own temp home and own config dir, never the real ones ----------
RH="$TMP/rh"; RC="$TMP/ckr"; mkdir -p "$RH/.agents" "$RH/.claude" "$RH/.codex"   # no .gemini: not installed
rctl() { env -u CODEX_HOME HOME="$RH" CONTEXT_KIT_HOME="$RC" GEMINI_HOME="$RH/.gemini" bash "$CTL" "$@" 2>&1; }
rhook() { # rhook <project> -> hook stdout with the temp home
  printf '{"session_id":"t","source":"startup"}' |
    env -u CODEX_HOME HOME="$RH" CONTEXT_KIT_HOME="$RC" GEMINI_HOME="$RH/.gemini" CLAUDE_PROJECT_DIR="$1" bash "$HOOK"
}
rctl rules sync >/dev/null && bad "rules sync without a source should fail" || ok
printf '# Rules\n- RULE-A\n' > "$RH/.agents/AGENTS.md"; printf '## Codex\n- CODEX-ONLY\n' > "$RH/.agents/codex.md"
OUT=$(rctl rules sync)
check "rules sync reports claude" "$OUT" "claude -> .*/.claude/AGENTS.md"
head -n 1 "$RH/.claude/AGENTS.md" | grep -q 'context-kit:rules' && grep -q RULE-A "$RH/.claude/AGENTS.md" && ok || bad "claude copy generated"
grep -q CODEX-ONLY "$RH/.codex/AGENTS.md" && ok || bad "codex copy gets codex.md"
grep -q CODEX-ONLY "$RH/.claude/AGENTS.md" && bad "claude copy must not get codex.md" || ok
[ ! -e "$RH/.gemini" ] && ok || bad "agent not installed -> no copy"
grep -q '^RULES_SYNC=1$' "$RC/config" && ok || bad "rules sync turns auto-sync on"
printf '# Rules\n- RULE-B\n' > "$RH/.agents/AGENTS.md"; rctl rules sync >/dev/null
grep -q RULE-B "$RH/.codex/AGENTS.md" && ok || bad "source change propagates"
echo "- HAND EDIT" >> "$RH/.codex/AGENTS.md"
check "hand-edited copy not overwritten" "$(rctl rules sync)" "WARNING: .*/.codex/AGENTS.md was written or edited by hand"
grep -q "HAND EDIT" "$RH/.codex/AGENTS.md" && ok || bad "hand edit kept"
check "status shows hand edit" "$(rctl rules status)" "codex: .*EDITED BY HAND"
rctl rules sync --force >/dev/null
ls "$RH/.codex/" | grep -q 'AGENTS.md.bak-' && ok || bad "--force backs up"
grep -q "HAND EDIT" "$RH/.codex/AGENTS.md" && bad "--force replaces" || ok
mkdir -p "$RH/.gemini"; echo "HAND-WRITTEN" > "$RH/.gemini/AGENTS.md"
check "pre-existing file not touched" "$(rctl rules sync)" "WARNING: .*/.gemini/AGENTS.md"
grep -qx "HAND-WRITTEN" "$RH/.gemini/AGENTS.md" && ok || bad "pre-existing file kept"
# Hook: re-syncs when the source is newer than the last sync, and tells the agent about warnings
printf '# Rules\n- RULE-C\n' > "$RH/.agents/AGENTS.md"; touch -d '+2 minutes' "$RH/.agents/AGENTS.md" 2>/dev/null || touch -A 0200 "$RH/.agents/AGENTS.md"
OUT=$(rhook "$(mkproj rules)")
grep -q RULE-C "$RH/.claude/AGENTS.md" && ok || bad "hook auto-sync"
check "hook reports rules warning" "$OUT" "Global rules sync .*gemini/AGENTS.md"
head -c 25000 /dev/zero | tr ' ' x > "$RH/.agents/AGENTS.md"
check "oversize warned" "$(rctl rules sync)" "over 24,000 bytes"
touch -d '+3 minutes' "$RH/.agents/AGENTS.md" 2>/dev/null; rctl rules sync >/dev/null
check "unchanged content not reported as pending" "$(rctl rules status)" "claude: .*sync pending" absent
rctl rules off >/dev/null; grep -q '^RULES_SYNC=0$' "$RC/config" && ok || bad "rules off"
# Claude ignores AGENTS.md next to a CLAUDE.md that does not import it
P=$(mkproj trap); echo "# rules" > "$P/AGENTS.md"; echo "# claude" > "$P/CLAUDE.md"
check "AGENTS.md without import warned" "$(run "$P" startup)" "does not import it"
printf '@AGENTS.md\n\n## Claude Code\n' > "$P/CLAUDE.md"
check "AGENTS.md with import ok" "$(run "$P" startup)" "does not import it" absent

echo "passed: $PASS, failed: $FAIL"
[ $FAIL -eq 0 ]
