#!/bin/bash
# PreToolUse on Bash: a `gh api` call that replies to a review comment or resolves a review thread is
# blocked while its branch was never pushed or has commits its push target lacks, since the reply
# would point at a fix nobody can see. Runs before every Bash call, so anything else leaves at once.
input=$(cat)
[[ $input == *gh*api* ]] || exit 0
[[ $input == *resolveReviewThread* || $input == *addPullRequestReviewThreadReply* || $input == *replies* ]] || exit 0

{ read -r -d '' cwd; read -r -d '' command; } < <(jq -j '.cwd // "", "\u0000", .tool_input.command // "", "\u0000"' <<<"$input")

# The shell words of the command, read as far as this needs: one line `cd <path>`, `call` (a gh api write), `(` or `)`
# (a subshell, whose cd ends with it) in running order. Quoted text and heredoc bodies are arguments, not commands.
read -r -d '' tokenize <<'AWK'
{ s = s (NR > 1 ? "\n" : "") $0 }
END { len = length(s); pos = 1; parse("") }

function sub_shell(closer) { print "("; parse(closer); print ")" }

# Reads commands from pos until the unquoted closer, or the end. words, docs: this level's command and open heredocs.
function parse(closer,    words, docs, n, nd, w, has, q, c, nx, from, d, line, body) {
  while (pos <= len) {
    c = substr(s, pos, 1); nx = substr(s, pos + 1, 1)
    if (q == "'") { if (c == q) q = ""; else w = w c; pos++; continue }
    if (c == "\\") {
      if (nx != "\n") { w = w (q == "\"" && nx !~ /[$`"\\]/ ? c : "") nx; has = 1 }
      pos += 2; continue
    }
    if (q == "$") { if (c == "'") q = ""; else w = w c; pos++; continue }
    if ((c == "$" && nx == "(") || (c == "`" && closer != "`")) {
      from = pos; pos += (c == "$" ? 2 : 1); sub_shell(c == "$" ? ")" : "`")
      w = w substr(s, from, pos - from); has = 1; continue
    }
    if (q == "\"") { if (c == q) q = ""; else w = w c; pos++; continue }
    if (c == closer) { pos++; break }
    if (c == "'" || c == "\"") { q = c; has = 1; pos++; continue }
    if (c == "$" && nx == "'") { q = "$"; has = 1; pos += 2; continue }
    if (c == "#" && !has) { while (pos <= len && substr(s, pos, 1) != "\n") pos++; continue }
    if (c == "<" && nx == "<" && substr(s, pos + 2, 1) != "<") {
      pos += 2
      if (match(substr(s, pos), /^-?[ \t]*[\\"']?[A-Za-z_0-9.-]+["']?/)) {
        d = substr(s, pos, RLENGTH); pos += RLENGTH; gsub(/^-?[ \t]*|[\\"']/, "", d); docs[++nd] = d
      }
      continue
    }
    if (c == " " || c == "\t" || c == "<" && nx == "<") {
      if (has) words[++n] = w
      w = ""; has = 0; pos += (c == "<" ? 3 : 1); continue
    }
    if (c ~ /[;|()\n]/ || (c == "&" && nx != ">" && substr(s, pos - 1, 1) !~ /[<>]/)) {
      if (has) words[++n] = w
      w = ""; has = 0; pos++
      if (c == "\n") {
        for (d = 1; d <= nd; d++) {
          body = ""
          while (pos <= len) {
            line = substr(s, pos); sub(/\n.*/, "", line); pos += length(line) + 1
            sub(/^\t+/, "", line)
            if (line == docs[d]) break
            body = body line "\n"
          }
          words[++n] = body
        }
        nd = 0
      }
      command(words, n); n = 0
      if (c == "(") sub_shell(")")
      continue
    }
    w = w c; has = 1; pos++
  }
  if (has) words[++n] = w
  command(words, n)
}

function writes(text) {
  return text ~ /resolveReviewThread|addPullRequestReviewThreadReply|pulls\/[^\/]+\/comments\/[^\/]+\/replies/
}

# keep: notes a `NAME=value` word, so a later "$NAME" can be followed to it.
function keep(word,    at) { at = index(word, "="); held[substr(word, 1, at - 1)] = writes(substr(word, at + 1)) }

function command(words, n,    i, j, name) {
  for (i = 1; i <= n; i++)
    if (words[i] ~ /^[A-Za-z_][A-Za-z_0-9]*=/) keep(words[i])
    else if (words[i] !~ /^(if|then|elif|else|while|until|do|time|!|\{)$/) break
  if (words[i] ~ /^(export|local|declare|readonly)$/)
    for (j = i + 1; j <= n; j++) if (words[j] ~ /^[A-Za-z_][A-Za-z_0-9]*=/) keep(words[j])
  if (words[i] == "cd" && i < n) {
    for (j = i + 1; j < n && words[j] ~ /^-[-LP]$/; j++) ;
    if (words[j] !~ /\n/) print "cd " words[j]
    return
  }
  if (words[i] ~ /^(timeout|env|nohup|command|exec|nice|stdbuf|sudo|xargs)$/)
    for (j = i + 1; j < n; j++) if (words[j] == "gh") { i = j; break }
  if (words[i] != "gh" || words[i + 1] != "api") return
  for (j = i + 2; j <= n; j++) {
    if (writes(words[j])) { print "call"; return }
    for (name in held)
      if (held[name] && words[j] ~ ("\\$([{]" name "[}]|" name "([^A-Za-z_0-9]|$))")) { print "call"; return }
  }
}
AWK

# judge DIR: blocks when the branch checked out there has work its push target lacks.
judge() {
  local dir=$1 branch target ahead why
  # No branch here (no repo, detached HEAD, a directory that does not exist): nothing to judge.
  branch=$(git -C "$dir" symbolic-ref -q --short HEAD 2>/dev/null) || return 0
  # The push target, else origin/<branch>: a branch cut from origin/main may still track origin/main,
  # which says nothing about whether it was pushed.
  if ! target=$(git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{push}' 2>/dev/null); then
    target=""
    git -C "$dir" rev-parse --verify -q "refs/remotes/origin/$branch" >/dev/null 2>&1 && target=origin/$branch
  fi
  if [ -z "$target" ]; then
    why="was never pushed"
  else
    ahead=$(git -C "$dir" rev-list --count "$target..HEAD" 2>/dev/null) || return 0
    [ "$ahead" -gt 0 ] || return 0
    why="is $ahead commit(s) ahead of $target"
  fi
  echo "Review reply/resolve blocked: branch $branch in $dir $why. Push in its own call, confirm it went through, then reply and resolve." >&2
  exit 2
}

# Each call is judged in the directory it runs in: the last `cd` before it, each resolved from the one before.
dir=$cwd dirs=()
while IFS= read -r line; do
  case $line in
    "(") dirs+=("$dir") ;;
    ")") [ ${#dirs[@]} -eq 0 ] || { dir=${dirs[-1]}; unset 'dirs[-1]'; } ;;
    "cd "*)
      path=${line#cd }
      case $path in
        "~" | "~/"*) path=$HOME${path#"~"} ;;
        '$HOME' | '$HOME/'*) path=$HOME${path#'$HOME'} ;;
      esac
      [[ $path == /* ]] && dir=$path || dir=$dir/$path ;;
    call) judge "$dir" ;;
  esac
done < <(awk "$tokenize" <<<"$command")
exit 0
