local zeron = require("./zeron")("pi-profiles")

local Dropdown = require("@ds/dropdown")
local Select = require("@ds/select")
local Button = require("@ds/button")
local IconButton = require("@ds/icon_button").IconButton
local Icon = require("@ds/icon")
local Badge = require("@ds/badge")
local Text = require("@ds/text")
local TextField = require("@ds/text_field")
local Settings = require("@ds/settings")
local Tabs = require("@ds/tabs")
local EmptyState = require("@ds/empty_state")
local banner = require("@ds/banner")
local skeleton = require("@ds/skeleton")

local config_home = zeron.setting("config_home")
local agent_home = zeron.setting("agent_home")
local pin_mode = zeron.setting("pin_mode")
local backup = zeron.setting("backup")
local rev = ui.state("pi-profiles.rev", 0)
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

local function trim(value: any): string
	if type(value) ~= "string" then
		return ""
	end
	return string.match(value, "^%s*(.-)%s*$") or ""
end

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

local function find_row(data: any, name: string?): any?
	if type(data) ~= "table" or type(data.rows) ~= "table" or type(name) ~= "string" then
		return nil
	end
	for _, row in data.rows do
		if row.name == name then
			return row
		end
	end
	return nil
end

-- Zeron's Pi model catalog uses `provider/modelId` without a `pi/` prefix
-- (Zeron adds `pi/` itself when publishing to the composer).
local function model_value(id: string): string?
	local clean = trim(id)
	if clean == "" then
		return nil
	end
	if string.sub(clean, 1, 3) == "pi/" then
		clean = string.sub(clean, 4)
	end
	return if clean ~= "" then clean else nil
end

local function short_model(id: string?): string
	local clean = model_value(id or "")
	if not clean then
		return "no model"
	end
	local tail = string.match(clean, "/([^/]+)$")
	return tail or clean
end

local function model_profile(data: any, model: string): string?
	local id = model_value(model)
	if id == nil or type(data) ~= "table" or type(data.rows) ~= "table" then
		return nil
	end
	for _, row in data.rows do
		if model_value(row.orchestrator.model) == id then
			return row.name
		end
	end
	return nil
end

local function why(res: any, fallback: string): string
	if type(res) == "table" and type(res.error) == "string" and res.error ~= "" then
		return res.error
	end
	if type(res) == "table" and type(res.reason) == "string" and res.reason ~= "" then
		return res.reason
	end
	return fallback
end

local function why_err(err: any): string
	local text = trim(tostring(err))
	if text ~= "" and text ~= "nil" then
		return text
	end
	return zeron.reason(err)
end

local function short_path(path: string): string
	local tail = string.match(path, "([^/]+/[^/]+)$")
	return tail or path
end

local function row_summary(row: any): string
	local model = short_model(if row.orchestrator then row.orchestrator.model else nil)
	local thinking = trim(if row.orchestrator then row.orchestrator.thinking else nil)
	local roles = if type(row.roles) == "table" then #row.roles else 0
	local parts = { if thinking ~= "" then `{model} · {thinking}` else model }
	if roles > 0 then
		table.insert(parts, `{roles} role{if roles == 1 then "" else "s"}`)
	end
	return table.concat(parts, " · ")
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
	local thinking = trim(row.orchestrator.thinking)
	local effort = if thinking ~= "" and thinking ~= "off" then thinking else nil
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
		return function(ok: boolean?, msg: string?)
			if ok == false then
				failed = true
				if msg then
					zeron.toast(msg)
				end
			end
			finish()
		end
	end

	local next_default = step()
	zeron.set_default_model({ harness = "pi", model = model, effort = effort }):after(function()
		next_default(true)
	end, function(err: any)
		local reason = zeron.reason(err)
		if reason == "already" then
			next_default(true)
		else
			next_default(false, `New-chat model not changed: {why_err(err)}`)
		end
	end)

	if session then
		local next_chat = step()
		local function handle_chat_err(err: any)
			local reason = zeron.reason(err)
			if reason == "already" then
				next_chat(true)
			else
				next_chat(false, `Chat model not changed: {why_err(err)}`)
			end
		end

		if thinking == "off" then
			zeron.set_model({ chat = session.id, model = model, options = { pi_thinking = "off" } }):after(function()
				next_chat(true)
			end, function(err: any)
				local reason = zeron.reason(err)
				if reason == "already" then
					next_chat(true)
				elseif reason == "not_found" then
					zeron.set_model({ chat = session.id, model = model }):after(function()
						next_chat(true)
					end, handle_chat_err)
				else
					next_chat(false, `Chat model not changed: {why_err(err)}`)
				end
			end)
		else
			zeron.set_model({ chat = session.id, model = model, effort = effort }):after(function()
				next_chat(true)
			end, handle_chat_err)
		end

		local mode = pin_mode:peek()
		if session.cwd and mode ~= "off" then
			local next_pin = step()
			service():call("pin", args({ cwd = session.cwd, profile = name, mode = mode })):after(function(res: any)
				if res and res.ok then
					next_pin(true)
				else
					next_pin(false, `Pin not written: {why(res, "failed")}`)
				end
			end, function(err: any)
				next_pin(false, `Pin not written: {why_err(err)}`)
			end)
		end
	end
end

-- Inline borderless chip inside #composer-toolbar (right beside the native
-- ModelPicker), using Zeron's exact Dropdown `tone = "chip"` and popover look.
local ProfileChip = ui.component(function(props: { session: any? }): Node
	local data = ui.use_state(nil :: any)
	local value = ui.use_state(nil :: string?)
	local failed = ui.use_state(false)
	local req = 0

	local function load()
		local _ = rev:get()
		req += 1
		local mine = req
		service()
			:call("read", args({ cwd = if props.session then props.session.cwd else nil }))
			:after(function(res: any)
				if mine ~= req then
					return
				end
				if not res or not res.ok then
					failed:set(true)
					return
				end
				failed:set(false)
				data:set(res)
				local preferred = chosen:peek()
				local has_preferred = type(preferred) == "string" and table.find(res.names, preferred) ~= nil
				local pinned = if res.pin and res.pin.winner then res.pin.winner.profile else nil
				local has_pinned = type(pinned) == "string" and table.find(res.names, pinned) ~= nil
				local current = if has_preferred
					then preferred
					elseif has_pinned then pinned
					elseif res.active ~= "" then res.active
					else res.names[1]
				value:set(current)
				if props.session and not has_preferred and not has_pinned then
					zeron.chat_model(props.session.id):after(function(model: any)
						if mine ~= req then
							return
						end
						local matched = model_profile(res, if model then model.model or "" else "")
						if matched then
							value:set(matched)
						end
					end, function() end)
				end
			end, function()
				if mine ~= req then
					return
				end
				failed:set(true)
			end)
	end

	ui.effect(load)

	local function pinned_name(): string?
		local d = data:get()
		return if d and d.pin and d.pin.winner then d.pin.winner.profile else nil
	end

	local function items(): { Dropdown.Item }
		local d = data:get()
		local out: { Dropdown.Item } = {}
		if not d or type(d.rows) ~= "table" then
			return out
		end
		local pinned = pinned_name()
		for _, row in d.rows do
			local tag: string? = nil
			if pinned == row.name then
				tag = "pinned"
			elseif d.active == row.name then
				tag = "default"
			end
			table.insert(out, {
				value = row.name,
				label = row.name,
				icon = if pinned == row.name then "pin" else "tuning",
				description = row_summary(row),
				tag = tag,
			})
		end
		return out
	end

	local in_chat = props.session ~= nil

	return ui.row({
		shrink = 0,
		items = "center",
		ui.presence(function(): string
			if failed:get() then
				return "failed"
			end
			local d = data:get()
			if d ~= nil and (type(d.names) ~= "table" or #d.names == 0) then
				return "empty"
			end
			return "picker"
		end, function(mode: string): Node
			if mode == "failed" then
				return ui.button({
					h = 24,
					px = "$zeron.space.tight",
					gap = "$zeron.space.tight",
					items = "center",
					rounded = "$radius.lg",
					bg = "#00000000",
					color = "$text.tertiary",
					hover = { bg = "$hover", color = "$text.secondary" },
					active = { bg = "$pressed", color = "$text.secondary" },
					text_size = "$font.size.sm",
					weight = "$font.weight.medium",
					on_click = load,
					Icon({ name = "tuning", size = 12 }),
					"Pi profiles",
				})
			elseif mode == "empty" then
				return ui.row({
					h = 24,
					px = "$zeron.space.tight",
					gap = "$zeron.space.tight",
					items = "center",
					color = "$text.disabled",
					Icon({ name = "tuning", size = 12 }),
					Text({ "No Pi profiles", style = "caption", tone = "tertiary" }),
				})
			end
			return Dropdown({
				value = value,
				items = items,
				tone = "chip",
				icon = "tuning",
				label = "Pi profile",
				placeholder = "Pi profile",
				loading = function(): boolean
					return data:get() == nil and not failed:get()
				end,
				detail = function(): string
					local v = value:get()
					if v and pinned_name() == v then
						return "pin"
					end
					return ""
				end,
				search = false,
				width = 280,
				placement = { side = if in_chat then "top" else "bottom", align = "end", offset = 6 },
				bottom_up = in_chat,
				on_choose = function(name: string)
					local d = data:peek()
					local row = find_row(d, name)
					if row then
						chosen:set(name)
						apply_profile(name, row, props.session)
					end
				end,
				extra_when = function(): boolean
					return find_row(data:get(), value:get()) ~= nil
				end,
				extra = ui.column({
					w_full = true,
					px = "$space.2",
					py = "$space.1",
					gap = "$zeron.space.hair",
					ui.row({
						w_full = true,
						items = "center",
						gap = "$space.2",
						Text({
							function(): string
								local row = find_row(data:get(), value:get())
								return if row then row_summary(row) else ""
							end,
							style = "label",
							tone = "secondary",
							truncate = true,
							grow = 1,
							min_w = 0,
						}),
						Badge.Badge({
							function(): string
								local m = pin_mode:get()
								return if m == "off" or not m then "no pin" else `pin: {m}`
							end,
							size = "sm",
							tone = "neutral",
						}),
					}),
					Text({
						"Changes this chat's model and pins subagent routing for new chats.",
						style = "label",
						tone = "tertiary",
						wrap = true,
					}),
				}),
			})
		end),
	})
end)

local ProfileEditor = ui.component(function(props: {
	row: any,
	is_active: boolean,
	busy: any,
	err_msg: any,
	on_save: (changes: { any }) -> (),
	on_apply: (name: string, row: any) -> (),
}): Node
	local row = props.row
	local orch_model = ui.use_state(if row.orchestrator and type(row.orchestrator.model) == "string" then row.orchestrator.model else "")
	local orch_thinking = ui.use_state(
		if row.orchestrator and type(row.orchestrator.thinking) == "string" then row.orchestrator.thinking else ""
	)

	local role_states: { { agent: string, model: any, thinking: any } } = {}
	local role_rows: { Node } = {}

	for _, role in row.roles or {} do
		local r_model = ui.use_state(if type(role.model) == "string" then role.model else "")
		local r_thinking = ui.use_state(if type(role.thinking) == "string" then role.thinking else "")
		table.insert(role_states, { agent = role.agent, model = r_model, thinking = r_thinking })
		table.insert(
			role_rows,
			Settings.Row({
				label = role.agent,
				description = "Model and thinking level for this subagent role.",
				stacked = true,
				control = ui.row({
					w_full = true,
					gap = "$space.2",
					items = "center",
					TextField({
						value = r_model,
						placeholder = "provider/model (inherit if empty)",
						size = "sm",
						grow = 1,
					}),
					Select({
						value = r_thinking,
						options = THINKING,
						size = "sm",
						w = 140,
					}),
				}),
			})
		)
	end

	local function collect_changes(): { any }
		local list = {
			{ profile = row.name, role = "orchestrator", field = "model", value = trim(orch_model:peek()) },
			{ profile = row.name, role = "orchestrator", field = "thinking", value = trim(orch_thinking:peek()) },
		}
		for _, item in role_states do
			table.insert(list, { profile = row.name, role = item.agent, field = "model", value = trim(item.model:peek()) })
			table.insert(list, { profile = row.name, role = item.agent, field = "thinking", value = trim(item.thinking:peek()) })
		end
		return list
	end

	return ui.column({
		w_full = true,
		gap = "$space.5",
		Settings.Section({
			title = "Orchestrator",
			description = "Main chat model. New Pi chats start with this model and thinking level.",
			trail = Button({
				"Apply to new chats",
				size = "xs",
				tone = "ghost",
				on_click = function()
					props.on_apply(row.name, {
						name = row.name,
						orchestrator = { model = trim(orch_model:peek()), thinking = trim(orch_thinking:peek()) },
						roles = row.roles,
					})
				end,
			}),
			Settings.Group({
				Settings.Row({
					label = row.name,
					badge = if props.is_active then Badge.Badge({ "default", tone = "accent", size = "sm" }) else nil,
					description = "Primary model ID (`provider/model`) and reasoning effort.",
					stacked = true,
					control = ui.row({
						w_full = true,
						gap = "$space.2",
						items = "center",
						TextField({
							value = orch_model,
							placeholder = "provider/model",
							size = "sm",
							grow = 1,
						}),
						Select({
							value = orch_thinking,
							options = THINKING,
							size = "sm",
							w = 140,
						}),
					}),
				}),
			}),
		}),
		if #role_rows > 0
			then Settings.Section({
				title = "Subagent routing",
				description = "Models assigned to gentle-pi subagent roles when this profile is active or pinned.",
				trail = Badge.Badge({ `{#role_rows}`, size = "sm", tone = "neutral" }),
				Settings.Group(role_rows),
			})
			else nil,
		ui.row({
			w_full = true,
			px = Settings.inset(),
			gap = "$space.3",
			items = "center",
			Button({
				"Save changes",
				tone = "primary",
				size = "sm",
				busy = props.busy,
				on_click = function()
					if trim(orch_model:peek()) == "" then
						zeron.toast("The orchestrator needs a model.")
						return
					end
					props.on_save(collect_changes())
				end,
			}),
			Text({
				function(): string
					return props.err_msg:get() or ""
				end,
				style = "caption",
				tone = "danger",
				grow = 1,
				min_w = 0,
			}),
		}),
	})
end)

local ProfilesPage = ui.component(function(_props: { [string]: any }): Node
	local data = ui.use_state(nil :: any)
	local data_rev = ui.use_state(0)
	local selected = ui.use_state(nil :: string?)
	local err_msg = ui.use_state(nil :: string?)
	local busy = ui.use_state(false)
	local loading = ui.use_state(false)
	local req = 0

	local function load()
		req += 1
		local mine = req
		loading:set(true)
		err_msg:set(nil)
		service():call("read", args({})):after(function(res: any)
			if mine ~= req then
				return
			end
			loading:set(false)
			if not res or not res.ok then
				err_msg:set(why(res, "read failed"))
				return
			end
			err_msg:set(nil)
			data:set(res)
			data_rev:set(data_rev:peek() + 1)
			local keep = selected:peek()
			local preferred = chosen:peek()
			local name = if keep and table.find(res.names, keep) ~= nil
				then keep
				elseif type(preferred) == "string" and table.find(res.names, preferred) ~= nil then preferred
				elseif res.active ~= "" then res.active
				else res.names[1]
			selected:set(name)
		end, function(err: any)
			if mine ~= req then
				return
			end
			loading:set(false)
			err_msg:set(why_err(err))
		end)
	end

	local function save(changes: { any })
		busy:set(true)
		service():call("patch", args({ changes = changes, backup = backup:peek() ~= false })):after(function(res: any)
			busy:set(false)
			if not res or not res.ok then
				local told = why(res, "write failed")
				err_msg:set(told)
				zeron.toast(`Not saved: {told}`)
				return
			end
			err_msg:set(nil)
			rev:set(rev:peek() + 1)
			zeron.toast(if res.changed == 0 then "No changes to save." else `Saved {res.changed} change(s).`)
			load()
		end, function(err: any)
			busy:set(false)
			local reason = why_err(err)
			err_msg:set(reason)
			zeron.toast(`Not saved: {reason}`)
		end)
	end

	ui.effect(load)

	return ui.scroll({
		h_full = true,
		w_full = true,
		fade = { 16, 16 },
		fade_overflow = true,
		ui.column({
			w_full = true,
			min_h = "100%",
			items = "center",
			px = "$space.6",
			py = "$space.6",
			ui.column({
				w_full = true,
				max_w = 880,
				gap = "$space.5",
				ui.row({
					w_full = true,
					px = Settings.inset(),
					gap = "$space.3",
					items = "center",
					ui.column({
						grow = 1,
						min_w = 0,
						gap = "$zeron.space.hair",
						ui.row({
							items = "center",
							gap = "$space.2",
							Text({ "Pi profiles", style = "title", heading = 1 }),
							ui.show(function(): boolean
								local d = data:get()
								return d ~= nil and type(d.active) == "string" and d.active ~= ""
							end, Badge.Badge({
								function(): string
									local d = data:get()
									return if d and type(d.active) == "string" then `default: {d.active}` else ""
								end,
								tone = "accent",
								size = "sm",
							})),
						}),
						Text({
							function(): string
								local d = data:get()
								local mode_now = pin_mode:get()
								local here = zeron.context("session")
								local parts = {}
								if d and type(d.path) == "string" and d.path ~= "" then
									table.insert(parts, d.path)
								end
								table.insert(parts, `pin: {if mode_now == "off" or not mode_now then "off" else mode_now}`)
								if here and here.cwd then
									table.insert(parts, short_path(here.cwd))
								end
								return table.concat(parts, " · ")
							end,
							style = "caption",
							tone = "tertiary",
							truncate = true,
						}),
					}),
					IconButton({
						icon = "refresh",
						label = "Reload profiles",
						tone = "quiet",
						disabled = function(): boolean
							return loading:get()
						end,
						on_click = load,
					}),
				}),
				ui.presence(function(): string
					local d = data:get()
					if d == nil then
						return if err_msg:get() ~= nil then "error" else "loading"
					end
					if type(d.names) ~= "table" or #d.names == 0 then
						return "empty"
					end
					return "ready"
				end, function(mode: string): Node
					if mode == "loading" then
						return Settings.Group({
							skeleton.Row({ lead = 24, title = 180, line = 240, trail = 96 }),
							skeleton.Row({ lead = 24, title = 160, line = 220, trail = 96 }),
							skeleton.Row({ lead = 24, title = 160, line = 220, trail = 96 }),
						})
					elseif mode == "error" then
						return banner.Callout({
							tone = "danger",
							title = "Could not read profiles.json",
							body = function(): string
								return err_msg:get() or "read failed"
							end,
							action = { label = "Retry", on_click = load },
						})
					elseif mode == "empty" then
						return EmptyState({
							icon = "tuning",
							title = "No Pi profiles found",
							body = "Create a profile in ~/.pi/gentle-ai/profiles.json or check the folder in Settings.",
							action = { label = "Reload", icon = "refresh", on_click = load },
						})
					end

					return ui.column({
						w_full = true,
						gap = "$space.5",
						ui.presence(function(): string
							return tostring(data_rev:get())
						end, function(_rev_key: string): Node
							local d = data:peek()
							local options = {}
							if d and type(d.rows) == "table" then
								for _, row in d.rows do
									table.insert(options, {
										value = row.name,
										label = row.name,
										count = if type(row.roles) == "table" then #row.roles + 1 else 1,
									})
								end
							end
							if #options == 0 then
								return ui.div({})
							end
							return ui.div({
								w_full = true,
								px = Settings.inset(),
								Tabs({
									value = selected,
									options = options,
									look = "pill",
									size = "sm",
									label = "Profiles",
								}),
							})
						end, { w_full = true }),
						ui.presence(function(): string
							local name = selected:get()
							if type(name) ~= "string" or name == "" then
								return ""
							end
							return `{name}:{data_rev:get()}`
						end, function(key: string): Node
							if key == "" then
								return EmptyState({ icon = "tuning", title = "Select a profile" })
							end
							local d = data:peek()
							local name = selected:peek()
							local row = find_row(d, name)
							if row == nil then
								return EmptyState({ icon = "tuning", title = "Profile not found" })
							end
							return ProfileEditor({
								row = row,
								is_active = d ~= nil and name == d.active,
								busy = busy,
								err_msg = err_msg,
								on_save = save,
								on_apply = function(profile_name: string, edited_row: any)
									chosen:set(profile_name)
									apply_profile(profile_name, edited_row, zeron.context("session"))
								end,
							})
						end, { w_full = true }),
						ui.div({
							w_full = true,
							px = Settings.inset(),
							Text({
								"Saving writes profiles.json with a backup. Running Pi sessions keep their initial routing; new chats and pinned repositories pick up changes immediately.",
								style = "caption",
								tone = "tertiary",
								wrap = true,
							}),
						}),
					})
				end, { w_full = true }),
			}),
		}),
	})
end)

zeron.page({
	id = "pi-profiles",
	title = "Pi profiles",
	icon = "tuning",
	build = function(_page: any): Node
		return ProfilesPage({})
	end,
})

zeron.place({
	at = "hook:chat.composer.toolbar.end",
	before = function(): Node
		return ProfileChip({ session = zeron.context("session") })
	end,
})
