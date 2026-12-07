// Prints Pibbi's CORE_RULES (extensions/core-rules.ts) as JSON in Clibbi's rules.json shape:
// [{id, title, markers, body: [lines]}]. The array is a literal of strings, arrays and .join calls,
// so it is cut out of the source and evaluated alone; the module's imports never load.
import { readFileSync } from "node:fs";

const src = readFileSync(process.argv[2], "utf8");
const m = src.match(/export const CORE_RULES: CoreRule\[\] = (\[[\s\S]*?\n\]);/);
if (!m) {
	console.error(`No CORE_RULES array in ${process.argv[2]}.`);
	process.exit(1);
}
const rules = new Function(`return ${m[1]};`)();
const out = rules.map(({ id, title, markers, body }) => ({ id, title, markers, body: body.split("\n") }));
console.log(JSON.stringify(out, null, 2));
