// Tests for the Claude Desktop extension's stdio-to-HTTP bridge: node --test mcpb/test
"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("fs");
const http = require("http");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");

const BRIDGE = path.join(__dirname, "..", "server", "index.js");

// A stand-in for Path of Building's server: answers as McpProtocol does, and keeps what it received.
function fakePob(handler) {
	const received = [];
	const server = http.createServer((req, res) => {
		let body = "";
		req.on("data", (chunk) => body += chunk);
		req.on("end", () => {
			const message = JSON.parse(body);
			received.push({ headers: req.headers, message });
			handler(req, res, message);
		});
	});
	return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve({ server, received, port: server.address().port })));
}

function json(res, value, status = 200) {
	res.writeHead(status, { "Content-Type": "application/json" });
	res.end(JSON.stringify(value));
}

function standardHandler(req, res, message) {
	if (req.headers.authorization !== "Bearer secret") {
		return json(res, { jsonrpc: "2.0", id: null, error: { code: -32600, message: "missing or wrong bearer token" } }, 401);
	}
	if (message.id === undefined) {
		res.writeHead(202);
		return res.end();
	}
	if (message.method === "initialize") {
		return json(res, { jsonrpc: "2.0", id: message.id, result: { protocolVersion: "2025-11-25", capabilities: { tools: {} }, serverInfo: { name: "path-of-building-poe2" } } });
	}
	return json(res, { jsonrpc: "2.0", id: message.id, result: { echo: message.method } });
}

function settingsFolder(content, name = "Settings-MCP.xml") {
	const folder = fs.mkdtempSync(path.join(os.tmpdir(), "pob-mcp-"));
	if (content !== undefined) {
		fs.writeFileSync(path.join(folder, name), content);
	}
	return folder;
}

function settings(port, extra = "") {
	return `<?xml version="1.0" encoding="UTF-8"?>\n<PathOfBuilding2>\n<Mode mode="LIST"/>\n<McpServer enabled="true" port="${port}" token="secret"${extra}/>\n</PathOfBuilding2>\n`;
}

// Run the bridge as Claude Desktop does: one JSON-RPC message per line in, one per line out.
function runBridge(env, lines, expected) {
	return new Promise((resolve, reject) => {
		const child = spawn(process.execPath, [BRIDGE], { env: { ...process.env, POB_MCP_BRIDGE_TEST: "", ...env } });
		const out = [];
		let buffer = "";
		const timer = setTimeout(() => { child.kill(); reject(new Error("bridge timed out; got " + JSON.stringify(out))); }, 10000);
		child.stdout.on("data", (chunk) => {
			buffer += chunk;
			let index;
			while ((index = buffer.indexOf("\n")) >= 0) {
				out.push(JSON.parse(buffer.slice(0, index)));
				buffer = buffer.slice(index + 1);
				if (out.length === expected) {
					clearTimeout(timer);
					child.stdin.end();
					child.kill();
					resolve(out);
				}
			}
		});
		for (const line of lines) {
			child.stdin.write(JSON.stringify(line) + "\n");
		}
	});
}

async function sequential(env, messages) {
	// One process, one message at a time, so later messages see the version initialize settled
	const child = spawn(process.execPath, [BRIDGE], { env: { ...process.env, POB_MCP_BRIDGE_TEST: "", ...env } });
	const replies = [];
	let buffer = "";
	let waiting;
	child.stdout.on("data", (chunk) => {
		buffer += chunk;
		let index;
		while ((index = buffer.indexOf("\n")) >= 0) {
			replies.push(JSON.parse(buffer.slice(0, index)));
			buffer = buffer.slice(index + 1);
			if (waiting) { const w = waiting; waiting = undefined; w(); }
		}
	});
	for (const message of messages) {
		const wait = message.id !== undefined ? new Promise((resolve) => waiting = resolve) : Promise.resolve();
		child.stdin.write(JSON.stringify(message) + "\n");
		await wait;
		if (message.id === undefined) {
			await new Promise((resolve) => setTimeout(resolve, 200));
		}
	}
	child.kill();
	return replies;
}

test("finds the port and token in the installed copy's settings and carries the negotiated version", async () => {
	const pob = await fakePob(standardHandler);
	const folder = settingsFolder(settings(pob.port));
	try {
		const replies = await sequential({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml") }, [
			{ jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "test" } } },
			{ jsonrpc: "2.0", method: "notifications/initialized" },
			{ jsonrpc: "2.0", id: 2, method: "tools/list", params: {} },
		]);
		assert.equal(replies.length, 2);
		assert.equal(replies[0].result.protocolVersion, "2025-11-25");
		assert.equal(replies[1].result.echo, "tools/list");
		assert.equal(pob.received.length, 3);
		assert.equal(pob.received[0].headers["mcp-protocol-version"], undefined);
		assert.equal(pob.received[2].headers["mcp-protocol-version"], "2025-11-25");
		assert.equal(pob.received[2].headers.authorization, "Bearer secret");
	} finally {
		pob.server.close();
	}
});

test("reads the official Settings.xml beside it until the installed copy has saved its own", async () => {
	const pob = await fakePob(standardHandler);
	const folder = settingsFolder(settings(pob.port), "Settings.xml");
	try {
		const [reply] = await runBridge({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml") },
			[{ jsonrpc: "2.0", id: 7, method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {} } }], 1);
		assert.equal(reply.id, 7);
		assert.equal(reply.result.protocolVersion, "2025-11-25");
	} finally {
		pob.server.close();
	}
});

test("mirrors a 2026-07-28 request's version, method and name in headers, base64 for non-ASCII names", async () => {
	const pob = await fakePob(standardHandler);
	const folder = settingsFolder(settings(pob.port));
	try {
		const meta = { "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {} };
		await runBridge({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml") },
			[{ jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "tree_get", arguments: {}, _meta: meta } },
				{ jsonrpc: "2.0", id: 4, method: "prompts/get", params: { name: "préço", _meta: meta } }], 2);
		const byId = Object.fromEntries(pob.received.map((r) => [r.message.id, r.headers]));
		assert.equal(byId[3]["mcp-protocol-version"], "2026-07-28");
		assert.equal(byId[3]["mcp-method"], "tools/call");
		assert.equal(byId[3]["mcp-name"], "tree_get");
		assert.equal(byId[4]["mcp-name"], "=?base64?" + Buffer.from("préço").toString("base64") + "?=");
	} finally {
		pob.server.close();
	}
});

test("says how to start Path of Building when nothing answers, and stays quiet for notifications", async () => {
	const pob = await fakePob(standardHandler);
	const port = pob.port;
	await new Promise((resolve) => pob.server.close(resolve));
	const folder = settingsFolder(settings(port));
	const replies = await runBridge({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml") },
		[{ jsonrpc: "2.0", method: "notifications/initialized" }, { jsonrpc: "2.0", id: 9, method: "tools/list" }], 1);
	assert.equal(replies.length, 1);
	assert.equal(replies[0].id, 9);
	assert.match(replies[0].error.message, /not answering on port \d+/);
	assert.match(replies[0].error.message, /Enable MCP server/);
});

test("explains a server turned off, a missing settings file and a refused token", async () => {
	const off = settingsFolder(settings(49291).replace('enabled="true"', 'enabled="false"'));
	let [reply] = await runBridge({ POB_SETTINGS_FILE: path.join(off, "Settings-MCP.xml") }, [{ jsonrpc: "2.0", id: 1, method: "tools/list" }], 1);
	assert.match(reply.error.message, /turned off/);

	const missing = settingsFolder();
	[reply] = await runBridge({ POB_SETTINGS_FILE: path.join(missing, "Settings-MCP.xml") }, [{ jsonrpc: "2.0", id: 2, method: "tools/list" }], 1);
	assert.match(reply.error.message, /No MCP server token found/);

	const pob = await fakePob(standardHandler);
	try {
		const wrong = settingsFolder(settings(pob.port).replace('token="secret"', 'token="old"'));
		[reply] = await runBridge({ POB_SETTINGS_FILE: path.join(wrong, "Settings-MCP.xml") }, [{ jsonrpc: "2.0", id: 3, method: "tools/list" }], 1);
		assert.match(reply.error.message, /refused the token/);
	} finally {
		pob.server.close();
	}
});

test("takes the token and port from the extension's settings when given, over the file", async () => {
	const pob = await fakePob(standardHandler);
	const folder = settingsFolder(settings(1, "").replace('token="secret"', 'token="old"'));
	try {
		const [reply] = await runBridge({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml"), POB_MCP_TOKEN: "secret", POB_MCP_PORT: String(pob.port) },
			[{ jsonrpc: "2.0", id: 5, method: "tools/list" }], 1);
		assert.equal(reply.result.echo, "tools/list");
	} finally {
		pob.server.close();
	}
});

test("treats placeholders Claude Desktop left unfilled as not set", async () => {
	const pob = await fakePob(standardHandler);
	const folder = settingsFolder(settings(pob.port));
	try {
		const [reply] = await runBridge({ POB_SETTINGS_FILE: path.join(folder, "Settings-MCP.xml"), POB_MCP_TOKEN: "${user_config.token}", POB_MCP_PORT: "" },
			[{ jsonrpc: "2.0", id: 6, method: "tools/list" }], 1);
		assert.equal(reply.result.echo, "tools/list");
	} finally {
		pob.server.close();
	}
});

test("fills in ${DOCUMENTS} in the settings path, as Claude Desktop may pass it unfilled", async () => {
	const pob = await fakePob(standardHandler);
	const home = fs.mkdtempSync(path.join(os.tmpdir(), "pob-home-"));
	fs.mkdirSync(path.join(home, "Docs", "Path of Building (PoE2)"), { recursive: true });
	fs.writeFileSync(path.join(home, "Docs", "Path of Building (PoE2)", "Settings-MCP.xml"), settings(pob.port));
	try {
		const [reply] = await runBridge({ POB_SETTINGS_FILE: "${HOME}/Docs/Path of Building (PoE2)/Settings-MCP.xml", USERPROFILE: home, HOME: home },
			[{ jsonrpc: "2.0", id: 8, method: "tools/list" }], 1);
		assert.equal(reply.result.echo, "tools/list");
	} finally {
		pob.server.close();
	}
});

test("reads replies sent as an event stream", () => {
	process.env.POB_MCP_BRIDGE_TEST = "1";
	const { messagesIn } = require(BRIDGE);
	const body = 'event: message\ndata: {"jsonrpc":"2.0","id":1,"result":{}}\n\nevent: message\ndata: {"jsonrpc":"2.0","method":"notifications/progress"}\n\n';
	const messages = messagesIn("text/event-stream", body);
	assert.equal(messages.length, 2);
	assert.equal(messages[0].id, 1);
	assert.deepEqual(messagesIn("application/json", ""), []);
});
