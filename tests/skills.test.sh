# pb: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/pb/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner shippediduda catch spec-n-ticket context7-mcp retro merge-train herr-nilsson; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in shippediduda catch retro herr-nilsson grill-me grill-with-docs; do
    grep -qx 'disable-model-invocation: true' "$SKILLS/$s/SKILL.md" || fail "$s is model-invocable"
  done
}

# A skill's text on one line, so a wrapped sentence still matches.
flat_skill() { tr '\n' ' ' <"$SKILLS/$1/SKILL.md" | tr -s ' '; }

test_the_model_can_run_the_spec_skills_only_on_request_or_after_a_grilling() {
  local s d
  for s in spec-n-ticket to-spec to-tickets; do
    grep -q '^disable-model-invocation' "$SKILLS/$s/SKILL.md" && fail "$s is not model-invocable"
    d=$(sed -n 's/^description: //p' "$SKILLS/$s/SKILL.md")
    expect_contains "$d" 'explicitly asks'
    expect_contains "$d" 'grilling'
    expect_contains "$d" 'never on your own'
  done
  expect_empty "$(grep -rnE 'user to type `/(to-spec|to-tickets|spec-n-ticket)|It is user-only' "$SKILLS" || true)"
}

test_spec_n_ticket_publishes_behind_one_closing_card() {
  local flat; flat=$(flat_skill spec-n-ticket)
  expect_contains "$flat" 'Draft the ticket breakdown'
  expect_contains "$flat" 'one `AskUserQuestion` call'
  expect_contains "$flat" 'the user may see only the dialog'
  for s in 'the decisions' 'blockers' '**Publish**' '**Change something**' '**Publish nothing**' \
    'a human must verify' 'corrected card' 'no spec and no tickets' '`needs-human`'; do
    expect_contains "$flat" "$s"
  done
}

test_to_spec_and_to_tickets_ask_only_when_typed_on_their_own() {
  local spec tickets; spec=$(flat_skill to-spec); tickets=$(flat_skill to-tickets)
  expect_contains "$spec" 'Check with the user that these seams match their expectations.'
  expect_contains "$spec" 'Run from `spec-n-ticket`: skip this check'
  expect_contains "$tickets" 'Iterate until the user approves the breakdown.'
  expect_contains "$tickets" 'Run from `spec-n-ticket`: skip this quiz'
}

test_grill_skills_end_in_the_spec_or_a_question_card() {
  local s flat
  for s in grill-me grill-with-docs; do
    flat=$(flat_skill "$s")
    expect_contains "$flat" 'run `spec-n-ticket` with the `Skill` tool'
    expect_contains "$flat" 'do not ask for that confirmation separately'
    expect_contains "$flat" 'what comes next'
  done
  expect_empty "$(grep -l 'spec-n-ticket' "$SKILLS"/{grilling,triage,wayfinder}/SKILL.md || true)"
  expect_empty "$(grep -nE '"grill-(me|with-docs)"' "$SKILLS"/{triage,wayfinder}/SKILL.md || true)"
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
  if grep -qiE 'pibbi|verify_gate' "$f"; then fail "shippediduda refers back to Pibbi"; fi
}

test_shippediduda_cleanup_mode_alone_removes_a_merged_pr_worktree() {
  local f="$SKILLS/shippediduda/SKILL.md" c="$SKILLS/shippediduda/CLEANUP.md" flat
  grep -qF '[green|auto|draft|cleanup] [#PR]' "$f" || fail "shippediduda does not take cleanup [#PR]"
  grep -qF '](CLEANUP.md)' "$f" || fail "shippediduda does not link CLEANUP.md"
  if grep -qF 'wt remove' "$f"; then fail "shippediduda removes the worktree outside cleanup"; fi
  flat=$(tr '\n' ' ' <"$c" | tr -s ' ')
  grep -qF "current branch's PR" <<<"$flat" || fail "cleanup does not default to the current branch's PR"
  grep -qF 'wt remove' <<<"$flat" || fail "cleanup does not remove the worktree with wt"
  grep -qF 'only the dev servers and watchers this session started' <<<"$flat" || fail "cleanup stops others' processes"
  grep -qF 'remove nothing and give the reason' <<<"$flat" || fail "cleanup does not stop with a reason"
  for s in 'not `MERGED`' 'Uncommitted' 'Unmerged' 'Not its own'; do
    grep -qF "$s" <<<"$flat" || fail "cleanup does not keep on: $s"
  done
}

test_shippediduda_failures_are_linked_from_where_they_occur() {
  local f="$SKILLS/shippediduda/SKILL.md" d="$SKILLS/shippediduda/FAILURES.md" a flat
  for a in checks conflicts ci merge-gate merge; do
    grep -qF "](FAILURES.md#$a)" "$f" || fail "shippediduda does not link FAILURES.md#$a"
    sed -n 's/^## //p' "$d" | tr 'A-Z ' 'a-z-' | grep -qx "$a" || fail "FAILURES.md has no $a section"
  done
  flat=$(tr '\n' ' ' <"$d" | tr -s ' ')
  for a in 'never skip, disable or loosen' 'ask before widening the PR' 'rather than aborting' '--log-failed' \
    '`BEHIND` or `DIRTY`' 'base branch policy prohibits' 'squash not allowed' 'match-head-commit'; do
    grep -qF -- "$a" <<<"$flat" || fail "FAILURES.md lost: $a"
  done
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

test_herr_nilsson_refuses_an_old_name_and_moves_its_files() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -qF 'or `hr-nilson-<repo>` or `daddy-<repo>` (this skill'"'"'s old' "$f" || fail "herr-nilsson does not refuse a live hr-nilson or daddy"
  grep -qF '`<owner_repo>.nilson.json` (becomes `<owner_repo>.nilsson.json`)' "$f" || fail "old dashboard JSON not moved"
  grep -qF '`~/.claude/hr-nilson/`' "$f" || fail "old ledger dir not moved"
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
  expect_empty "$(find "$SKILLS" -name openai.yaml -o -name README.md)"
}

test_nothing_refers_to_the_wizard_template_script() {
  [ ! -e "$SKILLS/wizard/template.sh" ] || fail "the template script is still there"
  # hitl-loop.template.sh is diagnosing-bugs' own.
  expect_empty "$(git -C "$REPO" grep -nE '(^|[^.[:alnum:]_-])template\.sh|wizard/template' -- . ':!tests/skills.test.sh')"
}

test_the_wizard_skill_starts_resumes_and_lists_and_covers_no_herdr() {
  local f="$SKILLS/wizard/SKILL.md" ff cmd
  ff=$(tr '\n' ' ' <"$f" | tr -s ' ')
  for cmd in 'wizard.sh start <brief.md> <plan.json> <inbox>' 'wizard.sh resume <slug>' 'wizard.sh list'; do
    grep -qF "$cmd" "$f" || fail "no '$cmd'"
  done
  grep -qF 'One action per numbered line' <<<"$ff" || fail "no one-action rule"
  grep -qF 'Preflight first' <<<"$ff" || fail "no preflight rule"
  grep -qF 'Each YubiKey touch is its own step' <<<"$ff" || fail "no YubiKey rule"
  grep -qF '**Outside herdr** (`HERDR_ENV` is not `1`) start nothing' <<<"$ff" || fail "no case for no herdr"
  grep -qF 'the wizard needs herdr' <<<"$ff" || fail "the user is not told that the wizard needs herdr"
  grep -qF 'numbered list, one action each' <<<"$ff" || fail "no numbered list"
}

test_user_steps_are_a_wizard_the_owner_writes_itself() {
  local o="$SKILLS/spec-owner/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md" of
  of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '**User steps.**' <<<"$of" || fail "no user steps"
  grep -qF 'waiting: <k> steps in tab wizard:<slug>' "$o" || fail "herr-nilsson is not told the wizard's tab"
  grep -qE 'model: haiku|from wizard|ENV_FILE' "$o" && fail "spec-owner still runs wizard scripts"
  grep -qF 'steps in a wizard tab' "$f" || fail "herr-nilsson still expects wizard panes"
  grep -qF '`done:`, `aborted:` or `stopped:`' "$f" || fail "herr-nilsson does not know the wizard's mails"
  grep -qE "wizard pane|A wizard's exit" "$f" && fail "herr-nilsson keeps the old wizard wording"
  true
}

# A wizard session is its starter's: told to report to herr-nilsson, it would claim its inbox and lose the mail hold.
test_the_roll_call_leaves_a_wizard_session_alone() {
  local l; l=$(grep -F '→ nothing to do' "$SKILLS/herr-nilsson/SKILL.md")
  grep -qF '`wizard-<slug>`' <<<"$l" || fail "the roll call prompts a wizard session: $l"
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

test_herr_nilsson_takes_messages_through_its_inbox_not_its_input_field() {
  local f="$SKILLS/herr-nilsson/SKILL.md" o="$SKILLS/spec-owner/SKILL.md"
  [ -x "$SKILLS/herr-nilsson/mail.sh" ] || fail "mail.sh missing or not executable"
  grep -qF '<mail> claim herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not claim its inbox"
  grep -qF 'never claim again and leave `HERDR_PANE_ID` alone' "$f" || fail "herr-nilsson re-claims after a move"
  grep -qF '<mail> wait herr-nilsson-<repo>` as a background Bash' <<<"$(tr '\n' ' ' <"$f" | tr -s ' ')" || fail "herr-nilsson does not wait on its inbox"
  grep -qF '`<mail> claim <your name>`' "$o" || fail "implementation sessions do not claim an inbox"
  grep -qF "\`<mail> send herr-nilsson-<repo> 'from <your name>: …'\`" "$o" || fail "implementation sessions do not mail herr-nilsson"
  grep -qF 'herdr agent prompt herr-nilsson-<repo>' "$f" "$o" && fail "something still prompts herr-nilsson through herdr"
  true
}

test_herr_nilsson_is_the_users_pa_and_does_no_work() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '\*\*one repo\*\*' "$f" || fail "herr-nilsson is not scoped to one repo"
  grep -qF '**their way into the system**' <<<"$flat" || fail "herr-nilsson is not the user's way in"
  grep -qF 'You never grill, write a spec or a ticket yourself' <<<"$flat" || fail "herr-nilsson grills or writes specs itself"
  grep -qF '**You do no work yourself**' <<<"$flat" || fail "herr-nilsson does work itself"
  grep -qF 'never reword, summarise or translate the ask' <<<"$flat" || fail "asks are not passed on verbatim"
  grep -qF 'through one read-only background subagent of your own' <<<"$flat" || fail "herr-nilsson's subagent use is unbounded"
  grep -qF 'makes only **executive decisions**' <<<"$flat" || fail "herr-nilsson hands the user calls it can make"
  grep -qF 'The only message paths: user ↔ you ↔ sessions' <<<"$flat" || fail "no org chart"
  grep -qF '**Sessions never ask the user or send them a notification themselves**' <<<"$flat" || fail "sessions may notify the user"
  grep -qF 'herdr agent rename "$HERDR_PANE_ID" herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not rename itself"
  grep -qF 'in a pane other than yours' "$f" || fail "herr-nilsson does not refuse a second herr-nilsson"
  for s in 'Merge train' 'Cleanup' 'Drive' 'Ticket tabs' 'Capacity'; do
    grep -q "^## .*$s" "$f" && fail "herr-nilsson still runs $s itself"
  done
  true
}

test_herr_nilsson_takes_the_user_through_one_item_at_a_time() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '^## One at a time' "$f" || fail "no One at a time section"
  grep -qF '**Present only the top item**' <<<"$flat" || fail "herr-nilsson puts several items at once"
  grep -qF 'skip or later' <<<"$flat" || fail "the user cannot skip an item"
  grep -qF '**Nothing waits** (the queue is empty) → offer the user triage in one `AskUserQuestion` call' <<<"$flat" || fail "idle does not offer triage"
  grep -qF 'stale ready-for-agent ones' <<<"$flat" || fail "idle triage skips stale ready-for-agent issues"
  grep -qF '**You tell the user only what has CEO value**' <<<"$flat" || fail "herr-nilsson passes routine on to the user"
  grep -qF 'you send none for the queue' <<<"$flat" || fail "herr-nilsson pings about its queue"
  grep -qF '<skill dir>/../../bin/attention' "$f" || fail "herr-nilsson cannot tell who waits"
  expect_eq "$(grep -c 'herdr notification show' "$f")" 1
  grep -F 'herdr notification show' "$f" | grep -qF '**`incident:`**' || fail "the one ping is not the incident's"
  grep -qF '⚑ <count> waiting on you, now:' "$f" || fail "no waiting line"
}

test_code_runs_operations_and_sessions_report_to_herr_nilsson() {
  local f="$SKILLS/herr-nilsson/SKILL.md" o="$SKILLS/spec-owner/SKILL.md"
  local flat of; flat=$(tr '\n' ' ' <"$f" | tr -s ' '); of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF 'Operations run in **code** beside you, no model in them' <<<"$flat" || fail "operations are not code"
  grep -qF 'you never start an implementation session or claim a slot yourself' <<<"$flat" || fail "herr-nilsson starts sessions itself"
  grep -qF 'Routine events (merges, starts, restarts, cleanups) stay with the code' <<<"$flat" || fail "routine events reach herr-nilsson"
  grep -q '^### Started for herr-nilsson: report and escalate to herr-nilsson only' "$o" || fail "spec-owner lacks the herr-nilsson mode"
  grep -qF '**Mode is `subagents`**, without the ask card' <<<"$of" || fail "spec-owner still asks the mode"
  grep -qF '**Never address the user**' <<<"$of" || fail "implementation session may ask the user"
  grep -qF '**Keep the kickoff line.**' <<<"$of" || fail "the report target may be lost in compaction"
  grep -qF '**Your PR to the end.**' <<<"$of" || fail "implementation sessions do not own their PR"
  grep -qF "herdr tab close <your tab>" "$o" || fail "implementation sessions do not close their tab"
  grep -qF 'Never `/ship`, `/steward` or `gh pr update-branch`' <<<"$of" || fail "implementation sessions may merge around the train"
  local d="$SKILLS/herr-nilsson/dispatch.sh"
  [ -x "$d" ] || fail "dispatch.sh missing or not executable"
  grep -qF -- '--kind claude' "$d" || fail "the dispatcher does not start Claude sessions"
  grep -qF 'started by the dispatcher for $notify' "$d" || fail "the kickoff does not name its report target"
  grep -qF 'never ask the user' "$d" || fail "kickoff does not forbid asking the user"
}

test_herr_nilsson_owns_the_ledger_and_decisions_and_reads_the_board() {
  local f="$SKILLS/herr-nilsson/SKILL.md" m="$SKILLS/merge-train/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF '**The ledger** `<owner_repo>.md`, yours alone and slim' <<<"$flat" || fail "ledger is not herr-nilsson's"
  grep -qF '**You are its only writer**' <<<"$flat" || fail "herr-nilsson is not the decisions file's only writer"
  grep -qF 'The dispatcher alone writes it; you read it' <<<"$flat" || fail "sessions file has another writer"
  grep -qF '<dash> snapshot --decisions ~/.claude/herr-nilsson/<owner_repo>.decisions.json --sessions ~/.claude/herr-nilsson/<owner_repo>.sessions.json' "$f" || fail "herr-nilsson does not read the board snapshot"
  grep -qF 'The ledger on disk is the memory' "$SKILLS/herr-nilsson/mail.sh" || true
  grep -qF '**Compaction.**' "$f" || fail "herr-nilsson forgets the ledger after compaction"
  grep -qF 'which merge mode holds' "$f" && fail "old merge mode question left"
  grep -qF '**Merge mode and end goal.**' "$f" || fail "merge mode not asked at start"
  for m2 in '`all`' '`safe-only`' '`none`'; do grep -qF -- "$m2" "$f" || fail "mode $m2 missing"; done
  grep -q '^### The ready gate' "$m" || fail "merge-train has no ready gate"
  [ -x "$SKILLS/merge-train/ready-gate.sh" ] || fail "ready-gate.sh missing or not executable"
  [ -x "$SKILLS/merge-train/ci-green.sh" ] || fail "ci-green.sh missing or not executable"
}

test_herr_nilsson_starts_one_spec_session_per_topic() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -q '^## Spec sessions' "$f" || fail "no Spec sessions section"
  grep -qF -- '--label "grill <slug>"' "$f" || fail "spec session has no tab of its own"
  grep -qF 'herdr agent start grill-<slug> --kind claude --pane "$pane" -- "/pb:grill-with-docs <the user'"'"'s topic, verbatim>' "$f" || fail "spec session not started on grill-with-docs with the topic verbatim"
  grep -qF 'herdr agent rename "$pane" grill-<slug>' "$f" || fail "spec session not renamed after start"
  grep -qF "spec <ref> ready <url>" "$f" || fail "spec session does not report the ready spec"
  grep -qE 'once grilled|/pb:spec-n-ticket' "$f" && fail "the kickoff still tells the grilling how to end"
  grep -qF 'Ask the user directly: this is their session' "$f" || fail "spec session is not the user's"
  grep -qF 'never reuse one for a second grilling' <<<"$flat" || fail "spec sessions get reused"
  grep -qF 'close grill <slug>?' "$f" || fail "spec session tabs are not closed"
}

test_herr_nilsson_keeps_one_workspace_per_repo_per_device() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q 'One herdr workspace per device per repo, labelled `<repo>`' "$f" || fail "no workspace rule"
  grep -q 'never a second one' "$f" || fail "herr-nilsson may create a second workspace"
}

test_herr_nilsson_holds_tab_one_with_tingfinn_beside_it() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF 'your pane sits in the **first tab**, labelled `herr-nilsson-<repo>` whatever you are doing' <<<"$flat" || fail "herr-nilsson does not hold tab one"
  grep -qF 'herdr tab rename <your tab> herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not label its tab"
  grep -qF 'The tab holds two panes and nothing else: you on the left and **tingfinn**' <<<"$flat" || fail "herr-nilsson's tab is not two panes"
  grep -qF 'tf=$(herdr pane split "$HERDR_PANE_ID" --direction right --ratio 0.5' "$f" || fail "tingfinn is not split off herr-nilsson"
  grep -qF 'herdr pane rename "$tf" tingfinn' "$f" || fail "the board pane is not labelled tingfinn"
  grep -qF '<dash> --decisions ~/.claude/herr-nilsson/<owner_repo>.decisions.json --sessions ~/.claude/herr-nilsson/<owner_repo>.sessions.json --train <merge-train skill dir>/merge-train.sh --capacity <skill dir>/capacity.sh --dispatch <skill dir>/dispatch.sh' "$f" || fail "tingfinn does not run the train and dispatcher on the board files"
  grep -qF 'A pane labelled `dashboard` or `lille-gubben`, one running `nilsson-dash` (the old layout), or a tingfinn without `--dispatch`' <<<"$flat" || fail "the old layout is not replaced"
  grep -qF 'Leave tingfinn running' <<<"$flat" || fail "Finish closes tingfinn"
  grep -qF '/tingfinn/plugin/build.sh' "$f" || fail "herr-nilsson does not build tingfinn through its cache link"
  grep -qF '/plugin install tingfinn@clibbi' "$f" || fail "no hint when tingfinn is not installed"
  local readme="$REPO/plugins/tingfinn/README.md"
  for k in '"merge_mode"' '"waiting"' '"plan"' '"adopted"' '"owners"'; do
    grep -qF "$k" "$readme" || fail "board schema lacks $k"
  done
  [ ! -e "$SKILLS/herr-nilsson/overview.sh" ] || fail "overview.sh is retired"
  [ ! -e "$SKILLS/lille-gubben" ] || fail "lille-gubben is retired"
}

test_tingfinn_keys_send_the_user_to_herr_nilsson_and_enqueue_through_the_gate() {
  local f="$SKILLS/herr-nilsson/SKILL.md" readme="$REPO/plugins/tingfinn/README.md"
  grep -qF '| `M` | Message herr-nilsson about the selected row' "$readme" || fail "M does not go to herr-nilsson"
  grep -qF '| `N` |' "$readme" && fail "tingfinn README still lists N"
  grep -qF 'ready-gate.sh --yes <N>' "$readme" || fail "e does not run the ready gate"
  grep -qF 'tingfinn snapshot' "$readme" || fail "README lacks snapshot"
  grep -qF 'user about <what> (<row>)' "$f" || fail "herr-nilsson does not handle M"
  grep -qF 'user answers ▶ <tab>: <what>' "$f" || fail "herr-nilsson does not handle a"
}

test_issues_split_by_readiness_and_specs_start_only_on_the_users_yes() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local ff; ff=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF 'docs/agents/triage-labels.md' "$f" || fail "herr-nilsson guesses the label names"
  grep -qF '**Ready-for-agent issues are for `plan`**' <<<"$ff" || fail "ready-for-agent issues do not go on plan"
  grep -qF '**You take the user through every other open issue**' <<<"$ff" || fail "herr-nilsson does not own the other issues"
  grep -qF 'everything the user wants done becomes ready for an agent' <<<"$ff" || fail "herr-nilsson has no readiness goal"
  grep -qF '**No spec starts unasked.**' <<<"$ff" || fail "specs may start unasked"
  grep -qF 'A **standalone ticket** (ready-for-agent, no parent spec) needs no permission' <<<"$ff" || fail "standalone tickets need a yes"
  grep -qF '`start spec <ref>? <title>, Priority <level or unset>`' <<<"$ff" || fail "herr-nilsson does not put start-spec to the user"
}

test_slots_replace_the_session_ceiling_and_one_ticket_at_a_time() {
  local o="$SKILLS/spec-owner/SKILL.md" h="$SKILLS/herr-nilsson"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  [ -x "$h/slots.mts" ] || fail "slots.mts missing or not executable"
  grep -qF '**Tickets run side by side:** start every ticket whose blockers are done' <<<"$of" || fail "tickets do not run side by side"
  grep -qF 'capacity' "$o" && fail "spec-owner still checks capacity"
  grep -rqiE 'session ceiling|usage reserve|one ticket( agent)? at a time|CAPACITY_|sessions_max' "$SKILLS" &&
    fail "a removed hold is still mentioned"
  grep -qF 'say the machine'"'"'s spec slots pace it' "$h/SKILL.md" || fail "herr-nilsson's plan is not paced by spec slots"
  grep -qF 'as spec slots come free' "$h/SKILL.md" || fail "the dispatcher is not paced by spec slots"
}

test_implement_is_internal_to_implement_spec() {
  local i="$SKILLS/implement/SKILL.md" o="$SKILLS/spec-owner/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -q '^description: .*Internal to /implement-spec: only an implementation session starts it' "$i" || fail "implement's description does not say it is internal"
  grep -qF 'use `/implement-spec` (a lone ticket is a one-ticket spec)' <<<"$(tr '\n' ' ' <"$i" | tr -s ' ')" || fail "implement does not point to implement-spec"
  grep -qF '**Only an implementation session starts `/implement`**' <<<"$of" || fail "spec-owner lets others start /implement"
  grep -qF '(herr-nilsson, the dispatcher, spec sessions never)' <<<"$of" || fail "spec-owner does not bar the dispatcher from /implement"
  grep -q '^### A lone ticket' "$o" || fail "implement-spec has no lone-ticket rule"
  grep -qF 'treats it as a **one-ticket spec**' <<<"$of" || fail "a lone ticket is not a one-ticket spec"
  grep -qE '"/implement [<0-9]' "$f" "$SKILLS/herr-nilsson/dispatch.sh" && fail "herr-nilsson or the dispatcher starts /implement"
  grep -qF '/pb:grill-with-docs' "$f" || fail "spec sessions do not start on grill-with-docs"
  grep -q 'grill-me' "$f" && fail "a grill-me fallback is left"
  true
}

test_spec_prs_wait_for_the_users_verification_when_needs_human() {
  local o="$SKILLS/spec-owner/SKILL.md" f="$SKILLS/herr-nilsson/SKILL.md" m="$SKILLS/merge-train/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '**Verify wizard.**' <<<"$of" || fail "implementation sessions write no verify wizard"
  grep -qF '~/.claude/herr-nilsson/<owner_repo>.wizards/verify-<id>' "$o" || fail "verify wizard path wrong"
  grep -qF 'visual checks first' <<<"$of" || fail "visual checks are not first"
  grep -qF '**Verify round.**' <<<"$of" || fail "no verify round"
  grep -qF "the repo's \`spin-up-local\` skill" <<<"$of" || fail "no local env for verification"
  grep -qF '`verdict: approve` → remove `needs-human`' <<<"$of" || fail "no approve outcome"
  grep -qF '`verdict: reject: <notes>` → the label stays; the notes are fix work' <<<"$of" || fail "rejects do not come back as fix work"
  grep -qF '**`stopped:`** → no verdict: `wizard.sh resume <slug>`' <<<"$of" || fail "a stopped wizard is not resumed"
  grep -qF '**`aborted:`** → no verdict' <<<"$of" || fail "an abort is not handled"
  grep -qF -- 'issue label <id> --remove needs-human' <<<"$of" || fail "approval does not remove needs-human"
  grep -qF "the repo's \`stop-local\` skill" <<<"$of" || fail "the local env is not stopped"
  grep -qF 'is ready to verify in tab <tab>' "$f" || fail "herr-nilsson does not queue verification"
  grep -qF 'verify' "$m" || fail "the ready gate has no verify outcome"
  grep -qF -- 'issue label <id> --add needs-human' "$SKILLS/spec-n-ticket/SKILL.md" || fail "spec sessions never apply needs-human"
  grep -qF '| `needs-human` |' "$SKILLS/setup-matt-pocock-skills/triage-labels.md" || fail "needs-human missing from the label mapping"
}

test_spin_up_local_offers_a_herdr_tunnel_over_ssh() {
  local up="$SKILLS/spin-up-local/SKILL.md" down="$SKILLS/stop-local/SKILL.md"
  grep -qF 'herdr machine list' "$up" || fail "spin-up-local does not find the user's machine in herdr"
  grep -qF 'ExitOnForwardFailure=yes' "$up" || fail "spin-up-local's tunnel hides a failed forward"
  grep -qF '$state/tunnel' "$up" || fail "spin-up-local does not record the tunnel"
  grep -qF 'tab close' "$down" || fail "stop-local leaves the tunnel open"
}

test_a_verify_round_approves_the_id_the_user_approved() {
  local of; of=$(tr '\n' ' ' <"$SKILLS/spec-owner/SKILL.md" | tr -s ' ')
  grep -qF "\`<gate> --approved <change> <pr>\` with the id in this wizard's \`<slug>.change\`, never one from a later gate run" <<<"$of" || fail "the verify round approves no change id"
  grep -qF "Write the change id of the gate's \`verify\` line to" <<<"$of" || fail "the change id is not kept with the wizard"
  grep -qF 'with the id the user approved' <<<"$(tr '\n' ' ' <"$SKILLS/merge-train/SKILL.md")" || fail "merge-train does not say which id"
}

test_skills_say_to_declare_before_ending_a_turn_that_waits() {
  local s
  for s in spec-owner spec-branch merge-train shippediduda; do
    grep -qF 'attention declare other' "$SKILLS/$s/SKILL.md" || fail "$s never declares a wait"
    tr '\n' ' ' <"$SKILLS/$s/SKILL.md" | grep -qE 'after (a|any) wake|[Ww]oken and still waiting' || fail "$s does not declare again after a wake"
  done
}

test_spec_skills_word_the_kickoff_report_and_branch_for_a_track_key() {
  local herr="$SKILLS/herr-nilsson/SKILL.md" owner="$SKILLS/spec-owner/SKILL.md" branch="$SKILLS/spec-branch/SKILL.md"
  local session
  # The session name as the dispatcher builds it.
  eval "$(grep -E '^owner\(\)' "$SKILLS/herr-nilsson/dispatch.sh")"
  session=$(owner ABC-22)
  grep -qF "$session" "$herr" || fail "herr-nilsson does not name the key's session $session"
  grep -qF "$session" "$owner" || fail "spec-owner does not name the key's session $session"
  grep -qF '/implement-spec ABC-22' "$owner" || fail "spec-owner does not show the kickoff for a key"
  grep -qF 'spec <ref> ready <url> [source <ref>]' "$herr" || fail "herr-nilsson does not accept the report for both forms"
  grep -qF 'spec ABC-22 ready' "$herr" || fail "herr-nilsson does not show the report for a key"
  grep -qF 'spec <ref> ready <url>' "$SKILLS/spec-n-ticket/SKILL.md" || fail "spec-n-ticket reports a number only"
  grep -qF 'spec/ABC-22-' "$branch" || fail "spec-branch does not show the branch of a key"
}

test_spec_skills_take_any_issue_reference() {
  local s
  for s in herr-nilsson spec-n-ticket spec-branch spec-owner merge-train to-spec to-tickets implement-spec implement; do
    expect_empty "$(grep -nE '#<[nti]>|<n>|spec<n>|gh issue edit|Urgent|issue number \(' "$SKILLS/$s/SKILL.md" | sed "s/^/$s:/")"
  done
}

test_spec_owner_knows_what_to_do_with_a_held_pr() {
  grep -q '`held` (exit 5).*`stuck: …`' "$SKILLS/spec-owner/SKILL.md" || fail "spec-owner does not handle held"
}

test_a_quiet_ticket_agent_does_not_idle() {
  local of; of=$(flat_skill spec-owner)
  grep -qF 'final check in the foreground (Bash `timeout` up to 600000 ms)' <<<"$of" || fail "the brief lets a ticket agent background its final check"
  grep -qF 'only with a background job whose exit wakes it' <<<"$of" || fail "a ticket agent may end its turn with nothing to wake it"
  grep -qF '`sleep 1200`' <<<"$of" || fail "the owner keeps no timer over its ticket agents"
  grep -qF 'no new commit or file change' <<<"$of" || fail "the owner does not look at a quiet ticket agent"
  grep -qF '**A quiet implementer wakes nobody** (`subagents` mode only).' <<<"$of" || fail "owner mode takes the timer too"
  grep -qF 'stop the timer (TaskStop) when the last implementer has reported' <<<"$of" || fail "a leftover timer keeps running"
}

test_a_herr_nilsson_owner_ends_no_turn_with_nothing_to_wake_it() {
  local of; of=$(flat_skill spec-owner)
  grep -qF '**End a turn only when something will wake you:**' <<<"$of" || fail "the owner has no rule for ending a turn"
  grep -qF 'a background job other than the mail wait and the `sleep 1200` timer' <<<"$of" || fail "the mail wait or the timer counts as a wake"
  grep -qF "a \`CODE REVIEW\` line counts only for the branch's first review" <<<"$of" || fail "any CODE REVIEW line counts as a wake"
  grep -qF "reviewers' reports are in, start the next step before posting them and ending the turn" <<<"$of" || fail "review reports can be left waiting"
  grep -qF 'findings → launch the fix implementer; none → `gh pr ready` and the CI wait' <<<"$of" || fail "the step after review is not named"
}

test_each_ticket_agent_gets_its_own_scratch_folder() {
  local of; of=$(flat_skill spec-owner)
  grep -qF '`<scratchpad>/t<ticket id>/`' <<<"$of" || fail "ticket agents share the scratchpad"
  grep -qF 'delete it once the ticket has landed' <<<"$of" || fail "scratch folders are never deleted"
}
