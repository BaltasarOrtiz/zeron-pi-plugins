import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { resolve } from "node:path";

const ROOT = resolve(import.meta.dirname, "..");
const BRIDGE = readFileSync(resolve(ROOT, "shared", "bridge.js"), "utf8").replace(/\r\n/g, "\n").trimEnd();
if (BRIDGE.includes("]==]")) {
	console.error("shared/bridge.js contains the Luau long-string terminator ]==]");
	process.exit(1);
}
const BEGIN = "-- BEGIN BRIDGE";
const END = "-- END BRIDGE";
const FILES = ["plugins/pi-profiles/service.luau", "plugins/pi-subagents/service.luau"];
const checkOnly = process.argv.includes("--check");
let dirty = 0;

for (const relative of FILES) {
	const file = resolve(ROOT, relative);
	if (!existsSync(file)) {
		console.error(`missing ${relative}`);
		process.exit(1);
	}
	const before = readFileSync(file, "utf8").replace(/\r\n/g, "\n");
	const start = before.indexOf(BEGIN);
	const finish = before.indexOf(END);
	if (start < 0 || finish < 0 || finish < start) {
		console.error(`${relative} is missing ${BEGIN} / ${END}`);
		process.exit(1);
	}
	const block = `${BEGIN}\nlocal BRIDGE = [==[\n${BRIDGE}\n]==]\n${END}`;
	const after = before.slice(0, start) + block + before.slice(finish + END.length);
	if (after === before) continue;
	dirty += 1;
	if (!checkOnly) writeFileSync(file, after, "utf8");
}

if (checkOnly && dirty > 0) {
	console.error(`${dirty} service file(s) are out of sync; run node scripts/build.mjs`);
	process.exit(1);
}
if (!checkOnly) console.log(`bridge embedded in ${FILES.length} service file(s) (${dirty} updated)`);