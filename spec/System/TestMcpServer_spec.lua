local McpServer = LoadModule("Modules/McpServer")

-- A LuaSocket stand-in: a listener whose incoming connections the test queues,
-- and connections that receive what the test feeds them.
local function fakeSocket()
	local lib = { pending = { }, selects = { }, bound = nil, bindError = nil }
	local CLOSED = { }
	lib.CLOSED = CLOSED

	function lib.newConnection()
		local conn = { inbox = { }, sent = "", closed = false }
		function conn:settimeout() end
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
		function listener:listen() return 1 end
		function listener:settimeout() end
		function listener:accept()
			return table.remove(lib.pending, 1)
		end
		function listener:close()
			lib.listenerClosed = true
		end
		return listener
	end

	function lib.select(recv, send, timeout)
		table.insert(lib.selects, timeout)
		return { }, { }
	end

	--- Queue a new client connection and return it.
	function lib.connect()
		local conn = lib.newConnection()
		table.insert(lib.pending, conn)
		return conn
	end

	return lib
end

local function startServer(clockMs)
	local socket = fakeSocket()
	local now = clockMs or 1000
	local server = McpServer.New({
		socket = socket,
		clock = function() return now end,
		cursor = function() return -1, -1 end,
		-- Headless, PoB's own loading coroutines never finish; they would count as work in progress.
		coroutines = function() return { } end,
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

		it("turns away connections beyond its limit", function()
			local server, socket = startServer()
			local conns = { }
			for i = 1, McpServer.MAX_CONNECTIONS + 1 do
				conns[i] = socket.connect()
			end
			server:Poll({ })
			assert.is_false(conns[McpServer.MAX_CONNECTIONS].closed)
			assert.is_true(conns[McpServer.MAX_CONNECTIONS + 1].closed)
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
