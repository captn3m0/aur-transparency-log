local script = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/yay/aur-tl-pin.sh"

local function q(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

yay.create_autocmd("AURPreInstall", {
  desc = "force AUR checkouts to the newest commit that has passed the cooldown",
  callback = function(event)
    local out = os.tmpname()
    local rc = os.execute(script .. " " .. q(event.data.dir) .. " " .. q(event.match) .. " >" .. q(out) .. " 2>&1")
    local f = io.open(out, "r")
    local msg = f and f:read("*a") or ""
    if f then f:close() end
    os.remove(out)
    if rc ~= 0 then yay.abort("[cooldown] " .. event.match .. ": pin failed: " .. msg) end
    msg = msg:gsub("%s+$", "")
    if msg ~= "" then yay.log.info("[cooldown] " .. msg) end
  end,
})
