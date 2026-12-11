import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync, readFileSync, mkdirSync, cpSync, existsSync, readdirSync, rmSync, utimesSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const ROOT = resolve(import.meta.dirname, "..");
const BRIDGE = join(ROOT, "shared", "bridge.js");
const PROFILES = join(ROOT, "tests", "fixtures", "profiles.json");
const TASKS = join(ROOT, "tests", "fixtures", "tasks");
const RUN = join(TASKS, "run-1.json");
const DONE = join(TASKS, "done-1.json");
const BAD = join(TASKS, "bad.json");

function call(op, input = {}) {
	const out = execFileSync(process.execPath, [BRIDGE, op], {
		input: JSON.stringify(input),
		encoding: "utf8",
		timeout: 20000,
	});
	return JSON.parse(out);
}

function temp() {
	return mkdtempSync(join(tmpdir(), "pi-plugin-test-"));
}

function copyProfiles() {
	const dir = temp();
	const path = join(dir, "profiles.json");
	cpSync(PROFILES, path);
	return { dir, path };
}

function copyTasks() {
	const dir = temp();
	mkdirSync(dir, { recursive: true });
	cpSync(TASKS, dir, { recursive: true });
	return dir;
}

test("resolve points at the Pi agent and config homes", () => {
	const home = temp();
	const answer = call("resolve", { home });
	assert.equal(answer.ok, true);
	assert.equal(answer.home, home);
	assert.equal(answer.agentHome, join(home, ".pi", "agent"));
	assert.equal(answer.configHome, join(home, ".pi", "gentle-ai"));
	assert.equal(answer.profilesPath, join(home, ".pi", "gentle-ai", "profiles.json"));
	assert.equal(answer.tasksDir, join(home, ".pi", "agent", "gentle-agents", "tasks"));
	assert.equal(answer.profilesExists, false);
});

test("resolve expands a leading ~ against the home it was given", () => {
	const home = temp();
	const answer = call("resolve", { home, agentHome: "~/.pi/agent", configHome: "~/.pi/gentle-ai" });
	assert.equal(answer.agentHome, join(home, ".pi", "agent"));
	assert.equal(answer.configHome, join(home, ".pi", "gentle-ai"));
});

test("profiles.read returns every profile, roles and the active marker", () => {
	const answer = call("profiles.read", { profilesPath: PROFILES });
	assert.equal(answer.ok, true);
	assert.deepEqual(answer.names, ["team", "local", "empty"]);
	assert.equal(answer.active, "team");
	assert.equal(answer.rows.length, 3);
	const team = answer.rows.find((row) => row.name === "team");
	assert.deepEqual(team.orchestrator, { model: "anthropic/claude-sonnet-4", thinking: "high" });
	assert.deepEqual(team.roles.map((role) => role.agent), ["review", "worker"]);
	assert.equal(team.roles[1].model, "anthropic/claude-haiku-4");
});

test("profiles.read reports a missing store without inventing one", () => {
	const answer = call("profiles.read", { profilesPath: join(temp(), "nope.json") });
	assert.equal(answer.ok, false);
	assert.equal(answer.reason, "profiles_missing");
});

test("profiles.patch updates only the requested fields and keeps everything else", () => {
	const { path } = copyProfiles();
	const before = JSON.parse(readFileSync(path, "utf8"));
	const answer = call("profiles.patch", {
		profilesPath: path,
		changes: [
			{ profile: "team", role: "worker", field: "model", value: "openai/gpt-6" },
			{ profile: "team", role: "worker", field: "thinking", value: "" },
			{ profile: "team", role: "orchestrator", field: "thinking", value: "medium" },
		],
	});
	assert.equal(answer.ok, true);
	assert.equal(answer.changed, 3);
	assert.equal(answer.backup, `${path}.bak`);
	assert.equal(existsSync(answer.backup), true);
	const after = JSON.parse(readFileSync(path, "utf8"));
	assert.equal(after.custom.keep, "me");
	assert.equal(after.active, "team");
	assert.deepEqual(after.workflow, before.workflow);
	assert.equal(after.profiles.team.worker.model, "openai/gpt-6");
	assert.equal("thinking" in after.profiles.team.worker, false);
	assert.equal(after.profiles.team.orchestrator.thinking, "medium");
	assert.equal(after.profiles.local.worker.model, "aperture/deepseek-v4.1-flash");
	assert.equal(after.profiles.team.review.model, "openrouter/anthropic/claude-3.5-sonnet");
	assert.equal(readdirSync(join(path, "..")).some((name) => name.endsWith(".tmp")), false);
});

test("profiles.patch refuses invalid models, thinking levels, profiles and roles", () => {
	const { path } = copyProfiles();
	const cases = [
		[{ profile: "team", role: "worker", field: "model", value: "no-slash" }, "invalid_change"],
		[{ profile: "team", role: "worker", field: "model", value: "a b/c" }, "invalid_change"],
		[{ profile: "team", role: "worker", field: "thinking", value: "ultra" }, "invalid_change"],
		[{ profile: "ghost", role: "worker", field: "model", value: "a/b" }, "invalid_change"],
		[{ profile: "team", role: "ghost", field: "model", value: "a/b" }, "invalid_change"],
		[{ profile: "team", role: "orchestrator", field: "model", value: "" }, "invalid_change"],
	];
	for (const [change, reason] of cases) {
		const answer = call("profiles.patch", { profilesPath: path, changes: [change] });
		assert.equal(answer.ok, false, JSON.stringify(change));
		assert.equal(answer.reason, reason);
	}
	const after = JSON.parse(readFileSync(path, "utf8"));
	assert.equal(after.profiles.team.worker.model, "anthropic/claude-haiku-4");
});

test("profiles.patch is a no-op when nothing changed", () => {
	const { path } = copyProfiles();
	const answer = call("profiles.patch", {
		profilesPath: path,
		changes: [{ profile: "team", role: "worker", field: "model", value: "anthropic/claude-haiku-4" }],
	});
	assert.equal(answer.ok, true);
	assert.equal(answer.changed, 0);
	assert.equal(answer.backup, null);
});

test("pin.write creates the local gentle-pi pin in a git repository", () => {
	const repo = temp();
	execFileSync("git", ["init", "-q", repo]);
	const answer = call("pin.write", { cwd: repo, profile: "team", profilesPath: PROFILES, mode: "local" });
	assert.equal(answer.ok, true);
	assert.equal(answer.kind, "local");
	assert.equal(answer.profile, "team");
	assert.match(answer.path, /\.git\/gentle-ai\/profile-pin\.json$/);
	const pin = JSON.parse(readFileSync(answer.path, "utf8"));
	assert.deepEqual(pin, { kind: "gentle-pi.agent_model_profile_pin", version: 1, profile: "team" });
});

test("pin.write refuses an unknown profile and a non-repository", () => {
	const repo = temp();
	execFileSync("git", ["init", "-q", repo]);
	const unknown = call("pin.write", { cwd: repo, profile: "ghost", profilesPath: PROFILES });
	assert.equal(unknown.ok, false);
	assert.equal(unknown.reason, "unknown_profile");
	const outside = call("pin.write", { cwd: temp(), profile: "team", profilesPath: PROFILES });
	assert.equal(outside.ok, false);
	assert.equal(outside.reason, "not_a_repository");
});

test("tasks.list maps active tasks first, keeps privacy and marks stale runs", () => {
	const dir = copyTasks();
	const now = 1000 + 2 * 3600 * 1000;
	const answer = call("tasks.list", { tasksDir: dir, now, staleHours: 1, limit: 50 });
	assert.equal(answer.ok, true);
	assert.equal(answer.active, 1);
	assert.equal(answer.tasks.length, 2);
	assert.equal(answer.tasks[0].id, "run-1");
	assert.equal(answer.tasks[0].active, true);
	assert.equal(answer.tasks[0].stale, true);
	assert.equal(answer.tasks[1].id, "done-1");
	assert.equal(answer.tasks[1].active, false);
	assert.equal(answer.tasks[1].stale, false);
	const running = JSON.stringify(answer.tasks[0]);
	assert.equal(running.includes("SECRET"), false);
	assert.equal("prompt" in answer.tasks[0], false);
	assert.equal("result" in answer.tasks[0], false);
	assert.equal("error" in answer.tasks[0], false);
	assert.equal(answer.invalid, 1);
});

test("tasks.list keeps an old active task even when the limit is small", () => {
	const dir = copyTasks();
	const answer = call("tasks.list", { tasksDir: dir, limit: 1, now: 1000, staleHours: 100 });
	assert.equal(answer.ok, true);
	assert.equal(answer.tasks.length, 1);
	assert.equal(answer.tasks[0].id, "run-1");
	assert.equal(answer.active, 1);
});

test("tasks.list returns an honest empty state when the directory is missing", () => {
	const answer = call("tasks.list", { tasksDir: join(temp(), "nope") });
	assert.equal(answer.ok, true);
	assert.deepEqual(answer.tasks, []);
	assert.equal(answer.active, 0);
	assert.equal(answer.missing, true);
});

test("tasks.thread returns bounded items and refuses bad ids", () => {
	const dir = copyTasks();
	const answer = call("tasks.thread", { tasksDir: dir, id: "run-1" });
	assert.equal(answer.ok, true);
	assert.equal(answer.id, "run-1");
	assert.equal(answer.items.length, 2);
	assert.equal(answer.items[1].kind, "tool");
	assert.equal(answer.items[1].name, "read");
	const missing = call("tasks.thread", { tasksDir: dir, id: "ghost" });
	assert.equal(missing.ok, false);
	assert.equal(missing.reason, "not_found");
	const bad = call("tasks.thread", { tasksDir: dir, id: "../escape" });
	assert.equal(bad.ok, false);
	assert.equal(bad.reason, "invalid_id");
});

test("tasks.thread returns bounded items, details, and formats object tool args", () => {
	const dir = temp();
	const sample = {
		task: {
			id: "obj-1",
			agent: "gentle-ai-explore",
			label: "map backend domain",
			mode: "background",
			status: "completed",
			prompt: "Inspect routes and controllers",
			result: "## Summary\nAll clean.",
			tokens: 12345,
			lastStep: "done",
			createdAt: 1000,
		},
		thread: {
			items: [
				{ kind: "tool", name: "read", args: { path: "/repo/phpunit.xml" }, output: "<phpunit/>" },
				{ kind: "text", text: "Done." },
			],
		},
	};
	writeFileSync(join(dir, "obj-1.json"), JSON.stringify(sample));
	const listed = call("tasks.list", { tasksDir: dir, now: 2000, staleHours: 12, limit: 10 });
	assert.equal(listed.ok, true);
	assert.equal(listed.tasks[0].label, "map backend domain");
	assert.equal(listed.tasks[0].mode, "background");
	assert.equal(listed.tasks[0].tokens, 12345);
	assert.equal("prompt" in listed.tasks[0], false);
	const detail = call("tasks.thread", { tasksDir: dir, id: "obj-1" });
	assert.equal(detail.ok, true);
	assert.equal(detail.label, "map backend domain");
	assert.equal(detail.prompt, "Inspect routes and controllers");
	assert.equal(detail.result, "## Summary\nAll clean.");
	assert.equal(detail.items[0].args, "path: /repo/phpunit.xml");
});

test("tasks.list fast-parses large files without thread overhead and keeps old active runs", () => {
	const dir = temp();
	const hugeThread = { items: Array.from({ length: 120 }, (_, i) => ({ kind: "text", text: `line ${i} ` + "x".repeat(400) })) };
	const makeTask = (id, status, createdAt, extra = {}) =>
		JSON.stringify({
			task: {
				id,
				agent: "gentle-ai-explore",
				label: `task ${id}`,
				status,
				prompt: 'contains ,"thread": inside string',
				createdAt,
				...extra,
			},
			thread: hugeThread,
		});
	const oldFile = join(dir, "old-active.json");
	const midFile = join(dir, "mid-done.json");
	const newFile = join(dir, "new-done.json");
	writeFileSync(oldFile, makeTask("old-active", "running", 1000));
	writeFileSync(midFile, makeTask("mid-done", "completed", 2000));
	writeFileSync(newFile, makeTask("new-done", "completed", 3000));
	utimesSync(oldFile, 1000, 1000);
	utimesSync(midFile, 2000, 2000);
	utimesSync(newFile, 3000, 3000);
	const answer = call("tasks.list", { tasksDir: dir, now: 5000, staleHours: 12, limit: 1 });
	assert.equal(answer.ok, true);
	assert.equal(answer.active, 1);
	assert.equal(answer.tasks.length, 1);
	assert.equal(answer.tasks[0].id, "old-active");
	assert.equal(answer.tasks[0].label, "task old-active");
	const full = call("tasks.list", { tasksDir: dir, now: 5000, staleHours: 12, limit: 10 });
	assert.equal(full.tasks.length, 3);
	assert.equal(full.tasks[0].id, "old-active");
});

test("an unknown operation is a typed refusal", () => {
	const answer = call("nope");
	assert.equal(answer.ok, false);
	assert.equal(answer.reason, "unknown_op");
});