# Slots decide what runs, not machine load

Status: accepted, 2026-12-23

New work used to be held back by a ceiling on implementation sessions, CPU pressure, free memory, waiting heavy jobs
and the AI usage window. Work stopped on a machine with plenty of room, and the reasons changed from minute to minute.
Each machine now has fixed numbers of spec, agent and heavy slots in its machine file, and only free slots and the
user's pause line decide what starts. CPU, memory and AI usage are never read for a decision.

The slot records are shared with Pibbi: `specs.json`, `slots.json` (working agents) and `line.json` (who waits) in `${XDG_STATE_HOME:-~/.local/state}/slots`, changed under the
`lock` file's flock, so a machine running both has one count.

## Considered options

- **Measure the load and adapt.** What we did. Dropped: a short peak stopped all new work, and nobody could predict when
  something would start.
- **Slots, with a stop at very low memory.** Dropped to keep one rule. The operating system's limits are the safety net.

## Consequences

- A number that is too high slows the machine down without anything noticing. The remedy is to lower it in the machine
  file.
- The record format cannot change alone: Pibbi reads and writes the same files.
