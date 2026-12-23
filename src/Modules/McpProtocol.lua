-- Path of Building
--
-- Module: MCP Protocol
-- The Model Context Protocol over Streamable HTTP for the local MCP server.
-- It turns one parsed HTTP request (Modules/McpHttp) into one response and
-- does no socket work, so it runs (and is tested) without LuaSocket.
--
-- Two revisions are served on the one endpoint, as the specification allows
-- for dual-era servers:
--   * 2026-07-28: no initialize and no sessions; every request carries its
--     protocol version and client capabilities in params._meta, mirrored in
--     HTTP headers.
--   * 2025-11-25: the client opens with initialize; later requests carry the
--     version in the MCP-Protocol-Version header. No session id is issued.
-- Responses are always application/json; the server never opens an SSE stream.
--
local dkjson = require("dkjson")
local base64 = require("base64")

local M = { }

local s_format = string.format
local t_insert = table.insert
local t_concat = table.concat

M.ENDPOINT = "/mcp"
M.MODERN_VERSION = "2026-07-28"
M.LEGACY_VERSION = "2025-11-25"

local objectMeta = { __jsontype = "object" }
local arrayMeta = { __jsontype = "array" }

--- Mark a table so it encodes as a JSON object even when empty.
function M.Object(t)
	return setmetatable(t or { }, objectMeta)
end

--- Mark a table so it encodes as a JSON array even when empty.
function M.Array(t)
	return setmetatable(t or { }, arrayMeta)
end

function M.Encode(value)
	return dkjson.encode(value)
end

--- Decode JSON; objects and arrays keep dkjson's __jsontype marks, JSON null becomes nil.
function M.Decode(text)
	local value, _, err = dkjson.decode(text, 1, nil)
	return value, err
end

local function isObject(value)
	if type(value) ~= "table" then
		return false
	end
	local meta = getmetatable(value)
	if meta and meta.__jsontype then
		return meta.__jsontype == "object"
	end
	return next(value) == nil or value[1] == nil
end

local function isArray(value)
	if type(value) ~= "table" then
		return false
	end
	local meta = getmetatable(value)
	if meta and meta.__jsontype then
		return meta.__jsontype == "array"
	end
	return next(value) == nil or value[1] ~= nil
end

------------------------------------------------------------------------------
-- Argument validation: the subset of JSON Schema that tool input schemas use.
-- CheckSchema refuses any other keyword or type, so nothing is silently
-- left unchecked.
------------------------------------------------------------------------------

local KEYWORDS = {
	type = true, enum = true, anyOf = true,
	minimum = true, maximum = true,
	minLength = true, maxLength = true,
	items = true, minItems = true, maxItems = true,
	properties = true, required = true, additionalProperties = true,
	-- Annotations, which do not constrain values
	title = true, description = true, default = true, examples = true,
}

local TYPES = { object = true, array = true, string = true, integer = true, number = true, boolean = true, null = true }

local function typeList(schemaType)
	return type(schemaType) == "table" and schemaType or { schemaType }
end

--- Check that a schema only uses what ValidateArguments checks.
--- @return string|nil error
function M.CheckSchema(schema, path)
	path = path or "schema"
	if type(schema) ~= "table" then
		return path .. " must be an object"
	end
	for keyword in pairs(schema) do
		if not KEYWORDS[keyword] then
			return s_format("%s uses %s, which is not supported", path, tostring(keyword))
		end
	end
	if schema.type ~= nil then
		for _, name in ipairs(typeList(schema.type)) do
			if not TYPES[name] then
				return s_format("%s uses type %s, which is not supported", path, tostring(name))
			end
		end
	end
	for name, sub in pairs(schema.properties or { }) do
		local err = M.CheckSchema(sub, path .. ".properties." .. tostring(name))
		if err then
			return err
		end
	end
	for i, sub in ipairs(schema.anyOf or { }) do
		local err = M.CheckSchema(sub, s_format("%s.anyOf[%d]", path, i - 1))
		if err then
			return err
		end
	end
	if schema.items ~= nil then
		local err = M.CheckSchema(schema.items, path .. ".items")
		if err then
			return err
		end
	end
	if type(schema.additionalProperties) == "table" then
		return M.CheckSchema(schema.additionalProperties, path .. ".additionalProperties")
	end
end

local function typeMatches(schemaType, value)
	if schemaType == "object" then
		return isObject(value)
	elseif schemaType == "array" then
		return isArray(value)
	elseif schemaType == "string" then
		return type(value) == "string"
	elseif schemaType == "integer" then
		return type(value) == "number" and value == math.floor(value) and value > -math.huge and value < math.huge
	elseif schemaType == "number" then
		return type(value) == "number"
	elseif schemaType == "boolean" then
		return type(value) == "boolean"
	elseif schemaType == "null" then
		return value == nil
	end
	return false
end

-- Length in UTF-8 characters: every byte that is not a continuation byte.
local function charCount(text)
	return select(2, text:gsub("[^\128-\191]", ""))
end

local validate

-- The checks of one kind each: check(schema, value, path, errors) adds every problem it finds to errors.

local function checkAnyOf(schema, value, path, errors)
	for _, option in ipairs(schema.anyOf) do
		local optionErrors = { }
		validate(option, value, path, optionErrors)
		if not optionErrors[1] then
			return
		end
	end
	t_insert(errors, s_format("%s does not match any allowed form", path))
end

local function isOfType(schema, value)
	for _, name in ipairs(typeList(schema.type)) do
		if typeMatches(name, value) then
			return true
		end
	end
	return false
end

local function checkEnum(schema, value, path, errors)
	local list = { }
	for _, allowed in ipairs(schema.enum) do
		if allowed == value then
			return
		end
		t_insert(list, tostring(allowed))
	end
	t_insert(errors, s_format("%s must be one of: %s", path, t_concat(list, ", ")))
end

local function checkNumber(schema, value, path, errors)
	if schema.minimum and value < schema.minimum then
		t_insert(errors, s_format("%s must be at least %s", path, tostring(schema.minimum)))
	end
	if schema.maximum and value > schema.maximum then
		t_insert(errors, s_format("%s must be at most %s", path, tostring(schema.maximum)))
	end
end

local function checkString(schema, value, path, errors)
	local length = charCount(value)
	if schema.minLength and length < schema.minLength then
		t_insert(errors, s_format("%s must be at least %d characters", path, schema.minLength))
	end
	if schema.maxLength and length > schema.maxLength then
		t_insert(errors, s_format("%s must be at most %d characters", path, schema.maxLength))
	end
end

local function checkArray(schema, value, path, errors)
	if schema.minItems and #value < schema.minItems then
		t_insert(errors, s_format("%s must have at least %d entries", path, schema.minItems))
	end
	if schema.maxItems and #value > schema.maxItems then
		t_insert(errors, s_format("%s must have at most %d entries", path, schema.maxItems))
	end
	if schema.items then
		for i, item in ipairs(value) do
			validate(schema.items, item, s_format("%s[%d]", path, i - 1), errors)
		end
	end
end

-- An argument the schema does not name, with the names it does.
local function unknownArgument(properties, path, name)
	local known = { }
	for knownName in pairs(properties) do
		t_insert(known, knownName)
	end
	table.sort(known)
	return s_format("%s.%s is not a known argument (known: %s)", path, name, t_concat(known, ", "))
end

local function checkObject(schema, value, path, errors)
	local properties, additional = schema.properties or { }, schema.additionalProperties
	for _, name in ipairs(schema.required or { }) do
		if value[name] == nil then
			t_insert(errors, s_format("%s.%s is required", path, name))
		end
	end
	local names = { }
	for name in pairs(value) do
		t_insert(names, tostring(name))
	end
	table.sort(names)
	for _, name in ipairs(names) do
		if properties[name] then
			validate(properties[name], value[name], path .. "." .. name, errors)
		elseif additional == false then
			t_insert(errors, unknownArgument(properties, path, name))
		elseif type(additional) == "table" then
			validate(additional, value[name], path .. "." .. name, errors)
		end
	end
end

-- Add every problem a value has with a schema to errors, each with its path.
function validate(schema, value, path, errors)
	if schema.anyOf then
		checkAnyOf(schema, value, path, errors)
	end
	if schema.type ~= nil and not isOfType(schema, value) then
		t_insert(errors, s_format("%s must be %s", path, t_concat(typeList(schema.type), " or ")))
		return
	end
	if schema.enum then
		checkEnum(schema, value, path, errors)
	end
	if type(value) == "number" then
		checkNumber(schema, value, path, errors)
	elseif type(value) == "string" then
		checkString(schema, value, path, errors)
	-- A table without a JSON mark can be both: a list only when the schema says something about lists
	elseif isArray(value) and (schema.items or schema.minItems or schema.maxItems) then
		checkArray(schema, value, path, errors)
	elseif isObject(value) then
		checkObject(schema, value, path, errors)
	end
end

--- Check a value against a tool's input schema.
--- @return string|nil error Every problem found, or nil when the value is valid
function M.ValidateArguments(schema, value)
	local schemaErr = M.CheckSchema(schema)
	if schemaErr then
		return schemaErr
	end
	local errors = { }
	validate(schema, value, "arguments", errors)
	if errors[1] then
		return t_concat(errors, "; ")
	end
end

------------------------------------------------------------------------------
-- Server
------------------------------------------------------------------------------

local Server = { }
Server.__index = Server

--- Create a protocol handler.
--- @param options table
---   port number: the port the server listens on (for the Host and Origin checks)
---   getToken function: returns the bearer token clients must send
---   serverInfo table: { name, title, version }
---   instructions string: usage guidance for clients
---   tokenHint string: where the user finds the token, for the 401 message
---   tools table: { list = function() -> defs, find = function(name) -> def|nil, call = function(def, args, done) }
---     done(result) with a JSON-able table, or done(nil, message) for a tool error
---   prompts table|nil: { list = function() -> defs, find = function(name) -> def|nil, get = function(def, args) -> texts }
---     def = { name, title, description, arguments = { { name, description, required } } }; texts are the user
---     messages. Arguments are checked here first. Without it, no prompts are offered.
---   log function|nil: log(entry) once per request; entry = { status, method, detail, ok, message }
function M.New(options)
	return setmetatable({ options = options }, Server)
end

local function constantTimeEquals(a, b)
	if type(a) ~= "string" or type(b) ~= "string" or #a ~= #b then
		return false
	end
	local diff = 0
	for i = 1, #a do
		diff = bit.bor(diff, bit.bxor(a:byte(i), b:byte(i)))
	end
	return diff == 0
end

-- Whether a host and port name this server's own loopback address.
function Server:IsOwnAddress(host, port)
	return (host == "127.0.0.1" or host == "localhost") and tonumber(port) == self.options.port
end

-- Only requests addressed to this server's own loopback address and port are
-- served. This blocks DNS rebinding, where a web page's domain resolves to
-- 127.0.0.1 but the browser still sends that domain as Host.
function Server:HostAllowed(hostHeader)
	return self:IsOwnAddress((hostHeader or ""):lower():match("^([^:]+):(%d+)$"))
end

-- Browsers send Origin. Only this server's own address could be legitimate;
-- anything else is a cross-site request. An origin without a port means
-- port 80 or 443, which is a different origin from this server.
function Server:OriginAllowed(origin)
	if origin == nil then
		return true
	end
	return self:IsOwnAddress(origin:lower():match("^https?://([^/:]+):(%d+)/?$"))
end

function Server:Authorized(authorization)
	local token = self.options.getToken()
	if not token or token == "" then
		return false
	end
	local given = authorization and authorization:match("^Bearer +(%S+) *$")
	return constantTimeEquals(given, token)
end

local function jsonResponse(status, payload, extraHeaders)
	local headers = { ["Content-Type"] = "application/json" }
	for name, value in pairs(extraHeaders or { }) do
		headers[name] = value
	end
	return { status = status, headers = headers, body = M.Encode(payload) }
end

local function rpcError(id, code, message, data)
	local err = { code = code, message = message, data = data }
	return { jsonrpc = "2.0", id = id == nil and dkjson.null or id, error = err }
end

-- JSON-RPC error codes
local PARSE_ERROR = -32700
local INVALID_REQUEST = -32600
local METHOD_NOT_FOUND = -32601
local INVALID_PARAMS = -32602
local INTERNAL_ERROR = -32603
local HEADER_MISMATCH = -32020
local UNSUPPORTED_VERSION = -32022

local META_VERSION = "io.modelcontextprotocol/protocolVersion"
local META_CAPABILITIES = "io.modelcontextprotocol/clientCapabilities"
local META_SERVER_INFO = "io.modelcontextprotocol/serverInfo"

-- How long (ms) a 2026-07-28 client may reuse list results.
local LIST_TTL_MS = 5 * 60 * 1000

-- Why a request is refused before its body is read: { status, message, headers }, or nil. Host and Origin come first, so a
-- web page learns nothing else; then the token, before anything of the body.
local function refusedRequest(server, request)
	local headers = request.headers
	if not server:HostAllowed(headers["host"]) then
		return { status = 403, message = "Host must be 127.0.0.1 or localhost with this server's port" }
	elseif not server:OriginAllowed(headers["origin"]) then
		return { status = 403, message = "Origin not allowed" }
	elseif request.path:match("^[^?]*") ~= M.ENDPOINT then
		return { status = 404, message = "not found; the MCP endpoint is " .. M.ENDPOINT }
	elseif request.method ~= "POST" then
		-- No server-initiated stream (GET) and no sessions to end (DELETE).
		return { status = 405, message = "only POST is supported", headers = { Allow = "POST" } }
	elseif not server:Authorized(headers["authorization"]) then
		return { status = 401, headers = { ["WWW-Authenticate"] = 'Bearer realm="' .. server.options.serverInfo.title .. '"' },
			message = "missing or wrong bearer token; " .. server.options.tokenHint .. ", and send it as 'Authorization: Bearer <token>'" }
	elseif not (headers["content-type"] or ""):lower():match("^application/json") then
		return { status = 415, message = "Content-Type must be application/json" }
	end
end

-- The JSON-RPC message in a request's body, or nil and why it is not one: { code, message }.
local function readMessage(body)
	local message, decodeErr = M.Decode(body)
	if message == nil then
		return nil, { code = PARSE_ERROR, message = "invalid JSON: " .. tostring(decodeErr) }
	elseif isArray(message) and message[1] ~= nil then
		return nil, { code = INVALID_REQUEST, message = "JSON-RPC batches are not supported; send one message per request" }
	elseif not isObject(message) or message.jsonrpc ~= "2.0" then
		return nil, { code = INVALID_REQUEST, message = "expected a JSON-RPC 2.0 message" }
	end
	return message
end

-- What is wrong with the envelope of a message that asks for an answer: { code, message }, or nil.
local function envelopeError(message)
	if type(message.id) ~= "string" and type(message.id) ~= "number" then
		return { code = INVALID_REQUEST, message = "id must be a string or a number" }
	elseif message.params ~= nil and not isObject(message.params) then
		return { code = INVALID_PARAMS, message = "params must be an object" }
	end
end

--- Handle one HTTP request. Calls respond(response) exactly once, possibly on
--- a later frame (tool calls may finish later). response = { status, headers, body }
function Server:HandleHttp(request, respond)
	local logEntry = { }
	local answered = false
	local function reply(response)
		if answered then
			return
		end
		answered = true
		logEntry.status = response.status
		if logEntry.ok == nil then
			logEntry.ok = response.status < 400
		end
		if self.options.log then
			self.options.log(logEntry)
		end
		respond(response)
	end
	local function fail(status, code, message, extraHeaders)
		logEntry.ok = false
		logEntry.message = message
		return reply(jsonResponse(status, rpcError(nil, code, message), extraHeaders))
	end

	local headers = request.headers
	local refused = refusedRequest(self, request)
	if refused then
		if refused.status == 405 and request.method == "GET" then
			-- Clients ask for the optional event stream after connecting; 405 is the expected answer.
			logEntry.method = "GET"
			logEntry.ok = true
			logEntry.message = "no event stream; this server answers POST only"
			return reply(jsonResponse(405, rpcError(nil, INVALID_REQUEST, refused.message), refused.headers))
		end
		return fail(refused.status, INVALID_REQUEST, refused.message, refused.headers)
	end
	local message, unreadable = readMessage(request.body)
	if not message then
		return fail(400, unreadable.code, unreadable.message)
	end
	local headerVersion = headers["mcp-protocol-version"]
	if message.method == nil then
		-- A response to a server request. This server sends none, and 2026-07-28 forbids them.
		if headerVersion == M.MODERN_VERSION then
			return fail(400, INVALID_REQUEST, "clients must not send JSON-RPC responses in " .. M.MODERN_VERSION)
		end
		return reply({ status = 202, headers = { }, body = "" })
	end
	if type(message.method) ~= "string" then
		return fail(400, INVALID_REQUEST, "method must be a string")
	end
	logEntry.method = message.method
	if message.id == nil then
		-- Notifications (notifications/initialized, notifications/cancelled, ...) need no answer.
		return reply({ status = 202, headers = { }, body = "" })
	end
	local wrong = envelopeError(message)
	if wrong then
		return fail(400, wrong.code, wrong.message)
	end
	local id, params = message.id, message.params or M.Object()

	if message.method == "tools/call" or message.method == "prompts/get" then
		logEntry.detail = params.name
	end
	local meta = isObject(params._meta) and params._meta or nil
	local modern = (meta and meta[META_VERSION] ~= nil) or headerVersion == M.MODERN_VERSION

	-- finish(result) answers; finish(nil, rpcErr) answers with a JSON-RPC error;
	-- finish(result, nil, toolFailure) answers with a tool's own failure, which is a result but logged as a failure.
	local function finish(result, err, toolFailure)
		if toolFailure then
			logEntry.ok = false
			logEntry.message = toolFailure
		end
		if err then
			logEntry.ok = false
			logEntry.message = err.message
			return reply(jsonResponse(err.status or 200, rpcError(id, err.code, err.message, err.data)))
		end
		if modern then
			result.resultType = "complete"
			result._meta = M.Object({ [META_SERVER_INFO] = self:ServerInfo() })
		end
		return reply(jsonResponse(200, { jsonrpc = "2.0", id = id, result = result }))
	end

	if modern then
		local err = self:CheckModernRequest(message.method, params, meta, headers)
		if err then
			return finish(nil, err)
		end
	elseif message.method == "initialize" then
		return self:Initialize(params, finish)
	elseif headerVersion ~= M.LEGACY_VERSION then
		-- A missing header means 2025-03-26, which this server does not serve.
		return finish(nil, { status = 400, code = INVALID_REQUEST,
			message = s_format("unsupported MCP-Protocol-Version %s; this server serves %s (after initialize) and %s",
				tostring(headerVersion or "(missing, meaning 2025-03-26)"), M.LEGACY_VERSION, M.MODERN_VERSION) })
	end
	local ok, err = pcall(self.Dispatch, self, modern, message.method, params, finish)
	if not ok then
		finish(nil, { status = 500, code = INTERNAL_ERROR, message = "internal error: " .. tostring(err) })
	end
end

-- Header values that a header cannot carry are sent as "=?base64?...?=".
local function decodeHeaderValue(value)
	local encoded = type(value) == "string" and value:match("^=%?base64%?(.*)%?=$")
	if encoded then
		return base64.decode(encoded)
	end
	return value
end

-- The request metadata 2026-07-28 requires: _meta fields, and headers that mirror the body.
function Server:CheckModernRequest(method, params, meta, headers)
	local version = meta and meta[META_VERSION]
	if type(version) ~= "string" then
		return { status = 400, code = INVALID_PARAMS, message = "requests for protocol version " .. M.MODERN_VERSION .. " must carry the string params._meta[\"" .. META_VERSION .. "\"]" }
	end
	if version ~= M.MODERN_VERSION then
		-- Only 2026-07-28 can be requested this way; 2025-11-25 is reached through initialize.
		return { status = 400, code = UNSUPPORTED_VERSION, message = "unsupported protocol version " .. version,
			data = { supported = M.Array({ M.MODERN_VERSION }), requested = version } }
	end
	if not isObject(meta[META_CAPABILITIES]) then
		return { status = 400, code = INVALID_PARAMS, message = "params._meta[\"" .. META_CAPABILITIES .. "\"] must be an object" }
	end
	-- Requests for one named thing mirror its name in Mcp-Name.
	local named = method == "tools/call" or (method == "prompts/get" and self.options.prompts ~= nil)
	if named and type(params.name) ~= "string" then
		return { status = 400, code = INVALID_PARAMS, message = "params.name must be the name of a " .. (method == "tools/call" and "tool" or "prompt") }
	end
	local function mismatch(header, expected)
		local value = decodeHeaderValue(headers[header:lower()])
		if value ~= expected then
			return { status = 400, code = HEADER_MISMATCH,
				message = s_format("%s header (%s) does not match the request body (%s)", header, tostring(value or "missing"), tostring(expected)) }
		end
	end
	return mismatch("MCP-Protocol-Version", version)
		or mismatch("Mcp-Method", method)
		or (named and mismatch("Mcp-Name", params.name))
		or nil
end

function Server:Capabilities()
	local capabilities = M.Object({ tools = M.Object({ listChanged = false }) })
	if self.options.prompts then
		capabilities.prompts = M.Object({ listChanged = false })
	end
	return capabilities
end

function Server:ServerInfo()
	local info = self.options.serverInfo
	return M.Object({ name = info.name, title = info.title, version = info.version })
end

-- 2025-11-25 lifecycle: the server answers with the requested version when it
-- serves it, otherwise with one it serves. It serves exactly one initialize-based
-- version, so the answer is always that one; the client decides whether to go on.
function Server:Initialize(params, finish)
	if type(params.protocolVersion) ~= "string" or not isObject(params.capabilities) then
		return finish(nil, { code = INVALID_PARAMS, message = "initialize needs params.protocolVersion (a string) and params.capabilities (an object)" })
	end
	return finish({
		protocolVersion = M.LEGACY_VERSION,
		capabilities = self:Capabilities(),
		serverInfo = self:ServerInfo(),
		instructions = self.options.instructions,
	})
end

function Server:ToolList()
	local list = { }
	for _, def in ipairs(self.options.tools.list()) do
		t_insert(list, {
			name = def.name,
			title = def.title,
			description = def.description,
			inputSchema = def.inputSchema,
			annotations = def.annotations,
		})
	end
	return M.Array(list)
end

-- 2026-07-28 list results say how long a client may reuse them. The tool list
-- only changes when Path of Building is updated, and is served only to holders
-- of this installation's token.
local function cacheable(result)
	result.ttlMs = LIST_TTL_MS
	result.cacheScope = "private"
	return result
end

local function textResult(text, isError)
	return { content = M.Array({ { type = "text", text = text } }), isError = isError == true }
end

-- A tool's result as structured content, with the same JSON as text for
-- clients that only read text.
local function structuredResult(value, modern)
	local result = textResult(M.Encode(value))
	-- 2025-11-25 types structuredContent as an object; 2026-07-28 allows any JSON value.
	if modern or isObject(value) then
		result.structuredContent = value
	end
	return result
end

function Server:Dispatch(modern, method, params, finish)
	if method == "server/discover" and modern then
		return finish(cacheable({
			supportedVersions = M.Array({ M.MODERN_VERSION }),
			capabilities = self:Capabilities(),
			instructions = self.options.instructions,
		}))
	elseif method == "ping" and not modern then
		return finish(M.Object())
	elseif method == "tools/list" then
		local result = { tools = self:ToolList() }
		return finish(modern and cacheable(result) or result)
	elseif method == "tools/call" then
		return self:CallTool(modern, params, finish)
	elseif method == "prompts/list" and self.options.prompts then
		local result = { prompts = self:PromptList() }
		return finish(modern and cacheable(result) or result)
	elseif method == "prompts/get" and self.options.prompts then
		return self:GetPrompt(params, finish)
	end
	return finish(nil, { status = modern and 404 or 200, code = METHOD_NOT_FOUND, message = "Method not found: " .. method })
end

function Server:PromptList()
	local list = { }
	for _, def in ipairs(self.options.prompts.list()) do
		local arguments = { }
		for _, arg in ipairs(def.arguments or { }) do
			t_insert(arguments, { name = arg.name, description = arg.description, required = arg.required == true })
		end
		t_insert(list, { name = def.name, title = def.title, description = def.description, arguments = M.Array(arguments) })
	end
	return M.Array(list)
end

-- Prompt arguments are strings by name (the specification's map of strings). Unknown names are refused, and a
-- required one must be given and not blank. Returns the arguments given, blank optional ones left out, or nil and why.
local function checkPromptArguments(def, args)
	local known, names = { }, { }
	for _, arg in ipairs(def.arguments or { }) do
		known[arg.name] = true
		t_insert(names, arg.name)
	end
	local keys = { }
	for name in pairs(args) do
		t_insert(keys, tostring(name))
	end
	table.sort(keys)
	local given, errors = { }, { }
	for _, name in ipairs(keys) do
		local value = args[name]
		if not known[name] then
			t_insert(errors, s_format("%s is not an argument of %s (its arguments: %s)", name, def.name, names[1] and t_concat(names, ", ") or "none"))
		elseif type(value) ~= "string" then
			t_insert(errors, s_format("%s must be a string", name))
		elseif value:match("%S") then
			given[name] = value
		end
	end
	for _, arg in ipairs(def.arguments or { }) do
		local value = args[arg.name]
		if arg.required and (value == nil or (type(value) == "string" and not given[arg.name])) then
			t_insert(errors, s_format("%s is required", arg.name))
		end
	end
	if errors[1] then
		return nil, t_concat(errors, "; ")
	end
	return given
end

-- A request's arguments: an empty object when left out; nil and the error when they are not an object.
local function requestArguments(params)
	local args = params.arguments
	if args == nil then
		return M.Object()
	elseif not isObject(args) then
		return nil, { code = INVALID_PARAMS, message = "arguments must be an object" }
	end
	return args
end

function Server:GetPrompt(params, finish)
	local prompts = self.options.prompts
	local def = type(params.name) == "string" and prompts.find(params.name)
	if not def then
		local names = { }
		for _, other in ipairs(prompts.list()) do
			t_insert(names, other.name)
		end
		return finish(nil, { code = INVALID_PARAMS, message = s_format("Unknown prompt: %s (the prompts: %s)", tostring(params.name), t_concat(names, ", ")) })
	end
	local args, err = requestArguments(params)
	if not args then
		return finish(nil, err)
	end
	local given, invalid = checkPromptArguments(def, args)
	if not given then
		return finish(nil, { code = INVALID_PARAMS, message = "Invalid arguments: " .. invalid })
	end
	local messages = { }
	for _, text in ipairs(prompts.get(def, given)) do
		t_insert(messages, { role = "user", content = { type = "text", text = text } })
	end
	return finish({ description = def.description, messages = M.Array(messages) })
end

function Server:CallTool(modern, params, finish)
	local def = type(params.name) == "string" and self.options.tools.find(params.name)
	if not def then
		return finish(nil, { code = INVALID_PARAMS, message = "Unknown tool: " .. tostring(params.name) })
	end
	local args, argsError = requestArguments(params)
	if not args then
		return finish(nil, argsError)
	end
	local function done(result, errMessage)
		if errMessage ~= nil then
			return finish(textResult(tostring(errMessage), true), nil, tostring(errMessage))
		end
		return finish(structuredResult(result, modern))
	end
	local invalid = M.ValidateArguments(def.inputSchema, args)
	if invalid then
		return done(nil, "Invalid arguments: " .. invalid)
	end
	local ok, err = pcall(self.options.tools.call, def, args, done)
	if not ok then
		done(nil, s_format("%s hit an internal error running %s: %s", self.options.serverInfo.title, def.name, tostring(err)))
	end
end

return M
