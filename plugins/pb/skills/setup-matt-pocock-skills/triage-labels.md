# Triage Labels

The skills speak in terms of five canonical triage roles. This file maps those roles to the actual label strings used in this repo's issue tracker.

| Label in mattpocock/skills | Label in our tracker | Meaning                                  |
| -------------------------- | -------------------- | ---------------------------------------- |
| `needs-triage`             | `needs-triage`       | Maintainer needs to evaluate this issue  |
| `needs-info`               | `needs-info`         | Waiting on reporter for more information |
| `ready-for-agent`          | `ready-for-agent`    | Fully specified, ready for an AFK agent  |
| `ready-for-human`          | `ready-for-human`    | Requires human implementation            |
| `wontfix`                  | `wontfix`            | Will not be actioned                     |

Flag labels sit beside the state roles; an issue or PR may carry one along with its state:

| Flag | Label in our tracker | Meaning |
| ---- | -------------------- | ------- |
| `needs-human` | `needs-human` | Agents implement it; a human verifies the result before it merges |

`needs-human` is not `ready-for-human` (a human does the work): agents still implement a `needs-human` spec, and its
PR merges only after a human approved it, after which the label comes off. Create it when missing:
`gh label create needs-human --color FBCA04 --description "Agents implement; a human verifies before merge"`.

When a skill mentions a role (e.g. "apply the AFK-ready triage label"), use the corresponding label string from this table.

Edit the "Label in our tracker" column to match whatever vocabulary you actually use.
