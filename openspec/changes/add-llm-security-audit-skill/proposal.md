# Proposal

## Why

Many apps that call a model rely on the system prompt as their guardrail. A prompt can't be unit-tested, audited or
switched off. The catalog can audit web code (`web-security-audit`), the coding agent's own setup (`llm-setup-audit`)
and attack a running chat (`owasp-test`), but nothing reads the code of an app or agent that calls a model and asks
whether its limits are enforced in code.

## What Changes

- New skill `skills/quality/llm-security-audit/`, for any app or agent that calls a model or offers it tools, whatever
  the provider, framework or language, and usable from any coding agent.
- A checklist of ten guardrails. Each is judged on one question: is it enforced in code, or only asked for in a prompt?
- A bundled scanner that lists model calls, tool definitions and risky spots with file and line, so none is skipped
  silently. It can also fail a CI run on clear-cut problems.
- `web-security-audit` and `llm-setup-audit` point to the new skill.

Writing tests into the audited repo for each missing guardrail becomes a separate skill in a later change, started once
this one is proven. It will read the findings this skill saves.

## Capabilities

### New Capabilities

- `llm-security-audit`: what the skill audits, how the scanner finds and reports, what counts as a pass, and how it
  leads into `owasp-test`.

### Modified Capabilities

<!-- None. web-security-audit has no spec; the pointer in llm-setup-audit changes no requirement. -->

## Impact

- New: `skills/quality/llm-security-audit/` (`SKILL.md` and Python scripts) and `scripts/test-llm-security-audit.py`.
- Edited: `skills/quality/web-security-audit/SKILL.md`, `skills/agent-setup/llm-setup-audit/SKILL.md`, `README.md`, and
  the generated `catalog.json` and `.claude-plugin/marketplace.json`.
- Runtime: `python3` with no extra packages, and `git`. No network. No new repo dependencies.
