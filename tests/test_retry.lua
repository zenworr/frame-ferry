local mock = dofile("tests/mp_mock.lua")
local function player(recovery_timeout, cookies_browser, cookies_initial)
    local p = mock("config/mpv/scripts/youtube.lua", {
        options = {
            cookies_browser = cookies_browser or "chromium:test",
            cookies_initial = cookies_initial,
            recovery_timeout = recovery_timeout,
        },
    })
    function p.load(url, raw)
        p.properties.path = url
        p.properties["options/ytdl-raw-options"] = raw or { ["format-sort"] = "res:2160" }
        p.properties["file-local-options/ytdl-raw-options"] = nil
        p.properties["file-local-options/start"] = nil
        p.hook("on_load", 5)
    end
    function p.result(stderr, stdout)
        p.observe(
            "user-data/mpv/ytdl/json-subprocess-result",
            { status = stdout and 1, stderr = stderr, stdout = stdout }
        )
        p.hook("on_load", 15)
    end
    function p.finish(reason)
        p.fire("end-file", { reason = reason })
        p.hook("on_after_end_file")
    end
    function p.loaded()
        p.fire("file-loaded")
    end
    function p.timeout()
        local t = p.timers[#p.timers]
        assert(not t.killed)
        p.clock = p.clock + t.seconds
        t.fn()
        p.finish("stop")
    end
    function p.route()
        return p.properties["user-data/youtube-quality/route"]
    end
    return p
end

local url = "https://www.youtube.com/watch?v=example"
local a, b = player(), player()
for _, route in ipairs({ "primary", "authenticated", "token", "hls", "fallback" }) do
    a.load(url)
    assert(a.route() == route)
    local raw = a.properties["file-local-options/ytdl-raw-options"]
    assert(raw["frameferry-route"] == route and raw["format-sort"] == "res:2160")
    assert(a.properties["options/ytdl-raw-options"]["frameferry-route"] == nil)
    assert(tonumber(raw["frameferry-timeout"]) < a.timers[#a.timers].seconds)
    if route == "authenticated" or route == "token" then
        assert(raw["cookies-from-browser"]:match("^chromium:"))
    else
        assert(raw["cookies-from-browser"] == nil)
    end
    a.finish("error")
end
a.load(url)
a.loaded()
assert(a.route() == "error" and a.overlay.shown and a.properties.pause)
assert(a.properties["user-data/youtube-quality/slate"], "failure screen exposes a play button")
assert(a.properties["file-local-options/ytdl"] == nil, "failure screen unloads the extraction hook")
local count = #a.commands
a.finish("error")
assert(#a.commands == count, "retry loop after failure screen")
a.load(url)
assert(a.route() == "primary" and not a.overlay.shown and a.properties.pause == false)
a.finish("stop")
assert(#a.commands == count, "manual stop caused recovery")

b.load(url)
assert(b.route() == "primary", "retry state leaked between players")
b.loaded()
assert(b.timers[#b.timers].killed)
assert(not b.properties["user-data/youtube-quality/loading"])
b.observe("video-params", { w = 3840, h = 1920 })
assert(b.properties["user-data/youtube-quality/badge"] == "4K")
local messages = #b.messages
b.observe("video-params", { w = 3840, h = 1920 })
assert(#b.messages == messages, "duplicate playback notice")
b.observe("video-params", { w = 1920, h = 960 })
assert(b.properties["user-data/youtube-quality/badge"] == "960p")
b.finish("eof")
assert(#b.commands == 0)
b.load("/tmp/local.mp4")
assert(not b.properties["user-data/youtube-quality/active"])
assert(not b.properties["user-data/youtube-quality/slate"])
assert(b.route() == "", "route leaked to local media")

local c = player()
c.load(url)
c.result("ERROR: Sign in to confirm your age")
c.finish("error")
for _, route in ipairs({ "authenticated", "token", "hls", "fallback" }) do
    c.load(url)
    assert(c.route() == route)
    assert(c.properties["file-local-options/ytdl-raw-options"]["cookies-from-browser"])
    c.finish("error")
end

local d = player()
for _, route in ipairs({ "primary", "authenticated", "token", "fallback" }) do
    d.load(url)
    assert(d.route() == route)
    d.timeout()
    assert(d.commands[#d.commands - 1][1] == "stop")
    assert(d.commands[#d.commands - 1][2] == "keep-playlist")
end
d.load(url)
assert(d.route() == "error")
local total = 0
for _, t in ipairs(d.timers) do
    total = total + t.seconds
end
assert(total <= 30, "startup budget exceeded")

for _, limit in ipairs({ 10, 60, 300 }) do
    local configured = player(limit)
    for _, route in ipairs({ "primary", "authenticated", "token", "fallback" }) do
        configured.load(url)
        assert(configured.route() == route)
        assert(
            configured.properties["file-local-options/network-timeout"] == nil,
            "startup policy changed the playback timeout"
        )
        configured.timeout()
    end
    configured.load(url)
    assert(configured.route() == "error")
    assert(math.abs(configured.clock - 29 * limit / 30) < 0.001, "configured route budgets were not used")
    local expired = player(limit)
    expired.load(url)
    expired.clock = limit
    expired.finish("error")
    expired.load(url)
    assert(expired.route() == "error", "configured recovery deadline was not used")
end

for _, case in ipairs({
    { "", false, nil, "token" },
    { "chromium:test", false, nil, "authenticated" },
    { "chromium:test", true, nil, "token" },
    { "chromium:test", false, { cookies = "fixture.txt" }, "token" },
}) do
    for _, failure in ipairs({ "error", "timeout" }) do
        local p = player(nil, case[1], case[2])
        p.load(url, case[3])
        if failure == "timeout" then
            p.timeout()
        else
            p.finish("error")
        end
        p.load(url, case[3])
        assert(p.route() == case[4], "route did not honor cookie settings after " .. failure)
    end
end

local e = player()
e.load(url)
e.keys["Alt+q"]()
e.finish("stop")
e.load(url)
assert(e.route() == "fallback", "quick fallback did not bypass quality attempts")
e.finish("stop")
e.load(url)
e.result("YouTube post-live DASH fragments lack reliable timing")
e.finish("error")
e.load(url)
assert(e.route() == "hls", "unsupported DASH did not skip to HLS")
e.finish("error")
e.load(url)
assert(e.route() == "fallback")
e.finish("stop")
e.load(url, { ["cookies-from-browser"] = "chromium:test" })
e.finish("error")
e.load(url)
assert(e.route() == "token", "explicit cookies caused a duplicate authenticated attempt")

local retry = player()
retry.load(url)
retry.keys["Ctrl+r"]()
retry.finish("stop")
retry.load(url)
assert(retry.route() == "primary", "manual retry skipped the fresh primary attempt")
retry.keys["Ctrl+r"]()
local before_quit = #retry.commands
retry.finish("quit")
assert(#retry.commands == before_quit, "quit started another extraction")

local position = player()
position.load(url)
position.loaded()
position.observe("time-pos", 30)
position.properties.duration = 60
position.properties["demuxer-via-network"] = true
position.properties.pause = true
position.keys["Ctrl+r"]()
position.finish("stop")
position.load(url)
assert(position.properties["file-local-options/start"] == "30", "manual retry lost playback position")
position.loaded()
position.observe("time-pos", 42)
position.finish("error")
for _, route in ipairs({ "authenticated", "token", "hls", "fallback" }) do
    position.load(url)
    assert(position.route() == route)
    if route == "authenticated" then
        position.loaded()
    end
    position.finish("error")
end
position.load(url)
position.loaded()
position.keys["Ctrl+r"]()
position.finish("stop")
position.load(url)
assert(position.properties["file-local-options/start"] == "42", "retry after the error screen lost playback position")
position.finish("stop")
position.load(url)
assert(position.properties["file-local-options/start"] == nil, "position leaked into a new load")

local f = player()
f.load(url)
f.result("YouTube post-live DASH fragments lack reliable timing")
f.keys["Ctrl+b"]()
f.finish("stop")
f.load(url)
f.loaded()
assert(f.route() == "browser", "browser request was replaced by automatic recovery")
assert(f.overlay.data:find("Continue in browser", 1, true))
local g = player()
g.load(url .. "&t=1#old")
g.loaded()
g.observe("time-pos", 54)
g.properties.duration = 1800
g.properties["demuxer-via-network"] = true
g.finish("error")
g.load(url .. "&t=1#old")
assert(g.properties["file-local-options/start"] == "54", "recovery lost playback position")
g.loaded()
g.keys["Ctrl+b"]()
assert(g.properties.pause, "browser fallback did not pause playback")
assert(g.async_commands[#g.async_commands].args[2] == url .. "&t=54", "browser lost VOD position")
assert(g.commands[#g.commands][1] == "quit", "successful browser handoff left mpv open")

local zero = player()
zero.load(url)
zero.loaded()
zero.properties.duration = 1800
zero.observe("time-pos", 0)
zero.keys["Ctrl+b"]()
assert(zero.async_commands[#zero.async_commands].args[2] == url .. "&t=0", "browser kept an old timestamp at zero")
assert(zero.commands[#zero.commands][1] == "quit", "browser handoff at zero left mpv open")

local browser_failure = mock("config/mpv/scripts/youtube.lua", { async_status = 1 })
browser_failure.properties.path = url
browser_failure.hook("on_load", 5)
browser_failure.fire("file-loaded")
browser_failure.bindings["youtube-browser"]()
assert(#browser_failure.commands == 0, "failed browser launch closed mpv")
assert(browser_failure.messages[#browser_failure.messages][1] == "Could not open the browser")

for _, late in ipairs({ false, true }) do
    local retained = player()
    retained.load(url)
    retained.timeout()
    retained.load(url)
    retained.result("yt-dlp-mpv: limited authenticated formats; try token route", "{}")
    retained.clock = 11
    retained.finish("error")
    retained.load(url)
    assert(retained.route() == "token")
    retained.timeout()
    retained.load(url)
    assert(retained.route() == "hls")
    retained.timeout()
    if late then
        retained.clock = 22.5
    end
    retained.load(url)
    if not late then
        assert(retained.route() == "retained", "earlier stream was discarded")
        local candidate = retained.properties["file-local-options/ytdl-raw-options"]["frameferry-candidate"]
        assert(type(candidate) == "string")
        assert(retained.timers[#retained.timers].seconds == 2)
        retained.timeout()
        assert(not io.open(candidate), "candidate file leaked after failure")
        retained.load(url)
    end
    assert(retained.route() == "fallback", "retained stream took priority over fresh fallback without enough time")
    assert(retained.timers[#retained.timers].seconds == 7, "fresh fallback lost its reserve")
    retained.timeout()
    retained.load(url)
    assert(retained.route() == "error" and retained.clock <= 30, "retained stream extended the load budget")
end

local REDUCED = "yt-dlp-mpv: only a reduced combined stream; try HLS"
local DELAYED = "yt-dlp-mpv: media availability exceeds this route's budget; try HLS"
local function budget(p)
    return p.timers[#p.timers].seconds
end
local function candidate(p)
    return p.properties["file-local-options/ytdl-raw-options"]["frameferry-candidate"]
end

-- A YouTube ad delay that does not fit a route goes straight to HLS instead of repeating the wait.
for _, delayed_route in ipairs({ "primary", "authenticated", "token" }) do
    local p = player()
    for _ = 1, 3 do
        p.load(url)
        if p.route() == delayed_route then
            break
        end
        p.finish("error")
    end
    assert(p.route() == delayed_route)
    p.result(DELAYED)
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls", "delay on " .. delayed_route .. " did not go to HLS")
end

-- The reported incident: a 360p token result does not stop the ladder before selected-quality HLS.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "token")
    p.result(REDUCED, "{}")
    assert(p.properties["stream-open-filename"] == "memory://", "reduced result was opened")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls", "reduced token result stopped the ladder")
    assert(candidate(p) == nil)
    p.loaded()
    assert(p.timers[#p.timers].killed)
    local commands = #p.commands
    p.finish("eof")
    assert(#p.commands == commands)
end

-- The reduced stream plays last, after the fresh fallback with its full 7 seconds, using the remaining time.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls")
    p.timeout()
    p.load(url)
    assert(p.route() == "fallback" and budget(p) == 7, "fallback lost time to the reduced stream")
    p.timeout()
    p.load(url)
    assert(p.route() == "reduced", "reduced stream was not played after the fallback failed")
    local path = candidate(p)
    assert(
        type(path) == "string" and p.properties["file-local-options/ytdl-raw-options"]["cookies-from-browser"] == nil
    )
    assert(p.clock + budget(p) == 30, "reduced stream did not get the remaining time")
    p.loaded()
    assert(not io.open(path), "reduced stream file leaked")
end

-- A failed reduced stream ends at the error screen, within the deadline.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "fallback")
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced")
    p.timeout()
    p.load(url)
    assert(p.route() == "error" and p.clock <= 30)
end

-- No time left after the fallback: error screen, no replay.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.clock = 23
    p.finish("error")
    p.load(url)
    assert(p.route() == "fallback")
    p.clock = 29.5
    p.finish("error")
    p.load(url)
    assert(p.route() == "error", "reduced stream started without time")
end

-- Alt+q still gets the fresh fallback first and keeps the reduced stream as the last resort.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.keys["Alt+q"]()
    p.finish("stop")
    p.load(url)
    assert(p.route() == "fallback")
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced")
end

-- Ctrl+r and a quality change drop the reduced stream.
for _, action in ipairs({ "retry", "quality" }) do
    local p = player()
    p.properties["ytdl-format"] = "bestvideo[height<=?2160]+bestaudio/best[height<=?2160]"
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    if action == "retry" then
        p.load(url)
        p.keys["Ctrl+r"]()
        p.finish("stop")
    else
        p.properties["ytdl-format"] = "bestvideo[height<=?720]+bestaudio/best[height<=?720]"
    end
    p.load(url)
    assert(p.route() == "primary")
    for _ = 1, 4 do
        p.finish("error")
        p.load(url)
        assert(p.route() ~= "reduced", "reduced stream leaked after " .. action)
    end
end

-- The deadline holds at scaled limits on the reduced-stream path.
for _, limit in ipairs({ 10, 30, 300 }) do
    local p = player(limit)
    p.load(url)
    p.timeout()
    for _ = 1, 8 do
        p.load(url)
        if p.route() == "error" then
            break
        end
        assert(p.clock + budget(p) <= limit + 1e-9, "route exceeds the deadline at " .. limit)
        if p.route() == "token" then
            p.result(REDUCED, "{}")
            p.finish("error")
        else
            p.timeout()
        end
    end
    assert(p.route() == "error" and p.clock <= limit + 1e-9)
end

-- A signed-in candidate and a reduced token stream are both kept, each in its old place.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result("yt-dlp-mpv: limited authenticated formats; try token route", "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "token")
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls")
    p.finish("error")
    p.load(url)
    assert(p.route() == "retained" and budget(p) == 2, "signed-in replay lost its place or timing")
    p.finish("error")
    p.load(url)
    assert(p.route() == "fallback" and budget(p) == 7)
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced", "signed-in candidate blocked the reduced stream")
end

-- Two pending replays must not leave HLS with a zero or negative timeout.
do
    local p = player()
    p.load(url)
    p.timeout()
    p.load(url)
    p.result("yt-dlp-mpv: limited authenticated formats; try token route", "{}")
    p.finish("error")
    p.load(url)
    p.clock = 20
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls" and budget(p) == 1, "two reserves starved HLS")
end

-- HLS reserves enough time to try the reduced stream after the full fallback budget.
do
    local p = player()
    p.load(url)
    p.timeout()
    p.load(url)
    p.timeout()
    p.load(url)
    assert(p.route() == "token")
    p.clock = 18
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls" and budget(p) == 3, "HLS did not preserve the reduced-stream reserve")
    p.timeout()
    p.load(url)
    assert(p.route() == "fallback" and budget(p) == 7, "fallback lost its full budget")
    p.timeout()
    p.load(url)
    assert(p.route() == "reduced" and budget(p) == 2, "reduced stream was starved by timed-out routes")
end

-- The minimum is checked when the reduced replay starts.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.clock = 23
    p.finish("error")
    p.load(url)
    assert(p.route() == "fallback")
    p.clock = 28.99
    p.finish("error")
    p.clock = 29.25
    p.load(url)
    assert(p.route() == "error", "reduced replay started below its minimum")
end

-- A stall after the reduced stream played ends at the error screen; the fallback is not tried again.
do
    local p = player()
    p.properties.duration = 600
    p.properties["demuxer-via-network"] = true
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced")
    p.loaded()
    p.observe("time-pos", 65)
    p.timers[1].killed = false
    p.properties["paused-for-cache"] = true
    for _ = 1, 12 do
        p.clock = p.clock + 1
        p.timers[1].fn()
    end
    p.finish("stop")
    p.load(url)
    assert(p.route() == "error", "stall after the reduced stream retried another route: " .. p.route())
end

-- A fallback that plays and then stalls still gets the reduced stream.
do
    local p = player()
    p.properties.duration = 600
    p.properties["demuxer-via-network"] = true
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "fallback")
    p.loaded()
    p.observe("time-pos", 40)
    p.timers[1].killed = false
    p.properties["paused-for-cache"] = true
    for _ = 1, 12 do
        p.clock = p.clock + 1
        p.timers[1].fn()
    end
    p.finish("stop")
    p.load(url)
    assert(p.route() == "reduced", "reduced stream discarded when the fallback stalled: " .. p.route())
    assert(p.properties["file-local-options/start"] == "40")
end

-- HLS or the signed-in replay can play and then stall; the reduced stream is still available afterwards.
for _, playing in ipairs({ "hls", "retained" }) do
    local p = player()
    p.properties.duration = 600
    p.properties["demuxer-via-network"] = true
    p.load(url)
    p.finish("error")
    p.load(url)
    if playing == "retained" then
        p.result("yt-dlp-mpv: limited authenticated formats; try token route", "{}")
    end
    p.finish("error")
    p.load(url)
    assert(p.route() == "token")
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    if playing == "retained" then
        p.finish("error")
        p.load(url)
    end
    assert(p.route() == playing)
    p.loaded()
    p.observe("time-pos", 65)
    p.timers[1].killed = false
    p.properties["paused-for-cache"] = true
    for _ = 1, 12 do
        p.clock = p.clock + 1
        p.timers[1].fn()
    end
    p.finish("stop")
    p.load(url)
    assert(p.route() == "fallback", playing .. " stall skipped the fallback: " .. p.route())
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced", "reduced stream lost after " .. playing .. " played and stalled")
end

-- The reduced stream's file closes when the item ends normally or is stopped.
for _, reason in ipairs({ "eof", "stop" }) do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result(REDUCED, "{}")
    p.finish("error")
    p.load(url)
    assert(p.route() == "hls")
    p.loaded()
    p.finish(reason)
    p.load(url)
    for _ = 1, 5 do
        p.finish("error")
        p.load(url)
        assert(p.route() ~= "reduced", "reduced stream outlived its item after " .. reason)
    end
end

-- A signed-in result from late extraction is not kept, as before; only the new reduced marker is.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "authenticated")
    p.observe("user-data/mpv/ytdl/json-subprocess-result", {
        status = 1,
        stderr = "yt-dlp-mpv: limited authenticated formats; try token route",
        stdout = "{}",
    })
    p.hook("on_load_fail", 15)
    p.finish("error")
    for _, route in ipairs({ "token", "hls", "fallback" }) do
        p.load(url)
        assert(p.route() == route, "late signed-in result changed the ladder: " .. p.route())
        p.finish("error")
    end
end

-- Results that mpv extracts only after the first open fails are handled the same way.
do
    local p = player()
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.observe("user-data/mpv/ytdl/json-subprocess-result", { status = 1, stderr = REDUCED, stdout = "{}" })
    p.hook("on_load_fail", 15)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    p.finish("error")
    p.load(url)
    assert(p.route() == "reduced", "reduced result from on_load_fail was lost")
end

for _, change in ipairs({ "item", "quality" }) do
    local p = player()
    p.properties["playlist/0/id"] = "1"
    p.properties["ytdl-format"] = "best[height<=?2160]"
    p.load(url)
    p.finish("error")
    p.load(url)
    p.result("yt-dlp-mpv: limited authenticated formats; try token route", "{}")
    p.finish("error")
    if change == "item" then
        p.properties["playlist/0/id"] = "2"
    else
        p.properties["ytdl-format"] = "best[height<=?720]"
    end
    p.load(url)
    assert(p.route() == "primary", "pending recovery leaked into a new item or quality choice")
    p.keys["Alt+q"]()
    p.finish("stop")
    p.load(url)
    assert(p.route() == "fallback", "old candidate survived an item or quality change")
end

for _, other in ipairs({ "https://example.org/video", "https://youtube.com.evil.test/video", "/tmp/video.mp4" }) do
    local p = player()
    p.load(other)
    p.finish("error")
    assert(#p.commands == 0, "policy applied to unrelated media")
    for _, timer in ipairs(p.timers) do
        assert(timer.killed, "unrelated media started a recovery timer")
    end
end
print("YouTube routes, UI state, cancellation, deadlines, cookies, and position: passed")
