# PPR planning workspace

Working files for designing Partial Prerendering (PPR) for React on Rails from scratch, starting from `main`.

Earlier PPR plans, analysis documents and experiments were removed from this branch on purpose. They still exist on
`main` and in old issues and pull requests. Do not read them and do not carry anything over from them: every decision
here is made fresh.

## Layout

| Path                  | Holds                                                                                               |
| --------------------- | --------------------------------------------------------------------------------------------------- |
| `map.md`              | The index of the effort: destination, notes, decisions so far, open areas, and what is out of scope |
| `issues/NN-<slug>.md` | One file per decision ticket, numbered from `01`                                                    |
| `research/<name>.md`  | Findings that tickets cite                                                                          |
| `GLOSSARY.md`         | PPR terms, created when the first term is settled                                                   |
| `local/`              | Notes for one person or one machine, and experiment code. Git ignores this directory                |

Architecture decision records, if any are needed, go in `internal/adr/` with the next free number.

## Ticket files

Each ticket file has a title line, then these lines, then the question:

```markdown
# NN <the question in one line>

Type: research | prototype | grilling | task
Status: open | claimed | resolved
Blocked by: NN, NN

## Question
```

- A ticket is unblocked when every ticket it lists under `Blocked by` is `resolved`.
- The next ticket to take is the lowest-numbered one that is `open` and unblocked.
- Claim a ticket by setting `Status: claimed` and saving, before any other work.
- Resolve a ticket by appending the answer under `## Answer`, setting `Status: resolved`, and adding one line to
  "Decisions so far" in `map.md` that links back to the ticket.
