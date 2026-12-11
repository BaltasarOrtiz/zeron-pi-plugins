local zeron = require("./zeron")("pi-subagents")

local Button = require("@ds/button")
local Badge = require("@ds/badge")
local Text = require("@ds/text")
local Settings = require("@ds/settings")

local agent_home = zeron.setting("agent_home")
local limit = zeron.setting("limit")
local stale_hours = zeron.setting("stale_hours")

local TONE: { [string]: string } = {
	queued = "neutral",
	running = "accent",
	waiting = "warning",
	completed = "success",
	failed = "danger",
	cancelled = "neutral",
	timed_out = "danger",
}

local function args(extra: any?): any
	local out = extra or {}
	local a = agent_home:get()
	if type(a) == "string" and a ~= "" then
		out.agentHome = a
	end
	return out
end

local function service(): any
	return zeron.service()
end

local function short_path(path: string): string
	local tail = string.match(path, "([^/]+/[^/]+)$")
	return tail or path
end

local function elapsed(task: any): string
	local start = if task.startedAt > 0 then task.startedAt else task.createdAt
	local finish = if task.endedAt > 0 then task.endedAt else os.time() * 1000
	local ms = math.max(0, finish - start)
	if ms < 60000 then
		return `{ms // 1000}s`
	elseif ms < 3600000 then
		return `{ms // 60000}m`
	end
	return `{ms // 3600000}h{(ms % 3600000) // 60000}m`
end

local function tokens(task: any): number
	local usage = task.usage or {}
	local total = tonumber(usage.total)
	if total then
		return total
	end
	return (tonumber(usage.input) or 0) + (tonumber(usage.output) or 0)
end

local function thread_node(items: { any }): Node
	local children = {}
	for _, item in items do
		if item.kind == "tool" then
			local lines = {
				ui.row({
					items = "center",
					gap = "$space.1",
					Badge.Badge({ "tool", size = "sm", tone = "neutral" }),
					Text({ if item.name ~= "" then item.name else "tool", style = "label" }),
				}),
			}
			if item.args ~= "" then
				table.insert(lines, Text({ item.args, style = "mono", tone = "tertiary", wrap = true }))
			end
			if item.output ~= "" then
				table.insert(lines, Text({ item.output, style = "mono", tone = "secondary", wrap = true }))
			end
			table.insert(children, ui.column({ w_full = true, gap = "$space.1", table.unpack(lines) }))
		else
			table.insert(children, Text({ item.text, style = "caption", tone = "secondary", wrap = true }))
		end
	end
	if #children == 0 then
		table.insert(children, Text({ "No thread items.", style = "caption", tone = "tertiary" }))
	end
	return ui.column({ w_full = true, gap = "$space.2", table.unpack(children) })
end

local function TaskRow(props: { task: any, dir: string }): Node
	local open = ui.use_state(false)
	local thread = ui.use_state(nil)
	local loading = ui.use_state(false)

	local function toggle()
		if open:peek() then
			open:set(false)
			return
		end
		open:set(true)
		if thread:peek() ~= nil then
			return
		end
		loading:set(true)
		service():call("thread", { id = props.task.id, tasksDir = props.dir }):after(function(res: any)
			loading:set(false)
			if res and res.ok then
				thread:set(res.items)
			else
				thread:set({})
				zeron.toast(`Thread not read: {if res then res.reason else "failed"}`)
			end
		end, function(err: any)
			loading:set(false)
			thread:set({})
			zeron.toast(`Thread not read: {zeron.reason(err)}`)
		end)
	end

	local task = props.task
	local bits = { task.status }
	if task.model ~= "" then
		table.insert(bits, task.model)
	end
	if task.cwd ~= "" then
		table.insert(bits, short_path(task.cwd))
	end
	table.insert(bits, elapsed(task))
	if task.turns > 0 then
		table.insert(bits, `{task.turns} turns`)
	end
	if task.toolCalls > 0 then
		table.insert(bits, `{task.toolCalls} tools`)
	end
	local total = tokens(task)
	if total > 0 then
		table.insert(bits, `{total} tokens`)
	end
	if task.stale then
		table.insert(bits, "stale?")
	end

	local row = Settings.Row({
		label = if task.agent ~= "" then task.agent else task.id,
		description = table.concat(bits, " · "),
		badge = Badge.Badge({
			task.status,
			tone = TONE[task.status] or "neutral",
			size = "sm",
		}),
		control = Button({
			if open:get() then "Hide" else "Thread",
			size = "xs",
			tone = "secondary",
			on_click = toggle,
		}),
	})

	return ui.column({
		w_full = true,
		row,
		ui.show(
			function(): boolean
				return open:get()
			end,
			ui.column({
				w_full = true,
				p = "$space.3",
				gap = "$space.2",
				if loading:get()
					then Text({ "Loading thread…", style = "caption", tone = "tertiary" })
					else thread_node(thread:get() or {}),
			})
		),
	})
end

local function SubagentsView(props: { embedded: boolean }): Node
	local data = ui.use_state(nil)
	local error = ui.use_state(nil)
	local loading = ui.use_state(false)
	local watched = ui.use_state(false)

	local function load()
		loading:set(true)
		service():call("list", args({ limit = limit:get(), staleHours = stale_hours:get() })):after(function(res: any)
			loading:set(false)
			if not res or not res.ok then
				error:set(if res then res.reason else "read failed")
				return
			end
			error:set(nil)
			data:set(res)
			if not watched:peek() and res.dir then
				watched:set(true)
				service():call("watch", { tasksDir = res.dir }):after(nil, function()
					watched:set(false)
				end)
			end
		end, function(err: any)
			loading:set(false)
			error:set(zeron.reason(err))
		end)
	end

	ui.effect(load)
	ui.effect(function()
		local stop = service():on("tasks.changed", function()
			load()
		end)
		local tick = zeron.every(30, load)
		return function()
			stop()
			tick()
		end
	end)

	local d = data:get()
	local tasks = if d then d.tasks else {}
	local active = if d then d.active else 0

	local header = ui.row({
		w_full = true,
		items = "center",
		gap = "$space.2",
		ui.show(function(): boolean
			return not props.embedded
		end, Text({ "Pi subagents", style = "title" })),
		Badge.Badge({ `{active} active`, tone = if active > 0 then "accent" else "neutral" }),
		ui.div({ grow = 1 }),
		Button({
			if loading:get() then "Refreshing…" else "Refresh",
			size = "sm",
			tone = "secondary",
			disabled = function(): boolean
				return loading:get()
			end,
			on_click = load,
		}),
	})

	local body
	if d == nil then
		body = Text({
			if error:get() then `Could not read the tasks: {error:get()}` else "Reading Pi's task history…",
			style = "caption",
			tone = if error:get() then "danger" else "tertiary",
		})
	elseif #tasks == 0 then
		body = Settings.Group({
			Settings.Row({
				label = "No Pi subagents",
				description = "Pi writes a task when it launches a subagent. Start one in a Pi chat, or check the agent folder in Settings.",
				control = Button({ "Refresh", size = "xs", tone = "secondary", on_click = load }),
			}),
		})
	else
		body = ui.column({
			w_full = true,
			gap = "$space.2",
			ui.each(tasks, function(task: any): Node
				return Settings.Group({ TaskRow({ task = task, dir = d.dir }) })
			end, {
				key = function(task: any): string
					return task.id
				end,
			}),
		})
	end

	return ui.scroll({
		h_full = true,
		w_full = true,
		ui.column({
			w_full = true,
			p = "$space.5",
			gap = "$space.3",
			max_w = 1040,
			header,
			Text({ if d then d.dir else "", style = "caption", tone = "tertiary" }),
			Text({
				"Read from gentle-pi's task history, written at launch and finish. This plugin cannot see live steps, cancel a Pi subagent, or read its full live thread.",
				style = "caption",
				tone = "secondary",
			}),
			ui.show(
				function(): boolean
					return error:get() ~= nil
				end,
				Text({
					function(): string
						return error:get() or ""
					end,
					style = "caption",
					tone = "danger",
				})
			),
			body,
		}),
	})
end

zeron.page({
	id = "pi-subagents",
	title = "Pi subagents",
	build = function(_page: any): Node
		return SubagentsView({ embedded = false })
	end,
})

-- The page is the reliable entry point. A panel tab needs a panel context, and
-- the composer toolbar does not provide one.
