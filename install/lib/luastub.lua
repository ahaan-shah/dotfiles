-- Offline syntax check for hyprland.lua.
--
-- Hyprland's `hl` global does not exist outside the compositor, so this builds a
-- permissive metatable that answers any index and any call. Running the config
-- through it catches syntax errors and mid-file crashes — which matter a lot
-- here, because a crash partway through silently drops every bind after that
-- point rather than failing loudly.
--
-- Usage:  lua5.4 luastub.lua [--no-plugins] <path-to-hyprland.lua> [expected-bind-count]
--
-- --no-plugins answers hl.plugin the way the compositor does with nothing
-- loaded: a real table, with no plugin in it. Without it the stub is TOO
-- permissive to see the worst failure this config has had. On 2026-09-02
-- `hl.plugin.hyprbars.add_button(...)` with hyprbars disabled raised "attempt
-- to index a nil value" live and cost every bind below it (67 -> 3, emergency
-- mode), while this file said "parses cleanly, 67 binds", because hyprbars was
-- one more index the metatable was happy to answer. Run both ways: the plain
-- run walks the code behind a plugin's gate, this one proves the gate is there.
local binds = 0
local function mk(name)
    return setmetatable({}, {
        __index = function(_, k) return mk(name .. "." .. k) end,
        __call  = function(_, ...)
            if name == "hl.bind" then binds = binds + 1 end
            return mk(name .. "()")
        end,
    })
end
hl = mk("hl")

local USAGE = "usage: luastub.lua [--no-plugins] <hyprland.lua> [expected-binds]"
local noPlugins, args = false, {}
for _, a in ipairs(arg) do
    if a == "--no-plugins" then
        noPlugins = true
    elseif a:sub(1, 2) == "--" then
        -- An unknown flag must not be taken for the path, or a typo in the flag
        -- would read as a config that failed to parse.
        io.stderr:write(USAGE .. "\n")
        os.exit(2)
    else
        args[#args + 1] = a
    end
end
-- rawset: __index is only asked about keys that are absent, so a real table
-- here is what makes hl.plugin.<name> nil, as it is live. It is not empty:
-- dumped from the running compositor (0.57.2, 2026-12-22) it holds exactly one
-- key, the function `load`, and no metatable.
if noPlugins then rawset(hl, "plugin", { load = mk("hl.plugin.load") }) end

local target = args[1] or error(USAGE)
local dir = target:match("^(.*)/[^/]*$") or "."
package.path = dir .. "/?.lua;" .. package.path

local ok, err = pcall(dofile, target)
if not ok then
    io.stderr:write("FAIL: " .. tostring(err) .. "\n")
    os.exit(1)
end

local expected = tonumber(args[2])
if expected and binds ~= expected then
    io.stderr:write(("FAIL: expected %d binds, parsed %d\n"):format(expected, binds))
    os.exit(1)
end
-- The count stays last on the line: install.sh reads it with grep -o '[0-9]*$'.
print(("OK  parsed cleanly%s, hl.bind() calls = %d"):format(
    noPlugins and " with no plugins loaded" or "", binds))
