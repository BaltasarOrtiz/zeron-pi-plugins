local zeron = require("./zeron")("pi-subagents")

-- BEGIN BRIDGE
local BRIDGE = [==[
"use strict";

// Shared data bridge for the Pi plugins.
// Runs as `node -e <this file> <op>` (the service) or `node shared/bridge.js <op>` (tests).
// Every answer is one JSON object on stdout. It never logs to stdout.

const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { execFileSync } = require("node:child_process");

const PIN_KIND = "gentle-pi.agent_model_profile_pin";
const PIN_VERSION = 1;
const THINKING = new Set(["off", "minimal", "low", "medium", "high", "xhigh", "max"]);
const ACTIVE = new Set(["queued", "running", "waiting"]);
const MODEL_RE = /^[^\s/]+\/[^\s]{1,240}$/;
const NAME_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/;
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

function text(value) {
	return typeof value === "string" ? value : "";
}

function cut(value, max) {
	const s = text(value);
	return s.length <= max ? s : s.slice(0, max) + "\u2026";
}

function formatArgs(value, max) {
	if (typeof value === "string") return cut(value, max);
	if (!value || typeof value !== "object") return "";
	if (Array.isArray(value)) {
		try {
			return cut(JSON.stringify(value), max);
		} catch {
			return "";
		}
	}
	const entries = Object.entries(value).filter(([, v]) => v !== undefined && v !== null && v !== "");
	if (entries.length === 0) return "";
	if (entries.length === 1 && typeof entries[0][1] === "string") {
		return cut(`${entries[0][0]}: ${entries[0][1]}`, max);
	}
	const flat = entries.every(([, v]) => typeof v === "string" || typeof v === "number" || typeof v === "boolean");
	if (flat && entries.length <= 4) {
		return cut(entries.map(([k, v]) => `${k}: ${v}`).join(" · "), max);
	}
	try {
		return cut(JSON.stringify(value), max);
	} catch {
		return "";
	}
}

function expandHome(value, home) {
	const raw = text(value);
	if (raw === "~") return home;
	if (raw.startsWith("~/") || raw.startsWith("~\\")) return path.join(home, raw.slice(2));
	return raw;
}

function paths(input) {
	const home = text(input.home) || os.homedir();
	const agentHome =
		expandHome(input.agentHome, home) ||
		expandHome(process.env.GENTLE_PI_AGENT_HOME, home) ||
		expandHome(process.env.PI_CODING_AGENT_DIR, home) ||
		path.join(home, ".pi", "agent");
	const configHome =
		expandHome(input.configHome, home) ||
		expandHome(process.env.GENTLE_PI_CONFIG_HOME, home) ||
		path.join(home, ".pi", "gentle-ai");
	return {
		home,
		agentHome,
		configHome,
		profilesPath: expandHome(input.profilesPath, home) || path.join(configHome, "profiles.json"),
		tasksDir: expandHome(input.tasksDir, home) || path.join(agentHome, "gentle-agents", "tasks"),
	};
}

function resolveAnswer(input) {
	const p = paths(input);
	const exists = (file) => {
		try {
			fs.accessSync(file);
			return true;
		} catch {
			return false;
		}
	};
	return {
		ok: true,
		home: p.home,
		agentHome: p.agentHome,
		configHome: p.configHome,
		profilesPath: p.profilesPath,
		tasksDir: p.tasksDir,
		profilesExists: exists(p.profilesPath),
		tasksExists: exists(p.tasksDir),
	};
}

function readJson(file) {
	return JSON.parse(fs.readFileSync(file, "utf8"));
}

const TASK_HEAD_BYTES = 32768;
const TASK_PREFIX = '{"task":{';
const ACTIVE_HINT_RE = /"(?:queued|running|waiting)"/;

function findObjectEnd(str, start) {
	let depth = 0;
	let inString = false;
	let escaped = false;
	for (let i = start; i < str.length; i += 1) {
		const ch = str.charCodeAt(i);
		if (inString) {
			if (escaped) {
				escaped = false;
			} else if (ch === 92) {
				escaped = true;
			} else if (ch === 34) {
				inString = false;
			}
			continue;
		}
		if (ch === 34) {
			inString = true;
		} else if (ch === 123) {
			depth += 1;
		} else if (ch === 125) {
			depth -= 1;
			if (depth === 0) return i;
		}
	}
	return -1;
}

// Reads only the `task` object without parsing huge `thread.items` payloads.
// When `onlyActive` is true (older files past `limit`), skips JSON.parse for
// inactive tasks whose bounded `task` slice holds no active status token.
function readTaskHeader(file, onlyActive) {
	const buf = Buffer.allocUnsafe(TASK_HEAD_BYTES);
	let bytesRead = 0;
	let fd;
	try {
		fd = fs.openSync(file, "r");
		bytesRead = fs.readSync(fd, buf, 0, TASK_HEAD_BYTES, 0);
	} finally {
		if (fd !== undefined) {
			try {
				fs.closeSync(fd);
			} catch {}
		}
	}
	const chunk = buf.toString("utf8", 0, bytesRead);
	if (bytesRead < TASK_HEAD_BYTES) {
		if (onlyActive && !ACTIVE_HINT_RE.test(chunk)) {
			return { skip: true };
		}
		const data = JSON.parse(chunk);
		return { task: data && typeof data === "object" ? data.task : null };
	}
	if (chunk.startsWith(TASK_PREFIX)) {
		const end = findObjectEnd(chunk, 8);
		if (end > 8) {
			const taskSlice = chunk.slice(8, end + 1);
			if (onlyActive && !ACTIVE_HINT_RE.test(taskSlice)) {
				return { skip: true };
			}
			return { task: JSON.parse(taskSlice) };
		}
	}
	const data = readJson(file);
	return { task: data && typeof data === "object" ? data.task : null };
}

function pinFileStatus(file) {
	try {
		const raw = readJson(file);
		if (raw && raw.kind === PIN_KIND && raw.version === PIN_VERSION && typeof raw.profile === "string") {
			return { exists: true, valid: true, profile: raw.profile };
		}
		return { exists: true, valid: false };
	} catch (error) {
		if (error && error.code === "ENOENT") {
			return { exists: false, valid: false };
		}
		return { exists: true, valid: false, error: "unreadable" };
	}
}

function gitAnswer(cwd, args) {
	return execFileSync("git", ["-C", cwd, ...args], {
		encoding: "utf8",
		stdio: ["ignore", "pipe", "ignore"],
		timeout: 10000,
	}).trim();
}

function pinStatus(cwd, input) {
	if (!cwd) return null;
	try {
		const common = gitAnswer(cwd, ["rev-parse", "--git-common-dir"]);
		const root = gitAnswer(cwd, ["rev-parse", "--show-toplevel"]);
		const commonDir = path.resolve(cwd, common);
		const local = pinFileStatus(path.join(commonDir, "gentle-ai", "profile-pin.json"));
		const repo = pinFileStatus(path.join(root, ".pi", "gentle-ai", "profile.json"));
		const winner = local.valid ? { source: "local", profile: local.profile } : repo.valid ? { source: "repo", profile: repo.profile } : null;
		return { root, commonDir, local, repo, winner };
	} catch {
		return { root: null, commonDir: null, local: { exists: false, valid: false }, repo: { exists: false, valid: false }, winner: null };
	}
}

function profileRows(store) {
	const profiles = store && typeof store.profiles === "object" && store.profiles !== null ? store.profiles : {};
	const rows = [];
	for (const name of Object.keys(profiles)) {
		const entry = profiles[name] && typeof profiles[name] === "object" ? profiles[name] : {};
		const orchestrator = entry.orchestrator && typeof entry.orchestrator === "object" ? entry.orchestrator : {};
		const roles = [];
		for (const agent of Object.keys(entry)) {
			if (agent === "orchestrator") continue;
			const role = entry[agent] && typeof entry[agent] === "object" ? entry[agent] : {};
			roles.push({ agent, model: text(role.model), thinking: text(role.thinking) });
		}
		roles.sort((a, b) => a.agent.localeCompare(b.agent));
		rows.push({
			name,
			orchestrator: { model: text(orchestrator.model), thinking: text(orchestrator.thinking) },
			roles,
		});
	}
	return rows;
}

function profilesRead(input) {
	const p = paths(input);
	if (!fs.existsSync(p.profilesPath)) {
		return { ok: false, reason: "profiles_missing", path: p.profilesPath };
	}
	let store;
	try {
		store = readJson(p.profilesPath);
	} catch (error) {
		return { ok: false, reason: "invalid_profiles", path: p.profilesPath, error: cut(error && error.message, 300) };
	}
	if (!store || typeof store !== "object" || typeof store.profiles !== "object" || store.profiles === null) {
		return { ok: false, reason: "invalid_profiles", path: p.profilesPath, error: "missing profiles object" };
	}
	return {
		ok: true,
		path: p.profilesPath,
		store,
		names: Object.keys(store.profiles),
		active: text(store.active),
		workflow: store.workflow && typeof store.workflow === "object" ? store.workflow : {},
		rows: profileRows(store),
		pin: pinStatus(text(input.cwd), input),
	};
}

function cleanModel(value, role) {
	const model = text(value).trim();
	if (model === "") {
		if (role === "orchestrator") throw new Error("the orchestrator needs a model");
		return "";
	}
	if (!MODEL_RE.test(model)) throw new Error(`not a provider/model id: ${cut(model, 80)}`);
	return model;
}

function cleanThinking(value) {
	const thinking = text(value).trim();
	if (thinking === "") return "";
	if (!THINKING.has(thinking)) throw new Error(`unknown thinking level: ${cut(thinking, 40)}`);
	return thinking;
}

function writeAtomic(file, body) {
	const dir = path.dirname(file);
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const temp = path.join(dir, `.${path.basename(file)}.${process.pid}.${Math.random().toString(36).slice(2, 8)}.tmp`);
	fs.writeFileSync(temp, body, { encoding: "utf8", mode: 0o600 });
	fs.renameSync(temp, file);
}

function profilesPatch(input) {
	const p = paths(input);
	if (!fs.existsSync(p.profilesPath)) {
		return { ok: false, reason: "profiles_missing", path: p.profilesPath };
	}
	let store;
	try {
		store = readJson(p.profilesPath);
	} catch (error) {
		return { ok: false, reason: "invalid_profiles", path: p.profilesPath, error: cut(error && error.message, 300) };
	}
	if (!store || typeof store.profiles !== "object" || store.profiles === null) {
		return { ok: false, reason: "invalid_profiles", path: p.profilesPath };
	}
	const changes = Array.isArray(input.changes) ? input.changes : [];
	if (changes.length === 0) return { ok: true, path: p.profilesPath, changed: 0, backup: null };
	if (changes.length > 200) return { ok: false, reason: "too_many_changes" };

	const cleaned = [];
	try {
		for (const change of changes) {
			const profile = text(change && change.profile);
			const role = text(change && change.role) || "orchestrator";
			const field = text(change && change.field);
			if (!Object.prototype.hasOwnProperty.call(store.profiles, profile)) throw new Error(`unknown profile: ${cut(profile, 80)}`);
			if (role !== "orchestrator" && !Object.prototype.hasOwnProperty.call(store.profiles[profile], role)) {
				throw new Error(`unknown role in ${profile}: ${cut(role, 80)}`);
			}
			if (field !== "model" && field !== "thinking") throw new Error(`unknown field: ${cut(field, 40)}`);
			const value = field === "model" ? cleanModel(change.value, role) : cleanThinking(change.value);
			cleaned.push({ profile, role, field, value });
		}
	} catch (error) {
		return { ok: false, reason: "invalid_change", error: cut(error && error.message, 300) };
	}

	let changed = 0;
	for (const change of cleaned) {
		const entry = store.profiles[change.profile];
		if (change.role !== "orchestrator" && (!entry[change.role] || typeof entry[change.role] !== "object")) entry[change.role] = {};
		if (change.role === "orchestrator" && (!entry.orchestrator || typeof entry.orchestrator !== "object")) entry.orchestrator = {};
		const target = change.role === "orchestrator" ? entry.orchestrator : entry[change.role];
		const before = target[change.field];
		if (change.value === "") {
			if (Object.prototype.hasOwnProperty.call(target, change.field)) {
				delete target[change.field];
				changed += 1;
			}
		} else if (before !== change.value) {
			target[change.field] = change.value;
			changed += 1;
		}
	}
	if (changed === 0) return { ok: true, path: p.profilesPath, changed: 0, backup: null };

	let backup = null;
	if (input.backup !== false) {
		backup = `${p.profilesPath}.bak`;
		try {
			fs.copyFileSync(p.profilesPath, backup);
		} catch {
			backup = null;
		}
	}
	writeAtomic(p.profilesPath, JSON.stringify(store, null, 2) + "\n");
	return { ok: true, path: p.profilesPath, changed, backup };
}

function pinWrite(input) {
	const p = paths(input);
	const profile = text(input.profile);
	const cwd = text(input.cwd);
	const mode = text(input.mode) || "local";
	if (!NAME_RE.test(profile)) return { ok: false, reason: "invalid_profile" };
	if (!cwd) return { ok: false, reason: "no_cwd" };
	if (!fs.existsSync(p.profilesPath)) return { ok: false, reason: "profiles_missing" };
	let store;
	try {
		store = readJson(p.profilesPath);
	} catch {
		return { ok: false, reason: "invalid_profiles" };
	}
	if (!store || !store.profiles || !Object.prototype.hasOwnProperty.call(store.profiles, profile)) {
		return { ok: false, reason: "unknown_profile" };
	}
	try {
		const common = path.resolve(cwd, gitAnswer(cwd, ["rev-parse", "--git-common-dir"]));
		const root = gitAnswer(cwd, ["rev-parse", "--show-toplevel"]);
		const file =
			mode === "repo"
				? path.join(root, ".pi", "gentle-ai", "profile.json")
				: path.join(common, "gentle-ai", "profile-pin.json");
		const body = JSON.stringify({ kind: PIN_KIND, version: PIN_VERSION, profile }, null, 2) + "\n";
		writeAtomic(file, body);
		return { ok: true, path: file, kind: mode === "repo" ? "repo" : "local", profile };
	} catch (error) {
		return { ok: false, reason: "not_a_repository", error: cut(error && error.message, 200) };
	}
}

function taskView(task, file, mtimeMs, now, staleHours) {
	const status = text(task.status);
	const active = ACTIVE.has(status);
	const since = Number(task.lastActivityAt || task.startedAt || task.createdAt || mtimeMs || 0);
	const stale = active && now - since > staleHours * 3600 * 1000;
	return {
		id: text(task.id),
		agent: text(task.agent),
		label: cut(task.explicitLabel || task.label, 120),
		mode: text(task.mode),
		status,
		model: text(task.model),
		modelSource: text(task.modelSource),
		thinking: text(task.thinking),
		cwd: text(task.cwd),
		parentSessionId: text(task.parentSessionId),
		turns: Number(task.turns || 0),
		toolCalls: Number(task.toolCalls || 0),
		tokens: Number(task.tokens || 0),
		usage: task.usage && typeof task.usage === "object" ? task.usage : {},
		createdAt: Number(task.createdAt || 0),
		startedAt: Number(task.startedAt || 0),
		endedAt: Number(task.endedAt || 0),
		lastStep: text(task.lastStep),
		lastActivityAt: Number(task.lastActivityAt || 0),
		file,
		mtimeMs,
		active,
		stale,
	};
}

function tasksList(input) {
	const p = paths(input);
	const dir = p.tasksDir;
	const now = Number.isFinite(input.now) ? Number(input.now) : Date.now();
	const staleHours = Number.isFinite(input.staleHours) ? Math.max(1, Number(input.staleHours)) : 12;
	const limit = Math.min(200, Math.max(1, Number(input.limit) || 50));
	if (!fs.existsSync(dir)) {
		return { ok: true, dir, tasks: [], active: 0, scanned: 0, invalid: 0, missing: true };
	}
	let names;
	try {
		names = fs.readdirSync(dir, { withFileTypes: true });
	} catch (error) {
		return { ok: false, reason: "tasks_unreadable", dir, error: cut(error && error.message, 200) };
	}
	const files = [];
	for (const entry of names) {
		if (!entry.isFile() || !entry.name.endsWith(".json") || entry.name.startsWith(".")) continue;
		const file = path.join(dir, entry.name);
		let mtimeMs = 0;
		try {
			mtimeMs = fs.statSync(file).mtimeMs;
		} catch {
			continue;
		}
		files.push({ file, mtimeMs });
	}
	files.sort((a, b) => b.mtimeMs - a.mtimeMs);
	let invalid = 0;
	let activeTotal = 0;
	let inactiveKept = 0;
	const tasks = [];
	for (const item of files) {
		const onlyActive = inactiveKept >= limit;
		let parsed;
		try {
			parsed = readTaskHeader(item.file, onlyActive);
		} catch {
			if (!onlyActive) invalid += 1;
			continue;
		}
		if (parsed.skip) continue;
		const task = parsed.task;
		if (!task || typeof task !== "object" || !task.id || !task.agent || !task.status) {
			if (!onlyActive) invalid += 1;
			continue;
		}
		const isActive = ACTIVE.has(text(task.status));
		if (onlyActive && !isActive) continue;
		const view = taskView(task, path.basename(item.file), item.mtimeMs, now, staleHours);
		if (view.active) {
			activeTotal += 1;
		} else {
			inactiveKept += 1;
		}
		tasks.push(view);
	}
	tasks.sort((a, b) => Number(b.active) - Number(a.active) || b.createdAt - a.createdAt);
	return {
		ok: true,
		dir,
		tasks: tasks.slice(0, limit),
		active: activeTotal,
		scanned: files.length,
		invalid,
		missing: false,
	};
}

function tasksThread(input) {
	const p = paths(input);
	const id = text(input.id);
	if (!ID_RE.test(id)) return { ok: false, reason: "invalid_id" };
	const file = path.join(p.tasksDir, `${id}.json`);
	if (!fs.existsSync(file)) return { ok: false, reason: "not_found" };
	let data;
	try {
		data = readJson(file);
	} catch {
		return { ok: false, reason: "invalid_task" };
	}
	const task = data && data.task && typeof data.task === "object" ? data.task : {};
	const thread = data && data.thread && typeof data.thread === "object" ? data.thread : {};
	const all = Array.isArray(thread.items) ? thread.items : [];
	const items = all.slice(-40).map((item) => {
		const kind = text(item.kind);
		if (kind === "tool") {
			return {
				kind: "tool",
				name: cut(item.name, 80),
				args: formatArgs(item.args, 500),
				running: item.running === true,
				isError: item.isError === true,
				output: cut(item.output, 500),
			};
		}
		return { kind: kind || "text", text: cut(item.text, 2000) };
	});
	return {
		ok: true,
		id,
		label: cut(task.explicitLabel || task.label, 120),
		prompt: cut(task.prompt, 4000),
		result: cut(task.result, 8000),
		error: cut(task.error, 1000),
		lastStep: cut(task.lastStep, 200),
		items,
		dropped: Number(thread.dropped || 0),
		truncated: all.length > items.length,
	};
}

function readStdin() {
	return new Promise((resolve) => {
		let raw = "";
		if (process.stdin.isTTY) return resolve("");
		process.stdin.setEncoding("utf8");
		process.stdin.on("data", (chunk) => {
			raw += chunk;
		});
		process.stdin.on("end", () => resolve(raw));
		process.stdin.on("error", () => resolve(raw));
	});
}

async function main() {
	const isFile = typeof require.main !== "undefined" && require.main === module;
	const op = isFile ? process.argv[2] : process.argv[1];
	let input = {};
	const raw = await readStdin();
	if (raw.trim() !== "") {
		try {
			input = JSON.parse(raw);
		} catch (error) {
			process.stdout.write(JSON.stringify({ ok: false, reason: "invalid_input", error: cut(error && error.message, 200) }));
			return;
		}
	}
	let answer;
	switch (op) {
		case "resolve":
			answer = resolveAnswer(input);
			break;
		case "profiles.read":
			answer = profilesRead(input);
			break;
		case "profiles.patch":
			answer = profilesPatch(input);
			break;
		case "pin.write":
			answer = pinWrite(input);
			break;
		case "tasks.list":
			answer = tasksList(input);
			break;
		case "tasks.thread":
			answer = tasksThread(input);
			break;
		default:
			answer = { ok: false, reason: "unknown_op", op: cut(op, 80) };
	}
	process.stdout.write(JSON.stringify(answer));
}

if (typeof module !== "undefined" && module.exports) {
	module.exports = { resolveAnswer, profilesRead, profilesPatch, pinWrite, tasksList, tasksThread, paths };
}

main().catch((error) => {
	process.stdout.write(JSON.stringify({ ok: false, reason: "bridge_error", error: cut(error && error.message, 300) }));
});
]==]
-- END BRIDGE

local function run(op: string, args: any): any
	local payload = zeron.json.encode(args or {})
	local ran = zeron.run("node", { "-e", BRIDGE, op }, { stdin = payload, timeout = 60 }):await()
	local ok, data = pcall(zeron.json.decode, ran.stdout)
	if not ok or type(data) ~= "table" then
		local why = if type(ran.stderr) == "string" and ran.stderr ~= "" then ran.stderr else ran.stdout
		error(`bridge {op} failed: {why}`, 0)
	end
	return data
end

zeron.serve("resolve", function(args: any): any
	return run("resolve", args)
end, { safe = true })

zeron.serve("list", function(args: any): any
	return run("tasks.list", args)
end, { safe = true })

zeron.serve("thread", function(args: any): any
	return run("tasks.thread", args)
end, { safe = true })

local stop_watch: (() -> ())? = nil

zeron.serve("watch", function(args: any): any
	local dir = if type(args) == "table" then args.tasksDir else nil
	if type(dir) ~= "string" or dir == "" then
		error("tasksDir is required", 0)
	end
	if stop_watch then
		stop_watch()
		stop_watch = nil
	end
	local ok, result = pcall(function(): () -> ()
		return zeron.watch({ dir }, function()
			zeron.emit("tasks.changed", { dir = dir })
		end, { quiet = 400 })
	end)
	if not ok then
		error(result, 0)
	end
	stop_watch = result
	return { watching = true, dir = dir }
end, { safe = true })

zeron.on_stop(function()
	if stop_watch then
		stop_watch()
		stop_watch = nil
	end
end)
