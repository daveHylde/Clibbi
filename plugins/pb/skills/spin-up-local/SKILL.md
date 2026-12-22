---
name: spin-up-local
description: "Run the current branch locally for the user to test (deps, backends, frontend). Use on spin up, start or run locally."
---

The **deliverable** is a running stack built from the current branch's worktree, left running for the user, plus a report of URLs and logs. The `stop-local` skill tears it down. You start it; the user tests it.

**Local wins:** if the repo has its own `spin-up-local` skill (`.claude/skills/`), follow that instead.

## 1. Find the recipe

The **checkout** is `git rev-parse --show-toplevel` from the current directory: the worktree of the branch to test. Every command runs from it, never from the main checkout or another worktree.

The **recipe** is the repo's documented way to run locally. Read, in order, until you have the containers, the services, their start commands and their URLs: `AGENTS.md`/`CLAUDE.md` pointers, a local-dev doc (`docs/dev/local-dev.md`, `CONTRIBUTING.md`, `README.md`), then the environment itself (compose files, `Makefile`/`justfile`/`Taskfile`, `package.json` scripts, `Properties/launchSettings.json`, an Aspire AppHost, `Procfile`). The docs beat your guesses on ports, profiles, env vars and project names.

Pick the **set** to start: the dependencies plus the services a user needs to exercise the branch's change. Default to the docs' core set (API, frontend, background worker); add an optional service only when `git diff --stat origin/<default>...HEAD` touches it.

## 2. Dependencies (Docker)

1. `docker info` fails → `systemctl start docker`; when that needs a password, have the user run `! sudo systemctl start docker`, then continue.
2. `docker compose up -d` the documented files, from the documented directory, with the documented project name (its `.env` often sets it). Containers already up are shared with other worktrees: reuse them as they are.
3. Wait until every container is `healthy` or, without a healthcheck, its port accepts connections (`docker compose ps`), with a timeout of a few minutes.
4. Run the setup the recipe lists for a fresh or changed branch: dependency install (`bun install`, `npm ci`, …), migrations, seed data, codegen. Skip what the app does itself on startup.

Containers stay up afterwards; `down` is the user's call.

## 3. Ports

Before starting each service, check its port: `ss -ltnp "sport = :<port>"`.

- Free → start it.
- Held by this branch's earlier run (its PID in the state dir) → stop that service as the `stop-local` skill does, then start fresh so the latest code runs.
- Held by anything else (another worktree, another session, the user's IDE) → ask the user: stop it, or skip this service. Its process is not yours to kill unasked.

## 4. Start the services

The **state dir** is `${XDG_STATE_HOME:-$HOME/.local/state}/spin-up-local/<repo>/<branch>` (`/` in the branch → `-`). Start each service detached in its own process group, so it outlives the tool call and stops as a unit. The service's shell records its own pid, which is the group id; `$!` would be `setsid`'s short-lived parent:

```bash
checkout=$(git rev-parse --show-toplevel); state=${XDG_STATE_HOME:-$HOME/.local/state}/spin-up-local/<repo>/<branch>; mkdir -p "$state"
cd "$checkout/<dir>" && setsid -f sh -c 'echo $$ > "$0"; exec "$@"' "$state/<svc>.pid" <cmd> <args…> > "$state/<svc>.log" 2>&1 < /dev/null
```

Start backends before the frontend. Then wait for each to be **ready**, with a timeout near its expected startup (a cold .NET or JVM build: a few minutes):

- HTTP service → `curl` its URL or health/version endpoint until it answers.
- Worker without a port → its log shows the startup line and the process is alive (`kill -0`).

Not ready by the timeout, or the process died → read the tail of its log, fix what is local and obvious (missing install, unapplied migration, stale port), and retry. After three failed tries, stop and report the error with the log excerpt.

## 5. Check

Each service runs this branch's code: `readlink /proc/<pid>/cwd` sits inside the checkout (follow child processes: `pgrep -g <pgid>`). Open nothing in the browser yourself unless asked.

## 6. Tunnel to the user's machine

When the user works on this machine over SSH, its `localhost` URLs do not open in their browser. A tunnel run on their machine forwards each port to the same port there, so the URLs, and the auth redirects that name `localhost`, work unchanged.

1. **Their machine.** The user's SSH logins are `who` lines for `$USER` ending in `(<address>)`; none → skip this step (they sit at this machine). Their **client** is the `herdr machine list` entry whose address resolves (`getent hosts`) to that address; several logins → the newest. No match, `HERDR_ENV` unset or `herdr --machine <label> workspace list` failing → no client.
2. **Ask** through `AskUserQuestion`: open a tunnel from `<label>` for the started services' HTTP ports? No → skip.
3. **This machine's address** as the client sees it: the local address of the client's SSH connection, `ss -Htn state established "( sport = :22 )" | awk -v c=<client address> '$4 ~ "^"c":" {sub(/:[0-9]+$/,"",$3); print $3; exit}'`.
4. **Open** a tab on the client and run the tunnel in it, one `-L` per port; keep the tab id in `$state/tunnel` as `<label> <tab id>`:

   ```bash
   r=$(herdr --machine <label> tab create --label "tunnel <repo> <branch>" --no-focus)
   echo "<label> $(jq -r .result.tab.tab_id <<<"$r")" > "$state/tunnel"
   herdr --machine <label> pane run "$(jq -r .result.root_pane.pane_id <<<"$r")" \
     "ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -L <port>:localhost:<port> … <this machine's address>"
   ```

5. **Check** after a few seconds: `herdr --machine <label> pane read <pane id> --lines 20` shows no error, and `ssh <client address> curl -s -o /dev/null -w '%{http_code}' http://localhost:<port>/` answers per port. A port the client already uses fails the forward: close the tab, `rm "$state/tunnel"`, and report the port. No client in 1, or the tab cannot be opened → report the `ssh -N -L …` command for the user to run.

## 7. Report

- URLs per service (with a tunnel: `localhost` on `<label>`), and any login or auth-bypass note from the docs.
- Log paths: `$state/*.log`.
- Tear down with `/stop-local`.
- What you skipped or could not start, and why.
