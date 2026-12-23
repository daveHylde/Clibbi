# pb: a review reply or thread resolve waits until the branch is pushed.

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

RESOLVE="gh api graphql -f query='mutation(\$id:ID!){ resolveReviewThread(input:{threadId:\$id}){ thread{ isResolved } } }' -F id=T1"
REPLY_GQL="gh api graphql -f query='mutation{ addPullRequestReviewThreadReply(input:{}){ comment{ id } } }'"
REPLY_REST="gh api repos/o/r/pulls/12/comments/345/replies -f body=done"

# A clone of a bare remote at $T/clone, with one pushed commit on branch work.
pushed_clone() {
  git init -q --bare "$T/remote.git"
  git init -q -b work "$T/clone"
  git -C "$T/clone" commit -q --allow-empty -m one
  git -C "$T/clone" remote add origin "$T/remote.git"
  git -C "$T/clone" push -q -u origin work
}
commit() { git -C "${1:-$T/clone}" commit -q --allow-empty -m fix; }

# guard COMMAND [CWD]: the Bash PreToolUse input as Claude Code sends it.
guard() {
  run_hook pb PreToolUse Bash <<<"$(jq -nc --arg c "$1" --arg d "${2-$T/clone}" '{
    session_id: "s1", transcript_path: "/dev/null", cwd: $d, permission_mode: "default",
    hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: $c, description: "d" } }')"
}
blocked() { guard "$@"; expect_eq "$CODE" 2; expect_contains "$ERR" "Push"; expect_contains "$ERR" "then reply"; }
passes() { guard "$@"; expect_eq "$CODE" 0; expect_empty "$OUT$ERR"; }

test_all_three_forms_blocked_when_ahead() {
  pushed_clone; commit
  for c in "$RESOLVE" "$REPLY_GQL" "$REPLY_REST"; do
    blocked "$c"
    expect_contains "$ERR" "branch work"
    expect_contains "$ERR" "1 commit(s) ahead of origin/work"
  done
}

test_all_three_forms_blocked_when_never_pushed() {
  pushed_clone; git -C "$T/clone" switch -q -c local-only
  for c in "$RESOLVE" "$REPLY_GQL" "$REPLY_REST"; do
    blocked "$c"; expect_contains "$ERR" "never pushed"
  done
  # Tracking another branch says nothing about whether this one was pushed.
  git -C "$T/clone" branch -q --set-upstream-to=origin/work
  blocked "$RESOLVE"; expect_contains "$ERR" "never pushed"
}

test_passes_once_pushed() {
  pushed_clone; commit
  git -C "$T/clone" push -q
  for c in "$RESOLVE" "$REPLY_GQL" "$REPLY_REST"; do passes "$c"; done
}

test_a_branch_tracking_another_counts_as_pushed_on_origin_branch() {
  pushed_clone; git -C "$T/clone" switch -q -c feature --track origin/work; commit
  git -C "$T/clone" push -q origin HEAD:feature
  passes "$RESOLVE"
  commit
  blocked "$RESOLVE"; expect_contains "$ERR" "ahead of origin/feature"
}

test_a_cd_is_judged_by_that_worktrees_branch() {
  pushed_clone
  git -C "$T/clone" worktree add -q -b side "$T/side work"
  git -C "$T/clone" worktree add -q -b even "$T/even"
  git -C "$T/even" push -q origin even
  blocked "cd \"$T/side work\" && $REPLY_REST"; expect_contains "$ERR" "branch side"
  blocked "cd '$T/side work'
$RESOLVE"
  blocked "cd $T && cd 'side work'; $RESOLVE"
  passes "cd $T/even && $REPLY_REST" "$T/side work"
  passes "cd ../even && $REPLY_REST; cd '../side work'" "$T/side work"
  blocked "cd $T/even && git status; cd '$T/side work' && $REPLY_REST"
}

test_the_call_is_found_in_shell_constructs() {
  pushed_clone; commit
  blocked "git push; $REPLY_REST"
  blocked "for id in T1 T2; do $RESOLVE; done"
  blocked "out=\$($REPLY_REST)"
  blocked "GH_PAGER= $REPLY_REST"
  blocked "gh api graphql --jq '.data | keys' -f query='mutation{ resolveReviewThread(input:{}){ thread{ id } } }'"
}

test_reading_and_other_commands_are_left_alone() {
  pushed_clone; commit
  passes "gh api repos/o/r/pulls/12/comments --paginate"
  passes "gh api repos/o/r/pulls/comments/345"
  passes "gh api graphql -f query='query{ repository{ pullRequest{ reviewThreads(first:100){ nodes{ isResolved comments{ nodes{ body replyTo{ id } } } } } } } }'"
  passes "gh pr view 12 --json comments"
  passes "rg -n 'resolveReviewThread|addPullRequestReviewThreadReply' skills/"
  passes "git commit -m 'block: gh api resolveReviewThread'"
  passes "echo 'x; gh api repos/o/r/pulls/1/comments/2/replies'"
  passes "gh api repos/o/r/pulls/12/comments; echo resolveReviewThread"
  passes "git push"
}

test_outside_a_git_repo_nothing_is_blocked() {
  mkdir "$T/plain"
  passes "$RESOLVE" "$T/plain"
  passes "cd $T/nowhere && $REPLY_REST" "$T/plain"
}

test_a_detached_head_passes() {
  pushed_clone; commit; git -C "$T/clone" switch -q --detach
  passes "$RESOLVE"
}

QUERY='mutation{ resolveReviewThread(input:{}){ thread{ id } } }'

test_wrapped_and_prefixed_calls_are_found() {
  pushed_clone; commit
  for c in "if $REPLY_REST; then echo ok; fi" "while $REPLY_REST; do break; done" "until $REPLY_REST; do :; done" \
    "timeout 30 $REPLY_REST" "env X=1 $REPLY_REST" "N='a b' $REPLY_REST" "( $REPLY_REST )" "{ $REPLY_REST; }" \
    "if ! timeout -k 5 30 $RESOLVE; then :; fi" "xargs -I{} $REPLY_REST 2>&1" "out=\"\$($REPLY_REST)\""; do
    blocked "$c"
  done
}

test_a_mutation_held_in_a_variable_is_found() {
  pushed_clone; commit
  blocked "Q='$QUERY'; gh api graphql -f query=\"\$Q\""
  blocked "export Q='$QUERY' && gh api graphql -f query=\"\${Q}\""
  blocked "Q=\$(cat <<'EOF2'
$QUERY  # isn't here yet
EOF2
)
gh api graphql -f query=\"\$Q\""
  passes "Q='$QUERY'; gh api graphql -f query=\"\$QUERIES\""
}

test_multi_line_queries_and_continuations_are_found() {
  pushed_clone; commit
  blocked "gh api graphql -f query='
    mutation {
      resolveReviewThread(input:{}) { thread { id } }
    }'"
  blocked "gh api graphql \\
    -f query='$QUERY'"
  blocked "gh api graphql -F query=@- <<'EOF2'
$QUERY
EOF2"
  blocked "gh api graphql -f query=\"\$(cat <<'EOF2'
# don't
$QUERY
EOF2
)\""
}

test_the_next_line_is_another_command() {
  pushed_clone; commit
  passes "gh api user
grep resolveReviewThread file"
  passes "gh api user # resolveReviewThread
true"
  passes "cat <<'EOF2'
$REPLY_REST
EOF2"
}

test_every_call_is_judged_by_its_own_cd() {
  pushed_clone
  git -C "$T/clone" worktree add -q -b side "$T/side"
  git -C "$T/clone" worktree add -q -b even "$T/even"
  git -C "$T/even" push -q origin even
  blocked "cd $T/even && $REPLY_REST && cd $T/side && $REPLY_REST"; expect_contains "$ERR" "branch side"
  blocked "cd $T/side && $REPLY_REST; cd $T/even && $REPLY_REST"; expect_contains "$ERR" "branch side"
  passes "cd $T/even && $REPLY_REST && cd $T/side && git status"
  passes "x=\$(cd $T/side && pwd); $REPLY_REST" "$T/even"
}
