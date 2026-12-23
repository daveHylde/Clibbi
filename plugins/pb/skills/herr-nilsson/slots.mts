#!/usr/bin/env -S node --experimental-strip-types --disable-warning=ExperimentalWarning
// slots.mts: the slot command, the one place with the slot rules (docs/adr/0001-slots-decide-not-machine-load.md).
// Only free slots, the limit on unfinished specs and the user's pause line decide what starts.
//
//   slots.mts status [--json]                                  used and total spec, agent and heavy slots, and the
//                                                              unfinished specs with their limit; a count not made is left out
//   slots.mts claim spec --spec <n|KEY> [--repo <owner/name>] [--started]
//                                                              take a spec slot for a spec about to start; --started for
//                                                              one that has started, which no limit holds. Refused, saying
//                                                              why: 3 no free spec slot, 4 limit on unfinished specs,
//                                                              5 unfinished specs cannot be counted
//   slots.mts release spec --spec <n|KEY> [--repo <owner/name>]
//   slots.mts report --pid <n>                                 a Claude Code hook's input on stdin: who stopped working in
//                                                              the session of process <n> (slot-hook.sh)
//   slots.mts gate --pid <n>                                   the same, for a hook an agent can be held at: passes, or
//                                                              exit 3 while it waits for an agent slot, or its spec for
//                                                              a spec slot, saying which
//   slots.mts pause [--repo <owner/name>]                      "paused: <why>" from the repo's standing orders, else nothing
//   slots.mts line turn heavy --pid <n> --id <s> --held <n> [--slots <n>] [--waited <seconds>]
//                                                              `heavy` asks who is next: "next <slots>" or
//                                                              "wait <slots> <ahead>". It gives no heavy slot: `heavy`
//                                                              takes its flock, so no more run than there are slots
//   slots.mts line leave heavy --pid <n> --id <s>              the job has its slot: it is running until its process ends
//
// Exit 1: the slots cannot be read. Exit 2: bad arguments. --repo defaults to the origin remote here.
//
// A spec holds a spec slot while its session or one of its subagents works, and for 2 minutes after the last of them
// stopped or after the claim. A heavy job of the spec that waits or runs counts as working. That is worked out whenever the records are read: no daemon. Work never takes a slot back
// by itself once it is free; a claim or the gate does. A session is a spec's by PB_SPEC, which the dispatcher and
// `spec-owner` set on its tab, else by its herdr name, spec<n|key>-owner or spec<n|key>-t<ticket>.
// The numbers come from ${XDG_CONFIG_HOME:-~/.config}/slots/<hostname>.json, read at every use. The records are in
// ${XDG_STATE_HOME:-~/.local/state}/slots, shared with Pibbi on the same machine and changed under one flock (line.json
// also under line.lock), so their
// formats cannot change alone (times in epoch ms, `start` the process's start time):
//   specs.json  [{"repo", "spec", "at"}]                                       the spec slots held
//   slots.json  [{"kind": "agent", "pid", "id", "start", "who", "subagent"}]   the working agents
//   line.json   [{"kind", "pid", "id", "start", "since", "seen", "who", "subagent", "slots", "running"}]  who waits
//
// An agent slot is a record of kind "agent": a main session's id is "main", a subagent's its agent id, and "pending:<id>"
// one not started yet. A record of another kind works without a slot: a herr-nilsson's main session, which has a reserved
// slot outside the number, and every agent while PB_AGENT_SLOTS=off. turns.json is this command's own.
//
// The line's order, for agents and for heavy jobs: one that has waited 10 minutes, the longest first; the user's own sessions and
// herr-nilsson's; specs by their place in their repo's plan; the other specs; else by age. When whom a job works for or a
// plan cannot be read, the whole line is first come, first served.
// `who` is {"repo", "spec"} for a spec's agent, else "own". unfinished.json is this command's own: each repo's
// unfinished specs as last read from GitHub. Heavy slots are `heavy`'s flocks on slot.<n> in /run/heavy, else
// $XDG_RUNTIME_DIR/heavy.
// Test seams: SLOTS_NOW (epoch seconds), SLOTS_HEAVY_DIR, herdr, gh and git from PATH.
import { spawnSync } from "node:child_process";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { homedir, hostname } from "node:os";
import { join } from "node:path";

type Spec = number | string;
type Held = { repo: string; spec: Spec; at: number };
/** A spec's agent, another agent ("own"), or unknown; Pibbi also writes {repo, ticket}. */
type Who = "own" | { repo: string | null; spec?: Spec; ticket?: number } | null | undefined;
type Holder = { pid: number; start: string };
type Agent = Holder & { kind: string; id: string; who?: Who; subagent?: boolean };
type Waiter = Holder & { kind: string; id: string; since: number; seen: number; who?: Who; subagent?: boolean; running?: boolean; slots?: number };
/** What is kept about a session between its hooks. */
type Turn = Holder & { typed: boolean; schedules: string[] };
type Unfinished = Record<string, { repo: string; seen: number; at: number; specs: Spec[] }>;

const DEFAULTS = { spec: 5, agent: 12, heavy: 2, unfinishedSpecs: 10 };
const CLAIM_MS = 120_000;
/** A waiter asks every few seconds; a silent one has given up and is passed over. */
const SILENT_MS = 30_000;
const LONG_WAIT_MS = 600_000;
/** How long a repo's unfinished specs, as read from GitHub, are used. */
const COUNT_MS = 300_000;
const SESSION = /^spec([1-9]\d*|[a-z][a-z0-9]*-[1-9]\d*)-(?:owner|t[\w-]+)$/;
const SPEC = /^#?([1-9]\d*|[A-Za-z][A-Za-z0-9]*-[1-9]\d*)$/;
const SPEC_BRANCH = /^([1-9]\d*|[a-z][a-z0-9]*-[1-9]\d*)-/i;
/** The tools whose call starts a subagent, which takes over the caller's slot. */
const LENDS = new Set(["Agent", "Task", "Workflow"]);
/** A herr-nilsson's herdr name: its main session has a reserved slot, outside the machine's number. */
const RESERVED = /^herr-nilsson(-[\w.-]+)?$/;
/** How the prompts begin that no user typed: Claude Code's own, and those this repo's code types into a pane. */
const AUTOMATIC = [
	// A background task or subagent reporting back, and messages from other sessions.
	/^(Another Claude session sent a message:\s*)?<(task-notification|cross-session-message|teammate-message|agent-message)\b/,
	/^Another Claude session sent a message:/,
	// mail.sh and takeover.sh: `from <name>: `, `From <name>: `, `from merge-train (<repo>): `.
	/^from [\w.-]+( \([^)\n]*\))?: /i,
	// What the user does on tingfinn's board, told to the session.
	/^user( answers ▶|:| about) /,
	// ci-watch.sh.
	/^ci #\d+: /,
	// dispatch.sh's kickoff.
	/^\/implement-spec \S+.* — started by /,
];
const USAGE =
	"usage: slots.mts status [--json] | claim|release spec --spec <n|KEY> [--repo <owner/name>] [--started] | report|gate --pid <n> | pause [--repo <owner/name>] | line turn heavy --pid <n> --id <s> --held <n> [--slots <n>] [--waited <seconds>] | line leave heavy --pid <n> --id <s>";

const env = process.env;
const now = env.SLOTS_NOW ? Number(env.SLOTS_NOW) * 1000 : Date.now();
const store = join(env.XDG_STATE_HOME || join(homedir(), ".local", "state"), "slots");

const specOf = (text: string): Spec => (/^\d+$/.test(text) ? Number(text) : text.toUpperCase());
const keyOf = (repo: string, spec: Spec) => `${repo}#${spec}`.toLowerCase();
/** The key of the spec an agent works for, if any. */
const specKey = (who: Who) => (who && who !== "own" && who.repo && who.spec !== undefined ? keyOf(who.repo, who.spec) : undefined);
/** A spec key as it is read: `o/r#42`, `o/r ABC-22`. */
const named = (key: string) => key.replace(/#([a-z].*)$/, (_, track: string) => ` ${track.toUpperCase()}`);

function machine(): typeof DEFAULTS {
	const file = join(env.XDG_CONFIG_HOME || join(homedir(), ".config"), "slots", `${hostname()}.json`);
	try {
		const read = JSON.parse(readFileSync(file, "utf8"));
		for (const name of Object.keys(DEFAULTS))
			if (!Number.isInteger(read?.[name]) || read[name] < 0) throw new Error(`"${name}" must be a whole number of 0 or more`);
		return read;
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code !== "ENOENT") {
			const { spec, agent, heavy, unfinishedSpecs } = DEFAULTS;
			console.error(`slots: ${file}: ${(error as Error).message}; using ${spec} spec, ${agent} agent, ${heavy} heavy, ${unfinishedSpecs} unfinished specs`);
		}
		return DEFAULTS;
	}
}

function originRepo(cwd?: string): string | undefined {
	const git = spawnSync("git", ["remote", "get-url", "origin"], { cwd, encoding: "utf8", timeout: 5000 });
	return /[:/]([^/:]+\/[^/]+?)(\.git)?$/.exec(git.stdout?.trim() ?? "")?.[1];
}

function read<T>(name: string, none: T): T {
	try {
		return JSON.parse(readFileSync(join(store, name), "utf8"));
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return none;
		throw new Error(`${join(store, name)}: ${(error as Error).message}`);
	}
}

/** The process's start time, so that a later process with the same PID holds nothing; undefined once it has ended. */
function startTime(pid: number): string | undefined {
	let stat: string;
	try {
		stat = readFileSync(`/proc/${pid}/stat`, "utf8");
	} catch {
		return undefined;
	}
	const [state, ...fields] = stat.slice(stat.lastIndexOf(")") + 2).split(" "); // the name before ")" may hold spaces
	return state === "Z" || state === "X" ? undefined : fields[18];
}

/** A list of the store, without the entries whose process has ended. */
function list<T extends Holder>(name: string): T[] {
	const all = read<T[]>(name, []);
	if (!Array.isArray(all)) throw new Error(`${join(store, name)}: not a list`);
	return all.filter((entry) => startTime(entry.pid) === entry.start);
}

function write(name: string, value: unknown): void {
	const file = join(store, name);
	writeFileSync(`${file}.new.${process.pid}`, JSON.stringify(value));
	renameSync(`${file}.new.${process.pid}`, file); // a reader never sees half a file
}

function storedSpecs(): Held[] {
	const stored = read<Held[]>("specs.json", []);
	if (!Array.isArray(stored)) throw new Error(`${join(store, "specs.json")}: not a list`);
	return stored;
}

/** Runs `run` with no other holder of the store's file `name` in between. */
function locked<T>(name: string, run: () => T): T {
	mkdirSync(store, { recursive: true, mode: 0o700 });
	const lock = openSync(join(store, name), "a");
	try {
		if (spawnSync("flock", ["-w", "30", "3"], { stdio: ["ignore", "ignore", "inherit", lock] }).status !== 0)
			throw new Error(`could not lock ${join(store, name)}`);
		return run();
	} finally {
		closeSync(lock);
	}
}

/** Changes the line, without the dead, under the lock every writer of it takes. */
function editLine<T>(edit: (line: Waiter[]) => T): T {
	return locked("line.lock", () => {
		const line = list<Waiter>("line.json");
		const result = edit(line);
		write("line.json", line);
		return result;
	});
}

/** Whether a waiter still asks, or runs the heavy job it asked for. */
const alive = (waiter: Waiter) => waiter.running || now - waiter.seen < SILENT_MS;

/**
 * Runs `edit` under the store's lock. `held` are the spec slots in use now, by key: those claimed less than 2 minutes ago
 * and those that one of `agents` or a heavy job works for, renewed. `edit` may take one (set), give one back (delete) and
 * change `agents`.
 */
function change<T>(edit: (held: Map<string, Held>, agents: Agent[]) => T): T {
	return locked("lock", () => {
		const agents = list<Agent>("slots.json");
		const heavy = list<Waiter>("line.json").filter((waiter) => waiter.kind === "heavy" && alive(waiter));
		const busy = new Set([...agents, ...heavy].map((one) => specKey(one.who)));
		const held = new Map<string, Held>();
		for (const record of storedSpecs()) {
			const key = keyOf(record.repo, record.spec);
			if (busy.has(key)) held.set(key, { ...record, at: now });
			else if (now - record.at < CLAIM_MS) held.set(key, record);
		}
		const result = edit(held, agents);
		write("specs.json", [...held.values()]);
		write("slots.json", agents);
		return result;
	});
}

/** The specs without a spec slot that someone waits to work for, longest wait first. */
function wanting(line: Waiter[], held: Map<string, Held>): string[] {
	const since = new Map<string, number>();
	for (const waiter of line) {
		const key = specKey(waiter.who);
		if (!key || held.has(key) || waiter.running || now - waiter.seen >= SILENT_MS) continue;
		if (waiter.kind !== "heavy" && !waiter.subagent) continue;
		since.set(key, Math.min(waiter.since, since.get(key) ?? waiter.since));
	}
	return [...since].sort((a, b) => a[1] - b[1]).map(([key]) => key);
}

const heldBy = (held: Map<string, Held>, total: number) => `${held.size}/${total} held${held.size ? ` by ${[...held.keys()].map(named).join(", ")}` : ""}`;

/** What `gh api graphql` answers; throws when it cannot tell. */
function github(query: string, variables: Record<string, string | number>): any {
	const flags = Object.entries(variables).flatMap(([name, value]) => [typeof value === "number" ? "-F" : "-f", `${name}=${value}`]);
	const gh = spawnSync("gh", ["api", "graphql", "-f", `query=${query}`, ...flags], { encoding: "utf8", timeout: 15_000 });
	if (gh.status !== 0) throw new Error(`gh: ${(gh.error?.message ?? gh.stderr).trim()}`);
	return JSON.parse(gh.stdout).data;
}

const repoVariables = (repo: string) => ({ owner: repo.split("/")[0], name: repo.split("/")[1] });

/**
 * The repo's started specs that are not finished: a `spec/<n>-…` branch with an open PR, or with no PR and, for a GitHub
 * issue, the issue still open.
 */
function readUnfinished(repo: string): Spec[] {
	const query = `query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){refs(refPrefix:"refs/heads/spec/",first:100,after:$after){pageInfo{hasNextPage endCursor} nodes{name associatedPullRequests(first:20){nodes{state}}}}}}`;
	const open = new Set<Spec>();
	const bare = new Set<Spec>();
	let after = "";
	do {
		const { refs } = github(query, { ...repoVariables(repo), ...(after && { after }) }).repository;
		for (const ref of refs.nodes) {
			const found = SPEC_BRANCH.exec(ref.name)?.[1];
			if (!found) continue;
			const states: string[] = ref.associatedPullRequests.nodes.map((pr: { state: string }) => pr.state);
			if (states.includes("OPEN")) open.add(specOf(found));
			else if (!states.length) bare.add(specOf(found));
		}
		after = refs.pageInfo.hasNextPage ? refs.pageInfo.endCursor : "";
	} while (after);
	// A branch left behind by work that is done: its issue is closed.
	const issues = [...bare].filter((spec) => typeof spec === "number");
	if (issues.length) {
		const fields = issues.map((n) => `i${n}:issueOrPullRequest(number:${n}){...on Issue{state}}`).join(" ");
		const found = github(`query($owner:String!,$name:String!){repository(owner:$owner,name:$name){${fields}}}`, repoVariables(repo)).repository;
		for (const n of issues) if (found[`i${n}`]?.state !== "OPEN") bare.delete(n);
	}
	return [...new Set([...open, ...bare])];
}

/**
 * The keys of the unfinished specs that GitHub knows of, in `repo`, in the repos of held spec slots and in those counted
 * before; undefined when one of them cannot be read.
 */
function unfinished(repo: string | undefined): Set<string> | undefined {
	try {
		const cache = read<Unfinished>("unfinished.json", {});
		const inUse = [...(repo ? [repo] : []), ...storedSpecs().filter((held) => now - held.at < CLAIM_MS).map((held) => held.repo)];
		for (const name of inUse) cache[name.toLowerCase()] = { at: 0, specs: [], ...cache[name.toLowerCase()], repo: name, seen: now };
		for (const [key, entry] of Object.entries(cache)) {
			if (now - entry.at < COUNT_MS) continue;
			try {
				entry.specs = readUnfinished(entry.repo);
				entry.at = now;
			} catch (error) {
				if (!(error as Error).message.includes("Could not resolve to a Repository")) throw error;
				delete cache[key];
				continue;
			}
			if (!entry.specs.length && now - entry.seen >= 86_400_000) delete cache[key];
		}
		mkdirSync(store, { recursive: true, mode: 0o700 });
		write("unfinished.json", cache);
		return new Set(Object.values(cache).flatMap((entry) => entry.specs.map((spec) => keyOf(entry.repo, spec))));
	} catch (error) {
		console.error(`slots: unfinished specs cannot be counted: ${(error as Error).message}`);
		return undefined;
	}
}

/** `blocksStarted` for a Track spec, from the open issues of the repo's queue with their parents and blockers. */
function blocksStartedInTrack(repo: string, spec: string, started: Set<string>): boolean {
	try {
		const tingfinn = spawnSync(join(import.meta.dirname, "tingfinn.sh"), ["issue", "list", "--repo", repo], { encoding: "utf8", timeout: 60_000 });
		if (tingfinn.status !== 0) throw new Error((tingfinn.error?.message ?? tingfinn.stderr).trim());
		const issues: { ref: string; parent: string; blockers: string[] }[] = JSON.parse(tingfinn.stdout).issues;
		const own = new Set([spec, ...issues.filter((issue) => issue.parent === spec).map((issue) => issue.ref)]);
		return issues.some(
			(blocked) => blocked.blockers.some((ref) => own.has(ref)) && [blocked.ref, blocked.parent].some((of) => of && started.has(keyOf(repo, of))),
		);
	} catch (error) {
		console.error(`slots: what ${repo} ${spec} blocks cannot be read: ${(error as Error).message}`);
		return false;
	}
}

/** Whether the issue, or one of its tickets, blocks a started spec or one of that spec's tickets. */
function blocksStarted(repo: string, spec: Spec, started: Set<string>): boolean {
	if (typeof spec !== "number") return blocksStartedInTrack(repo, spec, started);
	const query = `fragment b on Issue{blocking(first:50){nodes{number state repository{nameWithOwner} parent{number repository{nameWithOwner}}}}} query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){issue(number:$number){...b subIssues(first:50){nodes{...b}}}}}`;
	try {
		const { issue } = github(query, { ...repoVariables(repo), number: spec }).repository;
		return [issue, ...issue.subIssues.nodes].some((own) =>
			own.blocking.nodes.some(
				(blocked: any) =>
					blocked.state === "OPEN" &&
					[blocked, blocked.parent].some((of) => of && started.has(keyOf(of.repository.nameWithOwner, of.number))),
			),
		);
	} catch (error) {
		console.error(`slots: what ${repo}#${spec} blocks cannot be read: ${(error as Error).message}`);
		return false;
	}
}

type Refusal = { code: 3 | 4 | 5; why: string };

/** Takes a spec slot for the spec, or renews its own claim; else why not. */
function claim(repo: string, spec: Spec, started: boolean): Refusal | undefined {
	const { spec: total, unfinishedSpecs: limit } = machine();
	const key = keyOf(repo, spec);
	// Asked of GitHub outside the lock. A started spec is held by no limit.
	const known = started ? undefined : unfinished(repo);
	let unblocks = false;
	if (known) {
		const all = new Set([...known, ...storedSpecs().filter((h) => now - h.at < CLAIM_MS).map((h) => keyOf(h.repo, h.spec))]);
		if (!all.has(key) && all.size >= limit) unblocks = blocksStarted(repo, spec, all);
	}
	return change((held): Refusal | undefined => {
		if (!held.has(key)) {
			const first = wanting(list<Waiter>("line.json"), held).filter((other) => other !== key);
			if (total - held.size <= first.length)
				return { code: 3, why: `no free spec slot: ${first.length && held.size < total ? `${first.map(named).join(", ")} goes first` : heldBy(held, total)}` };
			if (!started) {
				if (!known) return { code: 5, why: "unfinished specs cannot be counted" };
				const all = new Set([...known, ...held.keys()]);
				if (!all.has(key) && all.size >= limit && !unblocks) return { code: 4, why: `limit on unfinished specs (${all.size} of ${limit})` };
			}
		}
		held.set(key, { repo, spec, at: now });
		return undefined;
	});
}

function release(repo: string, spec: Spec): void {
	change((held) => held.delete(keyOf(repo, spec)));
}

/** The name herdr gives this pane's agent; "" outside herdr or without a name, undefined when herdr cannot tell. */
function herdrName(): string | undefined {
	if (!env.HERDR_PANE_ID) return "";
	try {
		const herdr = spawnSync("herdr", ["agent", "list"], { encoding: "utf8", timeout: 2000 });
		const agents: { pane_id: string; name?: string }[] = JSON.parse(herdr.stdout).result.agents;
		return agents.find((agent) => agent.pane_id === env.HERDR_PANE_ID)?.name ?? "";
	} catch {
		return undefined;
	}
}

/** Whom the session in `cwd` works for; null when that cannot be told. */
function whoFor(cwd: string | undefined, name?: string): Who {
	let found = SPEC.exec(env.PB_SPEC ?? "")?.[1];
	if (!found) {
		name ??= herdrName();
		if (name === undefined) return null;
		found = SESSION.exec(name)?.[1];
	}
	if (!found) return "own";
	const repo = originRepo(env.CLAUDE_PROJECT_DIR || cwd);
	return repo ? { repo, spec: specOf(found) } : null;
}

type Task = { id: string; type: string };
type HookInput = {
	hook_event_name?: string;
	session_id?: string;
	cwd?: string;
	agent_id?: string;
	prompt?: string;
	background_tasks?: Task[];
	session_crons?: { prompt?: string }[];
	tool_name?: string;
	tool_use_id?: string;
	tool_input?: { to?: string; task_id?: string; block?: boolean };
};

const MAIN = "main";
/** The slot taken for a subagent that has not started yet. */
const PENDING = "pending:";
/** The waiter for the subagent `caller` is about to start: a refused call made again keeps its place. */
const childOf = (caller: string) => `child:${caller}`;

/** Whether nobody typed the prompt. A scheduled prompt is told apart by the schedules the last Stop listed. */
function automatic(prompt: string, schedules: string[]): boolean {
	const scheduled = (schedule: string) => {
		const cut = schedule.indexOf("… [+");
		return cut < 0 ? prompt === schedule : prompt.startsWith(schedule.slice(0, cut));
	};
	return AUTOMATIC.some((opening) => opening.test(prompt)) || schedules.some(scheduled);
}

/** Changes what is kept about the session of process `pid`: whether the user typed its turn, and its schedules. */
function editTurn<T>(pid: number, start: string, edit: (turn: Turn) => T): T {
	const turns = list<Turn>("turns.json");
	const at = turns.findIndex((turn) => turn.pid === pid);
	const turn: Turn = at < 0 ? { pid, start, typed: false, schedules: [] } : turns.splice(at, 1)[0];
	const result = edit(turn);
	write("turns.json", [...turns, turn]);
	return result;
}

/** Records who stopped working in the session of process `pid`, from a hook's input. */
function report(pid: number, input: HookInput): void {
	const start = startTime(pid);
	if (!start) throw new Error(`no running process ${pid}`);
	const event = input.hook_event_name;
	const stops = event === "Stop" || event === "SubagentStop";
	// The tasks still in flight correct a missed start or stop.
	const tasks = stops && Array.isArray(input.background_tasks) ? input.background_tasks : undefined;
	const running = tasks?.filter((task) => task.type === "subagent" && task.id !== input.agent_id).map((task) => task.id) ?? [];
	// Asked outside the lock: it runs herdr and git.
	const who = running.length ? whoFor(input.cwd) : undefined;
	const agent = input.agent_id;

	change((_, agents) =>
		editLine((line) => {
			const mine = (id: string) => agents.findIndex((one) => one.pid === pid && one.id === id);
			const drop = (gone: (one: Agent) => boolean) => {
				for (let i = agents.length - 1; i >= 0; i--) if (agents[i].pid === pid && gone(agents[i])) agents.splice(i, 1);
			};
			const unqueue = (...ids: (string | undefined)[]) => {
				for (let i = line.length - 1; i >= 0; i--)
					if (line[i].kind === "agent" && line[i].pid === pid && (!ids.length || ids.includes(line[i].id))) line.splice(i, 1);
			};
			/** Only the listed subagents still work. Teammates and workflows are not listed by agent, so theirs stay. */
			const correct = () => {
				if (!tasks) return;
				if (!tasks.some((task) => task.type === "teammate" || task.type === "workflow"))
					drop((one) => one.id !== MAIN && !running.includes(one.id));
				// One that waits in line is listed as running too.
				for (const id of running)
					if (mine(id) < 0 && !line.some((waiter) => waiter.pid === pid && waiter.id === id))
						agents.push({ kind: env.PB_AGENT_SLOTS === "off" ? "free" : "agent", pid, id, start, who, subagent: true });
			};

			if (event === "Stop") {
				drop((one) => one.id === MAIN);
				unqueue(MAIN, childOf(MAIN));
				correct();
				editTurn(pid, start, (turn) => (turn.schedules = (input.session_crons ?? []).flatMap((cron) => cron.prompt ?? [])));
			} else if (event === "StopFailure" || event === "Interrupt") {
				drop((one) => one.id === MAIN || one.id.startsWith(PENDING));
				unqueue();
			} else if (event === "SubagentStop" && agent) {
				drop((one) => one.id === agent);
				unqueue(agent, childOf(agent));
				// While the main session works, a subagent it waits for is not listed.
				if (mine(MAIN) < 0) correct();
			} else if (event === "TeammateIdle" && agent) drop((one) => one.id === agent);
			else if (event === "PostToolUseFailure" || event === "PermissionDenied") {
				drop((one) => one.id === PENDING + input.tool_use_id);
				unqueue(childOf(agent ?? MAIN));
			} else if (event === "GaveUp") {
				// The hook that waited was stopped, as by Esc: no place in line stays behind.
				unqueue(agent ?? MAIN, childOf(agent ?? MAIN));
			} else if (event === "SessionEnd") {
				drop(() => true);
				unqueue();
			}
		}),
	);
}

/**
 * Lets an agent of the session of process `pid` go on, with its agent slot and, for a subagent of a spec, its spec's spec
 * slot; or says what it waits for, and keeps its place in line. Whoever waits holds no agent slot.
 */
function gate(pid: number, input: HookInput): string | undefined {
	const start = startTime(pid);
	if (!start) throw new Error(`no running process ${pid}`);
	const event = input.hook_event_name;
	const tool = event === "PreToolUse" ? (input.tool_name ?? "") : "";
	const caller = input.agent_id ?? MAIN;
	const off = env.PB_AGENT_SLOTS === "off";
	// Asked outside the lock: it runs herdr and git.
	const name = herdrName();
	const who = whoFor(input.cwd, name);
	const key = specKey(who);
	const reserved = caller === MAIN && RESERVED.test(name ?? "");
	const { agent: total, spec: specs } = machine();

	return change((held, agents) =>
		editLine((line) => {
			const turn = editTurn(pid, start, (turn) => {
				if (event === "UserPromptSubmit") {
					// A message into a running turn never makes it automatic.
					const running = agents.some((one) => one.pid === pid && one.id === MAIN);
					turn.typed = (running && turn.typed) || !automatic(input.prompt ?? "", turn.schedules);
				}
				return { ...turn };
			});
			const typed = caller === MAIN && turn.typed;
			const mine = (id: string) => agents.findIndex((one) => one.pid === pid && one.id === id);
			const takeSpec = () => {
				if (key && who && who !== "own") held.set(key, { repo: who.repo!, spec: who.spec!, at: now });
			};

			/**
			 * One try for a slot for `id`, waiting as `waiter`. A subagent may take over `lender`'s slot. `over` takes one
			 * when none is free.
			 */
			const take = (id: string, waiter: string, { subagent = false, over = false, lender = "" } = {}): string | undefined => {
				if (mine(id) >= 0) return undefined;
				const free = off || (reserved && !subagent);
				const at = line.findIndex((one) => one.kind === "agent" && one.pid === pid && one.id === waiter);
				const since = at < 0 ? now : line.splice(at, 1)[0].since;
				const me: Waiter = { kind: "agent", pid, id: waiter, start, since, seen: now, who, subagent };
				line.push(me);
				const first = wanting(line, held);
				const open = first.slice(0, Math.max(0, specs - held.size));
				const blocked = (one: Waiter) => {
					const of = specKey(one.who);
					return Boolean(one.subagent && of && !held.has(of) && !open.includes(of));
				};
				const lent = agents.findIndex((one) => one.pid === pid && one.id === lender && one.kind === "agent");
				if (blocked(me)) {
					// It never holds one kind of slot while it waits for the other.
					if (lent >= 0) agents.splice(lent, 1);
					const place = first.indexOf(key!);
					return `${named(key!)} waits for a spec slot: ${heldBy(held, specs)}, ${place} ahead`;
				}
				if (lent >= 0) agents.splice(lent, 1);
				else if (!free && !over) {
					const order = ranked(line, "agent");
					// Its own refused call to start a subagent is made again only once it goes on: not ahead of itself.
					const own = (one: Waiter) => one.pid === pid && one.id === childOf(id);
					const ahead = order.slice(0, order.indexOf(me)).filter((one) => !own(one) && !blocked(one)).length;
					if (ahead >= total - agents.filter((one) => one.kind === "agent").length)
						return `waits for an agent slot (${ahead} ahead)`;
				}
				line.pop();
				agents.push({ kind: free ? "free" : "agent", pid, id, start, who, subagent });
				if (subagent) takeSpec();
				return undefined;
			};
			const own = () => take(caller, caller, { subagent: caller !== MAIN, over: typed });

			if (event === "SubagentStart") {
				if (!input.agent_id || mine(caller) >= 0) return undefined;
				const pending = agents.find((one) => one.pid === pid && one.id.startsWith(PENDING));
				if (!pending) return own();
				pending.id = caller;
				// The call that started it took the slot; a slow permission prompt may have let it go since.
				if (key && !held.has(key) && held.size < specs) takeSpec();
				return undefined;
			}
			if (LENDS.has(tool))
				return take(PENDING + input.tool_use_id, childOf(caller), { subagent: true, lender: caller });
			// A message to the main session wakes no subagent; any other may resume one, which needs the spec's spec slot.
			const wakes = tool === "SendMessage" && input.tool_input?.to !== MAIN && key !== undefined && !held.has(key);
			if (wakes) {
				const waiter = childOf(caller);
				const at = line.findIndex((one) => one.pid === pid && one.id === waiter);
				const since = at < 0 ? now : line.splice(at, 1)[0].since;
				line.push({ kind: "agent", pid, id: waiter, start, since, seen: now, who, subagent: true });
				const place = wanting(line, held).indexOf(key);
				if (place >= specs - held.size) {
					if (mine(caller) >= 0) agents.splice(mine(caller), 1);
					return `${named(key)} waits for a spec slot: ${heldBy(held, specs)}, ${place} ahead`;
				}
				line.pop();
			}
			const why = own();
			if (why === undefined && wakes) takeSpec();
			// Waiting for a subagent lends the slot: it stands in line again when it goes on (PostToolBatch).
			const task = input.tool_input?.task_id;
			if (why === undefined && tool === "TaskOutput" && input.tool_input?.block !== false && task && mine(task) >= 0)
				agents.splice(mine(caller), 1);
			return why;
		}),
	);
}

/** The specs on the repo's plan in herr-nilsson's decisions file, top first; throws when the file cannot be read. */
function plan(repo: string): Spec[] {
	const file = join(homedir(), ".claude", "herr-nilsson", `${repo.replace("/", "_")}.decisions.json`);
	let text: string;
	try {
		text = readFileSync(file, "utf8");
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return [];
		throw error;
	}
	const decisions = JSON.parse(text);
	if (decisions.version !== 1) throw new Error(`${file}: schema version ${decisions.version}`);
	// An item's issue is its `issue` field, else the last reference in parentheses.
	return (decisions.plan ?? []).flatMap((entry: any) => {
		if (typeof entry?.item !== "string") return [];
		const ref = entry.issue || [...entry.item.matchAll(/\((#[1-9]\d*|[A-Z]+-\d+)\)/g)].at(-1)?.[1];
		const found = SPEC.exec(String(ref ?? ""))?.[1];
		return found ? [specOf(found)] : [];
	});
}

/** Those of `line` that wait for a slot of one kind, in the order they get one. */
function ranked(line: Waiter[], kind: Waiter["kind"]): Waiter[] {
	const waiting = line.filter((waiter) => waiter.kind === kind && !waiter.running && now - waiter.seen < SILENT_MS);
	/** 1 the user's own, 2 a spec on its plan (with its place), 3 another spec; undefined when that cannot be told. */
	const standing = ({ who }: Waiter): [number, number] | undefined => {
		if (who === "own") return [1, 0];
		if (!who?.repo) return undefined;
		try {
			const at = who.spec === undefined ? -1 : plan(who.repo).indexOf(who.spec);
			return at < 0 ? [3, 0] : [2, at];
		} catch (error) {
			console.error(`slots: the plan of ${who.repo} cannot be read: ${(error as Error).message}`);
			return undefined;
		}
	};
	const standings = waiting.map(standing);
	const told = !standings.includes(undefined);
	const place = waiting.map((waiter, i) => ({ waiter, rank: told && now - waiter.since < LONG_WAIT_MS ? standings[i]! : [0, 0] }));
	place.sort((a, b) => a.rank[0] - b.rank[0] || a.rank[1] - b.rank[1] || a.waiter.since - b.waiter.since || a.waiter.pid - b.waiter.pid);
	return place.map((one) => one.waiter);
}

/**
 * Puts the heavy job of process `pid` in line, or keeps it there, and says whether it is next. A job of a spec is next
 * only if its spec holds a spec slot or can take one, which it then does.
 */
function turn(pid: number, id: string, held: number, own: number | undefined, waited: number): string {
	const start = startTime(pid);
	if (!start) throw new Error(`no running process ${pid}`);
	const mine = (waiter: Waiter) => waiter.kind === "heavy" && waiter.pid === pid && waiter.id === id && waiter.start === start;
	// Asked outside the lock: it runs herdr and git.
	const known = list<Waiter>("line.json").find(mine);
	const who = known ? known.who : whoFor(process.cwd());
	const { heavy, spec: specs } = machine();
	const slots = own ?? heavy;
	const answer = change((specsHeld) =>
		editLine((line) => {
			const at = line.findIndex(mine);
			const since = at < 0 ? now - waited * 1000 : line.splice(at, 1)[0].since;
			const me: Waiter = { kind: "heavy", pid, id, start, since, seen: now, slots: own, who };
			line.push(me);
			const first = wanting(line, specsHeld).slice(0, Math.max(0, specs - specsHeld.size));
			const blocked = (waiter: Waiter) => {
				const key = specKey(waiter.who);
				return key !== undefined && !specsHeld.has(key) && !first.includes(key);
			};
			const order = ranked(line, "heavy");
			const ahead = order.slice(0, order.indexOf(me)).filter((waiter) => (waiter.slots ?? heavy) > held && !blocked(waiter)).length;
			const out = blocked(me);
			const next = !out && ahead < slots - held;
			const key = specKey(who);
			if (key && who && who !== "own" && (next || specsHeld.has(key))) specsHeld.set(key, { repo: who.repo!, spec: who.spec!, at: now });
			// Never "0 ahead" for one passed over: `heavy` would keep its gate as the head of the line.
			return { next, ahead: out ? Math.max(1, ahead) : ahead };
		}),
	);
	return answer.next ? `next ${slots}` : `wait ${slots} ${answer.ahead}`;
}

/** `heavy` leaves the line with its slot in hand: its job is kept, as running, until its process ends. */
function leave(pid: number, id: string): void {
	editLine((line) => {
		for (const waiter of line) if (waiter.kind === "heavy" && waiter.pid === pid && waiter.id === id) waiter.running = true;
	});
}

/** `line …`'s exit code. */
function lineCommand([command, kind, ...args]: string[]): number {
	const flags = new Map<string, string>();
	while (args.length) flags.set(args.shift()!, args.shift() ?? "");
	const number = (flag: string) => (/^\d+$/.test(flags.get(flag) ?? "") ? Number(flags.get(flag)) : undefined);
	const pid = number("--pid");
	const id = flags.get("--id");
	if (kind !== "heavy" || !pid || !id) return usage();
	if (command === "leave") {
		leave(pid, id);
		return 0;
	}
	const held = number("--held");
	if (command !== "turn" || held === undefined) return usage();
	console.log(turn(pid, id, held, number("--slots"), number("--waited") ?? 0));
	return 0;
}

/**
 * The heavy lock files a job holds, or undefined when they may not be read. The lock tried is shared, so two counts
 * never take each other for a job.
 */
function busyHeavy(total: number): number | undefined {
	const runtime = join(env.XDG_RUNTIME_DIR || `/run/user/${process.getuid!()}`, "heavy");
	const dir = env.SLOTS_HEAVY_DIR || (existsSync("/run/heavy") ? "/run/heavy" : runtime);
	let busy = 0;
	for (let n = 1; n <= total; n++) {
		let file: number;
		try {
			file = openSync(join(dir, `slot.${n}`), "r");
		} catch (error) {
			const { code } = error as NodeJS.ErrnoException;
			if (code === "ENOENT") continue; // no job ever had this slot
			if (code === "EACCES") return undefined;
			throw error;
		}
		try {
			if (spawnSync("flock", ["-n", "-s", "3"], { stdio: ["ignore", "ignore", "inherit", file] }).status !== 0) busy++;
		} finally {
			closeSync(file);
		}
	}
	return busy;
}

/** The standing orders' `- pause: <why>` line. */
function pause(repo: string): string | undefined {
	const orders = join(homedir(), ".claude", "herr-nilsson", `${repo.replace("/", "_")}.orders.md`);
	let text: string;
	try {
		text = readFileSync(orders, "utf8");
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
		throw error;
	}
	return /^[-*] *pause:[ \t]*(.*)$/m.exec(text)?.[1].trim();
}

function status(json: boolean): void {
	const numbers = machine();
	const repo = originRepo();
	const known = unfinished(repo);
	const { used, agents, count } = change((held, records) => ({
		used: held.size,
		agents: records.filter((record) => record.kind === "agent").length,
		count: known && new Set([...known, ...held.keys()]).size,
	}));
	const spec = { used, total: numbers.spec };
	const heavy = { used: busyHeavy(numbers.heavy), total: numbers.heavy };
	// In JSON a count that cannot be read is null.
	const all = {
		spec,
		agent: { used: agents, total: numbers.agent },
		heavy: { used: heavy.used ?? null, total: heavy.total },
		unfinishedSpecs: { used: count ?? null, limit: numbers.unfinishedSpecs },
		paused: repo === undefined ? undefined : pause(repo),
	};
	console.log(
		json
			? JSON.stringify(all)
			: `spec slots ${spec.used}/${spec.total} · agent slots ${agents}/${numbers.agent} · heavy slots ${heavy.used === undefined ? `${heavy.total} in all` : `${heavy.used}/${heavy.total}`} · unfinished specs ${count === undefined ? `limit ${numbers.unfinishedSpecs}` : `${count}/${numbers.unfinishedSpecs}`}`,
	);
}

/** The command's exit code. */
function main([command, ...args]: string[]): number {
	if (command === "status" && (args.length === 0 || (args.length === 1 && args[0] === "--json"))) {
		status(args.length === 1);
		return 0;
	}
	if (command === "line") return lineCommand(args);
	if (command === "report" || command === "gate") {
		const pid = Number(args[1]);
		if (args.length !== 2 || args[0] !== "--pid" || !(pid > 0)) return usage();
		const input: HookInput = JSON.parse(readFileSync(0, "utf8"));
		if (command === "report") {
			report(pid, input);
			return 0;
		}
		const why = gate(pid, input);
		if (why === undefined) return 0;
		console.error(`slots: ${why}`);
		return 3;
	}
	if (command === "claim" || command === "release") {
		if (args.shift() !== "spec") return usage();
	} else if (command !== "pause") return usage();

	const started = command === "claim" && args.includes("--started");
	if (started) args.splice(args.indexOf("--started"), 1);
	const flags = new Map<string, string>();
	while (args.length) flags.set(args.shift()!, args.shift() ?? "");
	const known = command === "pause" ? ["--repo"] : ["--repo", "--spec"];
	if ([...flags.keys()].some((flag) => !known.includes(flag))) return usage();
	const given = flags.get("--repo");
	if (given !== undefined && !/^[\w.-]+\/[\w.-]+$/.test(given)) return usage();
	const spec = SPEC.exec(flags.get("--spec") ?? "")?.[1];
	if (command !== "pause" && !spec) return usage();
	const repo = given ?? originRepo();
	if (command === "pause") {
		const why = repo === undefined ? undefined : pause(repo);
		if (why !== undefined) console.log(`paused: ${why}`);
		return 0;
	}
	if (!repo) throw new Error("no origin remote here: name the repo with --repo <owner/name>");
	if (command === "release") {
		release(repo, specOf(spec!));
		return 0;
	}
	const refused = claim(repo, specOf(spec!), started);
	if (refused) console.error(`slots: ${named(keyOf(repo, specOf(spec!)))} waits: ${refused.why}`);
	return refused?.code ?? 0;
}

function usage(): number {
	console.error(USAGE);
	return 2;
}

try {
	process.exitCode = main(process.argv.slice(2));
} catch (error) {
	console.error(`slots: ${(error as Error).message}`);
	process.exitCode = 1;
}
