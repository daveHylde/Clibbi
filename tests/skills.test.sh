# pb: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/pb/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner shippediduda catch spec-n-ticket context7-mcp retro merge-train herr-nilsson lille-gubben; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in shippediduda catch spec-n-ticket retro herr-nilsson lille-gubben; do
    grep -qx 'disable-model-invocation: true' "$SKILLS/$s/SKILL.md" || fail "$s is model-invocable"
  done
}

test_autoship_and_ship_fix_are_named_only_in_history() {
  expect_empty "$(git -C "$REPO" grep -lE 'autoship|ship-fix' -- . ':!*CHANGELOG.md' ':!tests/skills.test.sh')"
  [ ! -e "$SKILLS/autoship" ] || fail "autoship skill still exists"
  [ ! -e "$REPO/plugins/pb/commands/ship-fix.md" ] || fail "ship-fix command still exists"
}

test_shippediduda_hands_review_to_the_done_gate_and_bounds_its_loop() {
  local f="$SKILLS/shippediduda/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "shippediduda does not end its pre-PR step with CODE REVIEW"
  grep -q 'third failed round on one cause' "$f" || fail "shippediduda lacks the per-cause bound"
  grep -q 'sixth round overall' "$f" || fail "shippediduda lacks the overall bound"
  grep -q '.claude/skills/shippediduda/SKILL.md' "$f" || fail "shippediduda lacks the local-wins override"
  grep -q -- '--match-head-commit' "$f" || fail "shippediduda does not merge on one head SHA"
  grep -q 'wt remove' "$f" || fail "shippediduda does not remove the worktree with wt"
  if grep -qiE 'pibbi|verify_gate' "$f"; then fail "shippediduda refers back to Pibbi"; fi
}

test_spec_n_ticket_stops_on_cancel_at_the_spec_step() {
  local f="$SKILLS/spec-n-ticket/SKILL.md"
  grep -q '/to-spec' "$f" || fail "spec-n-ticket does not run /to-spec"
  grep -q '/to-tickets' "$f" || fail "spec-n-ticket does not run /to-tickets"
  grep -qiE 'cancel.*stop|stop.*cancel' "$f" || fail "spec-n-ticket does not stop on cancel at the spec step"
  grep -q 'auto-handoff' "$f" && fail "spec-n-ticket hands off to implementation"
  true
}

test_to_tickets_writes_tickets_only() {
  grep -q '\*\*Tickets only.\*\*' "$SKILLS/to-tickets/SKILL.md" || fail "to-tickets does not say it writes tickets only"
  grep -q 'Tickets only' "$SKILLS/spec-owner/SKILL.md" || fail "spec-owner does not keep /to-tickets to tickets"
}

test_retro_reads_transcripts_and_turns_repeated_findings_into_checks() {
  local f="$SKILLS/retro/SKILL.md"
  grep -qF '${CLAUDE_CONFIG_DIR:-~/.claude}/projects' "$f" || fail "retro does not name the transcript location"
  grep -q 'clibbi-stats.jsonl' "$f" || fail "retro does not read clibbi-stats.jsonl"
  grep -q '"kind": "findings"' "$f" || fail "retro does not name the findings event"
  grep -qiE 'deterministic check' "$f" || fail "retro does not propose a deterministic check"
  grep -qE 'lint rule.*test.*script' "$f" || fail "retro does not name lint rule, test or script"
  grep -q 'order of severity' "$f" || fail "retro does not order candidates by severity"
}

test_herr_nilsson_takes_messages_through_its_inbox_not_its_input_field() {
  local f="$SKILLS/herr-nilsson/SKILL.md" g="$SKILLS/lille-gubben/SKILL.md"
  [ -x "$SKILLS/herr-nilsson/mail.sh" ] || fail "mail.sh missing or not executable"
  grep -qF '<mail> claim herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not claim its inbox"
  grep -qF 'never claim again and leave `HERDR_PANE_ID` alone' "$f" || fail "herr-nilsson re-claims after a move"
  grep -qF 'never claim again' "$g" || fail "lille-gubben re-claims"
  grep -qF '<mail> wait herr-nilsson-<repo>` as a background Bash' <<<"$(tr '\n' ' ' <"$f" | tr -s ' ')" || fail "herr-nilsson does not wait on its inbox"
  grep -qF '<mail> wait lille-gubben-<repo> 300` as a background Bash' <<<"$(tr '\n' ' ' <"$g" | tr -s ' ')" || fail "lille-gubben does not wait on its inbox"
  grep -qF '<mail> send lille-gubben-<repo> \"from wizard:' "$g" || fail "wizards do not report to lille-gubben's inbox"
  grep -qF '`<mail> send lille-gubben-<repo> '"'"'from <your name or' "$g" || fail "roll call does not have kids mail lille-gubben"
  grep -qF 'herdr agent prompt herr-nilsson-<repo>' "$f" "$g" && fail "something still prompts herr-nilsson through herdr"
  true
}

test_herr_nilsson_is_the_users_pa_and_does_no_work() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '\*\*one repo\*\*' "$f" || fail "herr-nilsson is not scoped to one repo"
  grep -qF "**you are the user's way in**" <<<"$flat" || fail "herr-nilsson is not the user's way in"
  grep -qF 'you never grill, write specs or tickets' <<<"$flat" || fail "herr-nilsson grills or writes specs itself"
  grep -qF '**You do no work yourself**' <<<"$flat" || fail "herr-nilsson does work itself"
  grep -qF '**Every piece of work happens in another session, never in yours**' <<<"$flat" || fail "herr-nilsson does not delegate all work"
  grep -qF 'never reword, summarise or translate the ask' <<<"$flat" || fail "asks are not passed on verbatim"
  grep -qF 'A subagent only for a bounded, read-only fact you need to make a call' <<<"$flat" || fail "herr-nilsson's subagent use is unbounded"
  grep -qF 'Only **executive decisions** go to the user' <<<"$flat" || fail "herr-nilsson hands the user calls it can make"
  grep -qF 'user ↔ you ↔ lille-gubben ↔ implementation sessions ↔ their ticket subagents' <<<"$flat" || fail "no org chart"
  grep -qF 'Only you notify the user.' <<<"$flat" || fail "others may notify the user"
  grep -qF 'herdr agent rename "$HERDR_PANE_ID" herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not rename itself"
  grep -q 'If one is listed on any machine, refuse' "$f" || fail "herr-nilsson does not refuse a second herr-nilsson"
  for s in 'Roll call' 'Merge train' 'Cleanup' 'Drive' 'Ticket tabs'; do
    grep -q "^## .*$s" "$f" && fail "herr-nilsson still runs $s itself"
  done
  true
}

test_herr_nilsson_takes_the_user_through_one_item_at_a_time() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '^## One at a time' "$f" || fail "no One at a time section"
  grep -qF 'Put **only the first item** to the user' <<<"$flat" || fail "herr-nilsson puts several items at once"
  grep -qF 'skip or later' <<<"$flat" || fail "the user cannot skip an item"
  grep -qF '**Nothing pending** (the queue is empty, or lille-gubben mails `idle`) → offer the triage items in one `AskUserQuestion` card' <<<"$flat" || fail "idle does not offer triage"
  grep -qF 'stale ready-for-agent ones' <<<"$flat" || fail "idle triage skips stale ready-for-agent issues"
  grep -qF '**What reaches the user** is what has CEO value' <<<"$flat" || fail "herr-nilsson passes routine on to the user"
  grep -qF 'Only you notify the user, with your pane as the place' <<<"$flat" || fail "pings are not herr-nilsson's alone"
  grep -qF 'from empty to non-empty' <<<"$flat" || fail "herr-nilsson pings per item"
  grep -qF '⚑ <n> waiting on you, now:' "$f" || fail "no waiting line"
}

test_lille_gubben_implements_specs_and_follows_the_org_chart() {
  local g="$SKILLS/lille-gubben/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF 'You **implement specs**' <<<"$flat" || fail "lille-gubben does not implement specs"
  grep -qF 'You do not grill, write specs or tickets' <<<"$flat" || fail "lille-gubben still writes specs"
  grep -qF 'user ↔ herr-nilsson ↔ you ↔ implementation session ↔ its ticket subagents' <<<"$flat" || fail "no org chart"
  grep -qF '**The user talks to you directly**' <<<"$flat" || fail "the user cannot talk to lille-gubben"
  grep -q '^## Mail to herr-nilsson$' "$g" || fail "no mail contract to herr-nilsson"
  grep -qF "herr-nilsson's inbox carries only what needs herr-nilsson or the user" <<<"$flat" || fail "lille-gubben mails herr-nilsson routine events"
  grep -qF 'one batched summary of everything routine that happened for it' <<<"$flat" || fail "finished specs are not summarised once"
  grep -qF '`idle` when nothing waits on the user' <<<"$flat" || fail "idle is not mailed"
  ! grep -qiE 'herr-nilsson (in )?one line|one line to herr-nilsson|user asked me' "$g" || fail "lille-gubben still relays routine one-liners"
  grep -qF '**Otherwise you never address the user**' <<<"$flat" || fail "lille-gubben may address the user"
  grep -qF '**Never notify the user**' <<<"$flat" || fail "lille-gubben may ping the user"
  grep -qF 'Implementation sessions never ask the user' <<<"$flat" || fail "implementation sessions may ask the user"
  grep -qF '**is anyone on it?**' <<<"$flat" || fail "no is-anyone-on-it check"
  grep -qF '**You write no code and run no implementers yourself**' <<<"$flat" || fail "lille-gubben implements"
  grep -qF "'from lille-gubben: decide: <question>;" <<<"$flat" || fail "lille-gubben does not escalate to herr-nilsson"
}

test_lille_gubben_owns_the_ledger_board_and_train() {
  local g="$SKILLS/lille-gubben/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF '~/.claude/herr-nilsson/<owner_repo>.md' "$g" || fail "ledger path wrong"
  grep -qF '**You are its only writer**' <<<"$flat" || fail "lille-gubben is not the ledger's only writer"
  grep -qF '**as its only writer**' <<<"$flat" || fail "lille-gubben is not the board's only writer"
  grep -qF 'lille-gubben writes both; you read them' "$f" || fail "herr-nilsson still writes the ledger or board"
  grep -qF 'merge-train.sh enqueue <N> --notify lille-gubben-<repo>' "$g" || fail "the train does not report to lille-gubben"
  grep -qF -- '--notify herr-nilsson' "$f" "$g" && fail "something still queues PRs reporting to herr-nilsson"
  grep -qF "sed -i -E 's/ (hr-nilson|daddy|herr-nilsson)-<repo>\$/ lille-gubben-<repo>/' <state dir>/targets" "$g" || fail "old PR targets not moved to lille-gubben"
  grep -qF '! flock -n <state dir>/lock true' "$g" || fail "lille-gubben does not check the train's lock"
  grep -qF 'while flock -n <state dir>/lock true' "$g" || fail "lille-gubben does not wait for the tab's train before enqueue"
  grep -qF 'tingfinn runs it as its child, reporting to you' "$g" || fail "train is not tingfinn's child"
  for m in 'user: enqueue #N' 'user: dequeued #N' 'user: merge mode <mode>'; do
    grep -qF "$m" "$g" || fail "lille-gubben does not handle tingfinn's $m"
  done
  for m in '**`all`**' '**`safe-only`**' '**`none`**'; do grep -qF -- "$m" "$g" || fail "mode $m missing"; done
  grep -q 'no migrations, no infra/CI/deploy' <<<"$flat" || fail "safe-only criteria missing"
  grep -q 'counts as merging to main' <<<"$flat" || fail "auto-merge not counted as merging"
  grep -q 're-reported ready goes through the mode again' <<<"$flat" || fail "re-ready PR skips the mode"
  grep -qF 'which merge mode holds' "$f" || fail "merge mode not asked at start"
}

test_lille_gubben_hands_each_ready_spec_to_an_implementation_session() {
  local g="$SKILLS/lille-gubben/SKILL.md" o="$SKILLS/spec-owner/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF -- '--label "spec #<n> <slug>"' "$g" || fail "implementation session has no tab of its own"
  grep -qF 'herdr agent start spec<n>-owner --kind claude --pane "$pane" -- "/implement-spec <n> subagents — started by lille-gubben-<repo>' "$g" || fail "implementation session not started in subagents mode by lille-gubben"
  grep -qF "never ask the user\"" "$g" || fail "kickoff does not forbid asking the user"
  grep -qF 'As many implementation sessions as Capacity allows' <<<"$flat" || fail "implementation sessions are not bounded by capacity"
  grep -qF 'Its ticket subagents are its own business: not on the board' <<<"$flat" || fail "ticket subagents on the board"
  grep -qF '`Agent` tool with `isolation' "$g" && fail "lille-gubben still runs implementer subagents"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '### Started by lille-gubben: report and escalate to lille-gubben only' "$o" || fail "spec-owner lacks the lille-gubben mode"
  grep -qF '**Mode is `subagents`**, without the ask card' <<<"$of" || fail "spec-owner still asks the mode"
  grep -qF '**Never address the user**' <<<"$of" || fail "implementation session may ask the user"
  grep -qF 'Never message herr-nilsson' <<<"$of" || fail "implementation session skips a level"
  grep -qF '**Escalate one level up**' <<<"$of" || fail "ticket questions do not go up one level"
}

test_herr_nilsson_starts_one_spec_session_per_topic() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '^## Spec sessions' "$f" || fail "no Spec sessions section"
  grep -qF -- '--label "grill <slug>"' "$f" || fail "spec session has no tab of its own"
  grep -qF 'herdr agent start grill-<slug> --kind claude --pane "$pane" -- "/pb:grill-with-docs <the user'"'"'s topic, verbatim>' "$f" || fail "spec session not started on grill-with-docs with the topic verbatim"
  grep -qF "spec #<n> ready <url>" "$f" || fail "spec session does not report the ready spec"
  grep -qF 'ask the user directly, this is their session' "$f" || fail "spec session is not the user's"
  grep -qF '**One topic, one spec session**' <<<"$flat" || fail "spec sessions get reused"
  grep -qF 'forward it to lille-gubben' <<<"$flat" || fail "ready specs are not forwarded to lille-gubben"
  grep -qF 'close grill <slug>?' "$f" || fail "spec session tabs are not closed"
  grep -qF '"role": "spec"' "$REPO/plugins/tingfinn/README.md" || fail "spec sessions are not on the board"
}

test_lille_gubben_keeps_nothing_dangling_and_takes_over() {
  local g="$SKILLS/lille-gubben/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF '<dash> snapshot --nilsson' "$g" || fail "lille-gubben does not read the board snapshot"
  grep -qF 'at the start of every Drive pass' <<<"$flat" || fail "Drive does not start from the snapshot"
  grep -qF '**Nothing dangles**' <<<"$flat" || fail "no dangling check"
  grep -qF "tingfinn's dangling flag is the check" <<<"$flat" || fail "dangling check does not use tingfinn"
  grep -qF '**Takeover.**' "$g" || fail "lille-gubben does not take over a run"
  grep -qF '**Takeover.**' "$f" || fail "herr-nilsson does not check for a run to take over"
  grep -qF 'The ledger on disk is the memory' "$g" || fail "lille-gubben forgets the ledger after compaction"
  grep -qF 'The ledger on disk is the memory' "$f" || fail "herr-nilsson forgets the ledger after compaction"
}

test_lille_gubben_cleans_up_and_gives_waits_a_place() {
  local g="$SKILLS/lille-gubben/SKILL.md"
  grep -q '^## Cleanup$' "$g" || fail "no Cleanup step"
  grep -qF 'no agent session, no worktree, no tab' "$g" || fail "Cleanup does not cover sessions, worktrees and tabs"
  grep -qF 'report `cleaned #N` and' "$g" || fail "roll call does not ask kids to clean up"
  grep -qF '`git -C <worktree> status --porcelain` prints nothing' "$g" || fail "worktrees removed without checking for uncommitted work"
  grep -qF 'Never herr-nilsson'"'"'s' "$g" || fail "Cleanup may close herr-nilsson's tab"
  grep -qF 'Sessions in other repos are not kids' "$g" || fail "lille-gubben adopts sessions in other repos"
  grep -q '\*\*misplaced\*\*' "$g" || fail "misplaced agents not reported"
  grep -q 'with the `wizard` skill' "$g" || fail "manual tasks get no wizard"
  grep -qF 'if <wizard>; then r=done; else r=stopped; fi' "$g" || fail "wizard tab does not report done or stopped once"
  grep -qF -- '--cwd <worker'"'"'s worktree> --label "you: <task>"' "$g" || fail "wizard tab does not run in the worker's worktree"
  grep -qF '`waiting`: in priority order, top first' "$REPO/plugins/tingfinn/README.md" || fail "board waits are not in queue order"
}

test_herr_nilsson_refuses_an_old_name_and_moves_its_files() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -qF 'or `hr-nilson-<repo>` or `daddy-<repo>` (this skill'"'"'s old' "$f" || fail "herr-nilsson does not refuse a live hr-nilson or daddy"
  grep -qF '`<owner_repo>.nilson.json` (becomes `<owner_repo>.nilsson.json`)' "$f" || fail "old dashboard JSON not moved"
  grep -qF '`~/.claude/hr-nilson/`' "$f" || fail "old ledger dir not moved"
}

test_herr_nilsson_keeps_one_workspace_per_repo_per_device() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q 'One herdr workspace per device per repo, labelled `<repo>`' "$f" || fail "no workspace rule"
  grep -q "a second one for the repo on a device" "$f" || fail "herr-nilsson may create a second workspace"
}

test_herr_nilsson_holds_tab_one_with_lille_gubben_and_tingfinn_beside_it() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF 'sits in the **first tab**, labelled `herr-nilsson-<repo>` whatever herr-nilsson' <<<"$flat" || fail "herr-nilsson does not hold tab one"
  grep -qF "herdr tab rename <herr-nilsson's tab> herr-nilsson-<repo>" "$f" || fail "herr-nilsson does not label its tab"
  grep -q 'Every other pane has a tab of its own' "$f" || fail "kids may share a tab"
  grep -qF 'The tab holds three panes and nothing else: herr-nilsson on the left' <<<"$flat" || fail "herr-nilsson's tab is not three panes"
  grep -qF '**lille-gubben** (head of operations, Lille-gubben) above **tingfinn** (the board)' <<<"$flat" || fail "lille-gubben is not above tingfinn"
  grep -qF 'lg=$(herdr pane split "$HERDR_PANE_ID" --direction right --ratio 0.5' "$f" || fail "lille-gubben is not split off herr-nilsson half and half"
  grep -qF 'herdr pane rename "$lg" lille-gubben' "$f" || fail "lille-gubben's pane is not labelled"
  grep -qF 'ov=$(herdr pane split "$lg" --direction down --ratio 0.5' "$f" || fail "tingfinn is not split under lille-gubben"
  grep -qF 'herdr pane rename "$ov" tingfinn' "$f" || fail "the board pane is not labelled tingfinn"
  grep -qF 'herdr agent start lille-gubben-<repo> --kind claude --pane "$lg"' <<<"$flat" || fail "lille-gubben is not started in its pane"
  grep -qF 'herdr agent prompt lille-gubben-<repo> "/pb:lille-gubben <repo>"' <<<"$flat" || fail "lille-gubben is not started on its skill"
  grep -qF 'A pane labelled `dashboard`, or one running the old `nilsson-dash` (the old layout), counts as tingfinn missing' <<<"$flat" || fail "the old dashboard pane is not replaced"
  grep -qF 'Leave lille-gubben and tingfinn' <<<"$flat" || fail "Finish closes lille-gubben or tingfinn"
  grep -qF 'Cleanup never closes it' <<<"$flat" || fail "Cleanup may close lille-gubben"
  grep -qF '<dash> --nilsson ~/.claude/herr-nilsson/<owner_repo>.nilsson.json --train <skill dir>/../merge-train/merge-train.sh --capacity <skill dir>/../lille-gubben/capacity.sh' "$f" || fail "tingfinn does not run the train on the board JSON"
  grep -qF '/tingfinn/plugin/build.sh' "$f" || fail "herr-nilsson does not build tingfinn through its cache link"
  grep -qF '/plugin install tingfinn@clibbi' "$f" || fail "no hint when tingfinn is not installed"
  local readme="$REPO/plugins/tingfinn/README.md"
  grep -qF '## The nilsson JSON' "$readme" || fail "tingfinn README lacks the schema"
  for k in '"merge_mode"' '"waiting"' '"kids"' '"plan"' '"owners"' '"role": "implementation"'; do
    grep -qF "$k" "$readme" || fail "board JSON schema lacks $k"
  done
  [ ! -e "$SKILLS/herr-nilsson/overview.sh" ] || fail "overview.sh is retired"
}

test_tingfinn_keys_send_the_user_to_herr_nilsson_and_commands_to_lille_gubben() {
  local f="$SKILLS/herr-nilsson/SKILL.md" readme="$REPO/plugins/tingfinn/README.md"
  grep -qF '| `M` | Message herr-nilsson about the selected row' "$readme" || fail "M does not go to herr-nilsson"
  grep -qF '| `N` |' "$readme" && fail "tingfinn README still lists N"
  grep -qF '| `e` | Enqueue the PR on the merge train: sends `user: enqueue #N` to lille-gubben |' "$readme" || fail "e does not go to lille-gubben"
  grep -qF -- '--remind <duration>' "$readme" || fail "README lacks --remind"
  grep -qF 'tingfinn snapshot' "$readme" || fail "README lacks snapshot"
  grep -qF 'user about <what> (<row>)' "$f" || fail "herr-nilsson does not handle M"
  grep -qF 'user answers ▶ <tab>: <what>' "$f" || fail "herr-nilsson does not handle a"
}

test_no_pi_tool_names_or_paths_remain() {
  local hits
  hits=$(grep -rnE 'ask_user_question|verify_gate|~/\.agents/|\.agents/skills|\(Pi\)' "$SKILLS" || true)
  expect_empty "$hits"
}

MATT_SKILLS="ask-matt codebase-design code-review diagnosing-bugs domain-modeling grill-with-docs implement
  implement-spec improve-codebase-architecture pr prototype research retro setup-matt-pocock-skills tdd to-spec
  to-tickets triage wayfinder wizard chief-of-staff claude-handoff loop-me perfect-docs setup-ts-deep-modules
  software-factory writing-beats writing-fragments writing-shape git-guardrails-claude-code migrate-to-shoehorn
  scaffold-exercises setup-pre-commit grilling grill-me handoff teach to-questionnaire wait-what writing-for-agents"

test_forked_matt_pocock_skills_ship_flat_in_the_skills_plugin() {
  local s n=0
  for s in $MATT_SKILLS; do
    n=$((n + 1))
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
  expect_eq "$n" 40
  [ -f "$SKILLS/wizard/template.sh" ] || fail "wizard lost its template"
  expect_empty "$(find "$SKILLS" -name openai.yaml -o -name README.md)"
}

test_forked_skills_ship_upstream_license_and_attribution() {
  local d="$REPO/plugins/pb"
  grep -q 'Copyright (c) 2026 Matt Pocock' "$d/LICENSE-matt-pocock-skills" || fail "upstream license missing"
  grep -q 'github.com/mattpocock/skills' "$d/THIRD-PARTY.md" || fail "THIRD-PARTY lacks the upstream repo"
  grep -q 'fe3b143d813e0d9f0b22531e4e4c5f239745d643' "$d/THIRD-PARTY.md" || fail "THIRD-PARTY lacks the forked commit"
  [ ! -e "$REPO/plugins/matt-skills" ] || fail "matt-skills plugin still exists"
  [ ! -e "$REPO/ci/check-matt-skills.sh" ] || fail "pin check still exists"
}

test_matt_skills_plugin_is_named_only_in_history() {
  expect_empty "$(git -C "$REPO" grep -l matt-skills -- . ':!*CHANGELOG.md' ':!plugins/pb/THIRD-PARTY.md' ':!tests/skills.test.sh' ':!tests/sitrep-setup.test.sh')"
}

test_code_review_skill_hands_the_review_to_the_done_gate() {
  local f="$SKILLS/code-review/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "code-review does not end with CODE REVIEW"
  if grep -qiE 'sub-?agent|parallel|Agent tool' "$f"; then fail "code-review still launches its own reviewers"; fi
  expect_empty "$(ls "$SKILLS/code-review" | grep -vx SKILL.md)"
}

test_review_branch_command_does_not_exist() {
  expect_empty "$(git -C "$REPO" ls-files | grep -i 'review-branch')"
}

test_spec_flow_launches_no_reviewer_per_ticket() {
  local s hits
  for s in spec-owner spec-branch implement implement-spec; do
    hits=$(grep -nE 'combined-reviewer|standards-reviewer|spec-reviewer|reviewer (sub)?agents?|combined review' "$SKILLS/$s/SKILL.md" || true)
    expect_empty "$hits"
  done
  if grep -q '"code-review"' "$SKILLS/implement/SKILL.md"; then fail "implement still runs code-review per ticket"; fi
  grep -q '`TASK DONE`' "$SKILLS/spec-owner/SKILL.md" || fail "spec-owner implementers do not end with TASK DONE"
}

test_spec_branch_names_code_review_as_the_single_review() {
  local f="$SKILLS/spec-branch/SKILL.md"
  grep -q '`CODE REVIEW`' "$f" || fail "spec-branch does not end the spec with CODE REVIEW"
  grep -qiE "single (code )?review|one (code )?review" "$f" || fail "spec-branch does not call CODE REVIEW the spec's single review"
  grep -q '`CODE REVIEW`' "$SKILLS/implement-spec/SKILL.md" || fail "implement-spec does not end the spec with CODE REVIEW"
}

test_issues_split_by_readiness_and_specs_start_only_on_the_users_yes() {
  local f="$SKILLS/herr-nilsson/SKILL.md" g="$SKILLS/lille-gubben/SKILL.md"
  local ff gf; ff=$(tr '\n' ' ' <"$f" | tr -s ' '); gf=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF 'docs/agents/triage-labels.md' "$f" || fail "herr-nilsson guesses the label names"
  grep -qF 'docs/agents/triage-labels.md' "$g" || fail "lille-gubben guesses the label names"
  grep -qF '**ready-for-agent issues are yours**' <<<"$gf" || fail "lille-gubben does not own ready-for-agent issues"
  grep -qF "**ready-for-agent issues are lille-gubben's**" <<<"$ff" || fail "herr-nilsson takes ready-for-agent issues"
  grep -qF '**Every other open issue is yours**' <<<"$ff" || fail "herr-nilsson does not own the other issues"
  grep -qF 'everything the user wants done becomes ready-for-agent' <<<"$ff" || fail "herr-nilsson has no readiness goal"
  grep -qF 'you never start unasked' <<<"$gf" || fail "lille-gubben may start a spec unasked"
  grep -qF '`from lille-gubben: decide: start spec #<n>?' <<<"$gf" || fail "lille-gubben does not ask to start a spec"
  grep -qF 'you may pick up without asking' <<<"$gf" || fail "standalone tickets need a yes"
  grep -qF 'put that to the user in your queue' <<<"$ff" || fail "herr-nilsson does not put start-spec to the user"
}

test_capacity_replaces_fixed_caps() {
  local g="$SKILLS/lille-gubben/SKILL.md" o="$SKILLS/spec-owner/SKILL.md"
  local gf of; gf=$(tr '\n' ' ' <"$g" | tr -s ' '); of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  [ -x "$SKILLS/lille-gubben/capacity.sh" ] || fail "capacity.sh missing or not executable"
  grep -qiE 'at most (2|two|\*\*2\*\*|\*\*3\*\*)|~3 ' "$g" "$o" "$SKILLS/implement-spec/SKILL.md" && fail "a fixed concurrency cap is left"
  grep -q '^## Capacity' "$g" || fail "lille-gubben has no Capacity section"
  grep -qF 'No fixed number of sessions: the machine decides' <<<"$gf" || fail "lille-gubben keeps a fixed cap"
  grep -qF "On \`hold\`, put the rest on the board's plan with the reason" <<<"$gf" || fail "held work is not queued with a reason"
  grep -qF 'lille-gubben/capacity.sh' <<<"$of" || fail "implementation sessions do not check capacity"
  grep -qF 'Start the frontier as wide as capacity allows' <<<"$of" || fail "the frontier is not started as wide as capacity allows"
}

test_lille_gubben_keeps_nothing_stuck_stale_or_idle() {
  local g="$SKILLS/lille-gubben/SKILL.md"
  local gf; gf=$(tr '\n' ' ' <"$g" | tr -s ' ')
  grep -qF '<mail> wait lille-gubben-<repo> 300` as a background Bash' <<<"$gf" || fail "lille-gubben has no periodic wake"
  grep -qF 'Nothing stays **stuck, stale or idle**' <<<"$gf" || fail "Drive does not look for stuck, stale or idle work"
  grep -qF '**Idle** implementation session with an unfinished frontier' <<<"$gf" || fail "idle sessions are not nudged"
  grep -qF '**Dead** or **missing**' <<<"$gf" || fail "dead sessions are not restarted"
  grep -qF '**Blocked** on something the org can answer' <<<"$gf" || fail "blocked sessions are not unblocked"
  grep -qF '**Ready, approved work not started** while Capacity says `go`' <<<"$gf" || fail "ready work idles"
}

test_implement_is_internal_to_implement_spec() {
  local i="$SKILLS/implement/SKILL.md" o="$SKILLS/spec-owner/SKILL.md" g="$SKILLS/lille-gubben/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -q '^description: .*Internal to /implement-spec: only an implementation session starts it' "$i" || fail "implement's description does not say it is internal"
  grep -qF 'use `/implement-spec` (a lone ticket is a one-ticket spec)' <<<"$(tr '\n' ' ' <"$i" | tr -s ' ')" || fail "implement does not point to implement-spec"
  grep -qF '**Only an implementation session starts `/implement`**' <<<"$of" || fail "spec-owner lets others start /implement"
  grep -q '^### A lone ticket' "$o" || fail "implement-spec has no lone-ticket rule"
  grep -qF 'treats it as a **one-ticket spec**' <<<"$of" || fail "a lone ticket is not a one-ticket spec"
  grep -qE '"/implement [<0-9]' "$g" "$f" && fail "lille-gubben or herr-nilsson starts /implement"
  grep -qF 'You never run `/implement`' <<<"$(tr '\n' ' ' <"$g" | tr -s ' ')" || fail "lille-gubben may run /implement"
  grep -qF '/pb:grill-with-docs' "$f" || fail "spec sessions do not start on grill-with-docs"
  grep -q 'grill-me' "$f" "$g" && fail "a grill-me fallback is left"
  true
}

test_spec_prs_wait_for_the_users_verification_when_manual_or_needs_human() {
  local g="$SKILLS/lille-gubben/SKILL.md" o="$SKILLS/spec-owner/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md"
  local gf of; gf=$(tr '\n' ' ' <"$g" | tr -s ' '); of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -q '^## Verification' "$g" || fail "lille-gubben has no Verification step"
  grep -qF 'carries `needs-human`' <<<"$gf" || fail "needs-human does not force verification"
  grep -qF 'in any merge mode, or when the merge mode is manual' <<<"$gf" || fail "manual mode does not verify"
  grep -qF 'follow the `spin-up-local` skill' <<<"$gf" || fail "no local env for verification"
  grep -qF -- '--label "verify #<n> <slug>"' "$g" || fail "no verify tab"
  grep -qF 'ENV_FILE=~/.claude/herr-nilsson/<owner_repo>.wizards/verify-<n>.result bash ~/.claude/herr-nilsson/<owner_repo>.wizards/verify-<n>.sh' "$g" || fail "wizard result not captured"
  grep -qF 'from wizard verify-<n>: exit' "$g" || fail "wizard does not report to lille-gubben"
  grep -qF -- '--remove-label needs-human' <<<"$gf" || fail "approval does not remove needs-human"
  grep -qF 'follow `stop-local`' <<<"$gf" || fail "the local env is not stopped"
  grep -qF '`VERDICT='"'"'reject'"'"'`: send `REASON` to the implementation session' <<<"$gf" || fail "rejects do not go back as fix work"
  grep -qF '**Verification wizard**' <<<"$of" || fail "implementation sessions write no verify wizard"
  grep -qF 'write_env VERDICT approve|reject' <<<"$of" || fail "the wizard records no verdict"
  grep -qF 'visual checks first' <<<"$of" || fail "visual checks are not first"
  grep -qF 'ready to verify in tab `verify #<n>' <<<"$(tr '\n' ' ' <"$f" | tr -s ' ')" || fail "herr-nilsson does not queue verification"
  grep -qF -- '--add-label needs-human' "$SKILLS/spec-n-ticket/SKILL.md" || fail "spec sessions never apply needs-human"
  grep -qF '| `needs-human` |' "$SKILLS/setup-matt-pocock-skills/triage-labels.md" || fail "needs-human missing from the label mapping"
}
