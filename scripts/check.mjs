import { readFileSync, existsSync, readdirSync } from "node:fs";
import { resolve, join } from "node:path";
import { execFileSync } from "node:child_process";

const ROOT = resolve(import.meta.dirname, "..");
const ZERON = process.env.ZERON_SOURCE || resolve(ROOT, "..", "zeron");
const PLUGINS = ["pi-profiles", "pi-subagents"];
const failures = [];
const fail = (message) => failures.push(message);

const BRIDGE_OPS = new Set(["resolve", "profiles.read", "profiles.patch", "pin.write", "tasks.list", "tasks.thread"]);
const DS_DIR = join(ZERON, "apps", "zgx", "ui", "ds");
const DS_MODULES = new Set(
	existsSync(DS_DIR)
		? readdirSync(DS_DIR)
				.filter((name) => name.endsWith(".luau"))
				.map((name) => name.slice(0, -5))
		: []
);
if (!existsSync(DS_DIR)) console.warn(`note: ${DS_DIR} is missing; skipping the @ds module check`);

function balanced(text, file) {
	let round = 0;
	let square = 0;
	let curly = 0;
	let quote = null;
	let long = false;
	for (let i = 0; i < text.length; i += 1) {
		const c = text[i];
		const next = text[i + 1];
		if (long) {
			if (c === "]" && text.slice(i, i + 3) === "]==]") {
				long = false;
				i += 2;
			}
			continue;
		}
		if (quote) {
			if (c === "\\") {
				i += 1;
			} else if (c === quote) {
				quote = null;
			}
			continue;
		}
		if (c === "-" && next === "-") {
			while (i < text.length && text[i] !== "\n") i += 1;
			continue;
		}
		if (c === "[" && text.slice(i, i + 3) === "[==[") {
			long = true;
			i += 2;
			continue;
		}
		if (c === '"' || c === "'" || c === "`") {
			quote = c;
			continue;
		}
		if (c === "(") round += 1;
		else if (c === ")") round -= 1;
		else if (c === "[") square += 1;
		else if (c === "]") square -= 1;
		else if (c === "{") curly += 1;
		else if (c === "}") curly -= 1;
		if (round < 0 || square < 0 || curly < 0) {
			fail(`${file}: unbalanced brackets near offset ${i}`);
			return;
		}
	}
	if (round !== 0 || square !== 0 || curly !== 0) fail(`${file}: unbalanced brackets ()${round} []${square} {}${curly}`);
}

for (const id of PLUGINS) {
	const folder = join(ROOT, "plugins", id);
	const manifestPath = join(folder, "zeron-plugin.json");
	if (!existsSync(manifestPath)) {
		fail(`${id}: missing zeron-plugin.json`);
		continue;
	}
	let manifest;
	try {
		manifest = JSON.parse(readFileSync(manifestPath, "utf8"));
	} catch (error) {
		fail(`${id}: manifest is not JSON (${error.message})`);
		continue;
	}
	if (manifest.id !== id) fail(`${id}: manifest id is ${manifest.id}`);
	if (!/^[a-z0-9][a-z0-9-]{1,39}$/.test(manifest.id || "")) fail(`${id}: invalid id`);
	if (typeof manifest.name !== "string" || manifest.name === "") fail(`${id}: missing name`);
	if (typeof manifest.version !== "string" || !/^\d+\.\d+\.\d+/.test(manifest.version)) fail(`${id}: invalid version`);
	if (manifest.entry !== "init.luau") fail(`${id}: entry must be init.luau`);
	for (const file of ["init.luau", "service.luau", "zeron.luau"]) {
		if (!existsSync(join(folder, file))) fail(`${id}: missing ${file}`);
	}
	if (typeof manifest.icon === "string" && manifest.icon !== "") {
		const iconPath = join(folder, manifest.icon);
		if (!manifest.icon.endsWith(".svg")) fail(`${id}: icon must be an .svg file`);
		else if (!existsSync(iconPath)) fail(`${id}: missing icon ${manifest.icon}`);
		else {
			const iconText = readFileSync(iconPath, "utf8");
			if (Buffer.byteLength(iconText, "utf8") > 32 * 1024) fail(`${id}: icon exceeds 32 KB`);
			if (!iconText.trimStart().startsWith("<svg")) fail(`${id}: icon must start with <svg`);
		}
	}
	const permissions = new Set(Array.isArray(manifest.permissions) ? manifest.permissions : []);
	if (permissions.size === 0) fail(`${id}: missing permissions`);
	if (!permissions.has("service")) fail(`${id}: the service permission is required`);
	if (!permissions.has("commands")) fail(`${id}: the commands permission is required`);
	if (!Array.isArray(manifest.commands) || !manifest.commands.includes("node")) fail(`${id}: commands must include node`);

	const init = readFileSync(join(folder, "init.luau"), "utf8");
	const service = readFileSync(join(folder, "service.luau"), "utf8");
	balanced(init, `${id}/init.luau`);
	balanced(service, `${id}/service.luau`);

	if (DS_MODULES.size > 0) {
		for (const match of init.matchAll(/require\("@ds\/([^"]+)"\)/g)) {
			if (!DS_MODULES.has(match[1])) fail(`${id}: @ds/${match[1]} does not exist`);
		}
	}
	if (init.includes("zeron.place") && !permissions.has("ui.add")) fail(`${id}: zeron.place needs ui.add`);
	if (init.includes("zeron.page") && !permissions.has("pages.add")) fail(`${id}: zeron.page needs pages.add`);
	if ((init.includes("zeron.tab") || init.includes("open_tab")) && !permissions.has("panel.tabs")) fail(`${id}: tabs need panel.tabs`);
	if ((init.includes("zeron.set_model") || init.includes("zeron.set_default_model")) && !permissions.has("models.set")) fail(`${id}: model writes need models.set`);
	if (init.includes("zeron.chat_model") && !permissions.has("models.read")) fail(`${id}: chat_model needs models.read`);
	if (init.includes("zeron.service") && !permissions.has("service")) fail(`${id}: service calls need service`);
	if (service.includes("zeron.run") && !permissions.has("commands")) fail(`${id}: zeron.run needs commands`);
	if (service.includes("zeron.watch") && !permissions.has("files.read")) fail(`${id}: zeron.watch needs files.read`);
	if (init.includes("zeron.context(\"session\")") && !permissions.has("sessions.read")) fail(`${id}: session context needs sessions.read`);

	const settings = new Set((manifest.settings || []).map((setting) => setting.id).filter(Boolean));
	for (const match of init.matchAll(/zeron\.setting\("([^"]+)"\)/g)) {
		if (!settings.has(match[1])) fail(`${id}: zeron.setting("${match[1]}") is not in the manifest`);
	}

	const served = new Set([...service.matchAll(/zeron\.serve\("([^"]+)"/g)].map((match) => match[1]));
	for (const match of init.matchAll(/service\(\):call\("([^"]+)"/g)) {
		if (!served.has(match[1])) fail(`${id}: init calls service method "${match[1]}" that service.luau does not serve`);
	}
	for (const match of service.matchAll(/run\("([^"]+)"\s*,/g)) {
		if (match[1] !== "node" && !BRIDGE_OPS.has(match[1])) fail(`${id}: service calls unknown bridge op "${match[1]}"`);
	}
	if (!init.includes("zeron.place") && id === "pi-profiles") fail(`${id}: no composer selector`);
}

try {
	execFileSync(process.execPath, [join(ROOT, "scripts", "build.mjs"), "--check"], { stdio: "pipe" });
} catch {
	fail("service.luau is out of sync with shared/bridge.js (run node scripts/build.mjs)");
}
try {
	execFileSync(process.execPath, ["--check", join(ROOT, "shared", "bridge.js")], { stdio: "pipe" });
} catch {
	fail("shared/bridge.js has a syntax error");
}

const sdk = join(ZERON, "apps", "zgx", "plugins-sdk", "zeron.luau");
if (existsSync(sdk)) {
	const expected = readFileSync(sdk, "utf8");
	for (const id of PLUGINS) {
		const copy = join(ROOT, "plugins", id, "zeron.luau");
		if (!existsSync(copy) || readFileSync(copy, "utf8") !== expected) {
			fail(`${id}: zeron.luau is not the current SDK copy`);
		}
	}
}

const HOME_PATH_RE = /\/(?:home|Users)\/[^/\s"'`]+\//;
const offenders = [];
function walk(dir) {
	if (!existsSync(dir)) return;
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const file = join(dir, entry.name);
		if (entry.isDirectory()) walk(file);
		else if (entry.isFile() && /\.(luau|js|json|mjs)$/.test(entry.name)) {
			const text = readFileSync(file, "utf8");
			if (HOME_PATH_RE.test(text)) offenders.push(file);
		}
	}
}
walk(join(ROOT, "plugins"));
walk(join(ROOT, "shared"));
if (offenders.length > 0) fail(`hardcoded home path in: ${offenders.join(", ")}`);

if (failures.length > 0) {
	for (const message of failures) console.error(`FAIL ${message}`);
	process.exit(1);
}
console.log("ok: manifests, entries, SDK, permissions, settings, services, bridge");