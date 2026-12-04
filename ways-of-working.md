# Ways of working

## How to use this

This document covers how work is tracked and done across my organizations, whoever does it: me, another human developer, or a coding agent. [organization-conventions.md](organization-conventions.md) sets up the organization and [repository-conventions.md](repository-conventions.md) each repository; this is how work moves through them. Requirements marked **MUST** are non-negotiable; an agent asks before deviating from one.

It is deliberately small. The agent side is young, and the detail lives in [`JWall-Engineering/ai-automation`](https://github.com/JWall-Engineering/ai-automation), whose [runbook](https://github.com/JWall-Engineering/ai-automation/blob/main/docs/runbook.md) is the operating guide. Where the two differ, the runbook is current and this document is behind.

## Work starts as an issue

- **MUST:** every piece of work has an issue in the repository it changes, opened from that repository's issue forms ([Issues](repository-conventions.md#issues)). That includes work an agent does and work found along the way.
- **MUST:** the pull request that does the work says `Closes #<number>`, so merging it closes the issue.
- The issue is the record: what was asked, why, and when it is done. Discussion, decisions and links to the pull request stay on it.
- Work bigger than one pull request is several issues. Later ones wait in `BACKLOG` until the earlier ones land.

## The board

**MUST:** each organization tracks its work on one GitHub Projects board, owned by the organization. Its name is the owner's choice, not the organization's:

| Organization | Board |
| --- | --- |
| `JWall-Engineering` | [JWall Engineering](https://github.com/orgs/JWall-Engineering/projects/1) |
| `Jaws-Platform` | [JAWS](https://github.com/orgs/Jaws-Platform/projects/1) |

**MUST:** every open issue is on its organization's board, and its Status is one of four values:

| Status | Means | Who sets it |
| --- | --- | --- |
| `BACKLOG` | Not started | The board, when an item is added |
| `IN PROGRESS` | Someone is working on it | Whoever picks it up, or the board when a pull request is linked |
| `BLOCKED` | It cannot go on until someone else acts. The issue says what is needed | Whoever is stuck |
| `DONE` | Finished: its pull request merged, or the issue closed | The board |

The board's built-in workflows keep it honest without anything else to run. They are on for both boards:

- **Item added to project** sets `BACKLOG`.
- **Pull request linked to issue** moves the issue when a pull request says `Closes #<number>`.
- **Pull request merged** and **Item closed** set `DONE`; **Auto-close issue** closes an issue moved to `DONE`.
- **Auto-add sub-issues to project** puts a sub-issue on the board with its parent.

Nothing adds a new issue automatically: add it from the issue's sidebar, or with `gh project item-add <number> --owner <Org-Name> --url <issue>`. A board's "Auto-add to project" workflow can do it for chosen repositories instead.

## Who is doing it

- **MUST:** whoever works on an issue assigns themselves, so the issue and its card show who is on it. An agent assigns its own account; it never assigns anyone else or removes an assignee.
- One assignee drives an issue at a time. Handing it over means changing the assignee.
- Stopping is allowed and expected: someone who cannot go on, or is not comfortable going on, moves the issue to `BLOCKED` and says on the issue exactly what they need. That is always better than guessing.

## Agent developers

Coding agents take part through the label-driven Claude tasks in [`JWall-Engineering/ai-automation`](https://github.com/JWall-Engineering/ai-automation). As of 2026-12-01 they run in that repository only, as a pilot; the other repositories and organizations follow once it is done.

- **A label starts the work.** The owner applies one of four labels to an issue or a pull request, and Claude Code Cloud runs a session for it:

  | Label | The agent |
  | --- | --- |
  | `claude-implement` | Implements the change, runs the checks, and opens a draft pull request |
  | `claude-review` | Reviews a pull request and posts findings; changes no code |
  | `claude-test` | Adds or improves tests, runs them, and opens a draft pull request |
  | `claude-investigate` | Investigates a bug or a question and posts findings; changes no code |

- **The agent is a teammate with less access.** It acts as its own GitHub account, `jwall-engineering-agent`, with the write role and nothing more. GitHub, not its instructions, stops it from merging, tagging, releasing or deploying; those stay with the owner.
- **It reports on the issue.** One status comment, edited in place, says `running`, then how it ended: `done`, `blocked` (it stopped on purpose and says what it needs), `failed` (something broke), or `refused` (it would not start). Everything it posts ends with a footer giving the model, the effort, when it started and how long it took.
- **It follows the same rules as everyone.** Issue first, a draft pull request that says `Closes #<number>`, the repository's commit and pull request conventions, and itself as the assignee.
- **One model, one effort, for now:** Opus 5.5 at medium effort for every task, set in `ai-automation`'s `config/tasks.json` and the cloud environment. Letting an issue choose its own model, effort and approach is planned, not built ([ai-automation#29](https://github.com/JWall-Engineering/ai-automation/issues/29)).

What does not work yet:

- **An agent cannot move a card.** Cloud sessions cannot reach GitHub Projects, which only GraphQL serves, so the board moves only by its built-in workflows. A `blocked` agent says so on the issue, and the owner moves the card.
- **Only the owner starts agent work.** The agent refuses a label applied by anyone else, its own account included.
