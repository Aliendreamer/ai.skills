## MODIFIED Requirements

### Requirement: Fetch an item from the store via GitHub tarball

The system SHALL fetch an item's folder from the store repository by downloading the GitHub tarball and extracting only
the requested subpath, without requiring `git`. The tarball URL SHALL be
`https://codeload.github.com/<owner>/<repo>/tar.gz/<ref>` with `ref` defaulting to `main`. Extraction SHALL strip the
archive's single top-level folder, whatever its name, and SHALL NOT derive that name from the ref: GitHub drops a
tag's leading `v` from it. When the archive holds no file under the requested subpath, the system SHALL fail with an
error naming the subpath and SHALL NOT report the item as installed.

#### Scenario: Build the tarball URL

- **WHEN** building the fetch URL for owner `Aliendreamer`, repo `ai.skills`, ref `main`
- **THEN** the URL is `https://codeload.github.com/Aliendreamer/ai.skills/tar.gz/main`

#### Scenario: Extract only the requested subpath

- **WHEN** extracting subpath `skills/my-skill` from a store tarball into a destination directory
- **THEN** the destination contains the files of `skills/my-skill` with the top-level folder and `skills/my-skill/`
  prefix stripped, and no other items

#### Scenario: Tag ref whose archive folder drops the v

- **WHEN** installing with ref `v1.0.0` and the tarball's top-level folder is `ai.skills-1.0.0`
- **THEN** the requested item's files are extracted

#### Scenario: Requested item missing from the archive

- **WHEN** the tarball holds no file under the requested subpath
- **THEN** the system fails with an error naming the subpath, and nothing is reported as installed
