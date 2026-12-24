// Managed-block reader/writer for ~/.config/hypr/looknfeel.lua.
//
// Contract: OmaMotion owns exactly one fenced block between two marker
// lines. Content outside the fences is preserved verbatim. Clearing every
// override removes the whole fence and restores the file byte for byte.
//
// The block is pure Lua in the same shape Omarchy itself writes:
//
//   -- >>> omamotion managed block >>>
//   hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
//   hl.animation({ leaf = "windowsIn", enabled = true, speed = 4.1, bezier = "easeOutQuint", style = "popin 87%" })
//   -- <<< omamotion managed block <<<
.pragma library
.import "MotionState.js" as MotionState
.import "PresetStore.js" as PresetStore

var BEGIN = "-- >>> omamotion managed block >>>"
var END = "-- <<< omamotion managed block <<<"

// looknfeel.lua is a hand-written config file; a sane one is a few KiB.
// Anything past this is either not the file we think it is or a hostile
// input, so it is refused before the scanner walks it and before any
// writer is allowed to rewrite it.
var MAX_CONFIG_BYTES = 1048576

// ------------------------------------------------------------ sizing

// QML strings are UTF-16, so length() is not a byte count. SafeFile
// hands the same number to its helper, which compares it against the
// staged file before renaming it over the live config.
function utf8Length(text) {
    var s = String(text === undefined || text === null ? "" : text)
    var bytes = 0
    for (var i = 0; i < s.length; i++) {
        var code = s.charCodeAt(i)
        if (code < 0x80) bytes += 1
        else if (code < 0x800) bytes += 2
        else if (code >= 0xD800 && code <= 0xDBFF && i + 1 < s.length) { bytes += 4; i++ }
        else bytes += 3
    }
    return bytes
}

function exceedsLimit(text) {
    return utf8Length(text) > MAX_CONFIG_BYTES
}

// ------------------------------------------------------------ reading

function findBlock(text) {
    var markers = new RegExp("^(?:" + BEGIN + "|" + END + ")\\r?$", "gm")
    var first = markers.exec(text)
    if (!first) return null
    var last = markers.exec(text)
    if (!last || first[0].trim() !== BEGIN || last[0].trim() !== END || markers.exec(text))
        return { error: "Expected one matching pair of OmaMotion markers" }
    return { begin: first.index, end: last.index + END.length }
}

function readState(text) {
    if (exceedsLimit(text))
        return { found: false, oversize: true, state: null,
                 error: "looknfeel.lua is larger than 1 MiB — refusing to parse it" }
    var block = findBlock(text)
    if (!block) return { found: false, state: null, error: "" }
    if (block.error) return { found: true, state: null, error: block.error }
    try {
        var state = parseBody(text.substring(block.begin + BEGIN.length, block.end - END.length))
        if (!PresetStore.validState(state)) throw new Error("Invalid animation settings")
        var upgraded = MotionState.upgrade(state)
        return { found: true, state: state, error: "", upgraded: upgraded }
    } catch (err) {
        return { found: true, state: null, error: String(err) }
    }
}

// The motion settings in Omarchy's own looknfeel.lua, or null when they are not
// in a form we understand. The rest of that file is not ours to interpret.
function readStock(text) {
    if (exceedsLimit(text)) return null
    var calls = String(text).match(/^hl\.(?:curve|animation)\(.*\)(?=\s*(?:--.*)?$)/gm)
    if (!calls) return null
    try {
        var state = parseBody(calls.join("\n"))
        return PresetStore.validState(state) ? state : null
    } catch (err) { return null }
}

// Only the two calls we generate are allowed here. Consume every token so
// an unfamiliar statement cannot silently disappear on the next save.
function parseBody(body) {
    var state = MotionState.defaultState()
    var seen = Object.create(null)
    var token = /(hl\.curve|hl\.animation|[a-zA-Z_]\w*|[{}(),=]|-?\d+(?:\.\d+)?|"[A-Za-z0-9 _%.-]*"|'[A-Za-z0-9 _%.-]*'|\S)/g
    function next() {
        var match = token.exec(body)
        return match ? match[1] : null
    }
    function expect(value) {
        if (next() !== value) throw new Error("Expected " + value + " in motion settings")
    }
    function literal() {
        var raw = next()
        if (raw === "true" || raw === "false") return raw === "true"
        if (raw && (raw[0] === '"' || raw[0] === "'")) return raw.slice(1, -1)
        if (raw && isFinite(Number(raw))) return Number(raw)
        throw new Error("Expected a literal in motion settings")
    }
    function point() {
        expect("{")
        var x = literal()
        expect(",")
        var y = literal()
        expect("}")
        return [x, y]
    }
    for (var call = next(); call !== null; call = next()) {
        expect("(")
        var name
        if (call === "hl.curve") {
            name = literal()
            if (!PresetStore.validToken(name)) throw new Error("Invalid curve name")
            expect(",")
            expect("{")
            expect("type")
            expect("=")
            if (literal() !== "bezier") throw new Error("Expected a bezier curve")
            expect(",")
            expect("points")
            expect("=")
            expect("{")
            var p1 = point()
            expect(",")
            var p2 = point()
            expect("}")
            expect("}")
            state.curves[name] = { p1: p1, p2: p2 }
        } else if (call === "hl.animation") {
            expect("{")
            var entry = {}
            for (;;) {
                var key = next()
                if (["leaf", "enabled", "speed", "bezier", "style"].indexOf(key) < 0
                    || PresetStore.has(entry, key)) throw new Error("Invalid animation field")
                expect("=")
                entry[key] = literal()
                var separator = next()
                if (separator === "}") break
                if (separator !== ",") throw new Error("Expected comma in animation")
            }
            name = entry.leaf
            if (!MotionState.leafMeta(name)) throw new Error("Unknown animation")
            delete entry.leaf
            state.animations[name] = entry
        } else throw new Error("Unexpected statement in motion settings")
        expect(")")
        if (seen[call + name]) throw new Error("Duplicate motion setting")
        seen[call + name] = true
    }
    return state
}

function fmtNum(v) {
    var r = Math.round(v * 100) / 100
    return String(r)
}

function fmtPoints(p1, p2) {
    return "{ { " + fmtNum(p1[0]) + ", " + fmtNum(p1[1]) + " }, { " + fmtNum(p2[0]) + ", " + fmtNum(p2[1]) + " } }"
}

// A value safe to drop between double quotes in generated Lua: no quote,
// backslash, bracket or control character that could end the literal.
function isLuaSafe(value) {
    return typeof value === "string" && /^[A-Za-z0-9 _%.-]*$/.test(value)
        && value !== "__proto__" && value !== "constructor" && value !== "prototype"
}

function luaTable(entries) {
    var parts = []
    for (var i = 0; i < entries.length; i++)
        parts.push(entries[i][0] + " = " + entries[i][1])
    return "{ " + parts.join(", ") + " }"
}

// Deterministic generator: stock curve order first, then custom curves
// alphabetically, then leaves in MotionState.LEAVES order, then extras.
function generateBody(state) {
    var lines = []
    var names = Object.keys(state.curves)
    var stock = [], custom = []
    for (var i = 0; i < names.length; i++)
        (MotionState.isEditableCurve(names[i]) ? stock : custom).push(names[i])
    stock.sort(function (a, b) {
        return MotionState.CURVE_KINDS.indexOf(a) - MotionState.CURVE_KINDS.indexOf(b)
    })
    custom.sort()
    var ordered = stock.concat(custom)
    for (var c = 0; c < ordered.length; c++) {
        var nm = ordered[c], cv = state.curves[nm]
        if (!isLuaSafe(nm)) continue
        lines.push('hl.curve("' + nm + '", { type = "bezier", points = '
                   + fmtPoints(cv.p1, cv.p2) + ' })')
    }
    var leaves = MotionState.LEAVES.map(function (m) { return m.leaf })
        .concat(MotionState.extraLeaves(state))
    for (var l = 0; l < leaves.length; l++) {
        var leaf = leaves[l]
        var a = state.animations[leaf]
        if (!a || !MotionState.leafMeta(leaf)) continue
        var entries = [["leaf", '"' + leaf + '"'], ["enabled", a.enabled ? "true" : "false"]]
        if (a.speed !== undefined) entries.push(["speed", fmtNum(a.speed)])
        // Names and styles can originate in the file we are about to rewrite.
        // Emit them only when they cannot terminate the Lua string literal.
        if (a.bezier && isLuaSafe(a.bezier)) entries.push(["bezier", '"' + a.bezier + '"'])
        if (a.style && a.style !== "" && isLuaSafe(a.style))
            entries.push(["style", '"' + a.style + '"'])
        lines.push("hl.animation(" + luaTable(entries) + ")")
    }
    return lines.join("\n")
}

// Whether a body has everything in a saved preset's body and nothing more than
// extra curves, which applying the preset would keep.
function matchesSaved(body, saved) {
    var lines = body.split("\n"), wanted = saved.split("\n")
    return wanted.every(function (line) { return lines.indexOf(line) !== -1 })
        && lines.every(function (line) {
            return line.indexOf("hl.curve(") === 0 || wanted.indexOf(line) !== -1
        })
}

// Always add exactly one separator so Reset can remove exactly what we wrote.
function applyToText(fileText, body) {
    var block = findBlock(fileText)
    if (block && block.error) return fileText
    if (body === null) {
        if (!block) return fileText
        return fileText.slice(0, Math.max(0, block.begin - 1)) + fileText.slice(block.end)
    }
    var fenced = BEGIN + "\n" + body + "\n" + END
    if (!block) return fileText ? fileText + "\n" + fenced : fenced
    return fileText.slice(0, block.begin) + fenced + fileText.slice(block.end)
}

// ------------------------------------------------------------ comparing

// Line diff from one text to another: [{ op: "-" | "+", text }], changed
// lines only. Shown before a restore, which replaces the whole file.
function diffLines(from, to) {
    var a = String(from).split("\n"), b = String(to).split("\n")
    var start = 0, endA = a.length, endB = b.length
    while (start < endA && start < endB && a[start] === b[start]) start++
    while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) { endA--; endB-- }
    a = a.slice(start, endA)
    b = b.slice(start, endB)

    var out = []
    var i = 0, j = 0
    // The longest-common-subsequence table is quadratic. Past this size, list
    // the whole changed region rather than stall the shell.
    if (a.length * b.length <= 1000000) {
        var width = b.length + 1
        var table = new Array((a.length + 1) * width).fill(0)
        for (i = a.length - 1; i >= 0; i--)
            for (j = b.length - 1; j >= 0; j--)
                table[i * width + j] = a[i] === b[j]
                    ? table[(i + 1) * width + j + 1] + 1
                    : Math.max(table[(i + 1) * width + j], table[i * width + j + 1])
        i = j = 0
        while (i < a.length && j < b.length) {
            if (a[i] === b[j]) { i++; j++ }
            else if (table[(i + 1) * width + j] >= table[i * width + j + 1]) out.push({ op: "-", text: a[i++] })
            else out.push({ op: "+", text: b[j++] })
        }
    }
    while (i < a.length) out.push({ op: "-", text: a[i++] })
    while (j < b.length) out.push({ op: "+", text: b[j++] })
    return out
}
