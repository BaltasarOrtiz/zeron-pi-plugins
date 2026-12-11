local zeron = require("./zeron")("pi-subagents")

local Button = require("@ds/button")
local IconButton = require("@ds/icon_button").IconButton
local Icon = require("@ds/icon")
local Badge = require("@ds/badge")
local Text = require("@ds/text")
local FadeText = require("@ds/fade_text")
local Tabs = require("@ds/tabs")
local Dropdown = require("@ds/dropdown")
local SearchField = require("@ds/search_field")
local ListRow = require("@ds/list_row").ListRow
local SectionTitle = require("@ds/section_title")
local EmptyState = require("@ds/empty_state")
local PanelHome = require("@ds/panel_home")
local Markdown = require("@ds/markdown")
local git = require("@ds/git")
local status = require("@ds/status")
local banner = require("@ds/banner")
local skeleton = require("@ds/skeleton")
local material = require("@ds/material")
local control = require("@ds/control")

local agent_home = zeron.setting("agent_home")
local limit = zeron.setting("limit")
local stale_hours = zeron.setting("stale_hours")

local feed_data = ui.state("pi-subagents.data", nil :: any)
local feed_rev = ui.state("pi-subagents.rev", 0)
local feed_err = ui.state("pi-subagents.err", nil :: string?)
local feed_loading = ui.state("pi-subagents.loading", false)
local clock = ui.state("pi-subagents.clock", os.time())
local requested_task = ui.state("pi-subagents.focus", nil :: string?)

local TONE: { [string]: string } = {
	queued = "neutral",
	running = "accent",
	waiting = "warning",
	completed = "success",
	failed = "danger",
	cancelled = "neutral",
	timed_out = "danger",
}

local SPLIT_MIN = 820
local ALL_PROJECTS = "__all__"

local function service(): any
	return zeron.service()
end

local function args(extra: any?): any
	local out = extra or {}
	local a = agent_home:get()
	if type(a) == "string" and a ~= "" then
		out.agentHome = a
	end
	return out
end

local function why_err(err: any): string
	local text = tostring(err)
	if type(text) == "string" and text ~= "" and text ~= "nil" then
		return text
	end
	return zeron.reason(err)
end

local function project_name(cwd: string?): string
	if type(cwd) ~= "string" or cwd == "" then
		return "Other"
	end
	local clean = string.gsub(cwd, "/+$", "")
	local leaf = string.match(clean, "([^/]+)$")
	return if leaf and leaf ~= "" then leaf else clean
end

local function short_path(path: string?): string
	if type(path) ~= "string" or path == "" then
		return ""
	end
	local clean = string.gsub(path, "/+$", "")
	local tail = string.match(clean, "([^/]+/[^/]+)$")
	return tail or clean
end

local function short_model(model: string?): string
	if type(model) ~= "string" or model == "" then
		return "default"
	end
	local tail = string.match(model, "/([^/]+)$")
	return tail or model
end

local function task_title(task: any): string
	if type(task.label) == "string" and task.label ~= "" then
		return task.label
	end
	if type(task.agent) == "string" and task.agent ~= "" then
		return task.agent
	end
	return tostring(task.id or "subagent")
end

local function status_kind(task: any): status.Kind
	local s = tostring(task.status or "")
	if s == "running" or s == "queued" then
		return "working"
	elseif s == "waiting" then
		return "waiting"
	elseif s == "completed" then
		return "done"
	elseif s == "failed" or s == "timed_out" then
		return "failed"
	end
	return "done"
end

local function format_duration(ms: number): string
	local secs = math.max(0, math.floor(ms / 1000))
	if secs < 60 then
		return `{secs}s`
	elseif secs < 3600 then
		local m = secs // 60
		local s = secs % 60
		return if s > 0 then `{m}m {s}s` else `{m}m`
	end
	local h = secs // 3600
	local m = (secs % 3600) // 60
	return `{h}h {m}m`
end

local function elapsed(task: any, now_s: number?): string
	local start = if (task.startedAt or 0) > 0 then task.startedAt else (task.createdAt or 0)
	if start <= 0 then
		return "0s"
	end
	local finish = if (task.endedAt or 0) > 0 then task.endedAt else (now_s or os.time()) * 1000
	return format_duration(math.max(0, finish - start))
end

local function format_ago(ts_ms: number?, now_s: number): string
	local t = tonumber(ts_ms) or 0
	if t <= 0 then
		return ""
	end
	local diff = math.max(0, now_s - math.floor(t / 1000))
	if diff < 45 then
		return "just now"
	elseif diff < 3600 then
		return `{diff // 60}m ago`
	elseif diff < 86400 then
		return `{diff // 3600}h ago`
	end
	return `{diff // 86400}d ago`
end

local function total_tokens(task: any): number
	local direct = tonumber(task.tokens)
	if direct and direct > 0 then
		return direct
	end
	local usage = task.usage or {}
	local total = tonumber(usage.total)
	if total and total > 0 then
		return total
	end
	return (tonumber(usage.input) or 0)
		+ (tonumber(usage.output) or 0)
		+ (tonumber(usage.cacheRead) or 0)
		+ (tonumber(usage.cacheWrite) or 0)
end

local function format_count(n: number): string
	if n >= 1000000 then
		return string.format("%.1fM", n / 1000000)
	elseif n >= 1000 then
		return string.format("%.1fk", n / 1000)
	end
	return tostring(math.floor(n))
end

local function usage_breakdown(task: any): string
	local u = task.usage
	if type(u) ~= "table" then
		return ""
	end
	local parts = {}
	if (tonumber(u.input) or 0) > 0 then
		table.insert(parts, `in {format_count(u.input)}`)
	end
	if (tonumber(u.output) or 0) > 0 then
		table.insert(parts, `out {format_count(u.output)}`)
	end
	if (tonumber(u.cacheRead) or 0) > 0 then
		table.insert(parts, `cache {format_count(u.cacheRead)}`)
	end
	if (tonumber(u.reasoning) or 0) > 0 then
		table.insert(parts, `reason {format_count(u.reasoning)}`)
	end
	return table.concat(parts, " · ")
end

local function tool_icon(name: string): Icon.Name
	local lower = string.lower(name or "")
	if string.find(lower, "bash", 1, true) or string.find(lower, "exec", 1, true) or string.find(lower, "shell", 1, true) then
		return "terminal"
	elseif string.find(lower, "grep", 1, true) or string.find(lower, "find", 1, true) or string.find(lower, "search", 1, true) or string.find(lower, "glob", 1, true) then
		return "search"
	elseif string.find(lower, "read", 1, true) or string.find(lower, "edit", 1, true) or string.find(lower, "write", 1, true) or string.find(lower, "file", 1, true) then
		return "file-code"
	end
	return "command"
end

local function task_matches_filter(task: any, filter: string): boolean
	if filter == "running" then
		return task.active == true
	elseif filter == "completed" then
		return task.status == "completed"
	elseif filter == "failed" then
		return task.status == "failed" or task.status == "timed_out" or task.status == "cancelled"
	end
	return true
end

local function task_matches_query(task: any, query: string): boolean
	if query == "" then
		return true
	end
	local hay = string.lower(
		`{task.label or ""} {task.agent or ""} {task.model or ""} {task.cwd or ""} {task.status or ""} {task.lastStep or ""} {task.id or ""}`
	)
	for word in string.gmatch(string.lower(query), "%S+") do
		if not string.find(hay, word, 1, true) then
			return false
		end
	end
	return true
end

local function task_in_cwd(task: any, cwd: string?): boolean
	if type(cwd) ~= "string" or cwd == "" or type(task.cwd) ~= "string" or task.cwd == "" then
		return false
	end
	local a = string.gsub(cwd, "/+$", "")
	local b = string.gsub(task.cwd, "/+$", "")
	return a == b or string.sub(b, 1, #a + 1) == `{a}/` or string.sub(a, 1, #b + 1) == `{b}/`
end

-- Single shared feed lifecycle across the sidebar page, side-panel tab, and
-- in-chat indicators so we never duplicate polls or watchers.
local watched_dir: string? = nil
local feed_req = 0

local function refresh_feed()
	feed_req += 1
	local mine = feed_req
	feed_loading:set(true)
	local payload = args({ limit = limit:get(), staleHours = stale_hours:get() })
	service():call("list", payload):after(function(res: any)
		if mine ~= feed_req then
			return
		end
		feed_loading:set(false)
		if not res or not res.ok then
			feed_err:set(if res and res.reason then res.reason else "read failed")
			return
		end
		feed_err:set(nil)
		feed_data:set(res)
		feed_rev:set(feed_rev:peek() + 1)
		clock:set(os.time())
		if res.dir and not res.missing and watched_dir ~= res.dir then
			local target = res.dir
			watched_dir = target
			service():call("watch", { tasksDir = target }):after(nil, function()
				if watched_dir == target then
					watched_dir = nil
				end
			end)
		end
	end, function(err: any)
		if mine ~= feed_req then
			return
		end
		feed_loading:set(false)
		feed_err:set(why_err(err))
	end)
end

ui.effect(refresh_feed)

service():on("tasks.changed", function()
	refresh_feed()
end)

-- Keep background cost at zero while idle: inotify (`tasks.changed`) drives
-- real-time updates, so the 30s safety tick only runs when the watcher is not
-- active yet, recovery from an error is needed, or tasks are actively running.
zeron.every(30, function()
	local d = feed_data:peek()
	local active = d ~= nil and (d.active or 0) > 0
	if watched_dir == nil or d == nil or feed_err:peek() ~= nil then
		refresh_feed()
	elseif active and zeron.window(true).shown then
		refresh_feed()
	end
end)

-- Only tick the 1-second elapsed clock while at least one subagent is active.
local stop_clock: (() -> ())? = nil
ui.effect(function()
	local d = feed_data:get()
	local active = d ~= nil and (d.active or 0) > 0
	if active and stop_clock == nil then
		clock:set(os.time())
		stop_clock = ui.every(1000, function()
			clock:set(os.time())
		end)
	elseif not active and stop_clock ~= nil then
		stop_clock()
		stop_clock = nil
	end
end)

local function open_subagents_tab(panel: any, session: any?, focus_id: string?)
	if not panel then
		return
	end
	if focus_id then
		requested_task:set(focus_id)
	end
	panel.open_tab({
		kind = "pi-subagents",
		title = "Pi subagents",
		icon = "users-group-rounded",
		data = {
			key = "pi-subagents",
			session = if session then session.id else nil,
			cwd = if session then session.cwd else nil,
		},
	})
end

local function stat_cell(label: string, value: string | () -> string, sub: (string | () -> string)?, grow_weight: number?): Node
	return ui.column({
		grow = grow_weight or 1,
		basis = 0,
		min_w = 110,
		px = "$space.3",
		py = "$space.2",
		gap = "$zeron.space.hair",
		Text({ label, style = "label", tone = "tertiary" }),
		FadeText({ value, literal = true, text_size = "$font.size.md", weight = "$font.weight.medium", color = "$text.primary" }),
		if sub ~= nil and sub ~= ""
			then Text({ sub, style = "label", tone = "tertiary", truncate = true })
			else nil,
	})
end

local function activity_timeline(detail: any, is_active: boolean): Node
	local items = if detail and type(detail.items) == "table" then detail.items else {}
	if #items == 0 then
		return EmptyState({
			icon = "terminal",
			size = "sm",
			title = if is_active then "No steps recorded yet" else "No activity items",
			body = if is_active
				then "Pi flushes task snapshots at launch and finish. Refresh to check for updates."
				else "This task did not record bounded thread items.",
		})
	end
	local rows: { Node } = {}
	for _, item in items do
		if item.kind == "tool" then
			local tool_name = if type(item.name) == "string" and item.name ~= "" then item.name else "tool"
			local lines: { Node } = {
				ui.row({
					w_full = true,
					items = "center",
					gap = "$space.2",
					ui.div({ color = if item.isError then "$danger" else "$text.tertiary", shrink = 0, Icon({ name = tool_icon(tool_name), size = 14 }) }),
					Text({ tool_name, style = "label", tone = if item.isError then "danger" else "primary" }),
					if type(item.args) == "string" and item.args ~= ""
						then FadeText({
							item.args,
							literal = true,
							grow = 1,
							min_w = 0,
							font = "$font.mono",
							text_size = "$font.size.xs",
							color = "$text.tertiary",
						})
						else ui.div({ grow = 1 }),
					if item.running
						then Badge.Badge({ "running", tone = "accent", size = "sm" })
						elseif item.isError then Badge.Badge({ "error", tone = "danger", size = "sm" })
						else nil,
				}),
			}
			if type(item.output) == "string" and item.output ~= "" then
				table.insert(
					lines,
					ui.div({
						w_full = true,
						px = "$space.2",
						py = "$space.2",
						rounded = "$radius.md",
						bg = "$zeron.secondary.bg",
						Text({ item.output, style = "mono", tone = if item.isError then "danger" else "secondary", wrap = true }),
					})
				)
			end
			table.insert(
				rows,
				ui.column({
					w_full = true,
					px = "$space.3",
					py = "$space.2",
					gap = "$space.2",
					table.unpack(lines),
				})
			)
		elseif type(item.text) == "string" and item.text ~= "" then
			table.insert(
				rows,
				ui.column({
					w_full = true,
					px = "$space.3",
					py = "$space.2",
					gap = "$space.1",
					ui.row({
						items = "center",
						gap = "$space.1",
						ui.div({ color = "$text.tertiary", shrink = 0, Icon({ name = "chat-round-line", size = 13 }) }),
						Text({ "Note", style = "label", tone = "tertiary" }),
					}),
					Text({ item.text, style = "caption", tone = "secondary", wrap = true }),
				})
			)
		end
	end
	local note = nil
	if detail and (detail.truncated or (detail.dropped or 0) > 0) then
		local parts = { `Showing {#items} latest steps` }
		if (detail.dropped or 0) > 0 then
			table.insert(parts, `{detail.dropped} earlier dropped`)
		end
		note = Text({ table.concat(parts, " · "), style = "label", tone = "tertiary" })
	end
	return ui.column({
		w_full = true,
		gap = "$space.2",
		note,
		git.card(nil, rows),
	})
end

local TaskInspector = ui.component(function(props: {
	task_id: State<string?>,
	all_tasks: State<{ any }>,
	dir_of: () -> string,
	on_back: (() -> ())?,
	on_select: (id: string) -> (),
}): Node
	local tab = ui.use_state("overview")
	local detail = ui.use_state(nil :: any)
	local detail_rev = ui.use_state(0)
	local detail_loading = ui.use_state(false)
	local detail_err = ui.use_state(nil :: string?)
	local req = 0

	local current = ui.computed(function(): any?
		local id = props.task_id:get()
		if type(id) ~= "string" or id == "" then
			return nil
		end
		for _, t in props.all_tasks:get() do
			if t.id == id then
				return t
			end
		end
		return nil
	end)

	local siblings = ui.computed(function(): { any }
		local task = current:get()
		if not task or type(task.parentSessionId) ~= "string" or task.parentSessionId == "" then
			return {}
		end
		local out = {}
		for _, t in props.all_tasks:get() do
			if t.parentSessionId == task.parentSessionId then
				table.insert(out, t)
			end
		end
		return if #out > 1 then out else {}
	end)

	local function load_detail(force_id: string?)
		local id = force_id or props.task_id:peek()
		if type(id) ~= "string" or id == "" then
			detail:set(nil)
			detail_err:set(nil)
			return
		end
		req += 1
		local mine = req
		detail_loading:set(true)
		detail_err:set(nil)
		service():call("thread", { id = id, tasksDir = props.dir_of() }):after(function(res: any)
			if mine ~= req then
				return
			end
			detail_loading:set(false)
			if res and res.ok then
				detail:set(res)
				detail_err:set(nil)
			else
				detail:set(nil)
				detail_err:set(if res and res.reason then res.reason else "read failed")
			end
			detail_rev:set(detail_rev:peek() + 1)
		end, function(err: any)
			if mine ~= req then
				return
			end
			detail_loading:set(false)
			detail:set(nil)
			detail_err:set(why_err(err))
			detail_rev:set(detail_rev:peek() + 1)
		end)
	end

	local last_key = ""
	ui.effect(function()
		local task = current:get()
		if not task then
			last_key = ""
			detail:set(nil)
			return
		end
		local key = `{task.id}:{task.mtimeMs or 0}:{task.status or ""}`
		if key ~= last_key then
			last_key = key
			load_detail(task.id)
		end
	end)

	return ui.presence(function(): string
		local task = current:get()
		return if task then task.id else ""
	end, function(id: string): Node
		if id == "" then
			return EmptyState({
				icon = "users-group-rounded",
				title = "Select a subagent run",
				body = "Choose a running or completed task on the left to inspect its prompt, result, telemetry, and tool timeline.",
				fill = true,
			})
		end
		local task = current:peek()
		if not task then
			return EmptyState({ icon = "users-group-rounded", title = "Task not found", fill = true })
		end

		local function live_task(): any
			return current:get() or task
		end

		return ui.column({
			w_full = true,
			h_full = true,
			min_h = 0,
			selectable = true,
			ui.scroll({
				w_full = true,
				h_full = true,
				fade = { 12, 12 },
				fade_overflow = true,
				ui.column({
					w_full = true,
					p = "$space.4",
					gap = "$space.4",
					ui.column({
						w_full = true,
						gap = "$space.2",
						ui.row({
							w_full = true,
							items = "center",
							gap = "$space.2",
							if props.on_back
								then IconButton({
									icon = "alt-arrow-left",
									label = "Back to list",
									tone = "quiet",
									size = "sm",
									on_click = props.on_back,
								})
								else nil,
							status.StatusIcon({
								kind = function(): status.Kind
									return status_kind(live_task())
								end,
								size = 18,
							}),
							FadeText({
								function(): string
									return task_title(live_task())
								end,
								literal = true,
								grow = 1,
								min_w = 0,
								text_size = "$font.size.lg",
								weight = "$font.weight.semibold",
								color = "$text.primary",
							}),
							ui.presence(function(): string
								local t = live_task()
								return `{t.status or ""}:{if t.stale then "stale" else ""}`
							end, function(): Node
								local t = live_task()
								local st = tostring(t.status or "")
								return ui.row({
									shrink = 0,
									items = "center",
									gap = "$space.1",
									Badge.Badge({ st, tone = (TONE[st] or "neutral") :: any, size = "md" }),
									if t.stale then Badge.Badge({ "stale?", tone = "warning", size = "md" }) else nil,
								})
							end),
							IconButton({
								icon = "refresh",
								label = "Reload task details",
								tone = "quiet",
								size = "sm",
								disabled = function(): boolean
									return detail_loading:get()
								end,
								on_click = function()
									load_detail(id)
								end,
							}),
						}),
						ui.row({
							w_full = true,
							flex_wrap = true,
							items = "center",
							gap = "$space.2",
							Badge.Badge({
								function(): string
									local t = live_task()
									return if type(t.agent) == "string" and t.agent ~= "" then t.agent else "subagent"
								end,
								icon = "bot",
								tone = "neutral",
								size = "md",
							}),
							ui.show(function(): boolean
								local t = live_task()
								return type(t.cwd) == "string" and t.cwd ~= ""
							end, Badge.Badge({
								function(): string
									return short_path(live_task().cwd)
								end,
								icon = "folder",
								tone = "neutral",
								size = "md",
							})),
							ui.show(function(): boolean
								local t = live_task()
								return type(t.mode) == "string" and t.mode ~= ""
							end, Badge.Badge({
								function(): string
									return live_task().mode or ""
								end,
								tone = "neutral",
								size = "md",
							})),
							Text({
								function(): string
									local t = live_task()
									local when = format_ago(t.startedAt or t.createdAt, clock:get())
									local step = if type(t.lastStep) == "string" and t.lastStep ~= "" then ` · step: {t.lastStep}` else ""
									return `{when}{step}`
								end,
								style = "caption",
								tone = "tertiary",
							}),
						}),
					}),
					ui.presence(function(): string
						local list = siblings:get()
						local keys = {}
						for _, s in list do
							table.insert(keys, `{s.id}:{s.status}`)
						end
						return `{id}|{table.concat(keys, ",")}`
					end, function(): Node
						local list = siblings:peek()
						if #list <= 1 then
							return ui.div({})
						end
						local chips: { Node } = {}
						for _, s in list do
							local sid = s.id
							local is_me = sid == id
							table.insert(
								chips,
								Button({
									size = "xs",
									tone = if is_me then "primary" else "secondary",
									on_click = function()
										props.on_select(sid)
									end,
									ui.row({
										items = "center",
										gap = "$space.1",
										status.StatusIcon({ kind = status_kind(s), size = 12 }),
										ui.text({
											task_title(s),
											literal = true,
											text_size = "$font.size.xs",
											weight = "$font.weight.medium",
										}),
									}),
								})
							)
						end
						return ui.column({
							w_full = true,
							gap = "$space.2",
							SectionTitle({ `Same session batch ({#list})` }),
							ui.row({ w_full = true, flex_wrap = true, gap = "$space.1", table.unpack(chips) }),
						})
					end, { w_full = true }),
					ui.presence(function(): string
						local t = live_task()
						return `{t.id}:{t.status}:{t.turns}:{t.toolCalls}:{total_tokens(t)}:{t.model or ""}:{t.thinking or ""}`
					end, function(): Node
						local t = live_task()
						local thinking = if type(t.thinking) == "string" and t.thinking ~= "" then t.thinking else "inherit"
						local source = if type(t.modelSource) == "string" and t.modelSource ~= "" then ` · {t.modelSource}` else ""
						local tok = total_tokens(t)
						return git.frame({
							ui.row({
								w_full = true,
								flex_wrap = true,
								stat_cell("Model", short_model(t.model), `{thinking}{source}`, 1.3),
								stat_cell(
									"Duration",
									function(): string
										local cur = live_task()
										return elapsed(cur, if cur.active then clock:get() else nil)
									end,
									if t.active then "live" else "finished",
									0.8
								),
								stat_cell("Execution", `{t.turns or 0} turns`, `{t.toolCalls or 0} tool calls`, 0.9),
								stat_cell("Tokens", if tok > 0 then format_count(tok) else "—", usage_breakdown(t), 1.2),
							}),
						})
					end, { w_full = true }),
					Tabs({
						value = tab,
						look = "underline",
						size = "sm",
						label = "Task sections",
						options = {
							{ value = "overview", label = "Overview", icon = "document" },
							{
								value = "activity",
								label = "Activity",
								icon = "terminal",
								count = function(): number
									local d = detail:get()
									return if d and type(d.items) == "table" then #d.items else 0
								end,
							},
						},
					}),
					ui.presence(function(): string
						if detail_loading:get() and detail:get() == nil then
							return "loading"
						end
						if detail_err:get() ~= nil and detail:get() == nil then
							return "error"
						end
						return `{tab:get()}:{detail_rev:get()}`
					end, function(mode: string): Node
						if mode == "loading" then
							return git.card(nil, {
								skeleton.Row({ lead = 20, title = 200, line = 280, trail = 48 }),
								skeleton.Row({ lead = 20, title = 180, line = 240, trail = 48 }),
							})
						elseif mode == "error" then
							return banner.Callout({
								tone = "danger",
								title = "Could not load task details",
								body = detail_err:peek() or "read failed",
								action = {
									label = "Retry",
									on_click = function()
										load_detail(id)
									end,
								},
							})
						end
						local d = detail:peek() or {}
						local t = current:peek() or task
						if tab:peek() == "activity" then
							return activity_timeline(d, t.active == true)
						end
						local blocks: { Node } = {}
						if type(d.error) == "string" and d.error ~= "" then
							table.insert(
								blocks,
								banner.Callout({
									tone = "danger",
									title = "Task error",
									body = d.error,
								})
							)
						end
						if type(d.prompt) == "string" and d.prompt ~= "" then
							table.insert(
								blocks,
								ui.column({
									w_full = true,
									gap = "$space.2",
									SectionTitle({ "Prompt" }),
									git.frame({
										padded = true,
										Text({ d.prompt, style = "body", tone = "secondary", wrap = true }),
									}),
								})
							)
						end
						if type(d.result) == "string" and d.result ~= "" then
							table.insert(
								blocks,
								ui.column({
									w_full = true,
									gap = "$space.2",
									SectionTitle({ "Result" }),
									git.frame({
										padded = true,
										Markdown({ text = d.result, small = true }),
									}),
								})
							)
						elseif t.active then
							table.insert(
								blocks,
								banner.Callout({
									tone = "info",
									title = "Subagent is running",
									body = if type(t.lastStep) == "string" and t.lastStep ~= ""
										then `Current step: {t.lastStep}. Final result appears when the subagent completes.`
										else "Pi writes the full result when the subagent finishes. Check the Activity tab for captured tool steps.",
								})
							)
						else
							table.insert(
								blocks,
								EmptyState({
									icon = "document",
									size = "sm",
									title = "No result text saved",
									body = "Check the Activity tab to inspect tool calls and notes from this run.",
								})
							)
						end
						return ui.column({ w_full = true, gap = "$space.4", table.unpack(blocks) })
					end, { w_full = true }),
				}),
			}),
		})
	end, { w_full = true, h_full = true })
end)

local function running_card(task: any, selected_id: State<string?>, on_select: (id: string) -> (), now_s: number): Node
	local tid = task.id
	local is_stale = task.stale == true
	local tok = total_tokens(task)
	local meta_parts = { task.agent or "subagent", short_model(task.model) }
	if type(task.thinking) == "string" and task.thinking ~= "" then
		table.insert(meta_parts, task.thinking)
	end
	if type(task.cwd) == "string" and task.cwd ~= "" then
		table.insert(meta_parts, project_name(task.cwd))
	end
	local stats = {}
	if (task.turns or 0) > 0 then
		table.insert(stats, `{task.turns}t`)
	end
	if (task.toolCalls or 0) > 0 then
		table.insert(stats, `{task.toolCalls} tools`)
	end
	if tok > 0 then
		table.insert(stats, `{format_count(tok)} tok`)
	end
	return ui.column({
		w_full = true,
		px = "$space.3",
		py = "$space.3",
		gap = "$space.2",
		rounded = "$radius.xl",
		cursor = "pointer",
		focusable = true,
		role = "button",
		label = task_title(task),
		bg = function(): string
			if selected_id:get() == tid then
				return "$zeron.selected.flat.bg"
			end
			return if is_stale then "$zeron.tone.warning.wash" else "$zeron.tone.accent.wash"
		end,
		border = 1,
		border_color = function(): string
			if selected_id:get() == tid then
				return "$accent"
			end
			return if is_stale then "$zeron.tone.warning.edge" else "$zeron.tone.accent.edge"
		end,
		hover = { bg = "$hover" },
		on_click = function()
			on_select(tid)
		end,
		ui.row({
			w_full = true,
			items = "center",
			gap = "$space.2",
			status.StatusIcon({ kind = status_kind(task), size = 16 }),
			FadeText({
				task_title(task),
				literal = true,
				grow = 1,
				min_w = 0,
				text_size = "$font.size.md",
				weight = "$font.weight.semibold",
				color = "$text.primary",
			}),
			if is_stale then Badge.Badge({ "stale?", tone = "warning", size = "sm" }) else nil,
			Text({
				function(): string
					return elapsed(task, clock:get())
				end,
				style = "label",
				tone = if is_stale then "secondary" else "accent",
				tabular = true,
			}),
		}),
		ui.row({
			w_full = true,
			items = "center",
			gap = "$space.2",
			Text({ table.concat(meta_parts, " · "), style = "caption", tone = "secondary", truncate = true, grow = 1, min_w = 0 }),
			if #stats > 0
				then Text({ table.concat(stats, " · "), style = "label", tone = "tertiary", tabular = true })
				else nil,
		}),
		if type(task.lastStep) == "string" and task.lastStep ~= ""
			then ui.row({
				w_full = true,
				items = "center",
				gap = "$space.1",
				ui.div({ color = "$text.tertiary", shrink = 0, Icon({ name = "terminal", size = 12 }) }),
				Text({ task.lastStep, style = "label", tone = "tertiary", truncate = true, grow = 1, min_w = 0 }),
			})
			else nil,
	})
end

local function history_row(task: any, selected_id: State<string?>, on_select: (id: string) -> (), now_s: number, show_project: boolean): Node
	local tid = task.id
	local tok = total_tokens(task)
	local meta = { task.agent or "subagent", short_model(task.model) }
	if type(task.thinking) == "string" and task.thinking ~= "" then
		table.insert(meta, task.thinking)
	end
	if show_project and type(task.cwd) == "string" and task.cwd ~= "" then
		table.insert(meta, project_name(task.cwd))
	end
	local counts = {}
	if (task.turns or 0) > 0 then
		table.insert(counts, `{task.turns}t`)
	end
	if (task.toolCalls or 0) > 0 then
		table.insert(counts, `{task.toolCalls} tools`)
	end
	if tok > 0 then
		table.insert(counts, format_count(tok))
	end
	local age = format_ago(task.endedAt or task.startedAt or task.createdAt, now_s)
	return ListRow({
		label = task_title(task),
		selected = function(): boolean
			return selected_id:get() == tid
		end,
		on_click = function()
			on_select(tid)
		end,
		ui.column({
			w_full = true,
			px = "$space.3",
			py = "$space.2",
			gap = "$zeron.space.hair",
			ui.row({
				w_full = true,
				items = "center",
				gap = "$space.2",
				status.StatusIcon({ kind = status_kind(task), size = 14 }),
				FadeText({
					task_title(task),
					literal = true,
					grow = 1,
					min_w = 0,
					text_size = "$font.size.md",
					weight = "$font.weight.medium",
					color = "$text.primary",
				}),
				Text({
					if age ~= "" then `{elapsed(task, now_s)} · {age}` else elapsed(task, now_s),
					style = "label",
					tone = "tertiary",
					tabular = true,
				}),
			}),
			ui.row({
				w_full = true,
				items = "center",
				gap = "$space.2",
				pl = 22,
				Text({ table.concat(meta, " · "), style = "caption", tone = "tertiary", truncate = true, grow = 1, min_w = 0 }),
				if #counts > 0
					then Text({ table.concat(counts, " · "), style = "label", tone = "tertiary", tabular = true })
					else nil,
			}),
		}),
	})
end

local SubagentsView = ui.component(function(props: { embedded: boolean, default_cwd: string? }): Node
	local filter = ui.use_state("all")
	local project = ui.use_state(ALL_PROJECTS)
	local query = ui.use_state("")
	local selected_id = ui.use_state(nil :: string?)
	local compact_open = ui.use_state(false)
	local width = ui.use_state(if props.embedded then 420 else 1080)

	local all_tasks = ui.computed(function(): { any }
		local d = feed_data:get()
		return if d and type(d.tasks) == "table" then d.tasks else {}
	end)

	local function dir_of(): string
		local d = feed_data:peek()
		return if d and type(d.dir) == "string" then d.dir else ""
	end

	local function is_split(): boolean
		return not props.embedded and width:get() >= SPLIT_MIN
	end

	-- React to explicit focus requests (e.g. clicking the in-chat live pill).
	ui.effect(function()
		local wanted = requested_task:get()
		if type(wanted) == "string" and wanted ~= "" then
			selected_id:set(wanted)
			compact_open:set(true)
			requested_task:set(nil)
		end
	end)

	-- Auto-select the most relevant task in wide split mode when none is chosen.
	ui.effect(function()
		local list = all_tasks:get()
		if #list == 0 then
			return
		end
		local chosen = selected_id:peek()
		if chosen then
			for _, t in list do
				if t.id == chosen then
					return
				end
			end
		end
		if is_split() then
			selected_id:set(list[1].id)
		end
	end)

	local project_items = ui.computed(function(): { Dropdown.Item }
		local counts: { [string]: number } = {}
		local active_counts: { [string]: number } = {}
		local names: { string } = {}
		for _, t in all_tasks:get() do
			local name = project_name(t.cwd)
			if not counts[name] then
				counts[name] = 0
				active_counts[name] = 0
				table.insert(names, name)
			end
			counts[name] += 1
			if t.active then
				active_counts[name] += 1
			end
		end
		table.sort(names, function(a, b)
			local aa, ba = active_counts[a] or 0, active_counts[b] or 0
			if aa ~= ba then
				return aa > ba
			end
			return string.lower(a) < string.lower(b)
		end)
		local items: { Dropdown.Item } = {
			{ value = ALL_PROJECTS, label = "All projects", icon = "folder", tag = tostring(#all_tasks:get()) },
		}
		for _, name in names do
			table.insert(items, {
				value = name,
				label = name,
				icon = "folder",
				tag = if (active_counts[name] or 0) > 0 then `{active_counts[name]} live` else tostring(counts[name]),
			})
		end
		return items
	end)

	local function scoped_tasks(): { any }
		local proj = project:get()
		local out = {}
		for _, t in all_tasks:get() do
			if proj == ALL_PROJECTS or project_name(t.cwd) == proj then
				table.insert(out, t)
			end
		end
		return out
	end

	local function count_for(kind: string): number
		local n = 0
		for _, t in scoped_tasks() do
			if task_matches_filter(t, kind) then
				n += 1
			end
		end
		return n
	end

	local function choose_task(id: string)
		selected_id:set(id)
		if not is_split() then
			compact_open:set(true)
		end
	end

	local function feed_key(): string
		local d = feed_data:get()
		if d == nil then
			return if feed_err:get() ~= nil then "error" else "loading"
		end
		local list = all_tasks:get()
		if #list == 0 then
			return "empty"
		end
		local f = filter:get()
		local p = project:get()
		local q = query:get()
		return `ready:{feed_rev:get()}:{f}:{p}:{q}`
	end

	local function task_feed(): Node
		return ui.presence(feed_key, function(key: string): Node
			if key == "loading" then
				return git.card(nil, {
					skeleton.Row({ lead = 20, title = 200, line = 160, trail = 48 }),
					skeleton.Row({ lead = 20, title = 180, line = 140, trail = 48 }),
					skeleton.Row({ lead = 20, title = 220, line = 160, trail = 48 }),
				})
			elseif key == "error" then
				return banner.Callout({
					tone = "danger",
					title = "Could not read Pi subagent tasks",
					body = feed_err:peek() or "read failed",
					action = { label = "Retry", on_click = refresh_feed },
				})
			elseif key == "empty" then
				return EmptyState({
					icon = "users-group-rounded",
					title = "No Pi subagents yet",
					body = "When Pi delegates work to a subagent, it appears here with live status, telemetry, and its activity thread.",
					action = { label = "Refresh", icon = "refresh", on_click = refresh_feed },
					fill = true,
				})
			end

			local f = filter:peek()
			local p = project:peek()
			local q = query:peek()
			local now_s = clock:peek()

			local running: { any } = {}
			local history: { any } = {}
			for _, t in all_tasks:peek() do
				if (p == ALL_PROJECTS or project_name(t.cwd) == p) and task_matches_filter(t, f) and task_matches_query(t, q) then
					if t.active then
						table.insert(running, t)
					else
						table.insert(history, t)
					end
				end
			end

			if #running == 0 and #history == 0 then
				return EmptyState({
					icon = if q ~= "" then "search" else "users-group-rounded",
					size = "sm",
					title = if q ~= "" then `No runs matching "{q}"` else "No runs in this view",
					body = "Try another status filter or switch back to All projects.",
				})
			end

			local sections: { Node } = {}

			if #running > 0 then
				local live_cards: { Node } = {}
				for _, t in running do
					table.insert(live_cards, running_card(t, selected_id, choose_task, now_s))
				end
				table.insert(
					sections,
					ui.column({
						w_full = true,
						gap = "$space.2",
						SectionTitle({
							"Running now",
							trail = Badge.Badge({ `{#running} active`, tone = "accent", size = "sm" }),
						}),
						ui.column({ w_full = true, gap = "$space.2", table.unpack(live_cards) }),
					})
				)
			end

			if #history > 0 then
				if p == ALL_PROJECTS then
					local order: { string } = {}
					local grouped: { [string]: { any } } = {}
					for _, t in history do
						local name = project_name(t.cwd)
						if not grouped[name] then
							grouped[name] = {}
							table.insert(order, name)
						end
						table.insert(grouped[name], t)
					end
					for _, name in order do
						local rows: { Node } = {}
						for _, t in grouped[name] do
							table.insert(rows, history_row(t, selected_id, choose_task, now_s, false))
						end
						table.insert(
							sections,
							ui.column({
								w_full = true,
								gap = "$space.2",
								SectionTitle({
									name,
									trail = Badge.Badge({ `{#rows}`, tone = "neutral", size = "sm" }),
								}),
								git.card(nil, rows),
							})
						)
					end
				else
					local rows: { Node } = {}
					for _, t in history do
						table.insert(rows, history_row(t, selected_id, choose_task, now_s, false))
					end
					table.insert(
						sections,
						ui.column({
							w_full = true,
							gap = "$space.2",
							SectionTitle({
								if #running > 0 then "Recent history" else p,
								trail = Badge.Badge({ `{#rows}`, tone = "neutral", size = "sm" }),
							}),
							git.card(nil, rows),
						})
					)
				end
			end

			return ui.column({ w_full = true, gap = "$space.4", table.unpack(sections) })
		end, { w_full = true })
	end

	local header = ui.column({
		w_full = true,
		shrink = 0,
		gap = "$space.2",
		ui.row({
			w_full = true,
			items = "center",
			gap = "$space.2",
			if not props.embedded
				then Text({ "Pi subagents", style = "title", heading = 1 })
				else Text({ "Subagents", style = "heading", heading = 2 }),
			ui.presence(function(): string
				local d = feed_data:get()
				local n = if d and type(d.active) == "number" then d.active else 0
				return if n > 0 then `live:{n}` else "idle"
			end, function(state_key: string): Node
				if string.sub(state_key, 1, 5) == "live:" then
					local n = string.sub(state_key, 6)
					return ui.row({
						h = 22,
						px = "$space.2",
						gap = "$space.1",
						items = "center",
						rounded = "$radius.full",
						bg = "$zeron.tone.accent.wash",
						border = 1,
						border_color = "$zeron.tone.accent.edge",
						status.StatusIcon({ kind = "working", size = 13 }),
						Text({ `{n} running`, style = "label", tone = "accent", tabular = true }),
					})
				end
				return Badge.Badge({ "0 active", tone = "neutral", size = "md" })
			end),
			ui.div({ grow = 1 }),
			Dropdown({
				value = project,
				items = function(): { Dropdown.Item }
					return project_items:get()
				end,
				tone = "ghost",
				icon = "folder",
				label = "Project filter",
				search = false,
				width = 240,
			}),
			IconButton({
				icon = "refresh",
				label = "Refresh subagents",
				tone = "quiet",
				disabled = function(): boolean
					return feed_loading:get()
				end,
				on_click = refresh_feed,
			}),
		}),
		ui.row({
			w_full = true,
			items = "center",
			gap = "$space.2",
			flex_wrap = true,
			Tabs({
				value = filter,
				look = "pill",
				size = "sm",
				label = "Status filter",
				options = {
					{ value = "all", label = "All", count = function(): number return count_for("all") end },
					{ value = "running", label = "Running", count = function(): number return count_for("running") end },
					{ value = "completed", label = "Completed", count = function(): number return count_for("completed") end },
					{ value = "failed", label = "Failed", count = function(): number return count_for("failed") end },
				},
			}),
			ui.div({ grow = 1 }),
			SearchField({
				value = query,
				placeholder = "Filter runs…",
				name = "Filter runs",
				size = "sm",
				quiet = false,
				w = if props.embedded then 180 else 220,
			}),
		}),
		ui.show(function(): boolean
			return feed_data:get() ~= nil and feed_err:get() ~= nil
		end, Text({
			function(): string
				return feed_err:get() or ""
			end,
			style = "caption",
			tone = "danger",
		})),
	})

	local pad = if props.embedded then "$space.3" else "$space.5"

	return ui.column({
		w_full = true,
		h_full = true,
		min_h = 0,
		on_resize = function(size: any)
			local w = math.floor(size.w or 0)
			if w > 0 and w ~= width:peek() then
				width:set(w)
			end
		end,
		ui.presence(function(): string
			if is_split() then
				return "split"
			end
			return if compact_open:get() and selected_id:get() ~= nil then "detail" else "list"
		end, function(layout_mode: string): Node
			if layout_mode == "detail" then
				return TaskInspector({
					task_id = selected_id,
					all_tasks = all_tasks,
					dir_of = dir_of,
					on_back = function()
						compact_open:set(false)
					end,
					on_select = function(id: string)
						selected_id:set(id)
					end,
				})
			elseif layout_mode == "list" then
				return ui.column({
					w_full = true,
					h_full = true,
					min_h = 0,
					px = pad,
					pt = pad,
					gap = "$space.3",
					header,
					ui.scroll({
						w_full = true,
						grow = 1,
						min_h = 0,
						fade = { 12, 12 },
						fade_overflow = true,
						ui.column({ w_full = true, pb = "$space.5", task_feed() }),
					}),
				})
			end

			return ui.column({
				w_full = true,
				h_full = true,
				min_h = 0,
				px = pad,
				pt = pad,
				pb = "$space.4",
				gap = "$space.3",
				header,
				ui.row({
					w_full = true,
					grow = 1,
					min_h = 0,
					gap = "$space.4",
					ui.scroll({
						w = 400,
						shrink = 0,
						h_full = true,
						min_h = 0,
						fade = { 12, 12 },
						fade_overflow = true,
						ui.column({ w_full = true, pb = "$space.4", pr = "$space.1", task_feed() }),
					}),
					ui.column({
						grow = 1,
						min_w = 0,
						h_full = true,
						min_h = 0,
						rounded = git.RADIUS,
						bg = material.pick("$zeron.settings.tint", "$zeron.settings.card"),
						border = git.EDGE,
						border_color = "$zeron.settings.edge",
						overflow = "hidden",
						TaskInspector({
							task_id = selected_id,
							all_tasks = all_tasks,
							dir_of = dir_of,
							on_back = nil,
							on_select = function(id: string)
								selected_id:set(id)
							end,
						}),
					}),
				}),
			})
		end, { w_full = true, h_full = true, min_h = 0 }),
	})
end)

-- Live ambient pill in a chat's title bar whenever >= 1 Pi subagent is running.
-- Completely hidden when idle so there is zero chrome noise.
local HeaderLivePill = ui.component(function(props: { session: any, panel: any? }): Node
	local active_tasks = ui.computed(function(): { any }
		local d = feed_data:get()
		if not d or type(d.tasks) ~= "table" then
			return {}
		end
		local out = {}
		for _, t in d.tasks do
			if t.active then
				table.insert(out, t)
			end
		end
		return out
	end)

	return ui.show(function(): boolean
		return #active_tasks:get() > 0
	end, ui.button({
		pointer_events = "auto",
		shrink = 0,
		h = 22,
		px = "$space.2",
		gap = "$space.1",
		items = "center",
		rounded = "$radius.full",
		bg = "$zeron.tone.accent.wash",
		border = 1,
		border_color = "$zeron.tone.accent.edge",
		color = "$zeron.tone.accent.ink",
		hover = { bg = "$hover" },
		active = { bg = "$pressed" },
		text_size = "$font.size.xs",
		weight = "$font.weight.medium",
		cursor = "pointer",
		label = "Open running Pi subagents",
		on_click = function()
			local list = active_tasks:peek()
			local first = if #list > 0 then list[1].id else nil
			open_subagents_tab(props.panel, props.session, first)
		end,
		status.StatusIcon({ kind = "working", size = 12 }),
		function(): string
			local list = active_tasks:get()
			if #list == 1 then
				return `1 subagent · {task_title(list[1])}`
			end
			return `{#list} subagents running`
		end,
	}))
end)

zeron.page({
	id = "pi-subagents",
	title = "Pi subagents",
	icon = "users-group-rounded",
	build = function(_page: any): Node
		return SubagentsView({ embedded = false, default_cwd = nil })
	end,
})

zeron.tab("pi-subagents", function(tab: any): Node
	local cwd = if type(tab.data) == "table" then tab.data.cwd else nil
	return SubagentsView({ embedded = true, default_cwd = cwd })
end)

zeron.place({
	at = "#page-title",
	after = function(): Node
		local session = zeron.need("session")
		local panel = zeron.context("panel")
		return HeaderLivePill({ session = session, panel = panel })
	end,
})

zeron.place({
	at = "hook:panel.empty",
	after = function(): Node
		local session = zeron.context("session")
		local panel = zeron.context("panel")
		if not session or not panel then
			return ui.div({})
		end
		local key = zeron.live("panel_key")
		local now = key()
		local seen = if type(now) == "table" then now.n else nil
		ui.effect(function()
			local k = key()
			if type(k) ~= "table" or k.n == seen then
				return
			end
			seen = k.n
			local letter = string.upper(tostring(k.key or ""))
			if letter == "A" then
				ui.after(0, function()
					open_subagents_tab(panel, session, nil)
				end)
			end
		end)
		return PanelHome.Choice({
			id = "pi-subagents-open",
			icon = "users-group-rounded",
			label = "Pi subagents",
			key = "A",
			on_click = function()
				open_subagents_tab(panel, session, nil)
			end,
		})
	end,
})

local BADGE_H = 20
local NESTED = control.nest(PanelHome.ROW_RADIUS, (PanelHome.ROW_H - BADGE_H) / 2)

zeron.place({
	at = "slot:zeron.panel.details",
	after = function(): Node
		local details = zeron.context("panel_details")
		local session = details and details.session
		if type(session) ~= "string" then
			return ui.div({})
		end
		local panel = zeron.context("panel")
		local cwd = details.cwd
		local function counts(): (number, number)
			local d = feed_data:get()
			if not d or type(d.tasks) ~= "table" then
				return 0, 0
			end
			local active_n, total_n = 0, 0
			for _, t in d.tasks do
				if cwd == nil or cwd == "" or task_in_cwd(t, cwd) then
					total_n += 1
					if t.active then
						active_n += 1
					end
				end
			end
			if total_n == 0 and (d.active or 0) > 0 then
				return d.active or 0, #d.tasks
			end
			return active_n, total_n
		end
		return ui.show(function(): boolean
			local active_n, total_n = counts()
			return active_n > 0 or total_n > 0
		end, ui.column({
			w_full = true,
			pt = "$zeron.list.gap",
			PanelHome.Row({
				id = "pi-subagents-panel-row",
				icon = "users-group-rounded",
				label = "Pi subagents",
				on_click = function()
					open_subagents_tab(panel, { id = session, cwd = cwd }, nil)
				end,
				trail = ui.row({
					shrink = 0,
					gap = "$space.1",
					items = "center",
					theme = { radius = { md = NESTED } },
					ui.presence(function(): string
						local active_n, total_n = counts()
						if active_n > 0 then
							return `live:{active_n}`
						end
						return `total:{total_n}`
					end, function(tag: string): Node
						if string.sub(tag, 1, 5) == "live:" then
							return Badge.Badge({
								`{string.sub(tag, 6)} running`,
								tone = "accent",
								size = "md",
							})
						end
						return Badge.Badge({
							`{string.sub(tag, 7)} runs`,
							tone = "neutral",
							size = "md",
						})
					end),
				}),
			}),
		}))
	end,
})
