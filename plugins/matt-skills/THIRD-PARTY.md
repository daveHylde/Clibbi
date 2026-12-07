# Matt Pocock's skills

- Source: <https://github.com/mattpocock/skills>
- License: MIT, Copyright (c) 2026 Matt Pocock — full text in [`skills/LICENSE`](skills/LICENSE)
- Vendored commit: `fe3b143d813e0d9f0b22531e4e4c5f239745d643` (2026-11-30, upstream v1.3.2)
- Vendored into: `skills/`

The whole maintained suite ships verbatim: `engineering/`, `productivity/`, `misc/` and
`in-progress/`, 40 skills, as a snapshot. Upstream's `deprecated/` suite is left out on purpose:
those workflows are dead upstream and would only mislead the model.

Skills are copied unmodified, under their upstream names, with no edits inside a vendored skill and no
Clibbi copies or wrappers elsewhere.
`ci/check-matt-skills.sh` fails when `skills/` differs from upstream at the commit above.

## Refreshing the snapshot

Refresh to a newer upstream commit from the repository root:

```bash
rm -rf /tmp/mp-skills && git clone https://github.com/mattpocock/skills /tmp/mp-skills
git -C /tmp/mp-skills checkout <commit>       # the upstream commit to vendor
cd plugins/matt-skills
rm -rf skills/engineering skills/productivity skills/misc skills/in-progress
git -C /tmp/mp-skills archive HEAD \
	skills/engineering skills/productivity skills/misc skills/in-progress |
	tar -x -C skills --strip-components=1
cp /tmp/mp-skills/LICENSE skills/LICENSE
cd ../..
```

Then update the commit above, run `ci/check-matt-skills.sh`, bump the plugin version and add the
CHANGELOG entry, all in the same commit, so shipped skills never drift silently.
