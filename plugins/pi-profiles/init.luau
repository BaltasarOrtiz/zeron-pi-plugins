local zeron = require("./zeron")("pi-profiles")

local Select = require("@ds/select")
local Button = require("@ds/button")
local Badge = require("@ds/badge")
local Text = require("@ds/text")
local TextField = require("@ds/text_field")
local Settings = require("@ds/settings")

local config_home = zeron.setting("config_home")
local agent_home = zeron.setting("agent_home")
local pin_mode = zeron.setting("pin_mode")
local backup = zeron.setting("backup")
local rev = zeron.store("pi-profiles.rev", 0)
local chosen = zeron.store("pi-profiles.chosen", "")

local THINKING = {
	{ value = "", label = "Inherit" },
	{ value = "off", label = "Off" },
	{ value = "minimal", label = "Minimal" },
	{ value = "low", label = "Low" },
	{ value = "medium", label = "Medium" },
	{ value = "high", label = "High" },
	{ value = "xhigh", label = "X High" },
	{ value = "max", label = "Max" },
}

local function args(extra: any?): any
	local out = extra or {}
	local c = config_home:get()
	local a = agent_home:get()
	if type(c) == "string" and c ~= "" then
		out.configHome = c
	end
	if type(a) == "string" and a ~= "" then
		out.agentHome = a
	end
	return out
end

local function service(): any
	return zeron.service()
end

local function find_row(data: any, name: string): any?
	for _, row in data.rows do
		if row.name == name then
			return row
		end
	end
	return nil
end

local function model_value(id: string): string?
	if id == "" then
		return nil
	end
	if string.sub(id, 1, 3) == "pi/" then
		return id
	end
	return "pi/" .. id
end

local function model_profile(data: any, model: string): string?
	local id = model
	if string.sub(id, 1, 3) == "pi/" then
		id = string.sub(id, 4)
	end
	for _, row in data.rows do
		if row.orchestrator.model == id then
			return row.name
		end
	end
	return nil
end

local function why(res: any, fallback: string): string
	if type(res) == "table" and type(res.error) == "string" and res.error ~= "" then
		return res.error
	end
	if type(res) == "table" and type(res.reason) == "string" then
		return res.reason
	end
	return fallback
end

local function short_path(path: string): string
	local tail = string.match(path, "([^/]+/[^/]+)$")
	return tail or path
end

-- Apply the profile's orchestrator to the chat and to new chats, and pin the
-- repository for new subagents. A pure plugin cannot change a running Pi
-- session's routing, so the message says exactly what changed.
local function apply_profile(name: string, row: any, session: any?)
	local model = model_value(row.orchestrator.model)
	if model == nil then
		zeron.toast(`Profile {name} has no orchestrator model.`)
		return
	end
	local effort = if row.orchestrator.thinking ~= "" then row.orchestrator.thinking else nil
	local pending = 0
	local failed = false
	local done = false

	local function finish()
		pending -= 1
		if pending > 0 or done then
			return
		end
		done = true
		if failed then
			zeron.toast(`Profile {name} was not fully applied; see the messages above.`)
		elseif session then
			zeron.toast(`Profile {name}: this chat's model changed; new chats use it.`)
		else
			zeron.toast(`Profile {name}: new chats use it.`)
		end
	end

	local function step(): any
		pending += 1
		return function(ok: boolean?, why: string?)
			if ok == false then
				failed = true
				if why then
					zeron.toast(why)
				end
			end
			finish()
		end
	end

	local next_default = step()
	local default_call = zeron.set_default_model({ harness = "pi", model = model, effort = effort })
	default_call:after(function()
		next_default(true)
	end, function(err: any)
		next_default(false, `New-chat model not changed: {zeron.reason(err)}`)
	end)

	if session then
		local next_chat = step()
		local chat_call = zeron.set_model({ chat = session.id, model = model, effort = effort })
		chat_call:after(function()
			next_chat(true)
		end, function(err: any)
			next_chat(false, `Chat model not changed: {zeron.reason(err)}`)
		end)

		local mode = pin_mode:get()
		if session.cwd and mode ~= "off" then
			local next_pin = step()
			service():call("pin", args({ cwd = session.cwd, profile = name, mode = mode })):after(function(res: any)
				if res and res.ok then
					next_pin(true)
				else
					next_pin(false, `Pin not written: {if res then res.reason else "failed"}`)
				end
			end, function(err: any)
				next_pin(false, `Pin not written: {zeron.reason(err)}`)
			end)
		end
	end
end

-- A tiny state adapter for the editable draft. It looks like ui.use_state to
-- @ds/text_field and @ds/select, so the draft stays in one place.
local function state_of(get: () -> string, set: (string) -> ()): any
	return setmetatable({
		get = function(): string
			return get()
		end,
		peek = function(): string
			return get()
		end,
		set = function(value: string)
			set(value)
		end,
	}, {})
end

local function deep_copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = deep_copy(item)
	end
	return out
end

local function from_row(row: any): any
	local roles = {}
	for _, role in row.roles do
		table.insert(roles, { agent = role.agent, model = role.model, thinking = role.thinking })
	end
	return {
		name = row.name,
		orchestrator = { model = row.orchestrator.model, thinking = row.orchestrator.thinking },
		roles = roles,
	}
end

local function ProfileChip(props: { session: any? }): Node
	local data = ui.use_state(nil)
	local value = ui.use_state(nil)
	local failed = ui.use_state(false)

	local function load()
		local _ = rev:get()
		service()
			:call("read", args({ cwd = if props.session then props.session.cwd else nil }))
			:after(function(res: any)
				if not res or not res.ok then
					failed:set(true)
					return
				end
				failed:set(false)
				data:set(res)
				local preferred = chosen:get()
				local has_preferred = type(preferred) == "string" and table.find(res.names, preferred)
				local current = if has_preferred then preferred elseif res.active ~= "" then res.active else res.names[1]
				value:set(current)
				if props.session and not has_preferred then
					zeron.chat_model(props.session.id):after(function(model: any)
						local matched = model_profile(res, if model then model.model or "" else "")
						if matched then
							value:set(matched)
						end
					end, function() end)
				end
			end, function()
				failed:set(true)
			end)
	end

	ui.effect(load)

	if failed:get() then
		return Text({ "Pi profiles: unavailable", style = "caption", tone = "tertiary" })
	end
	local d = data:get()
	if d == nil then
		return Text({ "Pi profiles", style = "caption", tone = "tertiary" })
	end
	local options = {}
	for _, name in d.names do
		table.insert(options, { value = name, label = name })
	end
	return Select({
		value = value,
		options = options,
		placeholder = "Profile",
		size = "sm",
		w = 170,
		on_change = function(name: string)
			local row = find_row(d, name)
			if row then
				chosen:set(name)
				apply_profile(name, row, props.session)
			end
		end,
	})
end

local function ProfilesPage(): Node
	local data = ui.use_state(nil)
	local selected = ui.use_state(nil)
	local draft = ui.use_state(nil)
	local error = ui.use_state(nil)
	local busy = ui.use_state(false)
	local adapters = ui.use_state({})

	local function remember(row: any)
		draft:set(from_row(row))
	end

	local function load()
		error:set(nil)
		service():call("read", args({})):after(function(res: any)
			if not res or not res.ok then
				error:set(why(res, "read failed"))
				return
			end
			data:set(res)
			local keep = selected:peek()
			local preferred = chosen:get()
			local name = if keep and table.find(res.names, keep)
				then keep
				elseif type(preferred) == "string" and table.find(res.names, preferred) then preferred
				elseif res.active ~= "" then res.active
				else res.names[1]
			selected:set(name)
			local row = find_row(res, name)
			if row then
				remember(row)
			end
		end, function(err: any)
			error:set(zeron.reason(err))
		end)
	end

	local function choose(name: string)
		selected:set(name)
		local d = data:get()
		if d then
			local row = find_row(d, name)
			if row then
				remember(row)
			end
		end
	end

	local function field(profile: string, agent: string?, key: string): any
		local cache_key = `{profile}/{agent or "orchestrator"}/{key}`
		local all = adapters:peek()
		local found = all[cache_key]
		if found then
			return found
		end
		local get = function(): string
			local d = draft:get()
			if d == nil then
				return ""
			end
			if agent == nil then
				return d.orchestrator[key] or ""
			end
			for _, role in d.roles do
				if role.agent == agent then
					return role[key] or ""
				end
			end
			return ""
		end
		local set = function(value: string)
			local d = draft:get()
			if d == nil then
				return
			end
			local copy = deep_copy(d)
			if agent == nil then
				copy.orchestrator[key] = value
			else
				for _, role in copy.roles do
					if role.agent == agent then
						role[key] = value
						break
					end
				end
			end
			draft:set(copy)
		end
		local made = state_of(get, set)
		all[cache_key] = made
		return made
	end

	local function changes(): { any }
		local d = draft:get()
		if d == nil then
			return {}
		end
		local list = {}
		table.insert(list, { profile = d.name, role = "orchestrator", field = "model", value = d.orchestrator.model })
		table.insert(
			list,
			{ profile = d.name, role = "orchestrator", field = "thinking", value = d.orchestrator.thinking }
		)
		for _, role in d.roles do
			table.insert(list, { profile = d.name, role = role.agent, field = "model", value = role.model })
			table.insert(list, { profile = d.name, role = role.agent, field = "thinking", value = role.thinking })
		end
		return list
	end

	local function save()
		local d = draft:get()
		if d == nil then
			return
		end
		if d.orchestrator.model == "" then
			zeron.toast("The orchestrator needs a model.")
			return
		end
		busy:set(true)
		service():call("patch", args({ changes = changes(), backup = backup:get() ~= false })):after(function(res: any)
			busy:set(false)
			if not res or not res.ok then
				local told = why(res, "write failed")
				error:set(told)
				zeron.toast(`Not saved: {told}`)
				return
			end
			error:set(nil)
			rev:set(rev:peek() + 1)
			zeron.toast(if res.changed == 0 then "No changes to save." else `Saved {res.changed} change(s).`)
			load()
		end, function(err: any)
			busy:set(false)
			error:set(zeron.reason(err))
			zeron.toast(`Not saved: {zeron.reason(err)}`)
		end)
	end

	ui.effect(load)

	local d = data:get()
	if d == nil then
		return ui.column({
			w_full = true,
			p = "$space.6",
			gap = "$space.3",
			Text({ "Pi profiles", style = "title" }),
			Text({
				if error:get() then `Could not read the profiles: {error:get()}` else "Reading the profiles…",
				style = "caption",
				tone = if error:get() then "danger" else "tertiary",
			}),
			Button({ "Retry", size = "sm", tone = "secondary", on_click = load }),
		})
	end

	local name = selected:get()
	local now = draft:get()
	if name == nil or now == nil then
		return ui.column({ w_full = true, p = "$space.6", Text({ "No profiles found.", style = "body" }) })
	end

	local chips = {}
	for _, profile in d.names do
		local picked = profile
		table.insert(
			chips,
			Button({
				picked,
				size = "xs",
				tone = if picked == name then "primary" else "secondary",
				on_click = function()
					choose(picked)
				end,
			})
		)
	end

	local group = {
		Settings.Row({
			label = "Orchestrator",
			description = "The chat's model. New chats start with it.",
			control = ui.row({
				gap = "$space.2",
				items = "center",
				TextField({
					value = field(name, nil, "model"),
					placeholder = "provider/model",
					size = "sm",
					w = 260,
				}),
				Select({
					value = field(name, nil, "thinking"),
					options = THINKING,
					size = "sm",
					w = 132,
				}),
			}),
		}),
	}
	for _, role in now.roles do
		table.insert(
			group,
			Settings.Row({
				label = role.agent,
				description = "Subagent routing",
				control = ui.row({
					gap = "$space.2",
					items = "center",
					TextField({
						value = field(name, role.agent, "model"),
						placeholder = "provider/model",
						size = "sm",
						w = 260,
					}),
					Select({
						value = field(name, role.agent, "thinking"),
						options = THINKING,
						size = "sm",
						w = 132,
					}),
				}),
			})
		)
	end

	local here = zeron.context("session")

	return ui.scroll({
		h_full = true,
		w_full = true,
		ui.column({
			w_full = true,
			p = "$space.6",
			gap = "$space.4",
			max_w = 980,
			ui.row({
				w_full = true,
				items = "center",
				gap = "$space.2",
				Text({ "Pi profiles", style = "title" }),
				ui.show(function(): boolean
					return name == d.active
				end, Badge.Badge({ "active", tone = "accent" })),
				ui.div({ grow = 1 }),
				Button({ "Reload", size = "sm", tone = "secondary", on_click = load }),
			}),
			Text({ d.path, style = "caption", tone = "tertiary" }),
			Text({
				"Editing writes profiles.json with a backup. Pi reads the store when a session starts, so a running chat keeps its binding. Applying a profile from the composer changes this chat's model and writes a pin for new chats in this repository; the running Pi session's subagent routing does not change.",
				style = "caption",
				tone = "secondary",
			}),
			ui.row({ flex_wrap = true, gap = "$space.2", table.unpack(chips) }),
			ui.each({ now }, function(_item: any): Node
				return Settings.Group(table.unpack(group))
			end, {
				key = function(item: any): string
					return item.name
				end,
			}),
			ui.row({
				gap = "$space.2",
				items = "center",
				Button({
					if busy:get() then "Saving…" else "Save changes",
					tone = "primary",
					size = "sm",
					disabled = function(): boolean
						return busy:get()
					end,
					on_click = save,
				}),
				Text({ if error:get() then error:get() else "", style = "caption", tone = "danger" }),
			}),
			Text({
				`Pinned for new chats: {if pin_mode:get() == "off" then "off" else pin_mode:get()}. Current folder: {short_path(
					if here and here.cwd then here.cwd else "no chat"
				)}`,
				style = "caption",
				tone = "tertiary",
			}),
		}),
	})
end

zeron.page({
	id = "pi-profiles",
	title = "Pi profiles",
	build = function(_page: any): Node
		return ProfilesPage()
	end,
})

zeron.place({
	at = "#composer-toolbar",
	after = function(): Node
		return ProfileChip({ session = zeron.context("session") })
	end,
})
