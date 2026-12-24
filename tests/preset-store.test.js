const assert = require("assert")
const fs = require("fs")
const vm = require("vm")

function load(file, imports = {}) {
  let source = fs.readFileSync(file, "utf8")
    .replace(/^\.pragma library\s*$/gm, "")
    .replace(/^\.?import .*$/gm, "")
  const context = { ...imports, console, isFinite, isNaN, JSON, Object, Array, String, Number, Math, Error, RegExp }
  vm.createContext(context)
  vm.runInContext(source, context, { filename: file })
  return context
}

const motion = load("MotionState.js")
const store = load("PresetStore.js", { MotionState: motion })
const lua = load("LuaConfig.js", { MotionState: motion, PresetStore: store })
const state = motion.defaultState()

let result = store.upsert([], "Overshoot", state)
assert.strictEqual(result.ok, true)
assert.strictEqual(store.parse(result.text).ok, true)

const overshoot = JSON.parse(JSON.stringify(state))
overshoot.curves.custom = { p1: [0.2, 1.4], p2: [0.8, -0.2] }
result = store.upsert([], "Overshoot", overshoot)
assert.strictEqual(result.ok, true)

const injected = JSON.parse(JSON.stringify(state))
injected.animations.windows.style = 'fade", hacked = true, style = "'
assert.strictEqual(store.upsert([], "Injected", injected).ok, false)

const invalidCurve = JSON.parse(JSON.stringify(state))
invalidCurve.animations.windows.bezier = "missing"
assert.strictEqual(store.upsert([], "Invalid", invalidCurve).ok, false)

const tooMany = Array.from({ length: 33 }, (_, i) => ({ name: String(i), state }))
assert.strictEqual(store.parse(JSON.stringify(tooMany)).ok, false)

// --- untrusted display strings -------------------------------------------

assert.strictEqual(store.plainName("<b>bold</b>"), " b bold /b ")
assert.strictEqual(store.plainName("Snappy"), "Snappy")
assert.strictEqual(store.plainName(undefined), "")

// --- config size bound ----------------------------------------------------

assert.strictEqual(lua.utf8Length("abc"), 3)
assert.strictEqual(lua.utf8Length("é"), 2)
assert.strictEqual(lua.utf8Length("→"), 3)
assert.strictEqual(lua.utf8Length("\u{1F600}"), 4)

assert.strictEqual(lua.exceedsLimit("-- small file"), false)
const oversized = "-".repeat(1048577)
assert.strictEqual(lua.exceedsLimit(oversized), true)

const refused = lua.readState(oversized)
assert.strictEqual(refused.oversize, true)
assert.strictEqual(refused.found, false)
assert.strictEqual(refused.state, null)

// A file just under the cap is still parsed normally.
const padded = "-- pad\n".repeat(1000) + lua.applyToText("", lua.generateBody(state))
assert.strictEqual(lua.exceedsLimit(padded), false)
assert.strictEqual(lua.readState(padded).found, true)

// --- generated Lua never breaks out of its string literals ----------------

const hostile = JSON.parse(JSON.stringify(state))
hostile.curves['bad", hacked = true, x = "'] = { p1: [0.2, 0.2], p2: [0.8, 0.8] }
hostile.animations.windows.style = 'fade", hacked = true, style = "'
const body = lua.generateBody(hostile)
assert.strictEqual(body.includes("hacked"), false)
assert.strictEqual(lua.readState(lua.applyToText("", body)).error, "")

// Legitimate stock styles and curve names survive the filter.
const styled = JSON.parse(JSON.stringify(state))
styled.animations.windowsIn.style = "popin 87%"
assert.ok(lua.generateBody(styled).includes('style = "popin 87%"'))

// --- keys that are not data ------------------------------------------------
// "__proto__" matches the token charset and, assigned to a plain object,
// replaces its prototype instead of storing a value. "constructor" and
// "prototype" resolve to inherited members that read as truthy, which let an
// unknown leaf past a bare truthiness check.

for (const key of ["__proto__", "constructor", "prototype"]) {
  assert.strictEqual(store.validToken(key), false, key + " must not be a valid token")
  assert.strictEqual(store.parse(JSON.stringify([{ name: key, state }])).ok, false,
                     key + " must not be a valid preset name")
  assert.strictEqual(store.upsert([], key, state).ok, false,
                     key + " must not be upsertable")

  const leafKey = JSON.parse(JSON.stringify(state))
  leafKey.animations = { [key]: { enabled: true } }
  assert.strictEqual(store.validState(leafKey), false, key + " must not pass as a leaf")
}
assert.strictEqual(store.parse(JSON.stringify([{ name: "Real", state }])).ok, true)

// A curve named __proto__ must not become the curves map's prototype.
const proto = lua.readState(
  lua.BEGIN + '\nhl.curve("__proto__", { type = "bezier", points = { { 0.1, 0.2 }, { 0.3, 0.4 } } })\n' + lua.END)
assert.ok(proto.error, "reserved curve names must fail closed")
assert.strictEqual(lua.generateBody({ curves: { __proto__: { p1: [0, 0], p2: [1, 1] } }, animations: {} }).includes("__proto__"), false)

// Reset owns only its insertion, even after someone appends settings.
for (const original of ["", "a", "a\n", "a\n\n", "-- café\r\n"]) {
  const saved = lua.applyToText(original, body)
  assert.strictEqual(lua.applyToText(saved, null), original)
  const suffix = "\nhl.config({})\n"
  const updated = lua.applyToText(saved + suffix, "new")
  assert.strictEqual(lua.applyToText(updated, null), original + suffix)
}
const block = lua.applyToText("", body)
for (const damaged of [lua.BEGIN, lua.END, block + "\n" + block, lua.END + "\n" + lua.BEGIN]) {
  assert.ok(lua.readState(damaged).error)
  assert.strictEqual(lua.applyToText(damaged, null), damaged)
  assert.strictEqual(lua.applyToText(damaged, body), damaged)
}
const quoted = 'local example = "' + lua.BEGIN + '"'
assert.strictEqual(lua.readState(quoted).found, false)

for (const vibe of motion.VIBES) {
  const preset = motion.applyPreset(state, vibe.id)
  const saved = store.upsert([], "Mine", preset)
  assert.ok(saved.ok, vibe.id)
  const loaded = store.parse(saved.text).presets[0].state
  const text = lua.applyToText("", lua.generateBody(loaded))
  const reopened = lua.readState(text)
  assert.strictEqual(reopened.error, "")
  assert.strictEqual(motion.currentVibe(reopened.state), vibe.id)
  const resaved = store.upsert([], "After reopening", reopened.state)
  assert.ok(store.parse(resaved.text).ok)
  assert.strictEqual(lua.generateBody(reopened.state), lua.generateBody(preset))
}

for (const meta of motion.LEAVES) {
  for (const [token] of motion.simpleStylesFor(meta.family) || [])
    assert.ok(motion.stylesFor(meta.family).includes(token), token)
  for (const style of motion.stylesFor(meta.family)) {
    const edited = motion.defaultState()
    edited.animations[meta.leaf].style = style
    const generated = lua.generateBody(edited)
    const read = lua.readState(lua.applyToText("", generated))
    assert.strictEqual(read.error, "", meta.leaf + " " + style)
    assert.strictEqual(lua.generateBody(read.state), generated)
  }
}
for (const bad of ["unexpected()", "hl.animation({leaf='fade', enabled=1})",
                   "hl.animation({leaf='fade', enabled=true, enabled=false})"])
  assert.ok(lua.readState(lua.applyToText("", bad)).error)

const snappy = motion.applyPreset(state, "Snappy")
assert.deepStrictEqual({ ...snappy.animations.workspaces }, {
  enabled: true, speed: 2, bezier: "easeOutQuint", style: "slide"
})
for (const enabled of [false, true]) {
  const old = motion.defaultState()
  old.animations.workspaces = { enabled }
  const saved = store.parse(JSON.stringify([{name: "Legacy", state: old}]))
  const config = lua.readState(lua.applyToText("", 'hl.animation({leaf="workspaces", enabled=' + enabled + '})'))
  for (const repaired of [saved.presets[0].state, config.state]) {
    assert.deepStrictEqual({ ...repaired.animations.workspaces },
                           { enabled, speed: 2, bezier: "easeOutQuint" })
  }
}

// --- settings Omarchy does not ship but Hyprland accepts --------------------

// The shapes used by the Ryoku preset from issue #3.
const ryoku = [
  'hl.curve("ryokuWobble", { type = "bezier", points = { { 0.2, 1.56 }, { 0.4, 1 } } })',
  'hl.animation({ leaf = "windowsIn", enabled = true, speed = 4, bezier = "ryokuWobble", style = "popin 78%" })',
  'hl.animation({ leaf = "workspaces", enabled = true, speed = 15, bezier = "ryokuWobble", style = "slidefadevert 20%" })',
  'hl.animation({ leaf = "monitorAdded", enabled = false })',
  'hl.animation({ leaf = "newerHyprlandLeaf", enabled = true, speed = 3, bezier = "default", style = "swirl 5%" })',
  'hl.animation({ leaf = "specialWorkspaceIn", enabled = true, speed = 3, bezier = "ryokuWobble", style = "slidefadevert 20%" })'
]
const imported = lua.readState(lua.applyToText("", ryoku.join("\n")))
assert.strictEqual(imported.error, "")
const rewritten = lua.generateBody(imported.state).split("\n")
for (const line of ryoku) assert.ok(rewritten.includes(line), "must preserve " + line)
assert.ok(store.parse(store.upsert([], "Ryoku", imported.state).text).ok)
assert.deepStrictEqual([...motion.extraLeaves(imported.state)],
                       ["monitorAdded", "newerHyprlandLeaf", "specialWorkspaceIn"])
assert.deepStrictEqual([...motion.extraLeaves(state)], [])

for (const [leaf, style] of [["windowsIn", "popin 90%"], ["windowsMove", "slide left"], ["windows", "gnomed"],
                             ["layersIn", "popin 86%"], ["workspaces", "slidefade 15%"], ["borderangle", "loop"]])
  assert.ok(motion.validStyle(leaf, style), leaf + " " + style)
for (const [leaf, style] of [["windowsIn", "popin 78"], ["windowsIn", 'popin 78%" }'], ["windowsIn", "slide\n"],
                             ["workspaces", "popin 80%"], ["fadeIn", "slide"], ["zoomFactor", "slide"],
                             ["other", 'x"'], ["windowsIn", 5]])
  assert.strictEqual(motion.validStyle(leaf, style), false, leaf + " " + style)
for (const leaf of ["", "a b", 'a"', "__proto__", "constructor", "1a"])
  assert.strictEqual(motion.leafMeta(leaf), null, leaf)

// An extra leaf means the state is no longer exactly a built-in preset.
const extended = motion.applyPreset(state, "Snappy")
extended.animations.specialWorkspace = { enabled: false }
assert.strictEqual(motion.currentVibe(extended), "")

// Enabling a bare leaf supplies what Hyprland requires, without replacing values.
motion.enableLeaf(extended.animations.specialWorkspace, true)
assert.deepStrictEqual({ ...extended.animations.specialWorkspace }, { enabled: true, speed: 2, bezier: "default" })
motion.enableLeaf(extended.animations.windowsIn, true)
assert.strictEqual(extended.animations.windowsIn.bezier, "easeOutQuint")

// Values we would not offer stay selectable instead of being lost.
assert.ok(motion.styleOptions("windows", "popin 78%").includes("popin 78%"))
assert.ok(motion.simpleStyleOptions("windows", "popin 78%").includes("popin 78%"))
assert.strictEqual(motion.simpleStyleToken("windows", "popin 78%"), "popin 78%")
assert.strictEqual(motion.simpleStyleToken("windows", "Plain"), "")

// Curves use Hyprland's own y range, and the plot always contains the handles.
for (const [y, ok] of [[-1, true], [2, true], [-1.01, false], [2.01, false]])
  assert.strictEqual(store.validPoint([0.5, y]), ok, "y " + y)
assert.deepStrictEqual({ ...motion.curveView(0, 1) }, { lo: -0.25, hi: 1.25 })
assert.deepStrictEqual({ ...motion.curveView(-1, 1.56) }, { lo: -1, hi: 1.56 })

// --- animations switched off -------------------------------------------------

assert.strictEqual(motion.animationsOff('{"option": "animations:enabled", "bool": false, "set": true }'), true)
assert.strictEqual(motion.animationsOff('{"option": "animations:enabled", "int": 0, "set": true }'), true)
assert.strictEqual(motion.animationsOff('{"option": "animations:enabled", "bool": true, "set": true }'), false)
for (const unknown of ["", "no such option", "null"])
  assert.strictEqual(motion.animationsOff(unknown), false, unknown)

// --- preset management ---------------------------------------------------------

const two = store.upsert(store.upsert([], "A", state).presets, "B", state).presets
const names = (r) => Array.from(r.presets, (p) => p.name)
assert.deepStrictEqual(names(store.rename(two, "A", " C ")), ["C", "B"])
assert.deepStrictEqual(names(store.rename(two, "A", "A")), ["A", "B"])
assert.strictEqual(store.rename(two, "A", "B").ok, false)
assert.strictEqual(store.rename(two, "missing", "C").ok, false)
for (const bad of ["", "  ", "__proto__", "x".repeat(49)])
  assert.strictEqual(store.rename(two, "A", bad).ok, false, bad)
assert.deepStrictEqual(names(store.remove(two, "A")), ["B"])
assert.strictEqual(store.remove(two, "missing").ok, false)
assert.deepStrictEqual(names({ presets: two }), ["A", "B"], "inputs are not modified")
const none = store.remove(store.remove(two, "A").presets, "B")
assert.strictEqual(store.parse(none.text).ok, true)

// --- restore preview -------------------------------------------------------------

const diff = (a, b) => Array.from(lua.diffLines(a, b), (d) => d.op + d.text)
assert.deepStrictEqual(diff("a\nb\nc", "a\nb\nc"), [])
assert.deepStrictEqual(diff("a\nb\nc\nd", "a\nx\nc\ny\nd"), ["-b", "+x", "+y"])
assert.deepStrictEqual(diff("a\nmine", "a"), ["-mine"])
const lines = (tag) => Array.from({ length: 1500 }, (_, i) => tag + i).join("\n")
assert.strictEqual(diff(lines("a"), lines("b")).length, 3000)

// --- preview model ---------------------------------------------------------------

// Every leaf maps to a scene that exists, and playing it uses real settings.
for (const leaf of [...motion.LEAVES.map((m) => m.leaf), ...Object.keys(motion.EXTRA_LEAVES), "unknownLeaf"])
  assert.ok(motion.SCENES[motion.sceneFor(leaf)], leaf)
assert.strictEqual(motion.motionFor(state, "windowsIn").ms, 410)
assert.strictEqual(motion.motionFor(state, "windowsMove").ms, 379, "unset leaves inherit")
assert.strictEqual(motion.motionFor(state, "specialWorkspaceIn").ms, 0, "off is inherited too")
assert.strictEqual(motion.motionFor(state, "global").curve, motion.DEFAULT_CURVE)

const offstage = (...args) => ({ ...motion.offstage(...args) })
assert.deepStrictEqual(offstage("popin 87%", "right", false), { scaleX: 0.87, scaleY: 0.87, edge: "" })
assert.deepStrictEqual(offstage("", "right", false), { scaleX: 0, scaleY: 0, edge: "" })
assert.deepStrictEqual(offstage("slide", "right", false), { scaleX: 1, scaleY: 1, edge: "right" })
assert.deepStrictEqual(offstage("slide bottom", "right", false), { scaleX: 1, scaleY: 1, edge: "bottom" })
assert.deepStrictEqual(offstage("gnomed", "right", false), { scaleX: 1, scaleY: 0, edge: "" })
assert.deepStrictEqual(offstage("fade", "top", true), { scaleX: 1, scaleY: 1, edge: "" })
assert.deepStrictEqual({ ...motion.workspaceMotion("slidefadevert 20%") }, { vertical: true, distance: 0.2, fade: true })
assert.deepStrictEqual({ ...motion.workspaceMotion("slide") }, { vertical: false, distance: 1, fade: false })

// A sparse saved preset is filled in without touching the original.
const sparse = { curves: { linear: { p1: [0, 0], p2: [1, 1] } }, animations: { fade: { enabled: false } } }
const filled = motion.completed(sparse)
assert.strictEqual(filled.animations.fade.enabled, false)
assert.ok(filled.animations.windowsIn && filled.curves.quick)
filled.curves.linear.p1[0] = 0.5
assert.strictEqual(sparse.curves.linear.p1[0], 0)

// Applying a saved preset keeps the curves it does not have.
const drawn = motion.defaultState()
drawn.curves.mine = { p1: [0.1, 0.2], p2: [0.3, 0.4] }
drawn.curves.shared = { p1: [0, 0], p2: [1, 1] }
const setup = motion.defaultState()
setup.curves.shared = { p1: [0.5, 0.5], p2: [0.6, 0.6] }
setup.animations.windows = { enabled: true, speed: 7, bezier: "shared" }
const applied = motion.applySaved(drawn, setup)
assert.deepStrictEqual([...applied.curves.mine.p1], [0.1, 0.2])
assert.deepStrictEqual([...applied.curves.shared.p1], [0.5, 0.5])
assert.strictEqual(applied.animations.windows.speed, 7)
assert.strictEqual(lua.readState(lua.applyToText("", lua.generateBody(applied))).error, "")
applied.curves.mine.p1[0] = 0.9
assert.strictEqual(drawn.curves.mine.p1[0], 0.1, "inputs are not modified")

// The preset still counts as the one in use, until something else differs.
const setupBody = lua.generateBody(motion.completed(setup))
assert.strictEqual(lua.matchesSaved(lua.generateBody(applied), setupBody), true)
applied.curves.shared.p1[0] = 0.4
assert.strictEqual(lua.matchesSaved(lua.generateBody(applied), setupBody), false)
assert.strictEqual(lua.matchesSaved(lua.generateBody(drawn), setupBody), false)
const moreLeaves = motion.applySaved(drawn, setup)
moreLeaves.animations.specialWorkspace = { enabled: false }
assert.strictEqual(lua.matchesSaved(lua.generateBody(moreLeaves), setupBody), false)

// Never past the number of curves that can be read back.
const full = motion.defaultState()
for (let i = 0; Object.keys(full.curves).length < motion.MAX_CURVES; i++)
  full.curves["c" + i] = { p1: [0, 0], p2: [1, 1] }
assert.ok(motion.applySaved(full, motion.defaultState()))
assert.strictEqual(motion.applySaved(full, setup), null)

// --- styles Hyprland accepts -------------------------------------------------------

// Port of CHyprAnimationManager::styleValidInConfigVar.
function hyprlandAccepts(leaf, style) {
  if (style === "") return true
  const percent = () => !style.includes("%") || /^\s*\d/.test(style.slice(style.lastIndexOf(" ")))
  if (leaf.startsWith("window"))
    return style.startsWith("slide") || /^gnomed?$/.test(style) || (style.startsWith("popin") && percent())
  if (/^(workspaces|specialWorkspace)/.test(leaf))
    return style === "fade" || (style.startsWith("slide") && percent())
  if (leaf.endsWith("angle")) return style === "loop" || style === "once"
  if (leaf.startsWith("layers"))
    return style === "fade" || style.startsWith("slide") || (style.startsWith("popin") && percent())
  return false
}
for (const leaf of [...motion.LEAVES.map((m) => m.leaf), ...Object.keys(motion.EXTRA_LEAVES)]) {
  const { family } = motion.leafMeta(leaf)
  const simple = (motion.simpleStylesFor(family) || []).map((pair) => pair[0])
  for (const style of [...motion.stylesFor(family), ...simple])
    assert.ok(hyprlandAccepts(leaf, style), `${leaf} offers "${style}"`)
}
for (const { id } of motion.VIBES)
  for (const [leaf, entry] of Object.entries(motion.applyPreset(motion.defaultState(), id).animations))
    assert.ok(hyprlandAccepts(leaf, entry.style || ""), `${id} sets ${leaf} to "${entry.style}"`)

// Styles earlier versions offered still load, as the closest accepted one.
const outdated = motion.defaultState()
outdated.animations.windows.style = "fade"
outdated.animations.windowsIn.style = "popin 87% fade"
outdated.animations.windowsOut.style = "slide fade"
outdated.animations.workspaces.style = "swipe"
const upgradedRead = lua.readState(lua.applyToText("", lua.generateBody(outdated)))
assert.strictEqual(upgradedRead.error, "")
assert.strictEqual(upgradedRead.upgraded, true)
const styleOf = (leaf) => upgradedRead.state.animations[leaf].style
assert.deepStrictEqual(["windows", "windowsIn", "windowsOut", "workspaces"].map(styleOf),
                       ["", "popin 87%", "slide", "slide"])
assert.strictEqual(lua.readState(lua.applyToText("", lua.generateBody(upgradedRead.state))).upgraded, false)
assert.strictEqual(store.parse(JSON.stringify([{ name: "Old", state: outdated }])).presets[0].state.animations.workspaces.style, "slide")

// --- defaults of the installed Omarchy ----------------------------------------------

// Runs last: it replaces the built-in defaults.
const shipped = `hl.config({ decoration = { rounding = 0 } })
hl.curve("quick", { type = "bezier", points = { { 0.2, 0 }, { 0.1, 1 } } })
  hl.animation({ leaf = "border", enabled = true, speed = 99, bezier = "default" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 3.28, bezier = "easeOutQuint", style = "popin 87%" })  -- note
hl.animation({ leaf = "workspaces", enabled = false })
hl.animation({ leaf = "monitorAdded", enabled = false })
`
assert.strictEqual(lua.readStock("hl.config({})"), null)
assert.strictEqual(lua.readStock('hl.animation({ leaf = "windows", enabled = maybe })'), null)
assert.strictEqual(lua.readStock('hl.animation({ leaf = "windows", enabled = true, speed = 999, bezier = "default" })'), null)
motion.useStock(lua.readStock(shipped))
const stock = motion.defaultState()
assert.strictEqual(stock.animations.windowsIn.speed, 3.28)
assert.strictEqual(stock.animations.border.speed, 5.39, "indented lines are inside something else")
assert.strictEqual(stock.animations.workspaces.speed, 2, "keeps a speed for turning it on")
assert.strictEqual(stock.animations.monitorAdded, undefined)
assert.strictEqual(stock.curves.quick.p1[0], 0.2)
assert.strictEqual(motion.currentVibe(stock), "Balanced")
assert.strictEqual(motion.applyPreset(stock, "Snappy").animations.windowsIn.speed, 1.64)

console.log("preset-store tests passed")
