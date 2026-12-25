-- Path of Building
--
-- Module: MCP Server
-- A local Model Context Protocol server, so MCP clients on this computer can
-- read and change the build open in Path of Building. Off by default; turned
-- on from Options.
--
-- It listens on 127.0.0.1 only, speaks Streamable HTTP (Modules/McpHttp,
-- Modules/McpProtocol) and requires a bearer token stored in the settings
-- file (main:SettingsPath: Settings-MCP.xml in an installed copy).
-- Sockets are non-blocking and polled once per frame from main:OnFrame, so
-- every request is handled on the main thread between frames, on the same
-- objects the UI uses.
--
local t_insert = table.insert
local t_remove = table.remove
local t_concat = table.concat
local m_max = math.max
local m_min = math.min
local s_format = string.format

local McpHttp = LoadModule("Modules/McpHttp")
local McpProtocol = LoadModule("Modules/McpProtocol")

local M = { }

M.DEFAULT_PORT = 49291

local Server = { }
Server.__index = Server

--- Create a server. Nothing listens until Apply() runs with enabled set.
--- @param deps table Overrides for tests: socket (a LuaSocket-like library), clock (ms), cursor (x, y),
---   coroutines (the set of PoB's coroutines, as coroutine._list returns), tools (a McpTools registry)
function M.New(deps)
	return setmetatable({
		deps = deps or { },
		enabled = false,
		port = M.DEFAULT_PORT,
		token = nil,
	}, Server)
end

function Server:SetPort(port)
	self.port = m_min(m_max(math.floor(tonumber(port) or M.DEFAULT_PORT), 1024), 65535)
	return self.port
end

-- 32 random bytes from the operating system. Lua has no secure random source,
-- so this uses /dev/urandom where it exists and RtlGenRandom on Windows.
local function randomBytes(count)
	local file = io.open("/dev/urandom", "rb")
	if file then
		local bytes = file:read(count)
		file:close()
		if bytes and #bytes == count then
			return bytes
		end
	end
	local ok, bytes = pcall(function()
		local ffi = require("ffi")
		pcall(ffi.cdef, "int __stdcall SystemFunction036(void* buffer, unsigned long length);")
		local buffer = ffi.new("uint8_t[?]", count)
		if ffi.load("advapi32").SystemFunction036(buffer, count) == 0 then
			return nil
		end
		return ffi.string(buffer, count)
	end)
	if ok and bytes then
		return bytes
	end
end

-- Last resort when the operating system gives no random bytes: hash values
-- that differ between runs and machines.
local function fallbackBytes()
	local sha = require("sha2")
	local entropy = { tostring(os.time()), tostring(os.clock()), tostring({ }), tostring(collectgarbage("count")) }
	math.randomseed(os.time() + math.floor(os.clock() * 1000000) % 1000000)
	for _ = 1, 32 do
		entropy[#entropy + 1] = tostring(math.random())
	end
	return sha.hex_to_bin(sha.sha256(t_concat(entropy, "|")))
end

--- Replace the token; clients with the old one are refused from now on.
function Server:NewToken()
	local bytes = randomBytes(32) or fallbackBytes()
	self.token = bytes:gsub(".", function(c)
		return s_format("%02x", c:byte())
	end)
	return self.token
end

function Server:EnsureToken()
	if not self.token or not self.token:match("^%x+$") or #self.token < 32 then
		self:NewToken()
	end
	return self.token
end

function Server:LoadSettings(node)
	self.enabled = node.attrib.enabled == "true"
	self.port = M.DEFAULT_PORT
	if tonumber(node.attrib.port) then
		self:SetPort(node.attrib.port)
	end
	self.token = node.attrib.token
end

function Server:SaveSettings()
	return { elem = "McpServer", attrib = {
		enabled = tostring(self.enabled),
		port = tostring(self.port),
		token = self.token,
	} }
end

function Server:IsRunning()
	return self.listener ~= nil
end

------------------------------------------------------------------------------
-- Listening
------------------------------------------------------------------------------

M.MAX_CONNECTIONS = 8
-- How many more connections the operating system holds until there is room for
-- them; it refuses any beyond that.
M.LISTEN_BACKLOG = 64
local RECEIVE_BYTES = 64 * 1024
-- Most bytes read from one connection in one frame, so a fast sender cannot stall the frame.
local MAX_READ_PER_FRAME = 4 * 1024 * 1024
-- No request may be larger than this; a connection that sends more is answered 413 and closed.
local MAX_BUFFER_BYTES = McpHttp.MAX_HEADER_BYTES + McpHttp.MAX_BODY_BYTES + 64 * 1024
-- A partial request counts as work in progress only while bytes keep arriving.
local STALLED_REQUEST_MS = 1000
-- A connection with no traffic and no request in flight is closed after this long.
local IDLE_CONNECTION_MS = 120 * 1000
-- While another connection waits for room, this long is enough. Not less: the
-- request of a new connection may still be on its way, and a client that just
-- got an answer may be about to send its next request.
local ROOM_IDLE_MS = 1000
-- The window counts as in use this long after an input event.
local USER_IDLE_MS = 2000
-- Cursor movement only counts as use this soon after a key or click: the
-- cursor also crosses the window's area while another window covers it (a
-- game, for example), which must not keep frames at full rate.
local CURSOR_ENGAGED_MS = 20000
-- While nobody uses the window, Poll waits this long (seconds) for traffic
-- instead of drawing another frame at once. It is also how late the first key
-- or click after a pause can be handled, so it stays just under SimpleGraphic's
-- own 100 ms sleep for unfocused windows, leaving room for the frame itself.
local IDLE_WAIT_S = 0.09
local LOG_SIZE = 50

function Server:Now()
	return (self.deps.clock or GetTime)()
end

function Server:Url()
	return s_format("http://127.0.0.1:%d%s", self.port, McpProtocol.ENDPOINT)
end

function Server:StatusText()
	if self.listener then
		local loadErrors = self:Tools().loadErrors
		if loadErrors[1] then
			return "^3Listening on " .. self:Url() .. "; " .. t_concat(loadErrors, "; ")
		end
		return "^2Listening on " .. self:Url()
	elseif self.error then
		return "^1Error: " .. self.error
	end
	return "^8Off"
end

-- The tool framework (Modules/McpTools) with the tool files loaded, on first use.
function Server:Tools()
	self.tools = self.tools or self.deps.tools or LoadModule("Modules/McpTools").Default()
	return self.tools
end

function Server:AddLog(entry)
	self.requestCount = (self.requestCount or 0) + 1
	self.log = self.log or { }
	local label = entry.method or "HTTP request"
	if entry.detail then
		label = label .. " " .. tostring(entry.detail)
	end
	t_insert(self.log, 1, { time = os.time(), label = label, ok = entry.ok, status = entry.status, message = entry.message })
	while #self.log > LOG_SIZE do
		t_remove(self.log)
	end
end

function Server:NewProtocol()
	return McpProtocol.New({
		port = self.port,
		getToken = function() return self.token end,
		serverInfo = { name = "path-of-building-poe2", title = "Path of Building (PoE2)", version = tostring(launch and launch.versionNumber or "dev") },
		instructions = self:Tools().instructions,
		tokenHint = "copy it from Path of Building (PoE2): Options, Local MCP server, Configure",
		tools = self:Tools().tools,
		prompts = self:Tools().prompts,
		log = function(entry)
			self:AddLog(entry)
		end,
	})
end

function Server:Start()
	self:Stop()
	self.error = nil
	local socket = self.deps.socket or prerequire("socket")
	if not socket then
		self.error = "LuaSocket is not available"
		return false
	end
	self.socket = socket
	self:EnsureToken()
	local listener = socket.tcp()
	local ok, err = listener:bind("127.0.0.1", self.port)
	if ok then
		ok, err = listener:listen(M.LISTEN_BACKLOG)
	end
	if not ok then
		listener:close()
		self.error = s_format("cannot listen on 127.0.0.1:%d (%s)", self.port, tostring(err))
		ConPrintf("MCP server: %s", self.error)
		return false
	end
	listener:settimeout(0)
	self.listener = listener
	self.protocol = self:NewProtocol()
	self.connections = { }
	self.lastInput = self:Now()
	self.lastInputEvent = self.lastInput
	-- SimpleGraphic skips OnFrame for a window that is unfocused, not under the
	-- cursor and has no yielded coroutine, so requests would wait until someone
	-- touched the window. A coroutine kept yielded while the server runs keeps
	-- frames coming; Poll slows them down while nobody uses the window.
	self.keepAlive = coroutine.create(function()
		while self.listener do
			coroutine.yield()
		end
	end)
	coroutine.resume(self.keepAlive)
	ConPrintf("MCP server: listening on %s", self:Url())
	return true
end

-- Close a connection; a request still being answered on it is abandoned and its reply dropped.
local function closeConnection(connection)
	connection.closed = true
	pcall(connection.sock.close, connection.sock)
end

function Server:Stop()
	if self.tools then
		self.tools:FailPending("The MCP server stopped before the tool finished.")
	end
	for _, connection in ipairs(self.connections or { }) do
		closeConnection(connection)
	end
	self.connections = { }
	if self.listener then
		self.listener:close()
		self.listener = nil
		ConPrintf("MCP server: stopped")
	end
	if self.keepAlive and coroutine.status(self.keepAlive) == "suspended" then
		-- It returns now that the listener is gone.
		coroutine.resume(self.keepAlive)
	end
	self.keepAlive = nil
end

--- Apply what the settings dialog chose; restarts only when that changes whether it runs or its port.
function Server:Configure(enabled, port)
	local oldEnabled, oldPort = self.enabled, self.port
	self.enabled = enabled
	self:SetPort(port)
	if self.enabled ~= oldEnabled or self.port ~= oldPort or self:IsRunning() ~= self.enabled then
		return self:Apply()
	end
	return true
end

--- Start or stop listening to match the enabled flag and port.
function Server:Apply()
	if self.enabled then
		return self:Start()
	end
	self:Stop()
	self.error = nil
	return true
end

-- Whether someone used the window recently: an input event, or the cursor
-- moving inside the window soon after one.
function Server:UserActive(inputEvents, now)
	if inputEvents and inputEvents[1] then
		self.lastInput = now
		self.lastInputEvent = now
	end
	local x, y = (self.deps.cursor or GetCursorPos)()
	if x ~= self.lastCursorX or y ~= self.lastCursorY then
		local inside = x and y and main and main.screenW and x >= 0 and y >= 0 and x < main.screenW and y < main.screenH
		if inside and now - self.lastInputEvent < CURSOR_ENGAGED_MS then
			self.lastInput = now
		end
		self.lastCursorX, self.lastCursorY = x, y
	end
	return now - self.lastInput < USER_IDLE_MS
end

-- Whether there is work that wants full frame rate: a request in flight or
-- still arriving, a reply to send, a tool waiting for PoB, or one of PoB's own
-- coroutines (item database load, node power, trade generator).
function Server:Busy(now)
	if self:Tools():HasPending() then
		return true
	end
	for _, connection in ipairs(self.connections) do
		if connection.busy or connection.out ~= "" or (connection.buffer ~= "" and now - connection.lastActive < STALLED_REQUEST_MS) then
			return true
		end
	end
	for co in pairs((self.deps.coroutines or coroutine._list)()) do
		if co ~= self.keepAlive and coroutine.status(co) == "suspended" then
			return true
		end
	end
	return false
end

local TEXT_PLAIN = { ["Content-Type"] = "text/plain" }

local function flush(connection)
	if connection.out == "" then
		return true
	end
	local sent, err, partial = connection.sock:send(connection.out)
	if sent then
		connection.out = ""
		return true
	elseif err == "timeout" then
		connection.out = connection.out:sub((partial or 0) + 1)
		return true
	end
	return false
end

-- Queue a reply on a connection; without keepAlive, the connection closes once it is sent.
local function queueReply(connection, response, keepAlive, httpVersion)
	connection.out = connection.out .. McpHttp.FormatResponse(response.status, response.headers, response.body, keepAlive, httpVersion)
	if not keepAlive then
		connection.closeAfterFlush = true
	end
end

function Server:HandleRequest(connection, request)
	connection.busy = true
	local keepAlive = McpHttp.KeepAlive(request)
	local answered = false
	local function respond(response)
		if answered then
			return
		end
		answered = true
		connection.busy = false
		connection.lastActive = self:Now()
		if not connection.closed then
			-- While others wait, the reply says close: the client knows it before it could use the connection again.
			queueReply(connection, response, keepAlive and not self.crowded, request.version)
		end
	end
	-- The protocol catches tool errors itself; this keeps anything else out of PoB's frame.
	local ok, err = pcall(self.protocol.HandleHttp, self.protocol, request, respond)
	if not ok then
		ConPrintf("MCP server: %s", tostring(err))
		keepAlive = false
		respond({ status = 500, headers = TEXT_PLAIN, body = "internal error" })
	end
end

-- Read what has arrived on a connection, up to MAX_READ_PER_FRAME; sets
-- peerClosed once the client has closed its side.
local function receive(connection, now)
	local read = 0
	while read < MAX_READ_PER_FRAME and #connection.buffer <= MAX_BUFFER_BYTES do
		local data, err, partial = connection.sock:receive(RECEIVE_BYTES)
		data = data or partial
		if data and data ~= "" then
			connection.buffer = connection.buffer .. data
			connection.unparsed = true
			connection.lastActive = now
			read = read + #data
		end
		if err == "closed" then
			connection.peerClosed = true
			return
		end
		if err or not data or data == "" then
			return
		end
	end
end

function Server:ServeConnection(connection, now)
	local unsent = #connection.out
	local keep = flush(connection)
	-- A client that takes a reply bit by bit is not idle.
	if #connection.out < unsent then
		connection.lastActive = now
	end
	-- One whose reply said close is closed once the reply is sent, or when the client takes nothing of it for too long.
	if keep and connection.closeAfterFlush and (connection.out == "" or now - connection.lastActive > IDLE_CONNECTION_MS) then
		return false
	end
	-- Requests on one connection are answered in order: nothing more is read
	-- while one is being answered.
	if not keep or connection.busy or connection.closeAfterFlush then
		return keep
	end
	receive(connection, now)
	-- Parse only when new bytes arrived, and not before a body whose length is known is complete.
	if connection.unparsed and connection.buffer ~= "" and #connection.buffer >= (connection.waitFor or 0) then
		connection.unparsed = false
		local request, restOrStatus, message, version, needed = McpHttp.ParseRequest(connection.buffer)
		connection.waitFor = needed
		if not request and not restOrStatus and #connection.buffer > MAX_BUFFER_BYTES then
			restOrStatus, message = 413, "request too large"
		end
		if request then
			connection.buffer = restOrStatus
			connection.unparsed = restOrStatus ~= ""
			self:HandleRequest(connection, request)
		elseif restOrStatus then
			-- Malformed: answer in the request's HTTP version when it was readable, and close.
			connection.buffer = ""
			queueReply(connection, { status = restOrStatus, headers = TEXT_PLAIN, body = message }, false, version or "1.0")
			self:AddLog({ status = restOrStatus, ok = false, message = message })
		end
		keep = flush(connection)
		if keep and connection.closeAfterFlush and connection.out == "" then
			return false
		end
	end
	if connection.peerClosed and not connection.busy and connection.out == "" then
		return false
	end
	if not connection.busy and now - connection.lastActive > IDLE_CONNECTION_MS then
		return false
	end
	return keep
end

-- Called when MAX_CONNECTIONS are open. Sets crowded to whether another one
-- waits, and if so closes the one idle for the longest to make room for it.
-- Returns whether it did. Idle means: no request being answered or partly
-- received, no reply left to send, nothing there to read (the next request may
-- have just arrived), and no traffic for ROOM_IDLE_MS.
function Server:MakeRoom(now)
	local watch = { self.listener }
	for _, connection in ipairs(self.connections) do
		t_insert(watch, connection.sock)
	end
	local ready = self.socket.select(watch, nil, 0)
	self.crowded = ready[self.listener] ~= nil
	local longest
	for i, connection in ipairs(self.connections) do
		local idle = not connection.busy and connection.out == "" and connection.buffer == "" and not ready[connection.sock]
			and now - connection.lastActive >= ROOM_IDLE_MS
		if idle and (not longest or connection.lastActive < self.connections[longest].lastActive) then
			longest = i
		end
	end
	if not self.crowded or not longest then
		return false
	end
	closeConnection(t_remove(self.connections, longest))
	return true
end

-- Accept new connections while there is room. The others stay in the listen
-- backlog, where their clients are connected and can send their request: they
-- only wait longer for the answer. None is accepted just to be closed.
function Server:AcceptConnections(now)
	self.crowded = false
	while #self.connections < M.MAX_CONNECTIONS or self:MakeRoom(now) do
		local sock = self.listener:accept()
		if not sock then
			return
		end
		sock:settimeout(0)
		t_insert(self.connections, { sock = sock, buffer = "", out = "", lastActive = now })
	end
end

--- Called once per frame from main:OnFrame, before the frame's input is handled.
function Server:Poll(inputEvents)
	if not self.listener then
		return
	end
	local socket = self.socket
	-- Deferred tool calls that took too long are answered now.
	self:Tools():OnFrame()
	local now = self:Now()
	-- With nobody using the window and nothing to do, wait for traffic here
	-- instead of drawing another idle frame at once; select returns as soon as
	-- a connection or request arrives.
	if not self:UserActive(inputEvents, now) and not self:Busy(now) then
		local watch = { self.listener }
		for _, connection in ipairs(self.connections) do
			t_insert(watch, connection.sock)
		end
		socket.select(watch, nil, IDLE_WAIT_S)
		now = self:Now()
	end
	self:AcceptConnections(now)
	for i = #self.connections, 1, -1 do
		local connection = self.connections[i]
		if not self:ServeConnection(connection, now) then
			closeConnection(connection)
			t_remove(self.connections, i)
		end
	end
end

--- The client configuration, in the "mcpServers" format most MCP clients read.
function Server:ClientConfig()
	return t_concat({
		'{',
		'  "mcpServers": {',
		'    "path-of-building-poe2": {',
		'      "type": "http",',
		'      "url": "' .. self:Url() .. '",',
		'      "headers": { "Authorization": "Bearer ' .. self:EnsureToken() .. '" }',
		'    }',
		'  }',
		'}',
	}, "\n")
end

return M
