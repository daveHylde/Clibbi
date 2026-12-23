#!/usr/bin/env -S node --experimental-strip-types --disable-warning=ExperimentalWarning
// slots.mts: the slot command, the one place with the slot rules (docs/adr/0001-slots-decide-not-machine-load.md).
// Only free slots and the user's pause line decide what starts.
//
//   slots.mts status [--json]                                  used and total spec, agent and heavy slots, and the
//                                                              limit on unfinished specs; a count not made is left out
//   slots.mts claim spec --spec <n|KEY> [--repo <owner/name>]  take a spec slot; exit 3, saying why, when none is free
//   slots.mts release spec --spec <n|KEY> [--repo <owner/name>]
//   slots.mts pause [--repo <owner/name>]                      "paused: <why>" from the repo's standing orders, else nothing
//
// Exit 1: the slots cannot be read. Exit 2: bad arguments. --repo defaults to the origin remote here.
//
// A spec holds a spec slot while herdr shows its session, spec<n>-owner or spec<key>-owner, as working, and for 2 minutes after a claim.
// The numbers come from ${XDG_CONFIG_HOME:-~/.config}/slots/<hostname>.json, read at every use. The records are in
// ${XDG_STATE_HOME:-~/.local/state}/slots, shared with Pibbi on the same machine, changed under one flock: specs.json is
// [{"repo": "<owner/name>", "spec": <number or Track key>, "at": <epoch ms>}], and its format cannot change alone.
// renewed.json is this command's own: which `at`s it set for working sessions, so that one that stops working does not
// count as claimed. Heavy slots are `heavy`'s flocks on slot.<n> in /run/heavy, else $XDG_RUNTIME_DIR/heavy.
// Test seams: SLOTS_NOW (epoch seconds), SLOTS_HEAVY_DIR, herdr and git from PATH.
import { spawnSync } from "node:child_process";
import { closeSync, existsSync, mkdirSync, openSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { homedir, hostname } from "node:os";
import { join } from "node:path";

type Spec = number | string;
type Held = { repo: string; spec: Spec; at: number };
/** By spec key: the `at` this command set for a working session, and the claim's own time (0: never claimed). */
type Renewed = Record<string, { at: number; claimed: number }>;

const DEFAULTS = { spec: 5, agent: 12, heavy: 2, unfinishedSpecs: 10 };
const CLAIM_MS = 120_000;
/** A record that no longer counts is kept this long: Pibbi may still hold it by its own rules. */
const KEEP_MS = 86_400_000;
const SESSION = /^spec([1-9]\d*|[a-z][a-z0-9]*-[1-9]\d*)-owner$/;
const SPEC = /^#?([1-9]\d*|[A-Za-z][A-Za-z0-9]*-[1-9]\d*)$/;
const USAGE = "usage: slots.mts status [--json] | claim|release spec --spec <n|KEY> [--repo <owner/name>] | pause [--repo <owner/name>]";

const env = process.env;
const now = env.SLOTS_NOW ? Number(env.SLOTS_NOW) * 1000 : Date.now();
const store = join(env.XDG_STATE_HOME || join(homedir(), ".local", "state"), "slots");

const specOf = (text: string): Spec => (/^\d+$/.test(text) ? Number(text) : text.toUpperCase());
const keyOf = (repo: string, spec: Spec) => `${repo}#${spec}`.toLowerCase();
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

/** The specs whose session herdr shows as working. */
function working(): { repo: string; spec: Spec }[] {
	const herdr = spawnSync("herdr", ["agent", "list"], { encoding: "utf8", timeout: 10_000 });
	let agents: { name?: string; agent_status?: string; cwd?: string }[];
	try {
		agents = JSON.parse(herdr.stdout).result.agents;
		if (!Array.isArray(agents)) throw new Error();
	} catch {
		throw new Error(`herdr agent list failed: ${(herdr.error?.message ?? `${herdr.stderr}${herdr.stdout}`).trim()}`);
	}
	return agents.flatMap((agent) => {
		const spec = SESSION.exec(agent.name ?? "")?.[1];
		if (!spec || agent.agent_status !== "working") return [];
		// Without an origin remote the folder stands for the repo: it still holds its slot.
		return [{ repo: (agent.cwd && originRepo(agent.cwd)) || agent.cwd || "unknown", spec: specOf(spec) }];
	});
}

function read<T>(name: string, none: T): T {
	try {
		return JSON.parse(readFileSync(join(store, name), "utf8"));
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return none;
		throw new Error(`${join(store, name)}: ${(error as Error).message}`);
	}
}

function write(name: string, value: unknown): void {
	const file = join(store, name);
	writeFileSync(`${file}.new`, JSON.stringify(value));
	renameSync(`${file}.new`, file); // a reader never sees half a file
}

/**
 * Runs `edit` with the records, under the store's lock: `held` are the specs that hold a slot now, by key; `edit` may
 * claim (set) and release (delete) in `records`.
 */
function withRecords<T>(edit: (held: Set<string>, records: Map<string, Held>, renewed: Renewed) => T): T {
	mkdirSync(store, { recursive: true, mode: 0o700 });
	const lock = openSync(join(store, "lock"), "a");
	try {
		if (spawnSync("flock", ["-w", "30", "3"], { stdio: ["ignore", "ignore", "inherit", lock] }).status !== 0)
			throw new Error(`could not lock ${join(store, "lock")}`);
		const stored = read<Held[]>("specs.json", []);
		if (!Array.isArray(stored)) throw new Error(`${join(store, "specs.json")}: not a list`);
		const renewed = read<Renewed>("renewed.json", {});
		const records = new Map(stored.map((record) => [keyOf(record.repo, record.spec), record]));
		const busy = new Map(working().map((spec) => [keyOf(spec.repo, spec.spec), spec]));

		// A session that stopped working: back to its claim's own time.
		for (const [key, mine] of Object.entries(renewed)) {
			if (busy.has(key)) continue;
			const record = records.get(key);
			if (record?.at === mine.at) {
				if (now - mine.claimed < CLAIM_MS) record.at = mine.claimed;
				else records.delete(key);
			}
			delete renewed[key];
		}
		for (const [key, spec] of busy) {
			if (spec.repo.startsWith("/") || spec.repo === "unknown") continue; // no repo to record it under
			const record = records.get(key);
			const claimed = record ? (renewed[key]?.at === record.at ? renewed[key].claimed : record.at) : 0;
			records.set(key, { repo: record?.repo ?? spec.repo, spec: spec.spec, at: now });
			renewed[key] = { at: now, claimed };
		}
		for (const [key, record] of records) if (now - record.at >= KEEP_MS) records.delete(key);

		const held = new Set([...busy.keys(), ...[...records].filter(([, r]) => now - r.at < CLAIM_MS).map(([key]) => key)]);
		const result = edit(held, records, renewed);
		write("specs.json", [...records.values()]);
		write("renewed.json", renewed);
		return result;
	} finally {
		closeSync(lock);
	}
}

/** Takes a spec slot for the spec, or renews its own claim; else why not. */
function claim(repo: string, spec: Spec): string | undefined {
	const total = machine().spec;
	const key = keyOf(repo, spec);
	return withRecords((held, records, renewed) => {
		if (!held.has(key) && held.size >= total) return `no free spec slot: ${held.size}/${total} held${held.size ? ` by ${[...held].map(named).join(", ")}` : ""}`;
		records.set(key, { repo, spec, at: now });
		delete renewed[key];
		return undefined;
	});
}

function release(repo: string, spec: Spec): void {
	const key = keyOf(repo, spec);
	withRecords((_held, records, renewed) => {
		records.delete(key);
		delete renewed[key];
	});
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
	const spec = { used: withRecords((held) => held.size), total: numbers.spec };
	const heavy = { used: busyHeavy(numbers.heavy), total: numbers.heavy };
	const all = { spec, agent: { total: numbers.agent }, heavy, unfinishedSpecs: { limit: numbers.unfinishedSpecs } };
	console.log(
		json
			? JSON.stringify(all)
			: `spec slots ${spec.used}/${spec.total} · agent slots ${numbers.agent} in all · heavy slots ${heavy.used === undefined ? `${heavy.total} in all` : `${heavy.used}/${heavy.total}`} · unfinished specs limit ${numbers.unfinishedSpecs}`,
	);
}

/** The command's exit code. */
function main([command, ...args]: string[]): number {
	if (command === "status" && (args.length === 0 || (args.length === 1 && args[0] === "--json"))) {
		status(args.length === 1);
		return 0;
	}
	if (command === "claim" || command === "release") {
		if (args.shift() !== "spec") return usage();
	} else if (command !== "pause") return usage();

	const flags = new Map<string, string>();
	while (args.length) flags.set(args.shift()!, args.shift() ?? "");
	const known = command === "pause" ? ["--repo"] : ["--repo", "--spec"];
	if ([...flags.keys()].some((flag) => !known.includes(flag))) return usage();
	const named = flags.get("--repo");
	if (named !== undefined && !/^[\w.-]+\/[\w.-]+$/.test(named)) return usage();
	const spec = SPEC.exec(flags.get("--spec") ?? "")?.[1];
	if (command !== "pause" && !spec) return usage();
	const repo = named ?? originRepo();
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
	const why = claim(repo, specOf(spec!));
	if (why) console.error(`slots: ${repo}${typeof specOf(spec!) === "number" ? "#" : " "}${specOf(spec!)} waits: ${why}`);
	return why ? 3 : 0;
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
