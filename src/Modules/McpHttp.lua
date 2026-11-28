-- Path of Building
--
-- Module: MCP HTTP
-- Minimal HTTP/1.1 message handling for the local MCP server. It only parses
-- requests and composes responses and never touches a socket, so it runs (and
-- is tested) without LuaSocket.
--
local t_insert = table.insert
local t_concat = table.concat

local M = { }

-- Largest request the server accepts. MCP requests are small JSON-RPC
-- messages; the largest realistic one carries a build XML or code.
M.MAX_HEADER_BYTES = 16 * 1024
M.MAX_BODY_BYTES = 8 * 1024 * 1024

-- Longest chunk-size line accepted (size, extensions); real ones are a few bytes.
local MAX_CHUNK_LINE = 64

-- Decode a chunked body from the start of data.
-- Returns body, rest; or nil when more bytes are needed; or false, status, message.
local function decodeChunked(data)
	local parts = { }
	local pos = 1
	local size = 0
	while true do
		local lineEnd = data:find("\r\n", pos, true)
		if (lineEnd or #data + 1) - pos > MAX_CHUNK_LINE then
			return false, 400, "invalid chunk size"
		end
		if not lineEnd then
			return nil
		end
		local hex = data:sub(pos, lineEnd - 1):match("^(%x+)%s*;?")
		local chunkSize = hex and #hex <= 8 and tonumber(hex, 16)
		if not chunkSize then
			return false, 400, "invalid chunk size"
		end
		pos = lineEnd + 2
		if chunkSize == 0 then
			-- Trailers end with an empty line.
			while true do
				local trailerEnd = data:find("\r\n", pos, true)
				if (trailerEnd or #data + 1) - pos > M.MAX_HEADER_BYTES then
					return false, 431, "trailers too large"
				end
				if not trailerEnd then
					return nil
				end
				local isEmpty = trailerEnd == pos
				pos = trailerEnd + 2
				if isEmpty then
					return t_concat(parts), data:sub(pos)
				end
			end
		end
		size = size + chunkSize
		if size > M.MAX_BODY_BYTES then
			return false, 413, "body too large"
		end
		if #data < pos + chunkSize + 1 then
			return nil
		end
		t_insert(parts, data:sub(pos, pos + chunkSize - 1))
		pos = pos + chunkSize
		if data:sub(pos, pos + 1) ~= "\r\n" then
			return false, 400, "invalid chunk terminator"
		end
		pos = pos + 2
	end
end

--- Try to read one request from the start of a buffer. Never raises.
--- @param buffer string Bytes received so far on a connection.
--- @return table|nil request { method, path, version, headers = { [lowercase name] = value }, body }
--- @return string|number|nil rest Bytes after the request; or an HTTP status when the request is malformed; nil when more bytes are needed
--- @return string|nil message Why the request is malformed
--- @return string|nil version The request's HTTP version, when the request line could be read
--- @return number|nil needed When more bytes are needed and the total is known: the buffer length to wait for
function M.ParseRequest(buffer)
	local headerEnd = buffer:find("\r\n\r\n", 1, true)
	if (headerEnd or #buffer) > M.MAX_HEADER_BYTES then
		return nil, 431, "request headers too large"
	end
	if not headerEnd then
		return nil
	end
	local head = buffer:sub(1, headerEnd - 1)
	local requestLine, headerText = head:match("^([^\r\n]*)\r?\n?(.*)$")
	local method, path, version = requestLine:match("^(%u+) (%S+) HTTP/(%d%.%d)$")
	if not method then
		return nil, 400, "malformed request line"
	end
	-- Errors found from here on are answered in the request's own HTTP version.
	local function reject(status, message)
		return nil, status, message, version
	end
	local headers = { }
	for line in headerText:gmatch("[^\r\n]+") do
		local name, value = line:match("^([^:%s]+):%s*(.-)%s*$")
		if not name then
			return reject(400, "malformed header line")
		end
		name = name:lower()
		headers[name] = headers[name] and (headers[name] .. ", " .. value) or value
	end
	local rest = buffer:sub(headerEnd + 4)
	local body = ""
	local encoding = headers["transfer-encoding"]
	if encoding then
		if not encoding:lower():match("^chunked$") then
			return reject(501, "unsupported transfer encoding")
		end
		-- Both framings at once is how requests get smuggled past proxies.
		if headers["content-length"] then
			return reject(400, "both Transfer-Encoding and Content-Length")
		end
		local decoded, after, message = decodeChunked(rest)
		if decoded == nil then
			return nil
		elseif decoded == false then
			return reject(after, message)
		end
		body, rest = decoded, after
	elseif headers["content-length"] then
		local length = tonumber(headers["content-length"]:match("^%d+$"))
		if not length then
			return reject(400, "invalid Content-Length")
		end
		if length > M.MAX_BODY_BYTES then
			return reject(413, "body too large")
		end
		if #rest < length then
			-- Nothing to parse until the whole body is in.
			return nil, nil, nil, nil, headerEnd + 3 + length
		end
		body, rest = rest:sub(1, length), rest:sub(length + 1)
	elseif method == "POST" then
		return reject(411, "Content-Length or chunked body required")
	end
	return {
		method = method,
		path = path,
		version = version,
		headers = headers,
		body = body,
	}, rest
end

--- Whether the connection stays open after answering this request.
function M.KeepAlive(request)
	local connection = (request.headers["connection"] or ""):lower()
	if request.version == "1.0" then
		return connection:find("keep%-alive") ~= nil
	end
	return connection:find("close") == nil
end

local reasonPhrases = {
	[200] = "OK",
	[202] = "Accepted",
	[400] = "Bad Request",
	[401] = "Unauthorized",
	[403] = "Forbidden",
	[404] = "Not Found",
	[405] = "Method Not Allowed",
	[411] = "Length Required",
	[413] = "Content Too Large",
	[415] = "Unsupported Media Type",
	[431] = "Request Header Fields Too Large",
	[500] = "Internal Server Error",
	[501] = "Not Implemented",
	[503] = "Service Unavailable",
}

--- Compose an HTTP response.
--- Replies to HTTP/1.1 requests are always chunked. This works around local
--- security software seen rewriting responses on `/mcp` URLs: it re-frames
--- Content-Length bodies as chunked and corrupts them, but passes responses
--- that are already chunked through intact. HTTP/1.0 clients cannot read
--- chunks, so they get Content-Length.
--- @param status number
--- @param headers table|nil Extra headers, { name = value }
--- @param body string|nil
--- @param keepAlive boolean
--- @param httpVersion string The request's HTTP version ("1.0" or "1.1")
function M.FormatResponse(status, headers, body, keepAlive, httpVersion)
	assert(httpVersion == "1.0" or httpVersion == "1.1", "FormatResponse needs the request's HTTP version")
	body = body or ""
	local lines = { string.format("HTTP/1.1 %d %s", status, reasonPhrases[status] or "Unknown") }
	local names = { }
	for name in pairs(headers or { }) do
		t_insert(names, name)
	end
	table.sort(names)
	for _, name in ipairs(names) do
		t_insert(lines, name .. ": " .. headers[name])
	end
	local chunked = httpVersion == "1.1"
	t_insert(lines, chunked and "Transfer-Encoding: chunked" or ("Content-Length: " .. #body))
	t_insert(lines, "Cache-Control: no-store")
	t_insert(lines, "Connection: " .. (keepAlive and "keep-alive" or "close"))
	local head = t_concat(lines, "\r\n") .. "\r\n\r\n"
	if not chunked then
		return head .. body
	elseif body == "" then
		return head .. "0\r\n\r\n"
	end
	return head .. string.format("%x\r\n", #body) .. body .. "\r\n0\r\n\r\n"
end

return M
