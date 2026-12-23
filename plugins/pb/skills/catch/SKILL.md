---
name: catch
description: "Throw loose ideas, bugs and wishes at me; on your word we cluster them, grill every theme, and publish specs and tickets."
disable-model-invocation: true
---

**User input:** whenever you need anything from the user (a question, decision, choice, confirmation, approval or feedback), ask through the `AskUserQuestion` tool, never in prose. Batch up to 4 questions per call, one per decision, recommended option first and marked "(Recommended)".

A session in three phases: **catch** everything the user throws, **cluster** it into themes, then **grill** and publish every theme. The user picks no themes and no order: after the trigger, the session runs straight through. Items live in the conversation only.

## 1. Catch

Each message the user sends is one or more **items** (an idea, bug, wish, complaint, half-thought). Number them in order across the session and reply to each with a one-line **ack**: `#3 caught: <the item in your own words>`. The ack is the whole reply, so the user keeps throwing; analysis, opinions and design questions wait for the grill.

- **Ambiguous item** (you could plausibly read it two ways): one `AskUserQuestion` with your best reading as the recommended option, then ack it as settled.
- **Item touching code or docs**: dispatch a background `agents:Explore` agent (`Agent` tool, `run_in_background: true`) for the facts the grill will need (where it lives, current behaviour). Keep its findings out of the acks; they feed the grill.
- **Correction or addition to an earlier item**: fold it into that item and ack with its number.

Stay in this phase until the user gives the **trigger**: "grill", "done", "that's all" or a similar clear signal to move on. Ending the catch is the user's call alone.

## 2. Cluster

Group every caught item into **themes**: items that would ship as one spec. An item fitting nowhere is its own theme. Order the themes yourself: a theme others build on goes first, otherwise the order caught. Show them as a numbered list, each with its item numbers and a one-line goal, then start grilling theme 1 in the same reply. Ask nothing here: every theme is kept, and the order is yours.

Done when every item sits in exactly one theme.

## 3. Grill and publish, one theme at a time

For each theme, in the listed order, moving to the next as soon as one is published:

1. **Grill** it: use the `grilling` skill and follow it, scoped to this theme's items, using the Explore findings as facts.
2. **Spec**: ask the user to type `/to-spec` for this theme, then follow it. It is user-only, so the `Skill` tool cannot run it.
3. **Tickets**: ask the user to type `/to-tickets`, then follow it, breaking that spec into tickets.

Done when every theme has a published spec and its tickets. Close with one line per theme: the spec link and its ticket links.
