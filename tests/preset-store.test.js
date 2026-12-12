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

console.log("preset-store tests passed")
