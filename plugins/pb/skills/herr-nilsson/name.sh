#!/usr/bin/env bash
# name.sh <repo|owner/repo>: print herr-nilsson's agent and mailbox name for that repo, `herr-nilsson-<repo>` with
# <repo> lowercased and every character outside [a-z0-9_-] turned into `-` (what herdr and mail.sh accept).
[ $# -eq 1 ] || { echo "usage: name.sh <repo|owner/repo>" >&2; exit 2; }
name=${1##*/} name=${name,,}
printf 'herr-nilsson-%s\n' "${name//[!a-z0-9_-]/-}"
