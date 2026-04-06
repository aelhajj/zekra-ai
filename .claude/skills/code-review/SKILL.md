---
name: code-review
description: Project-aware code review for Zekra — checks conventions, clinical safety, architecture, and code quality against CLAUDE.md
user-invocable: true
context: fork
agent: Explore
allowed-tools: Read Grep Glob Bash
---

# Code Review — Zekra

Review all code changed since the last review (or since the base branch diverged). If `$ARGUMENTS` is provided, treat it as a focus area or file path filter.

## Step 1: Identify what changed

Run `git diff --name-only HEAD~5` (or the range in `$ARGUMENTS`) to get the list of changed files. Read each changed file fully.

## Step 2: Check against project conventions (CLAUDE.md)

- **Type annotations** on all public functions, return types always specified
- **Pydantic BaseModel** for domain models and API schemas, `Field()` with validation
- **Global logger** from `backend.logging` — no per-file loggers
- **`__init__.py`** exports only what's needed — explicit `__all__` or named imports
- **Factory pattern** for components with multiple backends
- **Config** via `pydantic-settings` BaseSettings, separate from logic
- **No dead code** — unused imports, commented-out blocks, unreachable branches
- **Rule of 3** — duplicated logic that appears 3+ times should be a function

## Step 3: Clinical safety (critical for Zekra)

- **Banned phrases** — never "do you remember?", "you forgot", "don't you recognize" or anything that tests the patient. Check prompts, templates, and hardcoded strings.
- **Warm sharing tone** — agent responses should share information, never quiz
- **Confidence tiers** — low-confidence matches must have graceful fallbacks, never false certainty
- **Output validation** — any new agent output path must go through the validation layer
- **Tool result sanitization** — raw KG data must be scrubbed before the agent sees it
- **No PII leaks** — patient data must not appear in logs, error messages, or API responses beyond what's intended

## Step 4: Architecture & design

- **Separation of concerns** — models/graph/agent/vision/api stay in their lanes
- **No circular imports** — check import chains between packages. If you find inner-function imports, distinguish: imports of heavy optional packages in factory functions (e.g. `langchain_ollama`, `langchain_huggingface`) are fine. But inner imports used to dodge circular dependencies are a **Critical** finding — identify the circular chain and recommend how to fix the underlying dependency (usually by moving types to a shared module or restructuring).
- **API contracts** — request/response schemas match between frontend and backend
- **Error handling** — specific exceptions, no bare `except Exception`, FastAPI exception handlers for user-facing errors
- **KGLite usage** — Cypher queries parameterized (no string interpolation), vector search dimensions consistent

## Step 5: Security

- **No hardcoded secrets** — API keys, tokens, credentials must come from env/config
- **Input validation** — file uploads checked (type, size), user input sanitized
- **OWASP basics** — no injection risks (SQL/Cypher/command), no XSS in API responses
- **Dependency safety** — no known-vulnerable packages (check if versions look outdated)

## Step 6: Code quality

- **Readability** — clear names, flat structure, no clever tricks
- **Pythonic idioms** — EAFP, truthiness, unpacking, context managers, f-strings
- **Modern Python** — `X | Y` unions, `match` where cleaner, generators over lists when consumed once
- **Tests** — new logic has corresponding tests (or flag if missing)
- **Docstrings** — only where the logic isn't self-evident (don't flag missing docstrings on obvious functions). When docstrings exist, flag AI-style writing: no em dashes (—), no staccato fragments ("Handles processing. Efficiently. With care."), no filler ("This function serves to", "Leverages the power of"), no marketing tone. Docstrings should read like a human wrote them — plain, direct, one natural sentence if possible.

## Output format

Organize findings by severity. Use markdown link syntax for file references.

### Critical (must fix)
- `[file:line](path#Lline)` — description

### Warning (should fix)
- `[file:line](path#Lline)` — description

### Suggestion (nice to have)
- `[file:line](path#Lline)` — description

### What looks good
Brief list of things done well — positive reinforcement matters.

If there are no findings in a category, omit that section. Be concise — one line per finding, not paragraphs.
