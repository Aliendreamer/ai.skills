---
name: advent-setup
description: "Use when starting a new Advent of Code year or language in any repo, such as \"start 2027\", \"set up advent\", \"new year, new language\", \"advent of code in Rust\", or when the current year has no folder yet. Agrees the folder layout before creating anything, looks up the latest stable release of the chosen language and how a project is set up with it today (scaffold command, project file, built-in tools), compares it with what is installed, then builds a small standard-library toolkit (input helpers, new-day script, timed runner) and records the year so the advent-day skill can find it. Trigger terms - advent of code, aoc, new year setup, aoc scaffold."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [advent-of-code, aoc, puzzles, scaffold, setup, learning]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Advent of Code: set up a new year

## Core principle

Each year (or language) gets its own folder and the same small toolkit, so that solving a day (the `advent-day`
skill) works the same way whatever the language. Nothing is created until the user has agreed the language, the
folder and the toolchain version.

## Steps

### 1. Ask which language

Ask the user which language they want this year. Don't pick one for them. If the repo already has years, list the
languages used so far, since many people pick a new one each year.

### 2. Agree the folder layout

Look at the repo before proposing anything:

- **Existing years:** find the current convention (for example `adventofcode2025/`, `2025/`, `aoc-2025/`,
  `python/2025/` or `2025/python/`) and the day layout inside it (`day09/`, `day9/`, `days/`, one file per day).
  Propose the same shape for the new year.
- **Notes file:** read the repo's Advent of Code notes (see step 6) if they exist. They name the folder and commands
  of every year.
- **Empty or new repo:** propose a layout and say why, for example one folder per year:

  ```text
  adventofcode2027/
    <helpers>          input reading and grid helpers
    <new-day script>   new_day N
    <runner>           solve N [--test [K]] [--all]
    day1/
      day1.<ext>       parse, part1, part2
      input.txt
      test_input.txt
  ```

  If the user wants the same year in several languages, put the language in the path (`2027/rust/`,
  `rust/2027/`).

Show the exact folders and files you will create, then wait for the user to agree or change them.

### 3. Check the latest version and how it is set up today

Don't rely on memory for any of this: versions and recommended tooling change every few months.

1. **Latest stable release.** Look up the latest stable release of the chosen language or runtime, from its official
   release page or `https://endoflife.date/api/<product>.json` (for example `python`, `dotnet`, `nodejs`, `go`,
   `rust`, `dart`, `kotlin`, `java` for the JDK). Skip preview, beta and release-candidate versions.
2. **Recommended setup for that version.** Read the language's official getting-started guide and the release notes
   ("what's new") for that version, and note:
   - how to install it and manage versions (for example `uv` or `pyenv`, `rustup`, `nvm` or `fnm`, `dotnet-install`,
     `sdkman`);
   - the scaffold command and project file a new project should start from today (`uv init`, `cargo new`,
     `dotnet new console`, `dart create`, `go mod init`, `npm init`, or a single file the runtime runs directly);
   - the built-in tools to use instead of extra packages: test runner, formatter, linter;
   - new language or library features in that version that suit puzzle code (for example pattern matching, new
     collection or iterator helpers, faster startup modes, single-file run commands).
3. **Installed version.** Check what is installed with the toolchain's version command (`python3 --version`,
   `dotnet --list-sdks`, `node --version`, `go version`, `rustc --version`, `dart --version`, ...).
4. **Report and decide.** Show the user the latest version, the installed one, and a short setup plan built from
   step 2. If the toolchain is missing or older, suggest the official install or upgrade command for their
   platform, to run themselves as `! <command>`. Don't install or upgrade anything yourself.
5. **Pin it.** Once the user has chosen the version, scaffold with the recommended command from step 2 and pin the
   version where the language has a place for it, for example `.python-version`, `global.json`, `"engines"` in
   `package.json`, the SDK constraint in `pubspec.yaml`, `rust-toolchain.toml`, or the `go` line in `go.mod`.

### 4. Build the toolkit

In the agreed folder (scaffolded with the recommended command from step 3), add three pieces, written in that
language with its standard library only:

| Piece | What it does |
|---|---|
| helpers | Read `dayN/input.txt` or `dayN/test_inputK.txt` as raw text, as lines, or as a grid. Grid helpers: 4- and 8-direction moves, in-bounds check, find a character, neighbours, BFS distances. Keep a raw-text reader that keeps blank lines and leading spaces. |
| new-day script | `new_day N` creates `dayN/` from a template (parse, part 1, part 2) and empty `input.txt` and `test_input.txt`. It never overwrites an existing file. |
| runner | `solve N [--test [K]] [--all]` loads day N, parses once, runs both parts and prints each answer with its time in ms. `--all` runs every non-empty test input, then the real one. |

If an earlier year in the repo already has these pieces, copy its shape and names into the new language, so the
commands feel the same every year.

### 5. Smoke test

Scaffold day 1, put a line in `test_input.txt`, and run the runner with `--test`. It should print both parts (the
template returns nothing yet) with timings and no errors.

### 6. Record the year

Add a row for the year to the repo's Advent of Code notes, so `advent-day` and later setups can find it. Use an
existing notes file if there is one (`README.md`, `AGENTS.md` or `CLAUDE.md`); otherwise ask the user where to
put it. Keep one table:

```markdown
| Year | Language (version) | Folder | Create a day | Run |
|---|---|---|---|---|
| 2027 | Rust 1.xx | `adventofcode2027/` | `cargo run --bin new_day -- N` | `cargo run -- N [--test [K]] [--all]` |
```

### 7. Inputs and commit

- Advent of Code's author asks people not to publish their puzzle inputs. If the repo is public and inputs are not
  already ignored, offer to add `input.txt` to `.gitignore`. It's the user's call.
- Commit only when the user asks: `YYYY setup in <language>: helpers, new_day, solve`.

## Common mistakes

- Choosing the language or the layout yourself, or creating files before the user agreed the layout.
- Assuming the latest version or the recommended project setup from memory instead of looking them up.
- Scaffolding by hand or the old way when the language now has an official scaffold command or project format.
- Installing or upgrading a toolchain yourself instead of handing the command to the user.
- Adding packages or a package-manager setup beyond the bare minimum the language needs. Stick to the standard
  library unless the user agrees.
- Building more than the three pieces before day 1. Helpers grow as the puzzles need them.
- Forgetting the timing output. It's how slow solutions get noticed.
- Forgetting to record the year, so the next session has to rediscover the layout.
