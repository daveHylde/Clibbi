# pb: the plugin ships its own skills with names matching their directories.

SKILLS="$REPO/plugins/pb/skills"

test_ships_its_skills_with_matching_names() {
  for s in spin-up-local stop-local spec-branch spec-owner shippediduda catch spec-n-ticket context7-mcp retro merge-train herr-nilsson; do
    [ -f "$SKILLS/$s/SKILL.md" ] || fail "missing $s/SKILL.md"
    expect_eq "$(sed -n 's/^name: //p' "$SKILLS/$s/SKILL.md" | head -1)" "$s"
  done
}

test_user_only_skills_stay_out_of_model_invocation() {
  for s in shippediduda catch spec-n-ticket retro herr-nilsson; do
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
  local f="$SKILLS/herr-nilsson/SKILL.md"
  [ -x "$SKILLS/herr-nilsson/mail.sh" ] || fail "mail.sh missing or not executable"
  grep -qF '<mail> claim herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not claim its inbox"
  grep -qF 'never claim again and leave `HERDR_PANE_ID` alone' "$f" || fail "herr-nilsson re-claims after a move"
  grep -qF '<mail> wait herr-nilsson-<repo>` as a background Bash' "$f" || fail "herr-nilsson does not wait on its inbox"
  grep -qF '<mail> send herr-nilsson-<repo> \"from wizard:' "$f" || fail "wizard still types into herr-nilsson"
  grep -qF '`<mail> send herr-nilsson-<repo> '"'"'from <your name or' "$f" || fail "roll call still has kids type into herr-nilsson"
  grep -qF 'herdr agent prompt herr-nilsson-<repo>' "$f" && fail "something still prompts herr-nilsson through herdr"
  jq -e '.hooks.Stop[].hooks[] | select(.command | contains("mail.sh\" stop-hook"))' "$REPO/plugins/pb/hooks/hooks.json" >/dev/null ||
    fail "pb has no mail Stop hook"
}

test_herr_nilsson_owns_one_repo_and_its_merge_train() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q '\*\*one repo\*\*' "$f" || fail "herr-nilsson is not scoped to one repo"
  grep -q 'Sessions in other repos are not kids' "$f" || fail "herr-nilsson adopts sessions in other repos"
  grep -qF 'herdr agent rename "$HERDR_PANE_ID" herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not rename itself herr-nilsson-<repo>"
  grep -q 'If one is listed on any machine, refuse' "$f" || fail "herr-nilsson does not refuse a second herr-nilsson"
  grep -qF '~/.claude/herr-nilsson/<owner_repo>.md' "$f" || fail "herr-nilsson ledger path wrong"
  grep -qF 'merge-train.sh enqueue <N> --notify herr-nilsson-<repo>' "$f" || fail "herr-nilsson does not queue into the train"
  grep -qF '! flock -n <state dir>/lock true' "$f" || fail "herr-nilsson does not check the train's lock"
  tr '\n' ' ' < "$f" | grep -q 'remove *nothing yourself' && fail "herr-nilsson still leaves cleanup to the kid alone"
  grep -q '^## Cleanup$' "$f" || fail "herr-nilsson has no Cleanup step"
  grep -qF 'no agent session, no worktree, no tab' "$f" || fail "herr-nilsson Cleanup does not cover sessions, worktrees and tabs"
  grep -qF 'report `cleaned #N` and exit' "$f" || fail "herr-nilsson roll call does not ask kids to clean up"
  grep -qF '`git -C <worktree> status --porcelain` prints nothing' "$f" || fail "herr-nilsson removes worktrees without checking for uncommitted work"
  grep -qF 'tab close <tab>` for the kid' "$f" || fail "herr-nilsson does not close finished tabs"
  grep -qF 'Cleanup has run on every done and gone kid' "$f" || fail "herr-nilsson finishes without Cleanup"
  grep -qF "while flock -n <state dir>/lock true" "$f" || fail "herr-nilsson does not wait for the tab's train before enqueue"
  grep -q 'report `ready #N`' "$f" || fail "roll call lacks the ready hand-over"
  grep -q 'never spawn a kid' "$f" || fail "herr-nilsson spawns kids"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF '**You do no work yourself**' <<<"$flat" || fail "herr-nilsson does work itself"
  grep -qF '**Every piece of work happens in another session, never in yours.**' <<<"$flat" || fail "herr-nilsson does not delegate all work"
  grep -qF 'A session for anything with a human in the loop' <<<"$flat" || fail "herr-nilsson keeps human-in-the-loop work in its own thread"
  grep -qF 'The user talks to it in its pane, not through you' <<<"$flat" || fail "delegated sessions talk to the user through herr-nilsson"
  grep -qF 'A subagent only for a bounded, read-only fact you need to make a call' <<<"$flat" || fail "herr-nilsson's subagent use is unbounded"
  grep -qF 'Only **executive decisions** go to the user' <<<"$flat" || fail "herr-nilsson hands the user calls it can make"
  grep -qF 'never dig yourself' <<<"$flat" || fail "herr-nilsson digs for facts itself"
  grep -q 'delegate.*to an Explore\|Everything else is the user' "$f" && fail "herr-nilsson keeps the old do-it-yourself or ask-the-user wording"
  grep -q 'wt remove -D' "$f" || fail "merged report does not remove the worktree"
}

test_herr_nilsson_gives_every_wait_on_the_user_a_place_to_act() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q '^## Waiting on you' "$f" || fail "herr-nilsson has no Waiting on you section"
  grep -qF '`waiting`: oldest first. `tab` is the place to act' "$REPO/plugins/tingfinn/README.md" ||
    fail "dashboard waits name no place to act"
  grep -q 'with the `wizard` skill' "$f" || fail "manual tasks get no wizard"
  grep -qF -- "--label \"you: <task>\"" "$f" || fail "wizard does not get a tab of its own"
  grep -qF 'if <wizard>; then r=done; else r=stopped; fi' "$f" || fail "wizard tab does not report done or stopped once"
  grep -qF -- '--cwd <kid'"'"'s worktree> --label "you: <task>"' "$f" || fail "wizard tab does not run in the kid's worktree"
  grep -qF 'herdr notification show' "$f" || fail "herr-nilsson does not notify the user"
  grep -qF 'every open PR with its state' "$f" || fail "dashboard lacks the open PRs"
}

test_herr_nilsson_refuses_an_old_name_and_moves_its_prs_and_files() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -qF 'or `hr-nilson-<repo>` or `daddy-<repo>` (this skill'"'"'s old' "$f" || fail "herr-nilsson does not refuse a live hr-nilson or daddy"
  grep -qF "sed -i -E 's/ (hr-nilson|daddy)-<repo>\$/ herr-nilsson-<repo>/' <state dir>/targets" "$f" || fail "old PR targets not moved"
  grep -qF '`<owner_repo>.nilson.json` (becomes `<owner_repo>.nilsson.json`)' "$f" || fail "old dashboard JSON not moved"
  grep -qF '`~/.claude/hr-nilson/`' "$f" || fail "old ledger dir not moved"
}

test_herr_nilsson_keeps_one_workspace_per_repo_per_device() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q 'One herdr workspace per device per repo, labelled `<repo>`' "$f" || fail "no workspace rule"
  grep -q "a second one for the repo on a device" "$f" || fail "herr-nilsson may create a second workspace"
  grep -q '\*\*misplaced\*\*' "$f" || fail "misplaced agents not reported"
}

test_herr_nilsson_runs_the_train_as_the_dashboards_child() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -qF -- '--train <skill dir>/../merge-train/merge-train.sh' "$f" || fail "dashboard pane does not run the train"
  grep -qF 'It runs because the' "$f" || fail "train check does not look at the dashboard pane"
  grep -q 'label merge-train' "$f" && fail "train still gets a tab of its own"
  grep -q 'hidden background job' "$f" && fail "old train rule still there"
  grep -qF -- '--train' "$REPO/plugins/tingfinn/README.md" || fail "tingfinn README lacks --train"
}

test_herr_nilsson_holds_tab_one_and_kids_get_a_tab_each() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -qF 'sits in the **first tab**, labelled `herr-nilsson-<repo>` whatever herr-nilsson' <<<"$(tr '\n' ' ' <"$f" | tr -s ' ')" || fail "herr-nilsson does not hold tab one"
  grep -qF "herdr tab rename <herr-nilsson's tab> herr-nilsson-<repo>" "$f" || fail "herr-nilsson does not label its tab"
  grep -q 'Every other pane has a tab of its own' "$f" || fail "kids may share a tab"
  grep -q 'Layout broken' "$f" || fail "Drive does not restore the layout"
}

test_herr_nilsson_keeps_lille_gubben_and_tingfinn_beside_it() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF 'The tab holds three panes and nothing else: herr-nilsson on the left' <<<"$flat" || fail "herr-nilsson's tab is not three panes"
  grep -qF '**lille-gubben** (your worker, Lille-gubben) above **tingfinn** (the dashboard)' <<<"$flat" || fail "lille-gubben is not above tingfinn"
  grep -qF 'lg=$(herdr pane split "$HERDR_PANE_ID" --direction right --ratio 0.5' "$f" || fail "lille-gubben is not split off herr-nilsson half and half"
  grep -qF 'herdr pane rename "$lg" lille-gubben' "$f" || fail "lille-gubben's pane is not labelled"
  grep -qF 'ov=$(herdr pane split "$lg" --direction down --ratio 0.5' "$f" || fail "tingfinn is not split under lille-gubben"
  grep -qF 'herdr pane rename "$ov" tingfinn' "$f" || fail "the dashboard pane is not labelled tingfinn"
  grep -qF 'herdr pane rename "$ov" dashboard' "$f" && fail "the dashboard pane keeps its old label"
  grep -qF 'herdr agent start lille-gubben-<repo> --kind claude --pane "$lg"' <<<"$flat" || fail "lille-gubben is not started in its pane"
  grep -qF 'A pane labelled `dashboard`, or one running the old `nilsson-dash` (the old layout), counts as tingfinn missing' <<<"$flat" || fail "the old dashboard pane is not replaced"
  grep -qF 'lille-gubben or tingfinn missing' <<<"$flat" || fail "Drive does not restore lille-gubben and tingfinn"
  grep -qF 'Leave lille-gubben and tingfinn' <<<"$flat" || fail "Finish closes lille-gubben or tingfinn"
  grep -qF '<dash> --nilsson ~/.claude/herr-nilsson/<owner_repo>.nilsson.json' "$f" || fail "tingfinn does not run on the dashboard JSON"
  grep -qF '/tingfinn/plugin/build.sh' "$f" || fail "herr-nilsson does not build tingfinn through its cache link"
  grep -qF '/plugin install tingfinn@clibbi' "$f" || fail "no hint when tingfinn is not installed"
  grep -q 'rewritten whole' "$f" || fail "herr-nilsson does not keep the dashboard JSON current"
  local readme="$REPO/plugins/tingfinn/README.md"
  grep -qF '## The nilsson JSON' "$readme" || fail "tingfinn README lacks the schema"
  grep -qF '"end_goal"' "$readme" && fail "dashboard JSON still carries end_goal"
  for k in '"merge_mode"' '"waiting"' '"kids"' '"plan"'; do
    grep -qF "$k" "$readme" || fail "dashboard JSON schema lacks $k"
  done
  for m in 'user: enqueue #N' 'user: dequeued #N' 'user: merge mode <mode>' 'user answers'; do
    grep -qF "$m" "$f" || fail "no handling of dashboard message $m"
  done
  [ ! -e "$SKILLS/herr-nilsson/overview.sh" ] || fail "overview.sh is retired"
}

test_herr_nilsson_delegates_to_lille_gubben_through_its_inbox() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  local flat; flat=$(tr '\n' ' ' <"$f" | tr -s ' ')
  grep -qF '## Lille-gubben' "$f" || fail "no Lille-gubben section"
  grep -qF '**lille-gubben** (agent `lille-gubben-<repo>`' <<<"$flat" || fail "lille-gubben's agent name is not lille-gubben-<repo>"
  grep -qF 'The session is **lille-gubben** by default' <<<"$flat" || fail "lille-gubben is not the default session"
  grep -qF 'It changes no code: code goes to a kid in a ticket tab' <<<"$flat" || fail "lille-gubben writes code"
  grep -qF 'lille-gubben is not a kid: no roll call' <<<"$flat" || fail "lille-gubben is roll-called as a kid"
  grep -qF 'other than lille-gubben → roll-call it' <<<"$flat" || fail "Drive roll-calls lille-gubben"
  grep -qF '<mail> send lille-gubben-<repo>' <<<"$flat" || fail "herr-nilsson does not mail lille-gubben"
  grep -qF '<mail> claim lille-gubben-<repo>' <<<"$flat" || fail "lille-gubben does not claim its inbox"
  grep -qF '<mail> wait lille-gubben-<repo>' <<<"$flat" || fail "lille-gubben keeps no wait running"
  grep -qF "<mail> send herr-nilsson-<repo> 'from lille-gubben: …'" <<<"$flat" || fail "lille-gubben does not report by mail"
  grep -qF 'ask them directly in your pane with `AskUserQuestion`' <<<"$flat" || fail "lille-gubben does not talk to the user directly"
  grep -qF 'Cleanup never closes it' <<<"$flat" || fail "Cleanup may close lille-gubben"
  grep -qF "tingfinn's \`M\` mails lille-gubben \`user about <what> (<row>)\`" <<<"$flat" || fail "M on tingfinn does not reach lille-gubben"
  grep -qF 'Do it, and tell herr-nilsson-<repo> by mail what you took on and what came of it' <<<"$flat" || fail "lille-gubben does not report user tasks to herr-nilsson"
  grep -qF '| `N` | The same, to herr-nilsson' "$REPO/plugins/tingfinn/README.md" || fail "tingfinn README lacks N"
}

test_herr_nilsson_asks_the_merge_mode_every_session() {
  local f="$SKILLS/herr-nilsson/SKILL.md"
  grep -q 'every herr-nilsson session and before the roll call' "$f" || fail "merge mode not asked at start"
  for m in '**`all`**' '**`safe-only`**' '**`none`**'; do grep -qF -- "$m" "$f" || fail "mode $m missing"; done
  grep -q 'no migrations, no infra/CI/deploy' "$f" || fail "safe-only criteria missing"
  grep -q 'dependency manifests or lockfiles, no auth or secrets code, and deletes no public API' "$f" ||
    fail "safe-only criteria incomplete"
  grep -q 'counts as merging to main' "$f" || fail "auto-merge not counted as merging"
  grep -q 're-reports ready goes through the mode again' "$f" || fail "re-ready PR skips the mode"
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
