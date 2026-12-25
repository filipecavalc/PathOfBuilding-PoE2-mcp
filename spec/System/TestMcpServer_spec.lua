local McpServer = LoadModule("Modules/McpServer")

-- A LuaSocket stand-in: a listener whose incoming connections the test queues,
-- and connections that receive what the test feeds them. Its listen backlog is
-- Windows': exactly that many connections wait to be accepted, the rest are refused.
local function fakeSocket()
	local lib = { pending = { }, selects = { }, bound = nil, bindError = nil }
	local CLOSED = { }
	lib.CLOSED = CLOSED

	function lib.newConnection()
		local conn = { inbox = { }, sent = "", closed = false }
		function conn:settimeout(seconds)
			self.timeout = seconds
		end
		function conn:receive(count)
			local chunk = table.remove(self.inbox, 1)
			if chunk == nil then
				return nil, "timeout", ""
			elseif chunk == CLOSED then
				return nil, "closed", ""
			end
			if #chunk > count then
				table.insert(self.inbox, 1, chunk:sub(count + 1))
				return chunk:sub(1, count)
			end
			return nil, "timeout", chunk
		end
		function conn:send(data)
			self.sent = self.sent .. data
			return #data
		end
		function conn:close()
			self.closed = true
		end
		function conn:feed(data)
			table.insert(self.inbox, data)
		end
		return conn
	end

	function lib.tcp()
		local listener = { }
		function listener:bind(host, port)
			if lib.bindError then
				return nil, lib.bindError
			end
			lib.bound = { host = host, port = port }
			return 1
		end
		function listener:listen(backlog)
			lib.backlog = backlog
			return 1
		end
		function listener:settimeout() end
		function listener:accept()
			local conn = table.remove(lib.pending, 1)
			if conn then
				conn.accepted = true
			end
			return conn
		end
		function listener:close()
			lib.listenerClosed = true
		end
		lib.listener = listener
		return listener
	end

	-- What can be read, as a list and by socket: the listener when a connection waits, a connection when something arrived.
	function lib.select(recv, send, timeout)
		-- A wait without end must leave a trace too: table.insert would add nothing for a nil timeout.
		table.insert(lib.selects, timeout or "none")
		local ready = { }
		for _, sock in ipairs(recv) do
			if (sock == lib.listener and lib.pending or sock.inbox)[1] then
				table.insert(ready, sock)
				ready[sock] = #ready
			end
		end
		return ready, { }
	end

	--- Queue a new client connection and return it; refused when the listen backlog is full.
	function lib.connect()
		local conn = lib.newConnection()
		if #lib.pending < lib.backlog then
			table.insert(lib.pending, conn)
		else
			conn.refused = true
		end
		return conn
	end

	return lib
end

local function startServer(clockMs, tools)
	local socket = fakeSocket()
	local now = clockMs or 1000
	local server = McpServer.New({
		socket = socket,
		clock = function() return now end,
		cursor = function() return -1, -1 end,
		-- Headless, PoB's own loading coroutines never finish; they would count as work in progress.
		coroutines = function() return { } end,
		tools = tools,
	})
	server.enabled = true
	server:EnsureToken()
	assert.is_true(server:Apply())
	local function advance(ms)
		now = now + ms
	end
	return server, socket, advance
end

local function httpRequest(server, method, body, extra)
	local lines = {
		method .. " /mcp HTTP/1.1",
		"Host: 127.0.0.1:" .. server.port,
		"Authorization: Bearer " .. server.token,
		"Content-Type: application/json",
	}
	for _, line in ipairs(extra or { }) do
		table.insert(lines, line)
	end
	table.insert(lines, "Content-Length: " .. #(body or ""))
	return table.concat(lines, "\r\n") .. "\r\n\r\n" .. (body or "")
end

local INITIALIZE = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{}}}'

describe("MCP server", function()
	describe("listening", function()
		it("listens on 127.0.0.1 at its port when enabled, and stops when disabled", function()
			local server, socket = startServer()
			assert.is_true(server:IsRunning())
			assert.are.same({ host = "127.0.0.1", port = 49291 }, socket.bound)
			server.enabled = false
			server:Apply()
			assert.is_false(server:IsRunning())
			assert.is_true(socket.listenerClosed)
		end)

		it("reports a port it cannot listen on", function()
			local socket = fakeSocket()
			socket.bindError = "address already in use"
			local server = McpServer.New({ socket = socket, clock = function() return 0 end })
			server.enabled = true
			assert.is_false(server:Apply())
			assert.is_false(server:IsRunning())
			assert.is_truthy(server:StatusText():find("49291", 1, true))
			assert.is_truthy(server:StatusText():find("address already in use", 1, true))
		end)
	end)

	describe("connections", function()
		it("answers a request, even one that arrives over several frames", function()
			local server, socket = startServer()
			local conn = socket.connect()
			local request = httpRequest(server, "POST", INITIALIZE)
			conn:feed(request:sub(1, 30))
			server:Poll({ })
			assert.are.equals("", conn.sent)
			conn:feed(request:sub(31))
			server:Poll({ })
			assert.is_truthy(conn.sent:find("^HTTP/1.1 200 OK"))
			assert.is_truthy(conn.sent:find('"protocolVersion":"2025-11-25"', 1, true))
			assert.is_false(conn.closed)
		end)

		it("answers requests on one connection in order and closes it when asked", function()
			local server, socket = startServer()
			local conn = socket.connect()
			conn:feed(httpRequest(server, "GET") .. httpRequest(server, "POST", INITIALIZE, { "Connection: close" }))
			server:Poll({ })
			server:Poll({ })
			local first = conn.sent:find("HTTP/1.1 405", 1, true)
			local second = conn.sent:find("HTTP/1.1 200", 1, true)
			assert.is_truthy(first and second and first < second)
			assert.is_true(conn.closed)
		end)

		-- Connections that each made a request 100 ms after the one before, answered and kept open.
		local function idleConnections(server, socket, advance)
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS do
				conns[i] = socket.connect()
				conns[i]:feed(httpRequest(server, "POST", INITIALIZE))
				advance(100)
				server:Poll({ })
				assert.is_truthy(conns[i].sent:find("^HTTP/1.1 200 OK"))
			end
			return conns
		end

		local function closedOnes(conns)
			local list = { }
			for i, conn in ipairs(conns) do
				if conn.closed then
					table.insert(list, i)
				end
			end
			return list
		end

		it("keeps connections beyond its limit waiting, and answers every one of a burst", function()
			local server, socket = startServer()
			local conns = { }
			for i = 1, 3 * McpServer.MAX_CONNECTIONS + 1 do
				conns[i] = socket.connect()
				conns[i]:feed(httpRequest(server, "POST", INITIALIZE))
			end
			server:Poll({ })
			assert.is_true(conns[McpServer.MAX_CONNECTIONS].accepted)
			assert.is_nil(conns[McpServer.MAX_CONNECTIONS + 1].accepted)
			assert.is_false(conns[McpServer.MAX_CONNECTIONS + 1].closed)
			for _ = 1, 3 do
				server:Poll({ })
			end
			for i, conn in ipairs(conns) do
				assert.is_nil(conn.refused)
				assert.is_truthy(conn.sent:find("^HTTP/1.1 200 OK"), "connection " .. i)
			end
		end)

		it("tells clients to close their connection while others wait, and to keep it once none does", function()
			local server, socket = startServer()
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS + 1 do
				conns[i] = socket.connect()
				conns[i]:feed(httpRequest(server, "POST", INITIALIZE))
			end
			server:Poll({ })
			server:Poll({ })
			for i = 1, McpServer.MAX_CONNECTIONS do
				assert.is_truthy(conns[i].sent:find("Connection: close", 1, true), "connection " .. i)
				assert.is_true(conns[i].closed)
			end
			local last = conns[McpServer.MAX_CONNECTIONS + 1]
			assert.is_truthy(last.sent:find("Connection: keep-alive", 1, true))
			assert.is_false(last.closed)
		end)

		it("closes the connection idle for the longest to make room for one that waits, once it is idle for a second", function()
			local server, socket, advance = startServer()
			local conns = idleConnections(server, socket, advance)
			-- The first one is used again, so the second is idle for the longest
			conns[1]:feed(httpRequest(server, "POST", INITIALIZE))
			server:Poll({ })
			local newcomer = socket.connect()
			newcomer:feed(httpRequest(server, "POST", INITIALIZE))
			server:Poll({ })
			assert.are.same({ }, closedOnes(conns))
			assert.is_nil(newcomer.accepted)
			-- Four of them idle for a second or more now
			advance(700)
			server:Poll({ })
			assert.are.same({ 2 }, closedOnes(conns))
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
		end)

		it("leaves idle connections open while no other waits", function()
			local server, socket, advance = startServer()
			local conns = idleConnections(server, socket, advance)
			advance(60 * 1000)
			server:Poll({ })
			assert.are.same({ }, closedOnes(conns))
		end)

		it("never closes a connection in use to make room: being answered, partly received or sent, or with its next request there", function()
			local McpTools = LoadModule("Modules/McpTools")
			local now = 0
			local registry = McpTools.New({ clock = function() return now end })
			registry:Load("Slow", function(T)
				T.Tool({ name = "slow", description = "Never answers.", needsBuild = false, readOnly = true, run = function() return T.Defer(function() end, 60) end })
			end)
			local server, socket, advance = startServer(nil, registry)
			local conns = idleConnections(server, socket, advance)
			local request = httpRequest(server, "POST", INITIALIZE)
			conns[1]:feed(httpRequest(server, "POST", '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow"}}', { "MCP-Protocol-Version: 2025-11-25" }))
			conns[2]:feed(request:sub(1, 30))
			conns[3]:feed(request)
			conns[3].send = function() return nil, "timeout", 0 end
			server:Poll({ })
			advance(5000)
			local newcomer = socket.connect()
			newcomer:feed(request)
			for i = 4, McpServer.MAX_CONNECTIONS do
				conns[i].sent = ""
				conns[i]:feed(request)
			end
			server:Poll({ })
			for i = 1, 3 do
				assert.is_false(conns[i].closed, "connection " .. i)
			end
			for i = 4, McpServer.MAX_CONNECTIONS do
				assert.is_truthy(conns[i].sent:find("^HTTP/1.1 200 OK"), "connection " .. i)
			end
			server:Poll({ })
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
		end)

		-- A server with one tool, "slow", that does what run(T) does.
		local function startSlowServer(run)
			local McpTools = LoadModule("Modules/McpTools")
			local registry = McpTools.New({ clock = function() return 0 end })
			registry:Load("Slow", function(T)
				T.Tool({ name = "slow", description = "Takes its time.", needsBuild = false, readOnly = true, run = function() return run(T) end })
			end)
			return startServer(nil, registry)
		end

		local function slowCall(server)
			return httpRequest(server, "POST", '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow"}}', { "MCP-Protocol-Version: 2025-11-25" })
		end

		it("never stands still for a client: it looks for one waiting without waiting itself, and no connection blocks", function()
			local server, socket, advance = startServer()
			local conns = idleConnections(server, socket, advance)
			socket.connect():feed(httpRequest(server, "POST", INITIALIZE))
			local before = #socket.selects
			server:Poll({ { type = "KeyDown", key = "a" } })
			assert.is_true(#socket.selects > before)
			assert.are.equals(0, socket.selects[#socket.selects])
			for i, conn in ipairs(conns) do
				assert.are.equals(0, conn.timeout, "connection " .. i)
			end
		end)

		it("gives a new connection a second for its first request before it closes it to make room", function()
			local server, socket, advance = startServer()
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS do
				conns[i] = socket.connect()
			end
			server:Poll({ })
			local newcomer = socket.connect()
			newcomer:feed(httpRequest(server, "POST", INITIALIZE))
			advance(900)
			server:Poll({ })
			assert.are.same({ }, closedOnes(conns))
			advance(200)
			server:Poll({ })
			assert.are.equals(1, #closedOnes(conns))
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
		end)

		it("counts that second from the answer, not from the request", function()
			local server, socket, advance
			server, socket, advance = startSlowServer(function()
				-- The answer comes five seconds after the request was read
				advance(5000)
				return { }
			end)
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS do
				conns[i] = socket.connect()
			end
			-- The others have sent half a request, so they are never idle
			conns[1]:feed(slowCall(server))
			for i = 2, McpServer.MAX_CONNECTIONS do
				conns[i]:feed(slowCall(server):sub(1, 30))
			end
			server:Poll({ })
			local newcomer = socket.connect()
			newcomer:feed(httpRequest(server, "POST", INITIALIZE))
			server:Poll({ })
			advance(900)
			server:Poll({ })
			assert.are.same({ }, closedOnes(conns))
			advance(200)
			server:Poll({ })
			assert.are.same({ 1 }, closedOnes(conns))
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
		end)

		it("decides whether others wait when a reply goes out, not when its request comes", function()
			local resolves = { }
			local server, socket = startSlowServer(function(T)
				return T.Defer(function(resolve) table.insert(resolves, resolve) end, 60)
			end)
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS do
				conns[i] = socket.connect()
			end
			-- All but the last call while no other waits, the last while one does
			for i = 1, McpServer.MAX_CONNECTIONS - 1 do
				conns[i]:feed(slowCall(server))
			end
			server:Poll({ })
			local newcomer = socket.connect()
			newcomer:feed(httpRequest(server, "POST", INITIALIZE))
			local last = conns[McpServer.MAX_CONNECTIONS]
			last:feed(slowCall(server))
			server:Poll({ })
			assert.are.equals(McpServer.MAX_CONNECTIONS, #resolves)
			-- A call made while none waited, answered while one does: close, and the newcomer gets its place
			resolves[1]({ })
			server:Poll({ })
			local closed = closedOnes(conns)
			assert.are.equals(1, #closed)
			assert.is_truthy(conns[closed[1]].sent:find("Connection: close", 1, true))
			server:Poll({ })
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
			-- The call made while it waited, answered when none does: the connection stays
			resolves[#resolves]({ })
			server:Poll({ })
			assert.is_truthy(last.sent:find("Connection: keep-alive", 1, true))
			assert.is_false(last.closed)
		end)

		it("counts that second from the last bytes the client took", function()
			local server, socket, advance = startServer()
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS do
				conns[i] = socket.connect()
			end
			-- The first takes a third of its reply at a time; the others have sent half a request, so they are never idle
			local reader, third, taken = conns[1], nil, false
			function reader:send(data)
				third = third or math.ceil(#data / 3)
				local piece = data:sub(1, third)
				self.sent = self.sent .. piece
				if #piece < #data then
					return nil, "timeout", #piece
				end
				taken = true
				return #data
			end
			local request = httpRequest(server, "POST", INITIALIZE)
			reader:feed(request)
			for i = 2, McpServer.MAX_CONNECTIONS do
				conns[i]:feed(request:sub(1, 30))
			end
			server:Poll({ })
			for _ = 1, 2 do
				advance(2000)
				server:Poll({ })
			end
			assert.is_true(taken)
			local newcomer = socket.connect()
			newcomer:feed(request)
			server:Poll({ })
			advance(900)
			server:Poll({ })
			assert.are.same({ }, closedOnes(conns))
			advance(200)
			server:Poll({ })
			assert.are.same({ 1 }, closedOnes(conns))
			assert.is_truthy(newcomer.sent:find("^HTTP/1.1 200 OK"))
		end)

		it("lets go of a client that gave up while it waited, and serves the next one", function()
			local server, socket, advance = startServer()
			local conns = idleConnections(server, socket, advance)
			local gone, waiting = socket.connect(), socket.connect()
			gone:feed(httpRequest(server, "POST", INITIALIZE):sub(1, 40))
			gone:feed(socket.CLOSED)
			waiting:feed(httpRequest(server, "POST", INITIALIZE))
			advance(2000)
			server:Poll({ })
			server:Poll({ })
			assert.is_true(gone.closed)
			assert.are.equals("", gone.sent)
			assert.is_truthy(waiting.sent:find("^HTTP/1.1 200 OK"))
			assert.are.equals(2, #closedOnes(conns))
		end)

		it("has the system hold far more connections than it serves", function()
			local _, socket = startServer()
			assert.are.equals(McpServer.LISTEN_BACKLOG, socket.backlog)
			assert.is_true(McpServer.LISTEN_BACKLOG >= 8 * McpServer.MAX_CONNECTIONS)
		end)

		it("answers a malformed request in its own HTTP version and closes the connection", function()
			local server, socket = startServer()
			local conn = socket.connect()
			conn:feed("POST /mcp HTTP/1.0\r\nHost: x\r\n\r\n")
			server:Poll({ })
			assert.is_truthy(conn.sent:find("^HTTP/1.1 411"))
			assert.is_truthy(conn.sent:find("Content-Length:", 1, true))
			assert.is_true(conn.closed)
		end)

		it("stops reading a connection that sends more than any request may hold", function()
			local server, socket = startServer()
			local conn = socket.connect()
			conn:feed("POST /mcp HTTP/1.1\r\nX: " .. string.rep("a", 20 * 1024))
			server:Poll({ })
			assert.is_truthy(conn.sent:find("^HTTP/1.1 431"))
			assert.is_true(conn.closed)
		end)

		it("stops reading a connection whose body is larger than any request may be", function()
			local server, socket = startServer()
			local conn = socket.connect()
			conn:feed("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")
			local chunk = string.format("%x\r\n", 1024 * 1024) .. string.rep("a", 1024 * 1024) .. "\r\n"
			for _ = 1, 10 do
				conn:feed(chunk)
			end
			for _ = 1, 12 do
				server:Poll({ })
			end
			assert.is_truthy(conn.sent:find("^HTTP/1.1 413"))
			assert.is_true(conn.closed)
		end)

		it("reads at most a few megabytes per frame from one connection", function()
			local server, socket = startServer()
			local conn = socket.connect()
			conn:feed("POST /mcp HTTP/1.1\r\nContent-Length: 7340032\r\n\r\n")
			for _ = 1, 7 do
				conn:feed(string.rep("a", 1024 * 1024))
			end
			server:Poll({ })
			assert.is_true(#conn.inbox > 0)
		end)

		it("closes a connection after two minutes without traffic", function()
			local server, socket, advance = startServer()
			local conn = socket.connect()
			server:Poll({ })
			advance(119 * 1000)
			server:Poll({ })
			assert.is_false(conn.closed)
			advance(2 * 1000)
			server:Poll({ })
			assert.is_true(conn.closed)
		end)

		it("closes a connection whose reply said close when the client takes nothing of it for two minutes, however slowly it read before", function()
			local server, socket, advance = startServer()
			local reader = socket.connect()
			reader:feed(httpRequest(server, "POST", INITIALIZE))
			local takes = 100
			function reader:send(data)
				self.sent = self.sent .. data:sub(1, takes)
				return nil, "timeout", takes
			end
			-- One more than there is room for, so the replies say close
			for _ = 1, McpServer.MAX_CONNECTIONS do
				socket.connect():feed(httpRequest(server, "POST", INITIALIZE))
			end
			server:Poll({ })
			for _ = 1, 3 do
				advance(119 * 1000)
				server:Poll({ })
				assert.is_false(reader.closed)
			end
			assert.is_truthy(reader.sent:find("Connection: close", 1, true))
			takes = 0
			advance(119 * 1000)
			server:Poll({ })
			assert.is_false(reader.closed)
			advance(2 * 1000)
			server:Poll({ })
			assert.is_true(reader.closed)
		end)

		it("closes every connection when it stops", function()
			local server, socket = startServer()
			local conn = socket.connect()
			server:Poll({ })
			server:Stop()
			assert.is_true(conn.closed)
			assert.is_false(server:IsRunning())
		end)
	end)

	describe("tools", function()
		it("serves the tool framework's tools and reports files that failed to load", function()
			local McpTools = LoadModule("Modules/McpTools")
			local registry = McpTools.New({ })
			registry:Load("Good", function(T)
				T.Tool({ name = "hello", description = "Says hello.", needsBuild = false, readOnly = true, run = function() return { hello = true } end })
			end)
			registry:Load("Broken", function() error("missing file") end)
			local socket = fakeSocket()
			local server = McpServer.New({ socket = socket, clock = function() return 0 end, cursor = function() return -1, -1 end, coroutines = function() return { } end, tools = registry })
			server.enabled = true
			server:EnsureToken()
			assert.is_true(server:Apply())
			assert.is_truthy(server:StatusText():find("Broken", 1, true))
			local conn = socket.connect()
			conn:feed(httpRequest(server, "POST", '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"hello"}}', { "MCP-Protocol-Version: 2025-11-25" }))
			server:Poll({ })
			assert.is_truthy(conn.sent:find('"hello":true', 1, true))
		end)

		it("fails deferred tool calls that take too long, as frames go by", function()
			local McpTools = LoadModule("Modules/McpTools")
			local now = 0
			local registry = McpTools.New({ clock = function() return now end })
			registry:Load("Slow", function(T)
				T.Tool({ name = "slow", description = "Never answers.", needsBuild = false, readOnly = true, run = function() return T.Defer(function() end, 1) end })
			end)
			local socket = fakeSocket()
			local server = McpServer.New({ socket = socket, clock = function() return now end, cursor = function() return -1, -1 end, coroutines = function() return { } end, tools = registry })
			server.enabled = true
			server:EnsureToken()
			server:Apply()
			local conn = socket.connect()
			conn:feed(httpRequest(server, "POST", '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"slow"}}', { "MCP-Protocol-Version: 2025-11-25" }))
			server:Poll({ })
			assert.are.equals("", conn.sent)
			now = now + 2000
			server:Poll({ })
			assert.is_truthy(conn.sent:find("No answer within 1 seconds", 1, true))
		end)
	end)

	describe("idle frames", function()
		it("waits up to 100 ms for traffic while nobody uses the window", function()
			local server, socket, advance = startServer()
			advance(5000)
			server:Poll({ })
			assert.are.equals(1, #socket.selects)
			assert.is_true(socket.selects[1] > 0 and socket.selects[1] <= 0.1)
		end)

		it("does not wait while the window is in use or a request is pending", function()
			local server, socket, advance = startServer()
			advance(5000)
			server:Poll({ { type = "KeyDown", key = "a" } })
			assert.are.equals(0, #socket.selects)
			advance(5000)
			local conn = socket.connect()
			conn:feed(httpRequest(server, "POST", INITIALIZE):sub(1, 10))
			server:Poll({ })
			server:Poll({ })
			assert.is_true(#socket.selects <= 1)
		end)

		it("waits again once a partial request has stalled for a second", function()
			local server, socket, advance = startServer()
			advance(5000)
			local conn = socket.connect()
			server:Poll({ })
			conn:feed(httpRequest(server, "POST", INITIALIZE):sub(1, 10))
			server:Poll({ })
			local before = #socket.selects
			server:Poll({ })
			assert.are.equals(before, #socket.selects)
			advance(1500)
			server:Poll({ })
			assert.are.equals(before + 1, #socket.selects)
		end)

		it("keeps a suspended coroutine while running, so the window keeps polling when unfocused", function()
			local server = startServer()
			local suspended = 0
			for co in pairs(coroutine._list()) do
				if coroutine.status(co) == "suspended" then
					suspended = suspended + 1
				end
			end
			assert.is_true(suspended >= 1)
			local keepAlive = server.keepAlive
			server:Stop()
			assert.are.equals("dead", coroutine.status(keepAlive))
		end)
	end)

	describe("settings", function()
		it("restarts only when the dialog changes whether it runs or its port", function()
			local server, socket = startServer()
			local conn = socket.connect()
			server:Poll({ })
			server:Configure(true, server.port)
			assert.is_false(conn.closed)
			server:Configure(true, 50001)
			assert.is_true(conn.closed)
			assert.are.same({ host = "127.0.0.1", port = 50001 }, socket.bound)
			server:Configure(false, 50001)
			assert.is_false(server:IsRunning())
		end)

		it("is off on port 49291 until configured", function()
			local server = McpServer.New({ })
			assert.is_false(server.enabled)
			assert.are.equals(49291, server.port)
			assert.is_false(server:IsRunning())
		end)

		it("saves and reads back its settings", function()
			local server = McpServer.New({ })
			server.enabled = true
			server:SetPort(50000)
			local token = server:EnsureToken()
			local node = server:SaveSettings()
			assert.are.equals("McpServer", node.elem)

			local restored = McpServer.New({ })
			restored:LoadSettings(node)
			assert.is_true(restored.enabled)
			assert.are.equals(50000, restored.port)
			assert.are.equals(token, restored:EnsureToken())
		end)

		it("falls back to the default port and a fresh token when the saved ones are unusable", function()
			local server = McpServer.New({ })
			server:LoadSettings({ elem = "McpServer", attrib = { enabled = "true", port = "http", token = "short" } })
			assert.are.equals(49291, server.port)
			assert.are_not.equals("short", server:EnsureToken())
		end)

		it("keeps the port between 1024 and 65535", function()
			local server = McpServer.New({ })
			assert.are.equals(1024, server:SetPort(80))
			assert.are.equals(65535, server:SetPort(70000))
			assert.are.equals(49291, server:SetPort(nil))
		end)

		it("makes 64-character hex tokens that differ every time", function()
			local server = McpServer.New({ })
			local first = server:NewToken()
			local second = server:NewToken()
			assert.is_truthy(first:match("^%x+$"))
			assert.are.equals(64, #first)
			assert.are_not.equals(first, second)
			assert.are.equals(second, server:EnsureToken())
		end)
	end)
end)
