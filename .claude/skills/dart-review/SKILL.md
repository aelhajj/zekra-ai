---
name: dart-review
description: Pragmatic Dart/Flutter code review for Zekra — checks conventions from docs/dart-conventions.md, clinical safety, and code quality
user-invocable: true
context: fork
agent: Explore
allowed-tools: Read Grep Glob Bash
---

# Dart/Flutter Code Review — Zekra

Review all Dart/Flutter code changed since the last review. If `$ARGUMENTS` is provided, treat it as a focus area or file path filter.

## Step 1: Identify what changed

Run `git diff --name-only HEAD~5` (or the range in `$ARGUMENTS`) and filter to `.dart` files. Read each changed file fully.

Also read `docs/dart-conventions.md` for the full conventions reference.

## Step 2: Pragmatism check

The #1 priority. Flag any:

- **Unnecessary abstraction layers** — abstract class with a single implementation, repository wrapping a service wrapping a datasource. If there's only one impl, it should be concrete.
- **Duplicate models** — same fields split across Entity + Model + DTO + Response. One model per domain concept unless shapes genuinely diverge.
- **Single-method utility classes** — should be a top-level function instead
- **Premature extraction** — widget or function extracted before it's reused. Inline is fine until the second use.
- **Rule of three violations** — abstraction created before 3 occurrences of the pattern
- **Barrel files** — re-exporting everything from a directory index. Import directly.
- **Over-engineering** — dependency injection containers, service locators, abstract factories for an app with 5 screens

## Step 3: Dart conventions (docs/dart-conventions.md)

- **Naming** — `lowerCamelCase` functions/vars, `UpperCamelCase` classes, `lowercase_with_underscores` files. Explicit names: `detectionScore` not `detScore`.
- **Null safety** — no `!` null assertions to silence the analyzer. Handle the null case properly. `late` only when lifecycle is clear.
- **Const constructors** — StatelessWidgets and immutable classes should use `const`
- **Dart 3 features** — `sealed` for state/event types, pattern matching in `switch`, records for lightweight tuples. Flag old-style `if/else` chains on type checks.
- **No `dynamic`** — except at the JSON parsing boundary, and even then parse to a typed model immediately
- **No `print()`** — use `debugPrint` or a logger
- **Async** — `async/await`, no raw `.then()` chains. No fire-and-forget futures without `unawaited()`.

## Step 4: Widget quality

- **Touch targets** — minimum 48px on all interactive elements (critical for elderly users)
- **God-widgets** — `build()` methods over ~80 lines should be broken into sub-widgets
- **Accessibility** — text sizes, contrast, clear labels, linear navigation
- **Riverpod usage** — `ref.watch` for reactive, `ref.read` for one-shot. No mixing with BLoC or other state management
- **Loading/error/data** — all three states handled explicitly, never just the happy path

## Step 5: Clinical safety (critical for Zekra)

Same rules as the Python code review — these apply to any user-facing text:

- **Banned phrases** — never "do you remember?", "you forgot", "don't you recognize" or anything that tests the patient
- **Warm sharing tone** — share information, never quiz
- **Confidence tiers** — low-confidence matches must have graceful fallbacks, never false certainty
- **No PII leaks** — patient data must not appear in logs, error messages, debug output, or analytics

## Step 6: Architecture

- **Flat structure** — flag deeply nested feature directories (`data/datasources/remote/`)
- **File size** — files over 300 lines probably do too many things
- **Circular dependencies** — check import chains between feature folders
- **API contracts** — request/response types match the backend schemas
- **No hardcoded secrets** — API keys, tokens, URLs must come from config/env

## Step 7: Code quality

- **Readability** — clear names, flat structure, no clever tricks
- **Dead code** — unused imports, commented-out blocks, unreachable branches
- **Error handling** — specific exceptions, user-facing errors are human-readable
- **Tests** — new logic has corresponding tests (or flag if missing)
- **Comments** — only where logic isn't self-evident. Flag AI-style writing: no em dashes, no filler phrases, no marketing tone.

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
