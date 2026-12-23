#!/bin/bash
# PreToolUse on Bash: a `gh api` call that replies to a review comment or resolves a review thread is
# blocked while its branch was never pushed or has commits its push target lacks, since the reply
# would point at a fix nobody can see. Runs before every Bash call, so anything else leaves at once.
input=$(cat)
[[ $input == *gh*api* ]] || exit 0
[[ $input == *resolveReviewThread* || $input == *addPullRequestReviewThreadReply* || $input == *replies* ]] || exit 0

{ read -r -d '' cwd; read -r -d '' command; } < <(jq -j '.cwd // "", "\u0000", .tool_input.command // "", "\u0000"' <<<"$input")

# Hide ; & | inside quotes, so a quoted `a | b` does not end a command and quoted text does not start one.
masked="" quote=""
for ((i = 0; i < ${#command}; i++)); do
  c=${command:i:1}
  if [ "$c" = "\\" ] && [ "$quote" != "'" ]; then masked+=${command:i:2}; i=$((i + 1)); continue; fi
  if [ -z "$quote" ]; then
    [[ $c == [\'\"] ]] && quote=$c
  elif [ "$c" = "$quote" ]; then
    quote=""
  else
    case $c in ';') c=$'\x01' ;; '&') c=$'\x02' ;; '|') c=$'\x03' ;; esac
  fi
  masked+=$c
done

# Where a command starts: the beginning, after a separator, after `do`, `then` and the like, and past `VAR=x`.
start=$'(^|[;&|(\n{])[[:space:]]*((do|then|else|time|!)[[:space:]]+)*([A-Za-z_][A-Za-z_0-9]*=[^[:space:];&|]*[[:space:]]+)*'
write="${start}gh[[:space:]]+api[[:space:]][^;&|]*(resolveReviewThread|addPullRequestReviewThreadReply|pulls/[^/[:space:]]+/comments/[^/[:space:]]+/replies)"
[[ $masked =~ $write ]] || exit 0
rest=${masked%%"${BASH_REMATCH[0]}"*}

# The directory the call runs in: the last `cd` before it, each resolved from the one before.
dir=$cwd
cd_call="${start}cd[[:space:]]+(\"[^\"]*\"|'[^']*'|[^[:space:];&|)]+)"
while [[ $rest =~ $cd_call ]]; do
  path=${BASH_REMATCH[5]}
  rest=${rest#*"${BASH_REMATCH[0]}"}
  path=${path#[\"\']} path=${path%[\"\']}
  path=${path//$'\x01'/;} path=${path//$'\x02'/&} path=${path//$'\x03'/|}
  case $path in
    "~" | "~/"*) path=$HOME${path#"~"} ;;
    '$HOME' | '$HOME/'*) path=$HOME${path#'$HOME'} ;;
  esac
  [[ $path == /* ]] && dir=$path || dir=$dir/$path
done

# No branch here (no repo, detached HEAD, a directory that does not exist): nothing to judge.
branch=$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null) || exit 0
# The push target, else origin/<branch>: a branch cut from origin/main may still track origin/main,
# which says nothing about whether it was pushed.
if ! target=$(git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{push}' 2>/dev/null); then
  target=""
  git -C "$dir" rev-parse --verify -q "refs/remotes/origin/$branch" >/dev/null 2>&1 && target=origin/$branch
fi
if [ -z "$target" ]; then
  why="was never pushed"
else
  ahead=$(git -C "$dir" rev-list --count "$target..HEAD" 2>/dev/null) || exit 0
  [ "$ahead" -gt 0 ] || exit 0
  why="is $ahead commit(s) ahead of $target"
fi
echo "Review reply/resolve blocked: branch $branch in $dir $why. Push in its own call, confirm it went through, then reply and resolve." >&2
exit 2
