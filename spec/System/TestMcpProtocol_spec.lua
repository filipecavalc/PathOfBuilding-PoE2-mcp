local McpProtocol = LoadModule("Modules/McpProtocol")

local PORT = 49291
local TOKEN = "0123456789abcdef0123456789abcdef"
local MODERN = "2026-07-28"
local LEGACY = "2025-11-25"

local protocol, logged, calls

-- A stub tool registry: what the protocol sees of the tool framework.
local tools = {
	{
		name = "echo",
		title = "Echo",
		description = "Returns its arguments.",
		inputSchema = { type = "object", properties = { text = { type = "string" } }, required = { "text" }, additionalProperties = false },
		annotations = { readOnlyHint = true },
		run = function(args, done)
			done({ text = args.text })
		end,
	},
	{
		name = "fails",
		description = "Always fails.",
		inputSchema = { type = "object", additionalProperties = false },
		run = function(args, done)
			done(nil, "it failed; try echo instead")
		end,
	},
	{
		name = "later",
		description = "Answers on a later frame.",
		inputSchema = { type = "object", additionalProperties = false },
		run = function(args, done)
			calls.pending = done
		end,
	},
	{
		name = "explodes",
		description = "Raises a Lua error.",
		inputSchema = { type = "object", additionalProperties = false },
		run = function()
			error("boom")
		end,
	},
	{
		name = "list",
		description = "Returns an array.",
		inputSchema = { type = "object", additionalProperties = false },
		run = function(args, done)
			done({ "a", "b" })
		end,
	},
}

local function newProtocol()
	return McpProtocol.New({
		port = PORT,
		getToken = function() return TOKEN end,
		serverInfo = { name = "path-of-building-poe2", title = "Path of Building (PoE2)", version = "0.1" },
		instructions = "Use the tools to read the open build.",
		tokenHint = "copy it from Options, MCP server",
		tools = {
			list = function() return tools end,
			find = function(name)
				for _, def in ipairs(tools) do
					if def.name == name then
						return def
					end
				end
			end,
			call = function(def, args, done)
				def.run(args, done)
			end,
		},
		log = function(entry)
			table.insert(logged, entry)
		end,
	})
end

-- Send one HTTP request through the protocol and return status, decoded body, raw response.
local function send(opts)
	local headers = {
		host = "127.0.0.1:" .. PORT,
		authorization = "Bearer " .. TOKEN,
		["content-type"] = "application/json",
	}
	for name, value in pairs(opts.headers or { }) do
		headers[name] = value ~= false and value or nil
	end
	local responses = { }
	protocol:HandleHttp({
		method = opts.httpMethod or "POST",
		path = opts.path or "/mcp",
		version = "1.1",
		headers = headers,
		body = opts.body or McpProtocol.Encode(opts.message),
	}, function(response)
		table.insert(responses, response)
	end)
	assert.are.equals(1, #responses, "expected exactly one response")
	local response = responses[1]
	local body = response.body ~= "" and McpProtocol.Decode(response.body) or nil
	return response.status, body, response
end

local function rpc(method, params, id)
	return { jsonrpc = "2.0", id = id == nil and 1 or id, method = method, params = params }
end

-- A 2026-07-28 request: version and capabilities in params._meta, mirrored in headers.
local function modern(method, params, headers)
	params = params or { }
	params._meta = params._meta or {
		["io.modelcontextprotocol/protocolVersion"] = MODERN,
		["io.modelcontextprotocol/clientCapabilities"] = McpProtocol.Object(),
	}
	local h = { ["mcp-protocol-version"] = MODERN, ["mcp-method"] = method }
	if method == "tools/call" then
		h["mcp-name"] = params.name
	end
	for name, value in pairs(headers or { }) do
		h[name] = value
	end
	return send({ message = rpc(method, params), headers = h })
end

-- A 2025-11-25 request after initialize: the version only in the header.
local function legacy(method, params, headers)
	local h = { ["mcp-protocol-version"] = LEGACY }
	for name, value in pairs(headers or { }) do
		h[name] = value
	end
	return send({ message = rpc(method, params), headers = h })
end

describe("MCP protocol", function()
	before_each(function()
		logged = { }
		calls = { }
		protocol = newProtocol()
	end)

	describe("transport security", function()
		it("refuses a Host that is not this server's loopback address and port", function()
			for _, host in ipairs({ "evil.example:" .. PORT, "127.0.0.1:1234", "127.0.0.1", false }) do
				local status = legacy("tools/list", nil, { host = host })
				assert.are.equals(403, status, tostring(host))
			end
			assert.are.equals(200, (legacy("tools/list", nil, { host = "localhost:" .. PORT })))
		end)

		it("refuses an Origin other than this server's own address", function()
			for _, origin in ipairs({ "https://evil.example", "http://127.0.0.1", "http://localhost:1234", "null" }) do
				local status = legacy("tools/list", nil, { origin = origin })
				assert.are.equals(403, status, origin)
			end
			assert.are.equals(200, (legacy("tools/list", nil, { origin = "http://127.0.0.1:" .. PORT })))
		end)

		it("requires the bearer token and says where to find it", function()
			for _, auth in ipairs({ false, "Bearer wrong", "Basic " .. TOKEN, "Bearer " .. TOKEN .. "x" }) do
				local status, body, response = legacy("tools/list", nil, { authorization = auth })
				assert.are.equals(401, status, tostring(auth))
				assert.are.equals('Bearer realm="Path of Building (PoE2)"', response.headers["WWW-Authenticate"])
				assert.is_truthy(body.error.message:find("copy it from Options, MCP server", 1, true))
			end
		end)

		it("serves only POST on the MCP endpoint", function()
			assert.are.equals(404, (send({ path = "/other", message = rpc("tools/list") })))
			for _, method in ipairs({ "GET", "DELETE" }) do
				local status, _, response = send({ httpMethod = method, body = "" })
				assert.are.equals(405, status)
				assert.are.equals("POST", response.headers["Allow"])
			end
		end)

		it("refuses for the first thing wrong, and looks up the token and reads the body only when their turn comes", function()
			local headers = { host = "evil.example:" .. PORT, origin = "https://evil.example", authorization = "Bearer wrong", ["content-type"] = "text/plain" }
			local request = { path = "/other", httpMethod = "GET", body = "{not json", headers = headers }
			local asked, read
			protocol.options.getToken = function()
				asked = asked + 1
				return TOKEN
			end
			local decode = McpProtocol.Decode
			finally(function()
				McpProtocol.Decode = decode
			end)
			McpProtocol.Decode = function(text)
				read = read + (text == request.body and 1 or 0)
				return decode(text)
			end
			-- Everything is wrong at first; what a request was refused for is right in the next one
			for _, step in ipairs({
				{ status = 403, says = "Host must be", of = headers, wrong = "host" },
				{ status = 403, says = "Origin not allowed", of = headers, wrong = "origin" },
				{ status = 404, says = "not found", of = request, wrong = "path" },
				{ status = 405, says = "only POST", of = request, wrong = "httpMethod" },
				{ status = 401, says = "bearer token", of = headers, wrong = "authorization", asked = 1 },
				{ status = 415, says = "Content-Type", of = headers, wrong = "content-type", asked = 1 },
				{ status = 400, says = "invalid JSON", of = request, wrong = "body", asked = 1, read = 1 },
			}) do
				asked, read = 0, 0
				local status, body = send(request)
				assert.are.equals(step.status, status, step.says)
				assert.is_truthy(body.error.message:find(step.says, 1, true), body.error.message)
				assert.are.equals(step.asked or 0, asked, step.says)
				assert.are.equals(step.read or 0, read, step.says)
				assert.are.equals(status == 405, logged[#logged].ok, step.says)
				step.of[step.wrong] = nil
			end
		end)

		it("takes the endpoint with a query after it, and the content type in any case and with parameters", function()
			local headers = { ["mcp-protocol-version"] = LEGACY, ["content-type"] = "Application/JSON; charset=utf-8" }
			assert.are.equals(200, (send({ path = "/mcp?session=1", message = rpc("ping"), headers = headers })))
			assert.are.equals(404, (send({ path = "/mcp/other", message = rpc("ping"), headers = headers })))
		end)

		it("requires a JSON body", function()
			local status = legacy("tools/list", nil, { ["content-type"] = "text/plain" })
			assert.are.equals(415, status)
		end)
	end)

	describe("JSON-RPC envelope", function()
		it("rejects bodies that are not one JSON-RPC 2.0 request", function()
			local cases = {
				{ body = "{not json" , code = -32700 },
				{ body = '[{"jsonrpc":"2.0","id":1,"method":"ping"}]', code = -32600 },
				{ body = '{"jsonrpc":"1.0","id":1,"method":"ping"}', code = -32600 },
				{ body = '{"jsonrpc":"2.0","id":true,"method":"ping"}', code = -32600 },
				{ body = '{"jsonrpc":"2.0","id":1,"method":7}', code = -32600 },
			}
			for _, case in ipairs(cases) do
				local status, body = send({ body = case.body, headers = { ["mcp-protocol-version"] = LEGACY } })
				assert.are.equals(400, status, case.body)
				assert.are.equals(case.code, body.error.code, case.body)
			end
		end)

		it("refuses params that are not an object as invalid params", function()
			local status, body = send({ body = '{"jsonrpc":"2.0","id":1,"method":"ping","params":[1]}', headers = { ["mcp-protocol-version"] = LEGACY } })
			assert.are.equals(400, status)
			assert.are.equals(-32602, body.error.code)
		end)

		it("says that it takes no batches, and answers an error of its own as an internal error", function()
			local _, body = send({ body = '[{"jsonrpc":"2.0","id":1,"method":"ping"}]', headers = { ["mcp-protocol-version"] = LEGACY } })
			assert.is_truthy(body.error.message:find("batches are not supported", 1, true))
			protocol.options.tools.list = function()
				error("no list today")
			end
			local status, failed = legacy("tools/list")
			assert.are.equals(500, status)
			assert.are.equals(-32603, failed.error.code)
			assert.is_truthy(failed.error.message:find("no list today", 1, true))
			assert.are.equals(1, failed.id)
		end)

		it("takes null for params and for a tool's arguments as left out", function()
			local headers = { ["mcp-protocol-version"] = LEGACY }
			assert.are.equals(200, (send({ body = '{"jsonrpc":"2.0","id":1,"method":"ping","params":null}', headers = headers })))
			local status, body = send({ body = '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list","arguments":null}}', headers = headers })
			assert.are.equals(200, status)
			assert.is_false(body.result.isError)
		end)

		it("accepts notifications and client responses with 202 and no body", function()
			local status, body = send({ message = { jsonrpc = "2.0", method = "notifications/initialized" } })
			assert.are.equals(202, status)
			assert.is_nil(body)
			status, body = send({ message = { jsonrpc = "2.0", id = 5, result = { } }, headers = { ["mcp-protocol-version"] = LEGACY } })
			assert.are.equals(202, status)
			assert.is_nil(body)
		end)
	end)

	describe("2025-11-25 (initialize)", function()
		it("answers initialize with its version, capabilities, server info and instructions, and no session", function()
			local status, body, response = send({ message = rpc("initialize", {
				protocolVersion = LEGACY, capabilities = McpProtocol.Object(), clientInfo = { name = "test", version = "1" },
			}) })
			assert.are.equals(200, status)
			assert.are.equals(1, body.id)
			assert.are.equals(LEGACY, body.result.protocolVersion)
			assert.are.same({ tools = { listChanged = false } }, body.result.capabilities)
			assert.are.same({ name = "path-of-building-poe2", title = "Path of Building (PoE2)", version = "0.1" }, body.result.serverInfo)
			assert.are.equals("Use the tools to read the open build.", body.result.instructions)
			assert.is_nil(response.headers["Mcp-Session-Id"])
		end)

		it("offers 2025-11-25 when the client asks for a version it does not serve", function()
			for _, requested in ipairs({ "2025-06-18", "2025-03-26", "1999-01-01" }) do
				local _, body = send({ message = rpc("initialize", { protocolVersion = requested, capabilities = McpProtocol.Object() }) })
				assert.are.equals(LEGACY, body.result.protocolVersion, requested)
			end
		end)

		it("refuses an initialize without a version or capabilities", function()
			for _, params in ipairs({ { capabilities = McpProtocol.Object() }, { protocolVersion = LEGACY }, { protocolVersion = 5, capabilities = McpProtocol.Object() } }) do
				local _, body = send({ message = rpc("initialize", params) })
				assert.are.equals(-32602, body.error.code)
			end
		end)

		it("answers ping with an empty result", function()
			local status, body = legacy("ping")
			assert.are.equals(200, status)
			assert.are.same({ }, body.result)
		end)

		it("refuses later requests whose MCP-Protocol-Version header is missing or not served", function()
			-- A missing header means 2025-03-26, which this server does not serve.
			for _, version in ipairs({ false, "2025-06-18", "2025-03-26", "garbage" }) do
				local status, body = legacy("tools/list", nil, { ["mcp-protocol-version"] = version })
				assert.are.equals(400, status, tostring(version))
				assert.is_truthy(body.error.message:find(LEGACY, 1, true))
			end
		end)

		it("lists the tools without the 2026-07-28 result fields", function()
			local status, body = legacy("tools/list")
			assert.are.equals(200, status)
			local echo = body.result.tools[1]
			assert.are.equals(#tools, #body.result.tools)
			assert.are.equals("echo", echo.name)
			assert.are.equals("Echo", echo.title)
			assert.are.equals("Returns its arguments.", echo.description)
			assert.are.same(tools[1].inputSchema, echo.inputSchema)
			assert.are.same({ readOnlyHint = true }, echo.annotations)
			assert.is_nil(body.result.resultType)
			assert.is_nil(body.result.ttlMs)
		end)

		it("reports unknown methods as method not found", function()
			local status, body = legacy("resources/list")
			assert.are.equals(200, status)
			assert.are.equals(-32601, body.error.code)
		end)
	end)

	describe("2026-07-28 (stateless)", function()
		local SERVER_INFO = "io.modelcontextprotocol/serverInfo"

		it("describes itself on server/discover", function()
			local status, body = modern("server/discover")
			assert.are.equals(200, status)
			local result = body.result
			assert.are.equals("complete", result.resultType)
			assert.are.same({ MODERN }, result.supportedVersions)
			assert.are.same({ tools = { listChanged = false } }, result.capabilities)
			assert.are.equals("Use the tools to read the open build.", result.instructions)
			assert.is_number(result.ttlMs)
			assert.are.equals("private", result.cacheScope)
			assert.are.same({ name = "path-of-building-poe2", title = "Path of Building (PoE2)", version = "0.1" }, result._meta[SERVER_INFO])
		end)

		it("lists the tools as a cacheable complete result", function()
			local status, body = modern("tools/list")
			assert.are.equals(200, status)
			assert.are.equals("complete", body.result.resultType)
			assert.are.equals(#tools, #body.result.tools)
			assert.is_number(body.result.ttlMs)
			assert.are.equals("private", body.result.cacheScope)
			assert.is_table(body.result._meta[SERVER_INFO])
		end)

		it("refuses requests without the required _meta fields", function()
			local cases = {
				{ ["io.modelcontextprotocol/protocolVersion"] = MODERN },
				{ ["io.modelcontextprotocol/protocolVersion"] = 20260728, ["io.modelcontextprotocol/clientCapabilities"] = McpProtocol.Object() },
				{ ["io.modelcontextprotocol/protocolVersion"] = MODERN, ["io.modelcontextprotocol/clientCapabilities"] = "all" },
			}
			for i, meta in ipairs(cases) do
				local status, body = modern("tools/list", { _meta = meta })
				assert.are.equals(400, status, "case " .. i)
				assert.are.equals(-32602, body.error.code, "case " .. i)
			end
			-- The header names 2026-07-28 but the body carries no _meta.
			local status, body = send({ message = rpc("tools/list"), headers = { ["mcp-protocol-version"] = MODERN, ["mcp-method"] = "tools/list" } })
			assert.are.equals(400, status)
			assert.are.equals(-32602, body.error.code)
		end)

		it("refuses _meta versions it does not serve, listing the ones it does", function()
			for _, version in ipairs({ LEGACY, "2027-01-01" }) do
				local status, body = modern("tools/list", { _meta = {
					["io.modelcontextprotocol/protocolVersion"] = version,
					["io.modelcontextprotocol/clientCapabilities"] = McpProtocol.Object(),
				} }, { ["mcp-protocol-version"] = version })
				assert.are.equals(400, status, version)
				assert.are.equals(-32022, body.error.code)
				assert.are.same({ supported = { MODERN }, requested = version }, body.error.data)
			end
		end)

		it("refuses requests whose headers are missing or disagree with the body", function()
			local cases = {
				{ "tools/list", nil, { ["mcp-protocol-version"] = false } },
				{ "tools/list", nil, { ["mcp-protocol-version"] = LEGACY } },
				{ "tools/list", nil, { ["mcp-method"] = false } },
				{ "tools/list", nil, { ["mcp-method"] = "tools/call" } },
				{ "tools/call", { name = "echo", arguments = { text = "a" } }, { ["mcp-name"] = false } },
				{ "tools/call", { name = "echo", arguments = { text = "a" } }, { ["mcp-name"] = "fails" } },
			}
			for i, case in ipairs(cases) do
				local status, body = modern(case[1], case[2], case[3])
				assert.are.equals(400, status, "case " .. i)
				assert.are.equals(-32020, body.error.code, "case " .. i)
			end
		end)

		it("refuses a tools/call without a tool name as invalid params", function()
			local status, body = modern("tools/call", { arguments = McpProtocol.Object() })
			assert.are.equals(400, status)
			assert.are.equals(-32602, body.error.code)
		end)

		it("decodes Base64-encoded header values before comparing them", function()
			local base64 = require("base64")
			local status, body = modern("tools/call", { name = "echo", arguments = { text = "a" } },
				{ ["mcp-name"] = "=?base64?" .. base64.encode("echo") .. "?=" })
			assert.are.equals(200, status)
			assert.is_nil(body.error)
		end)

		it("answers unknown methods, including the removed initialize and ping, with 404", function()
			for _, method in ipairs({ "initialize", "ping", "resources/list" }) do
				local status, body = modern(method)
				assert.are.equals(404, status, method)
				assert.are.equals(-32601, body.error.code, method)
			end
		end)

		it("refuses JSON-RPC responses from the client", function()
			local status = send({ message = { jsonrpc = "2.0", id = 5, result = { } }, headers = { ["mcp-protocol-version"] = MODERN } })
			assert.are.equals(400, status)
		end)
	end)
	describe("tools/call", function()
		local function call(name, args, useModern)
			local params = { name = name, arguments = args }
			if useModern then
				return modern("tools/call", params)
			end
			return legacy("tools/call", params)
		end

		it("returns a tool's result as structured content and as JSON text", function()
			for _, useModern in ipairs({ false, true }) do
				local status, body = call("echo", { text = "hi" }, useModern)
				assert.are.equals(200, status)
				local result = body.result
				assert.is_false(result.isError)
				assert.are.same({ text = "hi" }, result.structuredContent)
				assert.are.equals("text", result.content[1].type)
				assert.are.same({ text = "hi" }, McpProtocol.Decode(result.content[1].text))
				assert.are.equals(useModern and "complete" or nil, result.resultType)
			end
		end)

		it("sends a non-object result only as text to 2025-11-25 clients", function()
			local _, body = call("list", McpProtocol.Object())
			assert.is_nil(body.result.structuredContent)
			assert.are.same({ "a", "b" }, McpProtocol.Decode(body.result.content[1].text))
			_, body = call("list", McpProtocol.Object(), true)
			assert.are.same({ "a", "b" }, body.result.structuredContent)
		end)

		it("reports a tool's own failure as an error result the client can read", function()
			local status, body = call("fails", McpProtocol.Object())
			assert.are.equals(200, status)
			assert.is_true(body.result.isError)
			assert.are.equals("it failed; try echo instead", body.result.content[1].text)
		end)

		it("reports a Lua error inside a tool as an error result, naming the tool", function()
			local status, body = call("explodes", McpProtocol.Object())
			assert.are.equals(200, status)
			assert.is_true(body.result.isError)
			assert.is_truthy(body.result.content[1].text:find("explodes", 1, true))
			assert.is_truthy(body.result.content[1].text:find("boom", 1, true))
		end)

		it("checks the arguments against the tool's input schema", function()
			local _, body = call("echo", { text = 3 })
			assert.is_true(body.result.isError)
			assert.is_truthy(body.result.content[1].text:find("arguments.text must be string", 1, true))
			_, body = call("echo", McpProtocol.Object())
			assert.is_truthy(body.result.content[1].text:find("arguments.text is required", 1, true))
		end)

		it("refuses unknown tools and arguments that are not an object", function()
			local _, body = call("nope", McpProtocol.Object())
			assert.are.equals(-32602, body.error.code)
			_, body = call("echo", { "x" })
			assert.are.equals(-32602, body.error.code)
			_, body = legacy("tools/call", { arguments = McpProtocol.Object() })
			assert.are.equals(-32602, body.error.code)
		end)

		it("answers a tool that finishes later exactly once", function()
			local responses = { }
			protocol:HandleHttp({
				method = "POST", path = "/mcp", version = "1.1", body = McpProtocol.Encode(rpc("tools/call", { name = "later" })),
				headers = { host = "127.0.0.1:" .. PORT, authorization = "Bearer " .. TOKEN, ["content-type"] = "application/json", ["mcp-protocol-version"] = LEGACY },
			}, function(response)
				table.insert(responses, response)
			end)
			assert.are.equals(0, #responses)
			calls.pending({ done = true })
			calls.pending(nil, "too late")
			assert.are.equals(1, #responses)
			assert.are.same({ done = true }, McpProtocol.Decode(responses[1].body).result.structuredContent)
		end)
	end)

	describe("request log", function()
		it("records every request once, with its outcome", function()
			legacy("tools/call", { name = "echo", arguments = { text = "a" } })
			legacy("tools/call", { name = "fails", arguments = McpProtocol.Object() })
			legacy("tools/list", nil, { authorization = false })
			assert.are.equals(3, #logged)
			assert.are.same({ status = 200, method = "tools/call", detail = "echo", ok = true }, logged[1])
			assert.are.same({ status = 200, method = "tools/call", detail = "fails", ok = false, message = "it failed; try echo instead" }, logged[2])
			assert.are.equals(401, logged[3].status)
			assert.is_false(logged[3].ok)
		end)

		it("logs a DELETE as a failure, and a refused request with why", function()
			send({ httpMethod = "DELETE", body = "" })
			assert.are.same({ status = 405, ok = false, message = "only POST is supported" }, logged[1])
			legacy("tools/list", nil, { host = "evil.example" })
			assert.are.same({ status = 403, ok = false, message = "Host must be 127.0.0.1 or localhost with this server's port" }, logged[2])
		end)

		it("logs a GET for the optional event stream as expected, not as a failure", function()
			send({ httpMethod = "GET", body = "" })
			assert.are.same({ status = 405, method = "GET", ok = true, message = "no event stream; this server answers POST only" }, logged[1])
		end)
	end)
	describe("argument validation", function()
		local V = McpProtocol.ValidateArguments

		it("accepts values that match and reports every mismatch with its path", function()
			local schema = {
				type = "object",
				properties = {
					slot = { type = "string", enum = { "Weapon 1", "Helmet" } },
					level = { type = "integer", minimum = 1, maximum = 100 },
					names = { type = "array", items = { type = "string", minLength = 2 }, minItems = 1, maxItems = 2 },
				},
				required = { "slot" },
				additionalProperties = false,
			}
			assert.is_nil(V(schema, { slot = "Helmet", level = 90, names = { "ab" } }))
			local err = V(schema, { slot = "Ring 3", level = 0.5, names = { "a", "bc", "de" }, extra = true })
			assert.is_truthy(err:find("arguments.slot must be one of: Weapon 1, Helmet", 1, true))
			assert.is_truthy(err:find("arguments.level must be integer", 1, true))
			assert.is_truthy(err:find("arguments.names must have at most 2 entries", 1, true))
			assert.is_truthy(err:find("arguments.names[0] must be at least 2 characters", 1, true))
			assert.is_truthy(err:find("arguments.extra is not a known argument (known: level, names, slot)", 1, true))
		end)

		it("takes numbers from the minimum to the maximum, both included", function()
			local level = { type = "integer", minimum = 1, maximum = 100 }
			assert.is_nil(V(level, 1))
			assert.is_nil(V(level, 100))
			assert.are.equals("arguments must be at least 1", V(level, 0))
			assert.are.equals("arguments must be at most 100", V(level, 101))
			assert.are.equals("arguments must be at least 0.01", V({ type = "number", minimum = 0.01 }, 0))
		end)

		it("takes any of several types, and says only that the type is wrong when none fits", function()
			local ref = { type = { "integer", "string" }, enum = { 5, "five" } }
			assert.is_nil(V(ref, 5))
			assert.is_nil(V(ref, "five"))
			assert.are.equals("arguments must be integer or string", V(ref, true))
			assert.are.equals("arguments must be one of: 5, five", V(ref, 6))
		end)

		it("checks what additionalProperties says about arguments it does not name", function()
			local options = { type = "object", properties = { known = { type = "string" } }, additionalProperties = { type = "boolean" } }
			assert.is_nil(V(options, { known = "a", other = true }))
			assert.are.equals("arguments.other must be boolean", V(options, { known = "a", other = "yes" }))
			assert.is_nil(V({ type = "object" }, { anything = 1 }))
		end)

		it("reports the problems in the order of the arguments' names, required ones first", function()
			local schema = { type = "object", properties = { b = { type = "string" }, d = { type = "string" }, z = { type = "string" } }, required = { "z" }, additionalProperties = false }
			assert.are.equals("arguments.z is required; arguments.a is not a known argument (known: b, d, z); arguments.b must be string; "
				.. "arguments.c is not a known argument (known: b, d, z); arguments.d must be string", V(schema, { d = 1, c = 1, b = 1, a = 1 }))
		end)

		it("checks an empty table without a JSON mark as the object the schema asks for", function()
			assert.are.equals("arguments.a is required", V({ type = "object", properties = { a = { type = "string" } }, required = { "a" } }, { }))
			assert.are.equals("arguments must have at least 1 entries", V({ type = "array", minItems = 1 }, { }))
		end)

		it("checks array sizes without an items schema", function()
			assert.is_truthy(V({ type = "array", maxItems = 1 }, { 1, 2 }))
			assert.is_truthy(V({ type = "array", minItems = 1 }, McpProtocol.Array()))
		end)

		it("counts string length in characters, not bytes", function()
			assert.is_nil(V({ type = "string", maxLength = 3 }, "ção"))
			assert.is_truthy(V({ type = "string", minLength = 4 }, "ção"))
		end)

		it("applies the keywords next to anyOf as well", function()
			local schema = { type = "string", maxLength = 3, anyOf = { { enum = { "abcd" } }, { minLength = 1 } } }
			assert.is_nil(V(schema, "ab"))
			assert.is_truthy(V(schema, "abcd"))
			assert.is_truthy(V(schema, ""))
		end)

		it("tells JSON arrays from objects, including empty ones", function()
			assert.is_truthy(V({ type = "object" }, McpProtocol.Array()))
			assert.is_truthy(V({ type = "array" }, McpProtocol.Object()))
		end)

		it("refuses schemas that use a keyword or type it does not check", function()
			assert.is_nil(McpProtocol.CheckSchema({ type = "object", title = "t", description = "d", properties = { a = { type = { "string", "null" }, default = "x" } } }))
			assert.is_truthy(McpProtocol.CheckSchema({ type = "object", properties = { a = { type = "string", pattern = "^a" } } }):find("pattern", 1, true))
			assert.is_truthy(McpProtocol.CheckSchema({ type = "date" }):find("date", 1, true))
			assert.is_truthy(V({ type = "date" }, "x"))
		end)
	end)
end)
