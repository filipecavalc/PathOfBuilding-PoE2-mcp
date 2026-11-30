local McpTools = LoadModule("Modules/McpTools")
local McpProtocol = LoadModule("Modules/McpProtocol")

local function tool(overrides)
	local def = {
		name = "sample",
		description = "A sample tool.",
		input = { text = { type = "string" } },
		readOnly = true,
		run = function(args) return { text = args.text } end,
	}
	for key, value in pairs(overrides or { }) do
		def[key] = value
	end
	return def
end

describe("MCP tools", function()
	describe("registration", function()
		it("registers tools from a file, with an object input schema and annotations", function()
			local registry = McpTools.New({ })
			assert.is_true(registry:Load("Sample", function(T)
				T.Tool(tool({ required = { "text" } }))
			end))
			local def = registry.tools.find("sample")
			assert.are.same({ type = "object", properties = { text = { type = "string" } }, required = { "text" }, additionalProperties = false }, def.inputSchema)
			assert.is_true(def.annotations.readOnlyHint)
			assert.is_false(def.annotations.destructiveHint)
			assert.are.equals(1, #registry.tools.list())
		end)

		it("refuses malformed tools", function()
			local cases = {
				{ name = "bad name!" },
				{ run = false },
				{ required = { "missing" } },
				{ readOnly = true, modifies = true },
				{ input = { when = { type = "string", format = "date-time" } } },
			}
			for i, overrides in ipairs(cases) do
				local registry = McpTools.New({ })
				local ok, err = registry:Load("Sample", function(T)
					T.Tool(tool(overrides))
				end)
				assert.is_false(ok, "case " .. i)
				assert.is_string(err, "case " .. i)
			end
		end)

		it("refuses a second tool with the same name, even from another file", function()
			local registry = McpTools.New({ })
			assert.is_true(registry:Load("First", function(T) T.Tool(tool()) end))
			assert.is_false(registry:Load("Second", function(T) T.Tool(tool()) end))
			assert.are.equals(1, #registry.tools.list())
		end)

		it("registers none of a file's tools when the file fails part-way, and reports why", function()
			local registry = McpTools.New({ })
			local ok = registry:Load("Broken", function(T)
				T.Tool(tool({ name = "first" }))
				error("something broke")
			end)
			assert.is_false(ok)
			assert.are.equals(0, #registry.tools.list())
			assert.is_nil(registry.tools.find("first"))
			assert.is_truthy(registry.loadErrors[1]:find("Broken", 1, true))
			assert.is_truthy(registry.loadErrors[1]:find("something broke", 1, true))
		end)

		it("loads the tool files the server serves", function()
			local registry = McpTools.Default()
			assert.are.same({ }, registry.loadErrors)
			for _, name in ipairs({ "app_status", "builds_list", "build_open", "build_save", "build_export", "build_notes", "build_stats", "build_edit", "items_get", "items_set", "items_db_search" }) do
				assert.is_truthy(registry.tools.find(name), name)
			end
			for _, name in ipairs({ "compare_get", "compare_set", "compare_copy", "compare_power", "import_character" }) do
				assert.is_truthy(registry.tools.find(name), name)
			end
		end)

		it("describes Path of Building (PoE2) to clients, without Path of Exile 1 mechanics", function()
			local registry = McpTools.New({ })
			assert.is_truthy(registry.instructions:find("Path of Exile 2", 1, true))
			for _, word in ipairs({ "mastery", "masteries", "Path of Exile 1", "bandit", "pantheon" }) do
				assert.is_nil(registry.instructions:lower():find(word:lower(), 1, true), word)
			end
		end)
	end)
	describe("calls", function()
		local now, registry, T

		-- Call a tool the way the protocol does; returns result, message, and how many answers came.
		local function call(name, args)
			local answers = { }
			registry.tools.call(registry.tools.find(name), args or { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			local first = answers[1] or { }
			return first.result, first.message, #answers
		end

		local function load(defs)
			assert.is_true(registry:Load("Test", function(toolsT)
				for _, def in ipairs(defs) do
					toolsT.Tool(def)
				end
			end))
		end

		before_each(function()
			newBuild()
			now = 1000
			registry = McpTools.New({ clock = function() return now end })
			T = registry.T
		end)

		after_each(function()
			build.abortSave = true
			while main.popups[1] do
				main:ClosePopup()
			end
		end)

		it("needs an open build unless a tool says otherwise", function()
			load({
				tool({ name = "needs" }),
				tool({ name = "free", needsBuild = false }),
			})
			local mode = main.mode
			main.mode = "LIST"
			local result, message = call("needs")
			local freeResult = call("free", { text = "x" })
			main.mode = mode
			assert.is_nil(result)
			assert.is_truthy(message:find("No build is open", 1, true))
			assert.are.same({ text = "x" }, freeResult)
		end)

		it("marks a change as unsaved, recalculates, and reports the side bar stats that changed", function()
			load({ tool({ name = "level", readOnly = false, modifies = true, input = { }, run = function(args, ctx)
				-- PoB-PoE2 derives the level from allocated points unless auto mode is off.
				build.characterLevelAutoMode = false
				build.characterLevel = build.characterLevel == 90 and 80 or 90
				-- As the level field does: the level reaches the calculation through the config mod list.
				build.configTab:BuildModList()
				ctx:Changed()
				return { level = build.characterLevel }
			end }) })
			-- PoB writes the comparison; record what the framework hands it (other specs replace this method too).
			local compared
			local original = build.AddStatComparesToTooltip
			build.AddStatComparesToTooltip = function(_, tooltip, baseOutput, compareOutput, header)
				compared = { before = baseOutput.Life, after = compareOutput.Life }
				tooltip:AddLine(14, header)
				tooltip:AddLine(14, "^x33FF77+1,122 Total Life")
				return 1
			end
			local lifeBefore = build.calcsTab.mainOutput.Life
			assert.is_falsy(build:HasUnsavedChanges())
			local result = call("level")
			build.AddStatComparesToTooltip = original
			assert.is_truthy(build:HasUnsavedChanges())
			assert.are_not.equals(lifeBefore, build.calcsTab.mainOutput.Life)
			assert.are.same({ before = lifeBefore, after = build.calcsTab.mainOutput.Life }, compared)
			assert.are.same({ "+1,122 Total Life" }, result.statChanges)
		end)

		it("recalculates after a change even when nothing else flagged the build", function()
			load({ tool({ name = "level", readOnly = false, modifies = true, input = { }, run = function(args, ctx)
				build.characterLevelAutoMode = false
				build.characterLevel = 90
				build.configTab:BuildModList()
				-- As if the edit had bypassed every control that sets the flag.
				build.buildFlag = false
				ctx:Changed()
				return { level = build.characterLevel }
			end }) })
			local lifeBefore = build.calcsTab.mainOutput.Life
			call("level")
			assert.are_not.equals(lifeBefore, build.calcsTab.mainOutput.Life)
		end)

		it("closes a dialog a deferred tool's starter opened, and still lets it settle", function()
			local resolver
			load({ tool({ name = "deferredDialog", readOnly = false, modifies = true, input = { }, run = function()
				return T.Defer(function(resolve)
					main:OpenPopup(200, 100, "Tool dialog", { })
					resolver = resolve
				end, 5)
			end }) })
			local answers = { }
			registry.tools.call(registry.tools.find("deferredDialog"), { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			assert.are.equals(0, #main.popups)
			T.Settle(resolver, function() return { settled = true } end)
			assert.are.same({ settled = true }, answers[1].result)
		end)

		it("fails pending deferred calls when told to, for example when the server stops", function()
			load({ tool({ name = "forever", run = function() return T.Defer(function() end, 60) end }) })
			local answers = { }
			registry.tools.call(registry.tools.find("forever"), { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			registry:FailPending("The MCP server stopped.")
			assert.are.equals(1, #answers)
			assert.are.equals("The MCP server stopped.", answers[1].message)
			assert.is_false(registry:HasPending())
		end)

		it("says so when a tool fails after it already changed the build", function()
			load({ tool({ name = "half", readOnly = false, modifies = true, input = { }, run = function(args, ctx)
				build.characterLevel = 70
				ctx:Changed()
				T.Fail("could not finish")
			end }) })
			local result, message = call("half")
			assert.is_nil(result)
			assert.is_truthy(message:find("could not finish", 1, true))
			assert.is_truthy(message:find("unsaved", 1, true))
			assert.is_truthy(build:HasUnsavedChanges())
		end)

		it("refuses tools that change the build or use a dialog while the user has a dialog open", function()
			load({
				tool({ name = "reader" }),
				tool({ name = "writer", readOnly = false, modifies = true }),
				tool({ name = "replacer", readOnly = false, replacesBuild = true }),
				tool({ name = "dialogUser", usesDialog = true }),
			})
			main:OpenPopup(200, 100, "User dialog", { })
			for _, name in ipairs({ "writer", "replacer", "dialogUser" }) do
				local result, message = call(name, { text = "x" })
				assert.is_nil(result, name)
				assert.is_truthy(message:find("dialog is open", 1, true), name)
			end
			assert.are.same({ text = "x" }, call("reader", { text = "x" }))
		end)

		it("closes the dialogs a tool opened and leaves the user's open", function()
			load({ tool({ name = "opener", run = function()
				main:OpenPopup(200, 100, "Tool dialog 1", { })
				main:OpenPopup(200, 100, "Tool dialog 2", { })
				return { ok = true }
			end }) })
			main:OpenPopup(200, 100, "User dialog", { })
			call("opener")
			assert.are.equals(1, #main.popups)
			assert.are.equals("User dialog", main.popups[1].title)
		end)

		it("answers a deferred tool exactly once, and only before its timeout", function()
			local resolvers = { }
			load({
				tool({ name = "slow", run = function()
					return T.Defer(function(resolve) resolvers.slow = resolve end, 5)
				end }),
				tool({ name = "stuck", run = function()
					return T.Defer(function(resolve) resolvers.stuck = resolve end, 5)
				end }),
			})
			local answers = { }
			registry.tools.call(registry.tools.find("slow"), { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			assert.are.equals(0, #answers)
			assert.is_true(registry:HasPending())
			resolvers.slow({ done = 1 })
			resolvers.slow({ done = 2 })
			assert.are.equals(1, #answers)
			assert.are.same({ done = 1 }, answers[1].result)

			local stuckAnswers = { }
			registry.tools.call(registry.tools.find("stuck"), { }, function(result, message)
				table.insert(stuckAnswers, { result = result, message = message })
			end)
			now = now + 4000
			registry:OnFrame()
			assert.are.equals(0, #stuckAnswers)
			now = now + 2000
			registry:OnFrame()
			assert.are.equals(1, #stuckAnswers)
			assert.is_truthy(stuckAnswers[1].message:find("5 seconds", 1, true))
			local ranLate = false
			T.Settle(resolvers.stuck, function() ranLate = true return { late = true } end)
			assert.is_false(ranLate)
			assert.are.equals(1, #stuckAnswers)
			assert.is_false(registry:HasPending())
		end)

		it("answers a deferred call once, with the failure, when finishing it raises", function()
			local resolver
			load({ tool({ name = "halfDeferred", readOnly = false, modifies = true, input = { }, run = function(args, ctx)
				ctx:Changed()
				return T.Defer(function(resolve) resolver = resolve end, 5)
			end }) })
			local answers = { }
			registry.tools.call(registry.tools.find("halfDeferred"), { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			local original = rawget(build, "ProcessBuildFlag")
			build.ProcessBuildFlag = function() error("recalculation broke") end
			resolver({ done = true })
			build.ProcessBuildFlag = original
			assert.are.equals(1, #answers)
			assert.is_nil(answers[1].result)
			assert.is_truthy(answers[1].message:find("recalculation broke", 1, true), answers[1].message)
			assert.is_truthy(answers[1].message:find("unsaved", 1, true), answers[1].message)
			resolver({ done = 2 })
			now = now + 10000
			registry:OnFrame()
			assert.are.equals(1, #answers)
			assert.is_false(registry:HasPending())
		end)

		it("gives a deferred tool's work a turn every frame until it answers, and fails it if the work fails", function()
			local turns = 0
			load({
				tool({ name = "worker", run = function()
					return T.Defer(function(resolve)
						return function()
							turns = turns + 1
							if turns == 3 then
								T.Settle(resolve, function() return { turns = turns } end)
							end
						end
					end, 5)
				end }),
				tool({ name = "broken", run = function()
					return T.Defer(function(resolve)
						return function() error("boom") end
					end, 5)
				end }),
			})
			local answers = { }
			registry.tools.call(registry.tools.find("worker"), { }, function(result, message)
				table.insert(answers, { result = result, message = message })
			end)
			registry:OnFrame()
			registry:OnFrame()
			assert.are.equals(0, #answers)
			registry:OnFrame()
			registry:OnFrame()
			assert.are.same({ { result = { turns = 3 } } }, answers)
			assert.are.equals(3, turns)
			local failed
			registry.tools.call(registry.tools.find("broken"), { }, function(result, message)
				failed = message
			end)
			registry:OnFrame()
			assert.is_truthy(failed and failed:find("boom", 1, true), failed)
			assert.is_false(registry:HasPending())
		end)

		it("refuses results larger than the tool's limit and says how to get less", function()
			load({
				tool({ name = "big", maxBytes = 1000, run = function() return { text = string.rep("a", 2000) } end }),
				tool({ name = "small", maxBytes = 1000, run = function() return { text = string.rep("a", 500) } end }),
			})
			local result, message = call("big")
			assert.is_nil(result)
			assert.is_truthy(message:find("limit", 1, true))
			assert.is_truthy(call("small"))
		end)

		it("says the changes stay when a tool that changed the build has a result over its limit", function()
			load({ tool({ name = "bigChange", readOnly = false, modifies = true, maxBytes = 1000, input = { }, run = function(args, ctx)
				ctx:Changed()
				return { text = string.rep("a", 2000) }
			end }) })
			local result, message = call("bigChange")
			assert.is_nil(result)
			assert.is_truthy(message:find("limit", 1, true))
			assert.is_truthy(message:find("Changes made before this error stay", 1, true), message)
		end)

		it("pages long lists", function()
			local list = { }
			for i = 1, 25 do
				list[i] = i
			end
			local slice, page = T.Page(list, { limit = 10 }, 20)
			assert.are.same({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, slice)
			assert.are.same({ total = 25, offset = 0, returned = 10, next_offset = 10 }, page)
			slice, page = T.Page(list, { offset = 20 }, 10)
			assert.are.same({ 21, 22, 23, 24, 25 }, slice)
			assert.is_nil(page.next_offset)
			assert.is_nil(McpProtocol.CheckSchema({ type = "object", properties = T.PageArgs(20, 100) }))
		end)

		it("accepts only Path of Building (PoE2) build XML", function()
			assert.is_truthy(T.CheckBuildXML('<PathOfBuilding2><Build level="1"/></PathOfBuilding2>'))
			for _, xml in ipairs({ '<PathOfBuilding><Build level="1"/></PathOfBuilding>', "<PathOfBuilding2/>", "not xml", 5 }) do
				assert.has_error(function()
					T.CheckBuildXML(xml)
				end)
			end
		end)
	end)
end)
