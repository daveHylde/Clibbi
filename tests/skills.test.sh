# pb: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/pb/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner shippediduda catch spec-n-ticket context7-mcp retro merge-train; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in shippediduda catch retro grill-me grill-with-docs; do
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
  for cmd in 'wizard.sh start <brief.md> <plan.json>' 'wizard.sh resume <slug>' 'wizard.sh list'; do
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
  local o="$SKILLS/spec-owner/SKILL.md" of
  of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '**User steps.**' <<<"$of" || fail "no user steps"
  grep -qF 'tell the user the tab, each step and what it unblocks' <<<"$of" || fail "the user is not told the wizard's tab"
  grep -qE 'model: haiku|from wizard|ENV_FILE' "$o" && fail "spec-owner still runs wizard scripts"
  true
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

test_merge_train_has_the_ready_gate() {
  local m="$SKILLS/merge-train/SKILL.md"
  grep -q '^### The ready gate' "$m" || fail "merge-train has no ready gate"
  [ -x "$SKILLS/merge-train/ready-gate.sh" ] || fail "ready-gate.sh missing or not executable"
  [ -x "$SKILLS/merge-train/ci-green.sh" ] || fail "ci-green.sh missing or not executable"
}

test_tickets_run_side_by_side() {
  local o="$SKILLS/spec-owner/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '**Tickets run side by side:** start every ticket whose blockers are done' <<<"$of" || fail "tickets do not run side by side"
  grep -qF 'capacity' "$o" && fail "spec-owner still checks capacity"
  grep -rqiE 'session ceiling|usage reserve|one ticket( agent)? at a time|CAPACITY_|sessions_max' "$SKILLS" &&
    fail "a removed hold is still mentioned"
  true
}

test_implement_is_internal_to_implement_spec() {
  local i="$SKILLS/implement/SKILL.md" o="$SKILLS/spec-owner/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -q '^description: .*Internal to /implement-spec: only an implementation session starts it' "$i" || fail "implement's description does not say it is internal"
  grep -qF 'use `/implement-spec` (a lone ticket is a one-ticket spec)' <<<"$(tr '\n' ' ' <"$i" | tr -s ' ')" || fail "implement does not point to implement-spec"
  grep -qF '**Only an implementation session starts `/implement`**' <<<"$of" || fail "spec-owner lets others start /implement"
  grep -qF '(spec sessions never)' <<<"$of" || fail "spec-owner does not bar spec sessions from /implement"
  grep -q '^### A lone ticket' "$o" || fail "implement-spec has no lone-ticket rule"
  grep -qF 'treats it as a **one-ticket spec**' <<<"$of" || fail "a lone ticket is not a one-ticket spec"
}

test_spec_prs_wait_for_the_users_verification_when_needs_human() {
  local o="$SKILLS/spec-owner/SKILL.md" m="$SKILLS/merge-train/SKILL.md"
  local of; of=$(tr '\n' ' ' <"$o" | tr -s ' ')
  grep -qF '**Verify wizard.**' <<<"$of" || fail "implementation sessions write no verify wizard"
  grep -qF '~/.local/state/pb/verify/<owner_repo>/verify-<id>' "$o" || fail "verify wizard path wrong"
  grep -qF 'visual checks first' <<<"$of" || fail "visual checks are not first"
  grep -qF '**Verify round.**' <<<"$of" || fail "no verify round"
  grep -qF "the repo's \`spin-up-local\` skill" <<<"$of" || fail "no local env for verification"
  grep -qF '`verdict: approve` → remove the `needs-human` label' <<<"$of" || fail "no approve outcome"
  grep -qF '`verdict: reject: <notes>` → the label stays; the notes are fix work' <<<"$of" || fail "rejects do not come back as fix work"
  grep -qF '**Stopped** → no verdict: `wizard.sh resume <slug>`' <<<"$of" || fail "a stopped wizard is not resumed"
  grep -qF '**Aborted** → no verdict' <<<"$of" || fail "an abort is not handled"
  grep -qF 'remove the `needs-human` label from the spec issue' <<<"$of" || fail "approval does not remove needs-human"
  grep -qF "the repo's \`stop-local\` skill" <<<"$of" || fail "the local env is not stopped"
  grep -qF 'verify' "$m" || fail "the ready gate has no verify outcome"
  grep -qF 'label the spec issue `needs-human`' "$SKILLS/spec-n-ticket/SKILL.md" || fail "spec sessions never apply needs-human"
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

test_spec_skills_take_any_issue_reference() {
  local s
  for s in spec-n-ticket spec-branch spec-owner merge-train to-spec to-tickets implement-spec implement; do
    expect_empty "$(grep -nE '#<[nti]>|<n>|spec<n>|gh issue edit|Urgent|issue number \(' "$SKILLS/$s/SKILL.md" | sed "s/^/$s:/")"
  done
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

test_each_ticket_agent_gets_its_own_scratch_folder() {
  local of; of=$(flat_skill spec-owner)
  grep -qF '`<scratchpad>/t<ticket id>/`' <<<"$of" || fail "ticket agents share the scratchpad"
  grep -qF 'delete it once the ticket has landed' <<<"$of" || fail "scratch folders are never deleted"
}
