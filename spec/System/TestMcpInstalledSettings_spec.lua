-- Where an installed copy of this fork keeps its settings: in its own file next to the official install's,
-- so the official app, which rewrites Settings.xml without them, cannot drop the MCP server's settings.
describe("TestMcpInstalledSettings", function()
	local savedUserPath, savedInstalled, dir

	before_each(function()
		savedUserPath, savedInstalled = main.userPath, launch.installedMode
		dir = os.tmpname()
		os.remove(dir)
		main.userPath = dir .. "-"
	end)

	after_each(function()
		os.remove(main.userPath .. "Settings-MCP.xml")
		main.userPath, launch.installedMode = savedUserPath, savedInstalled
	end)

	it("uses Settings.xml when not installed", function()
		launch.installedMode = false
		assert.are.equal(main.userPath .. "Settings.xml", main:SettingsPath())
		assert.are.equal(main.userPath .. "Settings.xml", main:SettingsPath(true))
	end)

	it("reads the official settings until it has saved its own, and saves its own", function()
		launch.installedMode = true
		assert.are.equal(main.userPath .. "Settings.xml", main:SettingsPath(true))
		assert.are.equal(main.userPath .. "Settings-MCP.xml", main:SettingsPath())
	end)

	it("reads its own settings once they exist", function()
		launch.installedMode = true
		local file = assert(io.open(main.userPath .. "Settings-MCP.xml", "w"))
		file:write("<PathOfBuilding2/>")
		file:close()
		assert.are.equal(main.userPath .. "Settings-MCP.xml", main:SettingsPath(true))
	end)
end)
