---
name: advent-day
description: "Use when creating or solving an Advent of Code day in any repo, year or language, such as \"day 9\", \"create days 9 to 12\", \"let's do day 10\", \"part 2 is out\", or when the user pastes a puzzle description or input. Teaching-first: talks the approach through, verifies on the example before the real input, walks through it by hand, and only then adds comments. Trigger terms - advent of code, aoc, puzzle day, part 2."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [advent-of-code, aoc, puzzles, algorithms, learning]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Advent of Code: create and solve a day

## Core principle

The goal is for the user to **understand** each solution. Writing the code is the easy part and the agent may do
it, but the day isn't finished until the user can explain the approach in their own words. Go slowly, one step at a
time.

## Find the year's setup

1. Read the repo's Advent of Code notes (a years table in `README.md`, `AGENTS.md` or `CLAUDE.md`) for the
   current year's folder, language and commands.
2. If there are no notes, look for the year's folder (`adventofcodeYYYY/`, `YYYY/`, `<language>/YYYY/`, ...) and
   work out its new-day script and runner from the files.
3. If the year has no folder yet, use the `advent-setup` skill first.

Before writing code, read that year's helpers, runner and most recent day, and follow their style.

## Workflow for a day

1. **Create the day** with that year's new-day script. Creating several days ahead is fine, but solve them one at
   a time.
2. **Get the puzzle.** The agent can't see adventofcode.com. Ask the user to paste the description. Write the
   example into `test_input.txt` (extra examples go in `test_input2.txt` and so on), and the user's input into
   `input.txt`.
3. **Talk through the approach first.** Before writing code, restate the problem briefly, give the expected example
   answer, and propose an algorithm. Wait for the user to engage.
4. **Write the code.** Keep parsing separate from the parts, and use that year's helpers instead of reimplementing
   them. Only use the standard library unless the user agrees to a package. Don't add comments yet.
5. **Verify on the example**, comparing with the puzzle's example answer. Only then run the real input.
6. **Walk through it by hand** on the example, one step at a time (for example, BFS rings outward from the start),
   until the user can explain it back.
7. **Then add comments.** Write short plain-language comments that match what was discussed. Never comment a day
   before that conversation has happened.
8. **Part 2** appears only after the user submits part 1. Ask them to paste it, then repeat steps 3 to 7.
9. **Commit** when the user asks. Follow the repo's existing message style; if there is none, say what the trick
   was: `YYYY day N in <language>: <one-line idea, e.g. gaussian elimination for X>`

## Common mistakes

- Running the real input before the example passes.
- Writing explanatory comments before the user has talked the approach through.
- Rushing several days or both parts in one go, when the user wants to go slowly.
- Guessing the puzzle text. Always ask the user to paste it.
- Simulating a huge part 2 ("do it 10^14 times") step by step. Look for a closed form, a cycle, or a way to trace
  back instead.
- When something is slow, reaching for a library instead of a better algorithm (pruning, sets, binary search,
  math, memoisation, cycle detection).
- Using a line reader that strips or drops lines when blank lines or leading spaces matter (block-separated input,
  ASCII art, column-aligned stacks). Read the raw text instead.
