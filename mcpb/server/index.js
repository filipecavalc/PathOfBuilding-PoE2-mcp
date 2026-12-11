#!/usr/bin/env node
// Path of Building (PoE2) MCP bridge for Claude Desktop extensions (MCPB).
//
// Claude Desktop starts local servers over stdio; Path of Building's server speaks Streamable HTTP on
// 127.0.0.1. This bridge reads one JSON-RPC message per line on stdin, posts it to Path of Building and
// writes the answer on stdout. It has no dependencies: Node's own fetch, fs and readline.
//
// The port and token come from Path of Building's settings file, read again for every message, so a new
// token or port, or Path of Building started after Claude, needs nothing from the user. POB_MCP_TOKEN and
// POB_MCP_PORT, when set, take precedence (portable copies whose settings live elsewhere).

"use strict";

const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFileSync } = require("child_process");
const readline = require("readline");

const MODERN_VERSION = "2026-07-28";
const META_VERSION = "io.modelcontextprotocol/protocolVersion";
const DEFAULT_PORT = 49291;
const APP = "Path of Building PoE2 (MCP)";
const HOW_TO_ENABLE = `open ${APP}, then Options > Local MCP server > Configure..., tick Enable MCP server and Save`;

// The user's Documents folder as Windows has it (it may be moved, to OneDrive for example), else ~/Documents.
let documents;
function documentsFolder() {
	if (documents === undefined) {
		documents = path.join(os.homedir(), "Documents");
		if (process.platform === "win32") {
			try {
				const out = execFileSync("reg", ["query", "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\User Shell Folders", "/v", "Personal"],
					{ encoding: "utf8", windowsHide: true, timeout: 5000 });
				const match = out.match(/Personal\s+REG_(?:EXPAND_)?SZ\s+(.+)/);
				if (match) {
					documents = match[1].trim().replace(/%([^%]+)%/g, (whole, name) => process.env[name] ?? whole);
				}
			} catch {
				// keep ~/Documents
			}
		}
	}
	return documents;
}

// A user_config value: its ${HOME}, ${DOCUMENTS} and ${DESKTOP} filled in, as the manifest spec has them. Empty, or
// with a placeholder Claude Desktop left unfilled, counts as not set.
function setting(name) {
	let value = process.env[name];
	if (value === undefined || value === "") {
		return undefined;
	}
	value = value
		.replace(/\$\{DOCUMENTS\}/g, () => documentsFolder())
		.replace(/\$\{HOME\}/g, () => os.homedir())
		.replace(/\$\{DESKTOP\}/g, () => path.join(os.homedir(), "Desktop"));
	return value.includes("${") ? undefined : value;
}

function decodeXml(value) {
	return value
		.replace(/&quot;/g, "\"")
		.replace(/&apos;/g, "'")
		.replace(/&lt;/g, "<")
		.replace(/&gt;/g, ">")
		.replace(/&amp;/g, "&");
}

// The McpServer element's attributes, or undefined when the file or the element is not there.
function readServerSettings(file) {
	let text;
	try {
		text = fs.readFileSync(file, "utf8");
	} catch {
		return undefined;
	}
	const element = text.match(/<McpServer\b([^>]*)>/);
	if (!element) {
		return { file, found: false };
	}
	const attributes = { file, found: true };
	for (const [, name, value] of element[1].matchAll(/([A-Za-z_][\w.-]*)\s*=\s*"([^"]*)"/g)) {
		attributes[name] = decodeXml(value);
	}
	return attributes;
}

// The settings file to read: the one configured, else the installed copy's own, else the official one
// next to it (an installed copy reads it until it saves its own).
function settingsFiles() {
	const configured = setting("POB_SETTINGS_FILE") || path.join(documentsFolder(), "Path of Building (PoE2)", "Settings-MCP.xml");
	if (path.basename(configured).toLowerCase() === "settings-mcp.xml") {
		return [configured, path.join(path.dirname(configured), "Settings.xml")];
	}
	return [configured];
}

// Where to send messages and with which token, or an explanation of what is missing.
function target() {
	const tokenOverride = setting("POB_MCP_TOKEN");
	const portOverride = setting("POB_MCP_PORT");
	let server;
	for (const file of settingsFiles()) {
		server = readServerSettings(file);
		if (server && server.found) {
			break;
		}
	}
	const token = tokenOverride || (server && server.token);
	const port = Number(portOverride || (server && server.port) || DEFAULT_PORT);
	if (!token) {
		const where = server ? server.file : settingsFiles().join(" or ");
		return {
			problem: `No MCP server token found in ${where}. To set one up, ${HOW_TO_ENABLE}. ` +
				"For a portable copy, choose its Settings.xml in this extension's settings.",
		};
	}
	if (server && server.found && server.enabled === "false" && !tokenOverride) {
		return { problem: `The MCP server is turned off in ${APP}. To turn it on, ${HOW_TO_ENABLE}.` };
	}
	return { url: `http://127.0.0.1:${port}/mcp`, token, port };
}

// Header values must be ASCII; others travel as "=?base64?...?=", as the server decodes them.
function headerValue(value) {
	return /^[\x20-\x7e]*$/.test(value) ? value : `=?base64?${Buffer.from(value, "utf8").toString("base64")}?=`;
}

let negotiatedVersion;

// The HTTP headers a message needs: the protocol version once initialize has settled it, or, for
// 2026-07-28, the ones that mirror the body.
function headersFor(message, token) {
	const headers = {
		"Content-Type": "application/json",
		Accept: "application/json, text/event-stream",
		Authorization: `Bearer ${token}`,
	};
	const meta = message.params && message.params._meta;
	const modern = meta && typeof meta[META_VERSION] === "string" ? meta[META_VERSION] : undefined;
	if (modern) {
		headers["MCP-Protocol-Version"] = modern;
		if (typeof message.method === "string") {
			headers["Mcp-Method"] = message.method;
		}
		if ((message.method === "tools/call" || message.method === "prompts/get") && typeof message.params.name === "string") {
			headers["Mcp-Name"] = headerValue(message.params.name);
		}
	} else if (message.method !== "initialize" && negotiatedVersion) {
		headers["MCP-Protocol-Version"] = negotiatedVersion;
	}
	return headers;
}

function rpcError(id, message, code = -32000) {
	return { jsonrpc: "2.0", id, error: { code, message } };
}

// Every JSON-RPC message in an HTTP response body: JSON, or the data lines of an event stream.
function messagesIn(contentType, body) {
	if (!body.trim()) {
		return [];
	}
	if (/text\/event-stream/i.test(contentType || "")) {
		const messages = [];
		for (const event of body.split(/\r?\n\r?\n/)) {
			const data = event.split(/\r?\n/).filter((line) => line.startsWith("data:")).map((line) => line.slice(5).trimStart()).join("\n");
			if (data) {
				messages.push(JSON.parse(data));
			}
		}
		return messages;
	}
	const parsed = JSON.parse(body);
	return Array.isArray(parsed) ? parsed : [parsed];
}

// Send one message to Path of Building; returns the messages to write back (none for a notification).
async function forward(message, fetchImpl = fetch) {
	const isRequest = message && typeof message === "object" && message.method !== undefined && message.id !== undefined;
	const where = target();
	if (where.problem) {
		return isRequest ? [rpcError(message.id, where.problem)] : [];
	}
	let response;
	try {
		response = await fetchImpl(where.url, { method: "POST", headers: headersFor(message, where.token), body: JSON.stringify(message) });
	} catch (err) {
		process.stderr.write(`[pob-mcp] ${where.url}: ${err && err.cause ? err.cause.code || err.cause.message : err}\n`);
		return isRequest
			? [rpcError(message.id, `${APP} is not answering on port ${where.port}. Make sure it is open and its MCP server is on (${HOW_TO_ENABLE}), then try again.`)]
			: [];
	}
	const body = await response.text();
	if (response.status === 401) {
		return isRequest
			? [rpcError(message.id, `${APP} refused the token. If you made a new one, nothing else is needed: try again. Otherwise check the token in this extension's settings.`)]
			: [];
	}
	let replies;
	try {
		replies = messagesIn(response.headers.get("content-type"), body);
	} catch {
		return isRequest ? [rpcError(message.id, `${APP} answered with HTTP ${response.status} and a body that is not JSON-RPC.`, -32603)] : [];
	}
	if (message.method === "initialize") {
		const result = replies.find((reply) => reply.id === message.id && reply.result);
		if (result && typeof result.result.protocolVersion === "string") {
			negotiatedVersion = result.result.protocolVersion;
		}
	}
	return replies;
}

async function handleLine(line, write) {
	if (!line.trim()) {
		return;
	}
	let message;
	try {
		message = JSON.parse(line);
	} catch {
		write(rpcError(null, "Parse error: the line is not JSON", -32700));
		return;
	}
	if (Array.isArray(message)) {
		const replies = [];
		for (const item of message) {
			replies.push(...(await forward(item)));
		}
		if (replies.length) {
			write(replies);
		}
		return;
	}
	for (const reply of await forward(message)) {
		write(reply);
	}
}

function main() {
	const files = settingsFiles();
	process.stderr.write(`[pob-mcp] bridge started (Node ${process.versions.node}); settings: ${files.join(" or ")}\n`);
	const write = (value) => process.stdout.write(JSON.stringify(value) + "\n");
	const lines = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
	// Messages are handled concurrently: a long tool call does not hold up a quick one.
	lines.on("line", (line) => {
		handleLine(line, write).catch((err) => process.stderr.write(`[pob-mcp] ${err && err.stack ? err.stack : err}\n`));
	});
	lines.on("close", () => process.exitCode = 0);
}

// Claude Desktop may start the bridge in a way where require.main is not this module (a utility process),
// so it always runs, except when the tests load it for its functions.
if (process.env.POB_MCP_BRIDGE_TEST !== "1") {
	main();
}

module.exports = { readServerSettings, target, headersFor, messagesIn, forward, handleLine, _reset: () => { negotiatedVersion = undefined; } };
