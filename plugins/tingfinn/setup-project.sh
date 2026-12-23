#!/bin/bash
# Gives the repo of the current checkout the GitHub project tingfinn reads Status and Priority from: the
# lowest-numbered open project linked to it, created when there is none, with both single-select fields and every
# open issue on it. Adds only what is missing: a set status or priority stays. Needs gh and jq.
set -euo pipefail
shopt -s inherit_errexit

die() { echo "setup-project: $*" >&2; exit 1; }

for c in gh jq; do command -v "$c" >/dev/null || die "$c is not installed"; done

# A token without scopes of its own (fine-grained) has no such header; GitHub then judges each call.
headers=$(gh api -i user) || die "gh cannot reach GitHub; try: gh auth status"
scopes=$(grep -i '^x-oauth-scopes:' <<<"$headers" | tr -d ' \r' | cut -d: -f2- || true)
if grep -qi '^x-oauth-scopes:' <<<"$headers" && [[ ",$scopes," != *,project,* ]]; then
  die "the gh token lacks the project scope; run: gh auth refresh -s project"
fi

# The option names are read by tracker.ParseStatus and tracker.ParsePriority.
status_options='[["Backlog","GRAY"],["Todo","BLUE"],["In progress","YELLOW"],["Review","ORANGE"],
  ["Ready to deploy","PINK"],["Done","PURPLE"],["Won'\''t do","RED"]]'
priority_options='[["Critical","RED"],["High","ORANGE"],["Medium","YELLOW"],["Low","GRAY"]]'

# graphql QUERY JQ-ARGS...: each --arg/--argjson is a variable of the query; prints the answer's data.
graphql() {
  local query=$1
  shift
  jq -n "$@" --arg query "$query" '{query: $query, variables: ($ARGS.named | del(.query))}' |
    gh api graphql --input - | jq -c .data
}

repo=$(gh repo view --json id,name,nameWithOwner,owner) || die "no GitHub repository here"
repo_id=$(jq -r .id <<<"$repo")
full=$(jq -r .nameWithOwner <<<"$repo")
owner=${full%/*} name=${full#*/}

project_fields='id number closed url fields(first:50){nodes{... on ProjectV2FieldCommon{id name dataType}
  ... on ProjectV2SingleSelectField{options{id name color description}}}}'

# The project tingfinn reads (internal/gh): the lowest-numbered open one linked to the repo.
data=$(graphql "query(\$owner:String!,\$name:String!){repository(owner:\$owner,name:\$name){
  projectsV2(first:50,orderBy:{field:NUMBER,direction:ASC}){nodes{$project_fields}}}}" \
  --arg owner "$owner" --arg name "$name")
project=$(jq -c '[.repository.projectsV2.nodes[] | select(.closed | not)][0] // empty' <<<"$data")

# Before any write: a field of the same name but another kind cannot take the options.
for f in Status Priority; do
  [ -z "$project" ] || jq -e --arg f "$f" 'all(.fields.nodes[] | select((.name // "" | ascii_downcase) == ($f | ascii_downcase));
    .dataType == "SINGLE_SELECT")' <<<"$project" >/dev/null ||
    die "the project's $f field is not single-select; rename or delete it, then run this again"
done

if [ -z "$project" ]; then
  data=$(graphql "mutation(\$owner:ID!,\$title:String!,\$repository:ID!){createProjectV2(input:{ownerId:\$owner,
    title:\$title,repositoryId:\$repository}){projectV2{$project_fields}}}" \
    --arg owner "$(jq -r .owner.id <<<"$repo")" --arg title "$name" --arg repository "$repo_id")
  project=$(jq -c .createProjectV2.projectV2 <<<"$data")
  echo "Created a project and linked it to $full."
fi
project_id=$(jq -r .id <<<"$project")

selected='... on ProjectV2SingleSelectField{id name options{id name color description}}'

# ensure_field NAME WANTED: prints the field, after adding the field or the options it lacks. Updating a field
# replaces its options, so each existing one goes back with its id, which keeps the values set on items.
ensure_field() {
  local field options
  field=$(jq -c --arg f "$1" '[.fields.nodes[] | select((.name // "" | ascii_downcase) == ($f | ascii_downcase))][0] // empty' <<<"$project")
  # norm is tracker.norm, plus "Ready to deploy" for ready_deploy.
  options=$(jq -c --argjson wanted "$2" '
    def norm: .name | ascii_downcase | gsub("[ _'\''’]"; "") | if . == "readytodeploy" then "readydeploy" else . end;
    (.options // []) as $have
    | [$wanted[] | {name: .[0], color: .[1], description: ""}] as $want
    | if ($want | map(norm)) - ($have | map(norm)) == [] then empty else
        [$want[] | . as $w | first($have[] | select(norm == ($w | norm))) // $w] as $known
        | $known + ($have - $known)
      end' <<<"${field:-null}")
  if [ -z "$field" ]; then
    field=$(graphql "mutation(\$project:ID!,\$name:String!,\$options:[ProjectV2SingleSelectFieldOptionInput!]!){
      createProjectV2Field(input:{projectId:\$project,dataType:SINGLE_SELECT,name:\$name,singleSelectOptions:\$options}){
      projectV2Field{$selected}}}" --arg project "$project_id" --arg name "$1" --argjson options "$options" |
      jq -c .createProjectV2Field.projectV2Field)
    echo "Added the $1 field." >&2
  elif [ -n "$options" ]; then
    field=$(graphql "mutation(\$field:ID!,\$options:[ProjectV2SingleSelectFieldOptionInput!]!){
      updateProjectV2Field(input:{fieldId:\$field,singleSelectOptions:\$options}){projectV2Field{$selected}}}" \
      --arg field "$(jq -r .id <<<"$field")" --argjson options "$options" |
      jq -c .updateProjectV2Field.projectV2Field)
    echo "Added the missing $1 options." >&2
  fi
  echo "$field"
}

status=$(ensure_field Status "$status_options")
ensure_field Priority "$priority_options" >/dev/null

# The label that marks an issue ready for an agent: the repo's triage doc may map it to another.
label=ready-for-agent
doc="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/docs/agents/triage-labels.md"
if [ -f "$doc" ]; then
  mapped=$(awk -F'|' '{ gsub(/[`]/, ""); for (i = 2; i <= 3; i++) gsub(/^[ \t]+|[ \t]+$/, "", $i) }
    $2 == "ready-for-agent" { print $3; exit }' "$doc")
  label=${mapped:-$label}
fi

# option NAME: the id of the status option that reads as NAME.
option() {
  jq -r --arg n "$1" 'first(.options[] | select((.name | ascii_downcase | gsub("[ _'\''’]"; "")) == $n)).id' <<<"$status"
}
todo=$(option todo) backlog=$(option backlog)

added=0 set=0 after=null
while :; do
  data=$(graphql 'query($owner:String!,$name:String!,$status:String!,$after:String){repository(owner:$owner,name:$name){
    issues(first:100,after:$after,states:[OPEN]){pageInfo{hasNextPage endCursor} nodes{id labels(first:100){nodes{name}}
    projectItems(first:100){nodes{id project{id} status:fieldValueByName(name:$status){
    ... on ProjectV2ItemFieldSingleSelectValue{optionId}}}}}}}}' \
    --arg owner "$owner" --arg name "$name" --arg status "$(jq -r .name <<<"$status")" --argjson after "$after")
  # A line per issue that lacks something: its id, its item ("-" for none) and whether it is ready.
  missing=$(jq -r --arg project "$project_id" --arg label "$label" '.repository.issues.nodes[]
    | first(.projectItems.nodes[] | select(.project.id == $project)) // {id: "-"} as $item
    | select($item.status == null)
    | [.id, $item.id, any(.labels.nodes[]; (.name | ascii_downcase) == ($label | ascii_downcase))] | @tsv' <<<"$data")
  while IFS=$'\t' read -r issue item ready; do
    [ -n "$issue" ] || continue
    if [ "$item" = - ]; then
      item=$(graphql 'mutation($project:ID!,$content:ID!){addProjectV2ItemById(input:{projectId:$project,contentId:$content}){item{id}}}' \
        --arg project "$project_id" --arg content "$issue" | jq -r .addProjectV2ItemById.item.id)
      added=$((added + 1))
    fi
    value=$backlog
    [ "$ready" != true ] || value=$todo
    graphql 'mutation($project:ID!,$item:ID!,$field:ID!,$option:String!){updateProjectV2ItemFieldValue(input:{
      projectId:$project,itemId:$item,fieldId:$field,value:{singleSelectOptionId:$option}}){clientMutationId}}' \
      --arg project "$project_id" --arg item "$item" --arg field "$(jq -r .id <<<"$status")" --arg option "$value" >/dev/null
    set=$((set + 1))
  done <<<"$missing"
  [ "$(jq -r .repository.issues.pageInfo.hasNextPage <<<"$data")" = true ] || break
  after=$(jq -c .repository.issues.pageInfo.endCursor <<<"$data")
done

echo "Added $added issues, set $set statuses: $(jq -r .url <<<"$project")"
