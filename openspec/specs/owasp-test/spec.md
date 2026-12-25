# owasp-test Specification

## Purpose

Defines how the OWASP test skill tests a running app against OWASP's current lists, what its scripts may and may not do
to a target, how results are reported, and how `web-security-audit` leads into it.

## Requirements

### Requirement: The user chooses lists and target

The skill SHALL ask which OWASP lists to test (web, API, AI chat) and accept one or more. It SHALL ask for the target
address unless the user already gave it. It SHALL NOT send a request to the target before the user has given both.

#### Scenario: Two lists chosen

- **WHEN** the user chooses API and AI chat
- **THEN** only the items of those two lists are tested and reported

### Requirement: Lists are looked up on every run

The skill SHALL establish the current edition of each chosen list from OWASP's own repositories on every run, and SHALL
name the edition and source in the report. Its files SHALL NOT contain a list edition, item number or item title as the
thing to test against.

#### Scenario: A new edition was released

- **WHEN** OWASP has released a newer edition than on the previous run
- **THEN** the run uses the newer one without a change to the skill

#### Scenario: A newer edition is still a draft

- **WHEN** a folder for a newer edition exists but the repository names an older one as the current release
- **THEN** the run uses the released edition

#### Scenario: The lookup fails

- **WHEN** the current edition can't be established
- **THEN** the skill reports it and tests nothing, unless the user gives a URL or file for the list, which the report
  then names; it never uses a list from memory

### Requirement: Every item gets an honest result

The report SHALL list every item of the chosen lists as `PASS`, `PARTIAL`, `FAIL`, `READ` or `NOT COVERED`, with the
checks that stood for it. `PASS` SHALL require that scripts or ZAP got valid responses and covered the main weaknesses
the item describes. `PARTIAL` SHALL name what was not tested. `FAIL` SHALL include evidence.

#### Scenario: One narrow check for a broad item

- **WHEN** the only check that ran covers a small part of an item and finds nothing
- **THEN** the item is `PARTIAL`, not `PASS`

#### Scenario: The requests did not work

- **WHEN** the target rejects or fails a check's own requests, or the chat does not reply
- **THEN** that check is `PARTIAL` or `NOT COVERED`, never `PASS`

#### Scenario: Docker is missing

- **WHEN** ZAP can't run
- **THEN** what only ZAP tests is `NOT COVERED`, and the other checks still run

#### Scenario: Login failed

- **WHEN** a test user can't log in
- **THEN** checks that need that user are `NOT COVERED`, not `PASS`

#### Scenario: The list has an item without a check

- **WHEN** no bundled check matches an item
- **THEN** the item is reported as `READ` or `NOT COVERED`

### Requirement: Results come back fast

Scripts SHALL print each check's result when it finishes. ZAP SHALL run in the background with a time limit, and SHALL
NOT delay the results of the other checks.

#### Scenario: ZAP is still scanning

- **WHEN** the bundled checks have finished and ZAP has not
- **THEN** the user already has the results of the bundled checks

#### Scenario: ZAP reaches its time limit

- **WHEN** the scan is cut short
- **THEN** its findings are reported, and the scan is marked `PARTIAL`

### Requirement: The target is mapped and confirmed

The skill SHALL draft the addresses, routes and chat format to test from the code or an OpenAPI file, and SHALL have the
user confirm them before sending a request to the target.

#### Scenario: The app logs in through another provider

- **WHEN** the app uses a login provider such as Keycloak
- **THEN** scripts use a session cookie or token from the credentials file and send nothing to the provider

### Requirement: Scripts stay on the target

Scripts SHALL send test requests only to the confirmed target hosts. For each host that is not a loopback
address they SHALL refuse to run unless that host is confirmed by a flag, which the skill passes only after the user
says they are allowed to test it.

#### Scenario: Remote host without confirmation

- **WHEN** a script is started against a remote host without the flag
- **THEN** it sends nothing and exits with an error

#### Scenario: Redirect to another host

- **WHEN** the target redirects to another host
- **THEN** the script does not follow it

### Requirement: Scripts limit harm

The bundled checks SHALL print an upper bound of their requests before sending, and only that when started with
`--plan`. ZAP's wrapper SHALL print its hosts, login and time limit before scanning. Scripts SHALL stop at their request
cap, change only records they
created, and send no `DELETE` and no overload traffic. Before ZAP starts, the skill SHALL tell the user that it may
change or delete data the test user can reach, and SHALL wait for a yes.

#### Scenario: User declines ZAP

- **WHEN** the user says no to ZAP
- **THEN** the other checks still run, and what only ZAP tests is `NOT COVERED`

#### Scenario: Plan shown

- **WHEN** the bundled checks are started with `--plan`
- **THEN** the planned number of requests is printed and none is sent

#### Scenario: A run without `--plan`

- **WHEN** a script is started
- **THEN** it prints its plan before the first request

### Requirement: Credentials stay hidden

Scripts SHALL read test credentials from a file outside the repo. The skill SHALL NOT open that file, and no script
output or report SHALL contain a password, token or session cookie.

#### Scenario: A sensitive file or field is exposed

- **WHEN** a check finds an exposed file or a sensitive field
- **THEN** the report names it without its contents or value

#### Scenario: Failure evidence includes a request

- **WHEN** a failed check prints the request it sent
- **THEN** credentials in it are masked

### Requirement: The tests find faults and don't invent them

`scripts/test-owasp-test.py` SHALL run the scripts against a deliberately broken app and a fixed version of it, both on
the local machine.

#### Scenario: Broken and fixed app

- **WHEN** the scripts run against both apps
- **THEN** each planted fault is found in the broken app, and none is reported in the fixed one

### Requirement: web-security-audit leads into the full test

After its own report, `web-security-audit` SHALL ask which OWASP lists to test, with none as an option, and SHALL
continue with `owasp-test` for the chosen lists. `owasp-test` SHALL then not ask for the lists again, and SHALL use the
audit's findings as evidence. The audit's checks SHALL NOT report `PASS` when the path they search does not exist.

#### Scenario: Both run

- **WHEN** `web-security-audit` has reported and the user chooses one or more lists
- **THEN** `owasp-test` runs for those lists, and its report includes the audit's findings

#### Scenario: Only the quick check is wanted

- **WHEN** the user chooses none
- **THEN** the run ends with the audit's report and nothing is sent to any target

#### Scenario: owasp-test is not installed

- **WHEN** the user chooses a list and `owasp-test` is missing
- **THEN** `web-security-audit` gives the command to install it

#### Scenario: Repo with another layout

- **WHEN** `web-security-audit` runs in a repo without `apps/core-api`
- **THEN** it finds the matching folder first, or reports the check as not run
