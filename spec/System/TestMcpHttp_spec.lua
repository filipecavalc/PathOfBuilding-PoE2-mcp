local McpHttp = LoadModule("Modules/McpHttp")

describe("MCP HTTP", function()
	describe("ParseRequest", function()
		it("parses a request with a Content-Length body and keeps the bytes after it", function()
			local request, rest = McpHttp.ParseRequest("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:49291\r\nContent-Length: 2\r\n\r\n{}POST")
			assert.are.equals("POST", request.method)
			assert.are.equals("/mcp", request.path)
			assert.are.equals("1.1", request.version)
			assert.are.equals("127.0.0.1:49291", request.headers.host)
			assert.are.equals("{}", request.body)
			assert.are.equals("POST", rest)
		end)

		it("asks for more bytes while the headers or the body are incomplete", function()
			local request, status = McpHttp.ParseRequest("POST /mcp HTTP/1.1\r\nHost: x")
			assert.is_nil(request)
			assert.is_nil(status)
			request, status = McpHttp.ParseRequest("POST /mcp HTTP/1.1\r\nContent-Length: 5\r\n\r\n{}")
			assert.is_nil(request)
			assert.is_nil(status)
		end)

		it("joins repeated headers and lowercases header names", function()
			local request = McpHttp.ParseRequest("GET /mcp HTTP/1.1\r\nAccept: application/json\r\naccept: text/event-stream\r\n\r\n")
			assert.are.equals("application/json, text/event-stream", request.headers.accept)
		end)

		it("rejects malformed requests with the matching status", function()
			local cases = {
				{ "GARBAGE\r\n\r\n", 400 },
				{ "POST /mcp HTTP/1.1\r\nno colon here\r\n\r\n", 400 },
				{ "POST /mcp HTTP/1.1\r\nContent-Length: -1\r\n\r\n", 400 },
				{ "POST /mcp HTTP/1.1\r\nContent-Length: 1, 2\r\n\r\n", 400 },
				{ "POST /mcp HTTP/1.1\r\n\r\n", 411 },
				{ "POST /mcp HTTP/1.1\r\nContent-Length: " .. (McpHttp.MAX_BODY_BYTES + 1) .. "\r\n\r\n", 413 },
				{ "POST /mcp HTTP/1.1\r\nTransfer-Encoding: gzip\r\n\r\n", 501 },
			}
			for _, case in ipairs(cases) do
				local request, status, message = McpHttp.ParseRequest(case[1])
				assert.is_nil(request)
				assert.are.equals(case[2], status, case[1])
				assert.is_string(message)
			end
		end)

		describe("chunked bodies", function()
			local head = "POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"

			it("decodes the chunks, skipping extensions and trailers, and keeps the bytes after them", function()
				local request, rest = McpHttp.ParseRequest(head .. "3;ext=1\r\n{\"a\r\n4\r\n\":1}\r\n0\r\nX-Trailer: t\r\n\r\nNEXT")
				assert.are.equals('{"a":1}', request.body)
				assert.are.equals("NEXT", rest)
			end)

			it("asks for more bytes at every cut point of an incomplete body", function()
				local full = head .. "3\r\nabc\r\n0\r\n\r\n"
				for cut = #head, #full - 1 do
					local request, status = McpHttp.ParseRequest(full:sub(1, cut))
					assert.is_nil(request, "cut at " .. cut)
					assert.is_nil(status, "cut at " .. cut)
				end
				assert.are.equals("abc", McpHttp.ParseRequest(full).body)
			end)

			it("rejects bad chunk framing and bodies over the limit", function()
				local half = math.floor(McpHttp.MAX_BODY_BYTES / 2) + 1
				local cases = {
					{ head .. "zz\r\n", 400 },
					{ head .. "3\r\nabcXY", 400 },
					{ head .. string.rep("1", 80), 400 },
					{ head .. string.format("%x\r\n%s\r\n%x\r\n", half, string.rep("a", half), half), 413 },
					{ "POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\n", 400 },
				}
				for i, case in ipairs(cases) do
					local request, status = McpHttp.ParseRequest(case[1])
					assert.is_nil(request)
					assert.are.equals(case[2], status, "case " .. i)
				end
			end)
		end)

		it("says how many bytes a Content-Length request needs in all, so it is not parsed again before they arrive", function()
			local request, status, _, _, needed = McpHttp.ParseRequest("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\n{}")
			assert.is_nil(request)
			assert.is_nil(status)
			assert.are.equals(#"POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\n" + 10, needed)
		end)

		it("reports the request's HTTP version with errors found after the request line", function()
			local _, status, _, version = McpHttp.ParseRequest("POST /mcp HTTP/1.0\r\n\r\n")
			assert.are.equals(411, status)
			assert.are.equals("1.0", version)
			_, status, _, version = McpHttp.ParseRequest("GARBAGE\r\n\r\n")
			assert.are.equals(400, status)
			assert.is_nil(version)
		end)

		it("rejects headers larger than the limit, complete or not", function()
			local big = "POST /mcp HTTP/1.1\r\nX: " .. string.rep("a", McpHttp.MAX_HEADER_BYTES)
			local _, status = McpHttp.ParseRequest(big)
			assert.are.equals(431, status)
			_, status = McpHttp.ParseRequest(big .. "\r\n\r\n")
			assert.are.equals(431, status)
		end)
	end)

	describe("FormatResponse", function()
		it("frames HTTP/1.1 replies as chunked, with headers in a stable order", function()
			local text = McpHttp.FormatResponse(200, { ["Content-Type"] = "application/json", Allow = "POST" }, "{}", true, "1.1")
			assert.are.equals("HTTP/1.1 200 OK\r\nAllow: POST\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\nCache-Control: no-store\r\nConnection: keep-alive\r\n\r\n2\r\n{}\r\n0\r\n\r\n", text)
		end)

		it("ends an empty chunked body with the last chunk only", function()
			local text = McpHttp.FormatResponse(202, nil, "", false, "1.1")
			assert.are.equals("HTTP/1.1 202 Accepted\r\nTransfer-Encoding: chunked\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n0\r\n\r\n", text)
		end)

		it("uses Content-Length for HTTP/1.0 clients, which cannot read chunks", function()
			local text = McpHttp.FormatResponse(404, nil, "nope", false, "1.0")
			assert.are.equals("HTTP/1.1 404 Not Found\r\nContent-Length: 4\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nnope", text)
		end)

		it("requires the request's HTTP version", function()
			assert.has_error(function()
				McpHttp.FormatResponse(500, nil, "", false)
			end)
		end)
	end)

	describe("KeepAlive", function()
		local function req(version, connection)
			return { version = version, headers = { connection = connection } }
		end

		it("keeps HTTP/1.1 connections open unless the client asks to close", function()
			assert.is_true(McpHttp.KeepAlive(req("1.1")))
			assert.is_false(McpHttp.KeepAlive(req("1.1", "Close")))
		end)

		it("closes HTTP/1.0 connections unless the client asks to keep them", function()
			assert.is_false(McpHttp.KeepAlive(req("1.0")))
			assert.is_true(McpHttp.KeepAlive(req("1.0", "Keep-Alive")))
		end)
	end)
end)
