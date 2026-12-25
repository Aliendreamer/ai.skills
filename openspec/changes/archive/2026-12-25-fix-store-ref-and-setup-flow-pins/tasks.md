## 1. npx CLI

- [x] 1.1 Failing tests in `libs/install/src/fetch.test.ts`: an archive whose top folder differs from `<repo>-<ref>`
  still extracts; a missing subpath throws
- [x] 1.2 `extractSubpath` drops its `topDir` parameter, strips whatever single top folder the archive has, and throws
  when nothing matched; update `fetchItem`

## 2. dotnet CLI

- [x] 2.1 Same failing tests in `AdaptersInstallerTests.cs`
- [x] 2.2 Same change in `Installer.ExtractSubpathAsync` and `Infrastructure.cs`

## 3. setup-flow

- [x] 3.1 Pin CLI and store ref, approval before install, add `context-hooks`
- [x] 3.2 Pin Serena to `v2.1.0`; diff before replace
- [x] 3.3 Phase 3 informs only; update description and overview; version 0.8.0
- [x] 3.4 Reword the setup-flow requirement in `add-setup-wsl-skill`

## 4. Gates

- [x] 4.1 `install` and `cli-npx` typecheck, lint, test, build green
- [x] 4.2 dotnet build `-warnaserror`, format, test green
- [x] 4.3 Catalog validates; markdownlint clean; `openspec validate` passes
- [x] 4.4 Manual check: real `--ref v1.0.0` install through the built npx CLI into a temp dir
