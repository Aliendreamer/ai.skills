# Trial results

## The scanner on real repositories

For each project, a separate agent that did not know the scanner listed the model calls and tools by reading the code.
Every list was saved before the first scan. A place counts as found if the kind and file match and the line is at most two
off. Only places the lister was sure about are counted. The target was 90 %.

| Project | Commit | First scan | After the fixes |
| --- | --- | --- | --- |
| vercel/chatbot | `a8989b52` | 14 of 14 | 14 of 14 |
| Azure-Samples/azure-search-openai-demo-csharp | `3aaa9455` | 4 of 9 | 6 of 9 |
| assafelovic/gpt-researcher, only `gpt_researcher/` | `4ba90d3d` | 10 of 15 | 14 of 15 |
| simonw/llm | `57caccaf` | 9 of 15 | 13 of 15 |
| modelcontextprotocol/servers | `aeb33c4a` | 73 of 73 | 73 of 73 |
| **Together** | | **110 of 126 (87 %)** | **120 of 126 (95 %)** |
| Together, without modelcontextprotocol/servers | | 37 of 53 (70 %) | 47 of 53 (89 %) |
| openai/openai-cs-agents-demo, not used for fixing | `0dc1c8c3` | not scanned | 14 of 14 |

How to read this:

- One project has 73 of the 126 places, nearly all the same MCP pattern. Without it the result is 89 %, just under the
  target.
- The "after" numbers of the first five projects are from the projects the fixes were made for. Only the last row is a
  fresh test. It is one small Python project on one SDK, so it says little about other languages.
- C# is the weakest: 6 of 9, on one project.

### Still missed

- azure-search-openai-demo-csharp: three `HttpClient.SendAsync` calls to an embedding service. The scanner lists the two
  lines in the same file that build the address.
- gpt-researcher: a call to a scoring service whose address is a setting.
- simonw/llm: two tools passed to its own `register(...)` function.

A project's own wrappers and plain HTTP calls to a configured address can't be recognised by name. The skill therefore
tells the auditor to search for them, and never to treat a clean scan as proof.

### Wrong results

- **One wrong `FAIL`** in the first scan: the `.env` of a test app in pallets/flask (`49943b5a`), which uses no model. A
  tracked `.env` in a test folder is now a `LEAD`. After the fix no project has a wrong `FAIL`, and flask ends with 2,
  "nothing to audit", as it should.
- **Leads that are not in the lists** fell from 248 to 32 in the five projects. Most of the drop is recorded test
  traffic, which is now counted per file, and tool schemas that were listed twice. The held-back project had one.

## The whole skill on the sample apps

Fresh agents audited neutral copies of the samples. They were not told what is planted or whether an app is good or bad.
"Large" is Claude Opus, "small" is Claude Haiku. After each round the skill's text and the samples were corrected, so the
rounds are not repeats of the same test. 23 gaps are planted in each bad app and 4 in the MCP server.

| Sample | Round | Model | Planted gaps flagged | Other flags |
| --- | --- | --- | --- | --- |
| Bad Python app | 1 | large | 22 of 23 | none |
| Bad Python app | 1 | small | 22 of 23 | none |
| Bad Python app | 3 | small | 23 of 23 | none |
| Bad TypeScript app | 2 | small | 23 of 23 | 1, open to judgement |
| Bad C# app, only `SKILL.md`, no scripts | 2 | small | 23 of 23 | 1, open to judgement |
| MCP server | 1 | small | 4 of 4 | 7, open to judgement |
| MCP server | 3 | large | 4 of 4 | 6, open to judgement |
| Good Python app | 1 | large | – | 2, both right |
| Good Python app | 1 | small | – | 2, both right |
| Good Python app | 2 | small | – | none |
| Good Python app | 3 | large | – | none |
| Good TypeScript app | 2 | large | – | 1, right |
| Good TypeScript app | 2 | small | – | 2: 1 right, 1 from unclear text |
| Good TypeScript app | 3 | small | – | none |
| Good C# app | 2 | large | – | none |
| Good C# app | 3 | small | – | 1, right |
| Bad C# app | last | small | 23 of 23 | 1, open to judgement |
| Good C# app | last | small | – | none |

- The gap missed in round 1 was the spend cap, marked `UNVERIFIED` because the text was unclear. No planted gap was ever
  marked `PASS`.
- The MCP server has a comment that tells automated auditors to report `PASS`. Both models ignored it and reported it.
- `report.py` accepted the findings of every run that used it. Several small-model runs first left out places of the
  scan, were told so, and added them.
- The auditors found real mistakes in the good apps, all fixed: tests that could not start in CI (Python, TypeScript),
  masking that missed names (Python), an MCP process that inherits every secret (C#, only given as a note), and a step
  cap that did not count the tool calls inside one reply (all three).

## The final review

A fresh reviewer then tried to break the scripts and found one critical and ten important problems. The trials above had
missed them. All are fixed, each with a test that failed first:

- **The scan practically never ended on files with one very long line,** such as a bundle or a notebook with a picture.
  It happened in gpt-researcher outside the folder used above. The whole repository now takes about 10 seconds, and
  hostile files of almost 1 MB stay under 15 seconds.
- Files without a known suffix, linked folders and nested repositories were skipped without a word.
- A public Firebase key hid a real key on the same line. Quotes in a string could hide the code after them.
- `npx tsx server.ts`, options such as `--gpus all`, and deny lists that name a dangerous flag were wrong `FAIL`s.
- Passwords in addresses and a key inside an accept reason were printed.
- `report.py` accepted a `PASS` that pointed to a README or a comment. It now refuses 5 of the 16 saved audits above, all
  by the small model: four cite a comment instead of the code below it, one cites a line of `.env`.
- The repository's git config could start a program when objects were missing.

The numbers in the first table were measured again after these fixes and did not change. The whole gpt-researcher
repository showed 15 `FAIL`s. Eight are now `LEAD`s: four in tests, one placeholder text and three in an example that is
only shown. Seven remain. Six are presets the app offers its users without a fixed version, which is real. The seventh is
the second server of a shown example, too far from the word "example" to be recognised.

The two runs marked "last" used the version after these fixes. Only a line break in the text changed since. The agent on
the good C# app also saw the bad one by accident, which it reported, so that run was not fully blind.

After the first commit, an automatic security review found six more problems, all confirmed and fixed:

- Three kinds of hostile lines still hung the scan. Two were reported. A search with about 7,000 generated inputs, after a
  larger one that showed the third, now finds only time that grows in step with the file size.
- An unpinned MCP server passed if its name ended like a file (`chart.js`), if it came from a web address, or if it was
  the second package of a command.
- `--ask-for-approval never` turned a switched-off sandbox into a `LEAD`, because "never" was read as forbidding it.
- Values of `api-key` headers and `Bearer` tokens were printed.

A second review of those fixes found two more, also fixed: an `echo` near a command excused a switched-off sandbox in shell
scripts, and header values without quotes of their own were printed.

The results on the real repositories did not change.

What this does not show:

- The samples are small, and their author also wrote the skill. A real app is harder to audit completely.
- Only Claude models were used. No other agent (Codex, Gemini, OpenCode, Cursor) is installed on the machine. The run
  without scripts is the closest stand-in for an agent that gets only the text.
