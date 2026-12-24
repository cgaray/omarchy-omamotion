// OmaMotion data model: Omarchy's stock curves and animation leaves,
// Hyprland style options per leaf family, and built-in presets.
//
// Everything here mirrors /usr/share/omarchy/default/hypr/looknfeel.lua
// (the stock Omarchy 4 look and feel) plus the animation style matrix from
// https://wiki.hypr.land/Configuring/Advanced-and-Cool/Animations/
.pragma library

// Stock Omarchy bezier curves. points = [[x1,y1],[x2,y2]].
var STOCK_CURVES = {
    "easeOutQuint": { p1: [0.23, 1], p2: [0.32, 1] },
    "easeInOutCubic": { p1: [0.65, 0.05], p2: [0.36, 1] },
    "linear": { p1: [0.0, 0], p2: [1.0, 1] },
    "almostLinear": { p1: [0.5, 0.5], p2: [0.75, 1.0] },
    "quick": { p1: [0.15, 0], p2: [0.1, 1] }
}

var CURVE_KINDS = ["default"].concat(Object.keys(STOCK_CURVES))

function isEditableCurve(name) {
    return Object.prototype.hasOwnProperty.call(STOCK_CURVES, name)
}

// Animation leaves exactly as Omarchy ships them (leaf -> stock values).
// family drives which styles are legal; group drives UI sectioning.
var LEAVES = [
    { leaf: "global",        family: "global",      group: "Global",      enabled: true,  speed: 10,   bezier: "default" },
    { leaf: "border",        family: "fade",        group: "Chrome",      enabled: true,  speed: 5.39, bezier: "easeOutQuint" },
    { leaf: "windows",       family: "windows",     group: "Windows",     enabled: true,  speed: 3.79, bezier: "easeOutQuint", style: "" },
    { leaf: "windowsIn",     family: "windows",     group: "Windows",     enabled: true,  speed: 4.1,  bezier: "easeOutQuint", style: "popin 87%" },
    { leaf: "windowsOut",    family: "windows",     group: "Windows",     enabled: true,  speed: 1.49, bezier: "linear",       style: "popin 87%" },
    { leaf: "fadeIn",        family: "fade",        group: "Fades",       enabled: true,  speed: 1.73, bezier: "almostLinear" },
    { leaf: "fadeOut",       family: "fade",        group: "Fades",       enabled: true,  speed: 1.46, bezier: "almostLinear" },
    { leaf: "fade",          family: "fade",        group: "Fades",       enabled: true,  speed: 3.03, bezier: "quick" },
    { leaf: "fadeSwitch",    family: "fadeSwitch",  group: "Fades",       enabled: false },
    { leaf: "layers",        family: "layers",      group: "Layers",      enabled: true,  speed: 3.81, bezier: "easeOutQuint", style: "" },
    { leaf: "layersIn",      family: "layers",      group: "Layers",      enabled: true,  speed: 4,    bezier: "easeOutQuint", style: "fade" },
    { leaf: "layersOut",     family: "layers",      group: "Layers",      enabled: true,  speed: 1.5,  bezier: "linear",       style: "fade" },
    { leaf: "fadeLayersIn",  family: "fade",        group: "Layers",      enabled: true,  speed: 1.79, bezier: "almostLinear" },
    { leaf: "fadeLayersOut", family: "fade",        group: "Layers",      enabled: true,  speed: 1.39, bezier: "almostLinear" },
    { leaf: "workspaces",    family: "workspaces",  group: "Workspaces",  enabled: false, speed: 2, bezier: "easeOutQuint" }
]

var GROUP_ORDER = ["Global", "Windows", "Layers", "Fades", "Workspaces", "Chrome", "Other"]

// Leaves Hyprland supports but Omarchy does not set. They inherit from their
// parent, so they are never part of the default state: OmaMotion shows and
// preserves them only when the managed block or a preset already has them.
var EXTRA_LEAVES = {
    "windowsMove":         { family: "windows",    group: "Windows" },
    "fadeLayers":          { family: "fade",       group: "Layers" },
    "fadeShadow":          { family: "fade",       group: "Fades" },
    "fadeGlow":            { family: "fade",       group: "Fades" },
    "fadeDim":             { family: "fade",       group: "Fades" },
    "fadePopups":          { family: "fade",       group: "Fades" },
    "fadePopupsIn":        { family: "fade",       group: "Fades" },
    "fadePopupsOut":       { family: "fade",       group: "Fades" },
    "fadeDpms":            { family: "fade",       group: "Fades" },
    "workspacesIn":        { family: "workspaces", group: "Workspaces" },
    "workspacesOut":       { family: "workspaces", group: "Workspaces" },
    "specialWorkspace":    { family: "workspaces", group: "Workspaces" },
    "specialWorkspaceIn":  { family: "workspaces", group: "Workspaces" },
    "specialWorkspaceOut": { family: "workspaces", group: "Workspaces" },
    "borderangle":         { family: "angle",      group: "Chrome" },
    "shadowangle":         { family: "angle",      group: "Chrome" },
    "glowangle":           { family: "angle",      group: "Chrome" },
    "zoomFactor":          { family: "fade",       group: "Other" },
    "monitorAdded":        { family: "fade",       group: "Other" }
}

// Curated style matrices per family. "" means: write no style key.
// These are the choices the editor offers, not the limit of what it accepts;
// see validStyle().
var STYLES = {
    "windows":    ["", "slide", "slide left", "slide right", "slide top", "slide bottom",
                   "slide next", "slide prev", "slide center", "slidevert",
                   "popin 60%", "popin 70%", "popin 80%", "popin 87%", "popin 92%", "popin 94%", "popin 95%"],
    "layers":     ["", "fade", "slide", "popin 80%", "popin 90%"],
    "workspaces": ["", "fade", "slide", "slidevert", "slidefade 20%", "slidefadevert 20%"],
    "angle":      ["", "once", "loop"],
    "fade":       [""],
    "fadeSwitch": [""],
    "global":     [""]
}

// Parameterised styles, following Hyprland's own check: any slide variant
// with an optional direction and percentage, or popin with a percentage.
var SLIDE_STYLE = /^slide(?:fade)?(?:vert)?(?: [a-z]+)?(?: \d{1,3}%)?$/
var POPIN_STYLE = /^popin(?: \d{1,3}%)?$/

// Earlier versions offered styles that Hyprland rejects with a config error,
// leaving the animation unset. Returns the closest style it accepts.
function acceptedStyle(family, style) {
    if (family === "windows" || family === "layers") {
        if (family === "windows" && style === "fade") return ""
        if (family === "layers" && /^gnomed?$/.test(style)) return ""
        return style.replace(/^(slide|popin)(.*) fade$/, "$1$2")
    }
    return family === "workspaces" && style === "swipe" ? "slide" : style
}

// The sliders cover SPEED_MIN..SPEED_MAX. Hyprland accepts up to 100, so
// slower values from an existing config are kept until the slider is moved.
var SPEED_MIN = 0.2
var SPEED_MAX = 12
var SPEED_LIMIT_MIN = 0.01
var SPEED_LIMIT_MAX = 100

// Control point range Hyprland accepts for y.
var CURVE_Y_MIN = -1
var CURVE_Y_MAX = 2

// Returns null only for names that cannot be a leaf. An unrecognised name may
// belong to a newer Hyprland, so it is preserved instead of being an error.
function leafMeta(leaf) {
    for (var i = 0; i < LEAVES.length; i++)
        if (LEAVES[i].leaf === leaf) return LEAVES[i]
    if (typeof leaf !== "string" || !/^[A-Za-z][A-Za-z0-9_]*$/.test(leaf)
        || leaf === "constructor" || leaf === "prototype") return null
    var extra = Object.prototype.hasOwnProperty.call(EXTRA_LEAVES, leaf)
        ? EXTRA_LEAVES[leaf] : { family: "other", group: "Other" }
    return { leaf: leaf, family: extra.family, group: extra.group, bezier: "default" }
}

// Names in state that Omarchy's defaults do not cover, in a stable order.
function extraLeaves(state) {
    return Object.keys(state.animations).filter(function (leaf) {
        return !LEAVES.some(function (m) { return m.leaf === leaf })
    }).sort()
}

function validStyle(leaf, style) {
    var meta = leafMeta(leaf)
    if (!meta || typeof style !== "string") return false
    style = acceptedStyle(meta.family, style)
    if (stylesFor(meta.family).indexOf(style) !== -1) return true
    if (meta.family === "windows" || meta.family === "layers")
        return SLIDE_STYLE.test(style) || POPIN_STYLE.test(style)
            || (meta.family === "windows" && /^gnomed?$/.test(style))
    if (meta.family === "workspaces") return SLIDE_STYLE.test(style)
    // Nothing is known about this leaf's styles, only what is safe to write.
    if (meta.family === "other") return /^[A-Za-z0-9 _%.-]{1,64}$/.test(style)
    return false
}

// Dropdown choices for a leaf, including a value we would not offer ourselves.
function styleOptions(family, current) {
    var styles = stylesFor(family)
    return styles.indexOf(current) === -1 ? styles.concat([current]) : styles
}

// Hyprland requires a speed and curve on every enabled leaf, but a disabled
// one is commonly written with neither.
function enableLeaf(entry, enabled) {
    entry.enabled = enabled
    if (!enabled) return
    if (entry.speed === undefined) entry.speed = 2
    if (entry.bezier === undefined) entry.bezier = "default"
}

// Plot range for the curve editor: the usual view, grown to keep both
// handles visible.
function curveView(y1, y2) {
    return { lo: Math.min(-0.25, y1, y2), hi: Math.max(1.25, y1, y2) }
}

// Reads `hyprctl -j getoption animations:enabled`. Older Hyprland reports the
// value as an int. Anything unreadable counts as "not known to be off".
function animationsOff(text) {
    try {
        var option = JSON.parse(text)
        return option.bool === false || option.int === 0
    } catch (e) { return false }
}

function stylesFor(family) {
    return Object.prototype.hasOwnProperty.call(STYLES, family) ? STYLES[family] : [""]
}

function defaultState() {
    var animations = {}
    for (var i = 0; i < LEAVES.length; i++) {
        var m = LEAVES[i]
        var entry = { enabled: m.enabled }
        if (m.speed !== undefined) entry.speed = m.speed
        entry.bezier = m.bezier
        if (m.style !== undefined && m.style !== "") entry.style = m.style
        animations[m.leaf] = entry
    }
    return { curves: cloneCurves(STOCK_CURVES), animations: animations }
}

// Takes over the defaults of the installed Omarchy, for the leaves and curves
// known here. The state must already be valid.
function useStock(state) {
    LEAVES.forEach(function (m) {
        var entry = state.animations[m.leaf]
        if (!entry) return
        m.enabled = entry.enabled
        if (entry.speed !== undefined) m.speed = entry.speed
        if (entry.bezier !== undefined) m.bezier = entry.bezier
        if (m.style !== undefined || entry.style) m.style = entry.style || ""
    })
    for (var name in STOCK_CURVES)
        if (state.curves[name]) STOCK_CURVES[name] = state.curves[name]
}

// Brings settings saved by earlier versions up to date. Returns whether a
// style had to be replaced.
function upgrade(state) {
    fillWorkspaceDefaults(state)
    var replaced = false
    for (var leaf in state.animations) {
        var entry = state.animations[leaf]
        if (!entry.style) continue
        var style = acceptedStyle(leafMeta(leaf).family, entry.style)
        if (style === entry.style) continue
        entry.style = style
        replaced = true
    }
    return replaced
}

// Older Lua blocks and JSON presets stored only the workspace toggle.
function fillWorkspaceDefaults(state) {
    var entry = state.animations.workspaces
    if (!entry) return
    var meta = leafMeta("workspaces")
    if (entry.speed === undefined) entry.speed = meta.speed
    if (entry.bezier === undefined)
        entry.bezier = state.curves[meta.bezier] ? meta.bezier : "default"
}

function cloneCurves(src) {
    var out = {}
    for (var name in src)
        out[name] = { p1: src[name].p1.slice(), p2: src[name].p2.slice() }
    return out
}

// An independent copy of a saved state with every stock leaf and curve filled
// in, which is also how the managed block reads back.
function completed(state) {
    var out = defaultState()
    var copy = JSON.parse(JSON.stringify(state))
    for (var curve in copy.curves) out.curves[curve] = copy.curves[curve]
    for (var leaf in copy.animations) out.animations[leaf] = copy.animations[leaf]
    return out
}

// Most curves a managed block or preset may hold.
var MAX_CURVES = 64

// What applying a saved preset gives: its settings, plus the curves in state
// that it does not have. Its own version wins where both have one.
// Null when that would be more curves than can be read back.
function applySaved(state, saved) {
    var out = completed(saved)
    var kept = cloneCurves(state.curves)
    for (var name in kept)
        if (!Object.prototype.hasOwnProperty.call(out.curves, name)) out.curves[name] = kept[name]
    return Object.keys(out.curves).length > MAX_CURVES ? null : out
}

// Presets replace the animations table wholesale and keep the curve library.
function applyPreset(state, name) {
    var s = defaultState()
    s.curves = state.curves
    if (name === "Smooth") {
        scaleSpeeds(s.animations, 1.7)
        s.animations.windowsIn.style = "popin 92%"
        s.animations.windows.bezier = "easeInOutCubic"
        s.animations.layersIn.speed = round2(leafMeta("layersIn").speed * 1.5)
        s.animations.workspaces.enabled = true
        s.animations.workspaces.style = "slide"
        s.animations.workspaces.speed = 4.5
        s.animations.workspaces.bezier = "easeInOutCubic"
    } else if (name === "Snappy") {
        scaleSpeeds(s.animations, 0.5)
        s.animations.windowsIn.style = "popin 94%"
        s.animations.fade.bezier = "quick"
        s.animations.workspaces.enabled = true
        s.animations.workspaces.speed = 2
        s.animations.workspaces.style = "slide"
    } else if (name === "Playful") {
        scaleSpeeds(s.animations, 1.35)
        s.animations.windows.bezier = "easeInOutCubic"
        s.animations.windowsIn.style = "slide top"
        s.animations.windowsOut.style = "slide bottom"
        s.animations.windowsOut.bezier = "easeInOutCubic"
        s.animations.workspaces.enabled = true
        s.animations.workspaces.style = "slidevert"
        s.animations.workspaces.speed = 6
        s.animations.workspaces.bezier = "easeInOutCubic"
    } else if (name === "Instant") {
        for (var leaf in s.animations) s.animations[leaf].enabled = false
    }
    return s
}

function scaleSpeeds(out, factor) {
    for (var leaf in out) {
        if (out[leaf].speed !== undefined)
            out[leaf].speed = clampSpeed(round2(out[leaf].speed * factor))
    }
}

function round2(v) { return Math.round(v * 100) / 100 }

function clampSpeed(v) { return Math.min(SPEED_MAX, Math.max(SPEED_MIN, v)) }

// --------------------------------------------------------- preset labels

// The displayed names are also the preset identifiers.
var VIBES = [
    { id: "Instant",  name: "Instant",  desc: "No animations" },
    { id: "Snappy",   name: "Snappy",   desc: "Quick transitions" },
    { id: "Balanced", name: "Balanced", desc: "Omarchy defaults" },
    { id: "Smooth",   name: "Smooth",   desc: "Slower slides" },
    { id: "Playful",  name: "Playful",  desc: "Vertical slides" }
]

// Simple-mode sections: plain names, curated leaves (global and fadeSwitch
// stay advanced-only. A master multiplier and niche toggle confuse more
// than they help).
var SIMPLE_GROUPS = [
    { name: "Windows",        leaves: ["windows", "windowsIn", "windowsOut"] },
    { name: "Menus & panels", leaves: ["layers", "layersIn", "layersOut", "fadeLayersIn", "fadeLayersOut"] },
    { name: "Fades",          leaves: ["fadeIn", "fadeOut", "fade"] },
    { name: "Desktops",       leaves: ["workspaces"] },
    { name: "Borders",        leaves: ["border"] }
]

var LEAF_LABELS = {
    "windows": "Move & resize", "windowsIn": "Window opens", "windowsOut": "Window closes",
    "layers": "Panel move", "layersIn": "Panel opens", "layersOut": "Panel closes",
    "fadeLayersIn": "Panel fades in", "fadeLayersOut": "Panel fades out",
    "fadeIn": "Fade in", "fadeOut": "Fade out", "fade": "Dim & overlay fade",
    "workspaces": "Desktop switch", "border": "Border draw", "global": "Master speed",
    "fadeSwitch": "Workspace fade"
}

// Curated style choices for Simple mode: [token, label] pairs.
var SIMPLE_STYLES = {
    "windows": [
        ["", "Plain"], ["slide", "Slide"], ["popin 87%", "Pop"]
    ],
    "layers": [
        ["", "Plain"], ["fade", "Fade"], ["slide", "Slide"]
    ],
    "workspaces": [
        ["", "Plain"], ["fade", "Fade"], ["slide", "Slide"],
        ["slidevert", "Slide vertically"]
    ]
}

function simpleGroupNames() {
    return SIMPLE_GROUPS.map(function (g) { return g.name })
}

function simpleGroupLeaves(groupName) {
    for (var i = 0; i < SIMPLE_GROUPS.length; i++)
        if (SIMPLE_GROUPS[i].name === groupName) return SIMPLE_GROUPS[i].leaves
    return []
}

function leafLabel(leaf) {
    return Object.prototype.hasOwnProperty.call(LEAF_LABELS, leaf) ? LEAF_LABELS[leaf] : leaf
}

function simpleStylesFor(family) {
    return Object.prototype.hasOwnProperty.call(SIMPLE_STYLES, family) ? SIMPLE_STYLES[family] : null
}

function simpleStyleLabels(family) {
    var pairs = simpleStylesFor(family)
    return pairs ? pairs.map(function (p) { return p[1] }) : []
}

function simpleStyleOptions(family, current) {
    var labels = simpleStyleLabels(family)
    var label = simpleStyleLabel(family, current)
    return labels.indexOf(label) === -1 ? labels.concat([label]) : labels
}

function simpleStyleToken(family, label) {
    var pairs = simpleStylesFor(family)
    if (pairs) for (var i = 0; i < pairs.length; i++)
        if (pairs[i][1] === label) return pairs[i][0]
    return label
}

function simpleStyleLabel(family, token) {
    var pairs = simpleStylesFor(family)
    if (pairs) for (var i = 0; i < pairs.length; i++)
        if (pairs[i][0] === token) return pairs[i][1]
    return token === "" ? "Plain" : token
}

// Hyprland speeds are durations: higher = slower.
function speedWord(v) {
    if (v <= 1.5) return "Very fast"
    if (v <= 3) return "Fast"
    if (v <= 5) return "Balanced"
    if (v <= 7.5) return "Relaxed"
    return "Slow"
}

// Compare the settings themselves. Lua omits blank styles and JSON key order varies.
function sameAnimations(a, b) {
    for (var i = 0; i < LEAVES.length; i++) {
        var key = LEAVES[i].leaf
        var x = a[key], y = b[key]
        if (!x || !y || x.enabled !== y.enabled || x.speed !== y.speed
            || x.bezier !== y.bezier || (x.style || "") !== (y.style || "")) return false
    }
    // The built-in presets set no extra leaves.
    return extraLeaves({ animations: a }).length === 0
        && extraLeaves({ animations: b }).length === 0
}

function currentVibe(state) {
    for (var i = 0; i < VIBES.length; i++) {
        var id = VIBES[i].id
        if (sameAnimations(state.animations, applyPreset(state, id).animations)) return id
    }
    return ""
}

// ------------------------------------------------------------ preview model

// Hyprland's built-in curve, used wherever "default" is named.
var DEFAULT_CURVE = { p1: [0, 0.75], p2: [0.15, 1] }

// Parents of the leaves the preview plays. Hyprland uses the parent's
// settings for a leaf that has none of its own.
var PARENTS = {
    "windowsIn": "windows", "windowsOut": "windows", "windowsMove": "windows",
    "layersIn": "layers", "layersOut": "layers",
    "fadeIn": "fade", "fadeOut": "fade", "fadeSwitch": "fade",
    "fadeLayers": "fade", "fadeLayersIn": "fadeLayers", "fadeLayersOut": "fadeLayers",
    "workspacesIn": "workspaces", "workspacesOut": "workspaces",
    "specialWorkspace": "workspaces", "specialWorkspaceIn": "specialWorkspace",
    "specialWorkspaceOut": "specialWorkspace"
}

function curvePoints(state, name) {
    return Object.prototype.hasOwnProperty.call(state.curves, name)
        ? state.curves[name] : DEFAULT_CURVE
}

// What actually plays for a leaf: { ms, curve, style }. ms is 0 when it is off.
function motionFor(state, leaf) {
    var name = leaf
    while (!state.animations[name] && PARENTS[name]) name = PARENTS[name]
    var entry = state.animations[name] || state.animations.global
    if (!entry || !entry.enabled) return { ms: 0, curve: DEFAULT_CURVE, style: "" }
    return {
        ms: Math.round((entry.speed === undefined ? 1 : entry.speed) * 100),
        curve: curvePoints(state, entry.bezier),
        style: entry.style || ""
    }
}

// The desktop event that shows a leaf off, and the leaves that take part.
var SCENES = {
    open:      ["windowsIn", "fadeIn", "windowsMove"],
    close:     ["windowsOut", "fadeOut", "windowsMove"],
    move:      ["windowsMove"],
    layerIn:   ["layersIn", "fadeLayersIn"],
    layerOut:  ["layersOut", "fadeLayersOut"],
    workspace: ["workspacesIn"],
    special:   ["specialWorkspaceIn"],
    focus:     ["border", "fadeSwitch"]
}

function sceneFor(leaf) {
    if (leaf === "windowsOut" || leaf === "fadeOut") return "close"
    if (leaf === "windows" || leaf === "windowsMove") return "move"
    if (leaf === "layersOut" || leaf === "fadeLayersOut") return "layerOut"
    if (/^(layers|fadeLayers|fadePopups)/.test(leaf)) return "layerIn"
    if (/^workspaces/.test(leaf)) return "workspace"
    if (/^specialWorkspace/.test(leaf)) return "special"
    if (leaf === "border" || leaf === "fadeSwitch" || /angle$/.test(leaf)) return "focus"
    return "open"
}

// One-line description of a leaf's settings.
function describe(state, leaf) {
    var entry = state.animations[leaf]
    if (!entry) return ""
    if (!entry.enabled) return "Off, changes instantly"
    var parts = [Math.round((entry.speed || 1) * 100) + " ms", entry.bezier || "default"]
    if (entry.style) parts.push(entry.style)
    return parts.join("  ·  ")
}

// Where a view starts (or ends) relative to its resting place, as fractions of
// its own size: { scaleX, scaleY, dx, dy }, with dy: "top"/"bottom" meaning
// fully past that screen edge. Mirrors Hyprland's window and layer controllers.
function offstage(style, nearestEdge, isLayer) {
    var none = { scaleX: 1, scaleY: 1, edge: "" }
    var percent = /(\d+)%$/.exec(style)
    if (/^gnome/.test(style)) return isLayer ? none : { scaleX: 1, scaleY: 0, edge: "" }
    if (/^slide/.test(style)) {
        var arg = style.split(" ")[1] || ""
        var known = ["top", "bottom", "left", "right"].indexOf(arg) !== -1
        return { scaleX: 1, scaleY: 1, edge: known ? arg : arg && !isLayer ? "top" : nearestEdge }
    }
    if (isLayer && !/^popin/.test(style)) return none
    var from = percent ? Number(percent[1]) / 100 : 0
    return { scaleX: from, scaleY: from, edge: "" }
}

// How a workspace switch moves: { vertical, distance, fade }.
function workspaceMotion(style) {
    if (style === "fade") return { vertical: false, distance: 0, fade: true }
    var percent = /(\d+)%$/.exec(style)
    return {
        vertical: /^slide(fade)?vert/.test(style) || / (top|bottom)\b/.test(style),
        distance: percent ? Number(percent[1]) / 100 : 1,
        fade: /^slidefade/.test(style)
    }
}
