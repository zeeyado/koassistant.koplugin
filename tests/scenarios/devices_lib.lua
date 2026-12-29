--[[
Two devices in one scenario. Each sitting is a KOReader of its own: the scenario's file
started once more, with KOA_SITTING set, on its device's home, so what one of them holds in
memory never reaches the other. Device A is the run's own home and books; device B has the
files of the Mock Series in another folder, <run>/B/Books/On the Kobo, with nothing of ours
beside them. (A third one, "C1", is made as B is.) At the head of a scenario, before boot.lua:

  if not os.getenv("KOA_SITTING") then
      dofile(os.getenv("KOA_PLUGIN") .. "/tests/scenarios/devices_lib.lua"){
          steps = { "A1", "B1", "A2" },     -- in this order, each builds on the one before
          prepare = function(B, sh) end,    -- once device B is there
          apart = true,                     -- A's books are out of reach while another runs
                                            -- (a book is looked for under its path first)
          ended = function(step, ok, B, sh) return ok end } -- after each sitting
  end

It never returns. In a sitting KOA_CLOUD is the folder both have as their cloud
(cloud_lib.lua), and KOA_RUN is the device's own.
]]
return function(o)
    local RUN, PLUGIN, FILE = os.getenv("KOA_RUN"), os.getenv("KOA_PLUGIN"), arg[0]
    local function sh(...)
        local ok = os.execute(string.format(...))
        return ok == true or ok == 0
    end
    local homes = { A = RUN }
    local function homeOf(device)
        if homes[device] then return homes[device] end
        local home = RUN .. "/" .. device
        assert(sh("mkdir -p %q/home/plugins %q/home/settings %q", home, home, home .. "/Books/On the Kobo"))
        assert(sh("ln -s %q %q", PLUGIN, home .. "/home/plugins/koassistant.koplugin"))
        assert(sh("cp %q/Books/Mock\\ Series/*.epub %q", RUN, home .. "/Books/On the Kobo/"))
        homes[device] = home
        return home
    end
    local B = homeOf("B")
    if o.prepare then o.prepare(B, sh) end
    for _idx, step in ipairs(o.steps) do
        local device = step:sub(1, 1)
        local home = homeOf(device)
        print("    -- device " .. device .. ", sitting " .. step)
        io.stdout:flush()
        local hidden = o.apart and device ~= "A"
        if hidden then assert(os.rename(RUN .. "/Books", RUN .. "/Books_of_A")) end
        local ok = sh("KO_HOME=%q KOA_RUN=%q KOA_CLOUD=%q KOA_SITTING=%s ./luajit %q 2>&1",
            home .. "/home", home, RUN .. "/cloud", step, FILE)
        if hidden then assert(os.rename(RUN .. "/Books_of_A", RUN .. "/Books")) end
        if o.ended then ok = o.ended(step, ok, B, sh) end
        if not ok then os.exit(1) end
    end
    os.exit(0)
end
