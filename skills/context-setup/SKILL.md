---
name: context-setup
description: Set up the shared cross-session, cross-agent context system (context-kit) in a project, or on this machine for the first time. Use when the user says "set up context-kit", "bağlam sistemini kur", "context kit kur", "create STATE.md", "bu projeyi context-kit'e geçir", or answers yes when the session-start message offers setup. Inspects first, proposes a plan, and changes nothing without approval. Never overwrites existing files.
---

# Context setup

Works the same in every agent (Claude Code, Codex, Antigravity, ...). "Project root" = the workspace folder the session was
started in. Not this skill's directory, and not the shell's current directory after a `cd`.

**Control script** `ctx.sh`: the shared copy is `~/.config/context-kit/scripts/ctx.sh`. If it does not exist yet, use the
plugin's copy: `scripts/ctx.sh` two levels above this skill's folder (in Claude Code: `${CLAUDE_SKILL_DIR}/../../scripts/ctx.sh`).
Run it with `bash`. Templates: `templates/` in this skill's folder.

## 0. Machine setup (once per computer)
If `~/.config/context-kit/config` does not exist:
- Ask the user for their private folder name (suggest `_<first name>`, e.g. `_batuhan`) and whether they use Antigravity.
- Explain in 2 lines what install does: writes the config, adds `<name>/` and `CLAUDE.local.md` to the **user's global
  git exclude** (these never get committed in any repo on this machine; teammates are not affected), copies the kit to
  `~/.config/context-kit/`, and (Antigravity) installs its SessionStart hook, skills and a fallback rule in `~/.gemini/`.
- After approval: `bash <ctx.sh> install --name <name>` (add `--no-antigravity` if not used). Show its output.
- Offer **global rules for every agent** (optional): the user keeps one file, `~/.agents/AGENTS.md`, and
  `bash <ctx.sh> rules sync` writes a copy where each installed agent reads its global instructions
  (`~/.claude/AGENTS.md`, `~/.codex/AGENTS.md`, `~/.gemini/AGENTS.md`), then keeps them current at every session start.
  Claude needs one line `@AGENTS.md` at the top of `~/.claude/CLAUDE.md`. Existing hand-written files are never
  overwritten: move their content into the source first (with the user), then `rules sync --force` (it backs them up).
  `bash <ctx.sh> rules status` shows the state.

## 1. Inspect the project (read-only)
- Look for: CLAUDE.md / CLAUDE.local.md / AGENTS.md / GEMINI.md, `docs/` or `Docs/`, README, ROADMAP/TODO, plan files,
  the user's private folder (e.g. `_batuhan/`), other memory systems (`memory-bank/`, `.cursorrules`, `.clinerules`).
- Team or solo? Signs of a team repo: a remote, several authors (`git shortlog -sn --all | head`), shared docs written by others.
- Already set up? (`bash <ctx.sh> status`): then this is a re-run; only report gaps.
- A `STATE.md` without the `context-kit` marker belongs to something else: never touch it.
- **Instruction file.** `AGENTS.md` is the cross-agent standard (Codex, Antigravity, Gemini CLI, Cursor, ... read it;
  Claude Code reads it too, but only when no CLAUDE.md is present or CLAUDE.md imports it). The project's instruction
  file is `AGENTS.md` if it exists, else `CLAUDE.md`. If both exist and CLAUDE.md has no `@AGENTS.md` line, Claude
  ignores AGENTS.md: report it and offer the fix (first line `@AGENTS.md` in CLAUDE.md, Claude-only rules below it).
  For a project with neither file, recommend `AGENTS.md` plus a CLAUDE.md containing just `@AGENTS.md`.
  In a **team repo**, never rename or edit the team's file. The user's personal project rules go in the private folder
  (`<name>/AGENTS.md`, imported for Claude by a git-excluded `CLAUDE.local.md` line `@<name>/AGENTS.md`); the hook
  points the other agents at them.

## 2. Propose, then wait for approval
Recommend a layout and show a short table of what will be created:
- **private** (default, recommended): ledger in `<name>/ctx/`, invisible to git. Right for team repos and whenever the
  notes concern only the user's own agents. Tracked files (CLAUDE.md, AGENTS.md, team docs) are **not** edited.
- **docs**: ledger in `docs/`, versioned with the project. Only for solo projects where the user wants that.
Ask: anything that must not be touched?

## 3. Create
- `bash <ctx.sh> init` (or `init --docs`) in the project root. It creates `STATE.md`, `journal.md`, `agents/` and,
  in a git repo, verifies the private ledger is ignored. It never overwrites.
- Fill `STATE.md` with the **real current state** (from this conversation and the project's files): active work items
  with owner, tagged shared-section lines (`[<work name>]` or `[all]`). If there is no active work, keep the one line.
  Get the time with `date "+%Y-%m-%d %H:%M"`.
- **docs layout only:** append the CLAUDE-block template to the project's instruction file (step 1: AGENTS.md if it
  exists, else CLAUDE.md), between its markers, adding map rows only for files that exist. Back up an existing file first (`<file>.bak-YYYYMMDD`) unless the project uses version control.
- Do **not** create DECISIONS, LESSONS, plans or logs yet; handoff creates them from the templates when needed.

## 4. Existing notes (only with approval)
- Existing personal notes (e.g. `_batuhan/notlar/02-durum.md`): do not move them. Offer to link them from STATE
  ("Watch out" or the item line) so agents know they exist.
- Docs-layout migration of scattered decisions or oversized plans: as before; leave a link in the old place.
- Project knowledge found in an agent's own memory → suggest moving it to the ledger. Personal preferences stay there.

## 5. Verify and report (at most 8 lines)
- STATE <= 40 lines; private ledger not visible in `git status`; every mapped path exists.
- Tell the user the words that matter, in every agent: "devret" / "handoff" at the end of a session, "devam" / "continue"
  at the start, "doc hygiene" when things get messy.

## Do not
- Touch code, assets or configs. In the private layout, do not edit any tracked file.
- Split, move or delete files without approval.
