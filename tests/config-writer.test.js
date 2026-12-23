// Exercises the shell helper embedded in SafeFile.qml against real files.
// The script lives inside a QML string, so it is easy to break silently; these
// cases pin down the properties the writer exists to guarantee.
const assert = require("assert")
const fs = require("fs")
const os = require("os")
const path = require("path")
const { execFileSync, spawnSync } = require("child_process")

// Pull the helper out of the `readonly property string helper: [...]` literal.
function extractHelper(file) {
  const src = fs.readFileSync(file, "utf8")
  const open = src.indexOf("[", src.indexOf("readonly property string helper:"))
  let depth = 0, end = -1
  for (let i = open; i < src.length; i++) {
    if (src[i] === "[") depth++
    else if (src[i] === "]" && --depth === 0) { end = i; break }
  }
  assert.notStrictEqual(end, -1, "could not find the helper array in " + file)
  // The array is a plain list of string literals joined with newlines.
  return JSON.parse("[" + src.slice(open + 1, end).replace(/,\s*$/, "") + "]").join("\n")
}

const helper = extractHelper(path.join(__dirname, "..", "SafeFile.qml"))
const work = fs.mkdtempSync(path.join(os.tmpdir(), "omamotion-writer-"))

function run(mode, target, want, stdin, keepbak) {
  // maxBuffer covers the bounded oversized read; timeout catches a hang on a
  // fifo, which is exactly what the non-blocking open exists to prevent.
  return spawnSync("sh", ["-c", helper, "omamotion-file", mode, target, String(want),
                          keepbak === undefined ? "1" : String(keepbak)],
                   { input: stdin === undefined ? "" : stdin,
                     maxBuffer: 8 * 1024 * 1024, timeout: 15000 })
}
const bytes = (s) => Buffer.byteLength(s, "utf8")
const mode = (p) => (fs.statSync(p).mode & 0o777).toString(8)
const file = (name) => path.join(work, name)

// An existing file is replaced with its permission bits intact, and the
// previous contents survive in the backup.
fs.writeFileSync(file("cfg.lua"), "original\n")
fs.chmodSync(file("cfg.lua"), 0o640)
assert.strictEqual(run("install", file("cfg.lua"), bytes("new body\n"), "new body\n").status, 0)
assert.strictEqual(fs.readFileSync(file("cfg.lua"), "utf8"), "new body\n")
assert.strictEqual(mode(file("cfg.lua")), "640")
assert.strictEqual(fs.readFileSync(file("cfg.lua.omamotion.bak"), "utf8"), "original\n")
assert.strictEqual(mode(file("cfg.lua.omamotion.bak")), "640")

// The studio restores by writing the backup it showed. The replaced file becomes
// the backup, so doing it again undoes the restore.
assert.strictEqual(run("checked", file("cfg.lua"), 9, "original\n" + "new body\n").status, 0)
assert.strictEqual(fs.readFileSync(file("cfg.lua"), "utf8"), "original\n")
assert.strictEqual(mode(file("cfg.lua")), "640")
assert.strictEqual(fs.readFileSync(file("cfg.lua.omamotion.bak"), "utf8"), "new body\n")

// A file we create ourselves gets ordinary config permissions.
assert.strictEqual(run("install", file("new.lua"), bytes("fresh\n"), "fresh\n").status, 0)
assert.strictEqual(mode(file("new.lua")), "644")

// A symlinked target is refused, never written through.
fs.writeFileSync(file("secret"), "target\n")
fs.symlinkSync(file("secret"), file("link.lua"))
assert.strictEqual(run("install", file("link.lua"), bytes("pwned\n"), "pwned\n").status, 11)
assert.strictEqual(fs.readFileSync(file("secret"), "utf8"), "target\n")

// So is anything that is not a regular file.
execFileSync("mkfifo", [file("fifo.lua")])
assert.strictEqual(run("install", file("fifo.lua"), 2, "x\n").status, 12)

// A stage that is shorter than promised — the sender died mid-write — is
// dropped before the rename, so the live file is untouched, and the backup
// still holds the state before the last SUCCESSFUL write: an aborted save
// must not destroy the recovery point.
fs.writeFileSync(file("cfg2.lua"), "keepme\n")
assert.strictEqual(run("install", file("cfg2.lua"), bytes("v2\n"), "v2\n").status, 0)
assert.strictEqual(run("install", file("cfg2.lua"), 999, "trunc\n").status, 21)
assert.strictEqual(fs.readFileSync(file("cfg2.lua"), "utf8"), "v2\n")
assert.strictEqual(fs.readFileSync(file("cfg2.lua.omamotion.bak"), "utf8"), "keepme\n")

// The backup path is predictable, so it is plantable. Writing it by shell
// redirection followed a symlink there and gave an arbitrary write outside
// the config directory; it is now staged and renamed like the install.
fs.writeFileSync(file("live.lua"), "original\n")
fs.writeFileSync(file("outside"), "PRIVATE\n")
fs.symlinkSync(file("outside"), file("live.lua.omamotion.bak"))
assert.strictEqual(run("install", file("live.lua"), bytes("new\n"), "new\n").status, 0)
assert.strictEqual(fs.readFileSync(file("outside"), "utf8"), "PRIVATE\n")
assert.strictEqual(fs.lstatSync(file("live.lua.omamotion.bak")).isSymbolicLink(), false)
assert.strictEqual(fs.readFileSync(file("live.lua.omamotion.bak"), "utf8"), "original\n")

// A symlinked backup cannot be read for restoring either.
fs.unlinkSync(file("live.lua.omamotion.bak"))
fs.symlinkSync(file("outside"), file("live.lua.omamotion.bak"))
assert.strictEqual(run("read", file("live.lua.omamotion.bak"), 0).status, 11)
fs.unlinkSync(file("live.lua.omamotion.bak"))

// --- guarded reads --------------------------------------------------------
// The config is read through the helper, never through FileView, so the open
// is O_NOFOLLOW|O_NONBLOCK and the read is bounded before anything is parsed.

assert.strictEqual(run("read", file("live.lua"), 0).stdout.toString(), "new\n")
assert.strictEqual(run("read", file("absent.lua"), 0).status, 24)

// A symlinked config is refused by the open itself.
fs.symlinkSync(file("outside"), file("readlink.lua"))
assert.strictEqual(run("read", file("readlink.lua"), 0).status, 11)

// A fifo returns promptly instead of blocking the shell forever.
execFileSync("mkfifo", [file("readfifo.lua")])
const fifoRead = run("read", file("readfifo.lua"), 0)
assert.notStrictEqual(fifoRead.status, 0)
assert.strictEqual(fifoRead.signal, null, "fifo read must not have been killed by a timeout")

// An oversized file is read back bounded, and over the 1 MiB limit so the
// QML side rejects it rather than seeing a silently truncated file.
fs.writeFileSync(file("big.lua"), "x".repeat(3_000_000))
const big = run("read", file("big.lua"), 0)
assert.strictEqual(big.status, 0)
assert.ok(big.stdout.length > 1048576, "oversized read must exceed the limit")
assert.ok(big.stdout.length <= 1114112, "oversized read must stay bounded")

// probe reports a usable backup, and refuses a planted symlink at that path.
assert.strictEqual(run("probe", file("cfg2.lua"), 0).status, 0)
assert.strictEqual(run("probe", file("absent.lua"), 0).status, 14)
fs.symlinkSync(file("outside"), file("probe.lua.omamotion.bak"))
fs.writeFileSync(file("probe.lua"), "x\n")
assert.strictEqual(run("probe", file("probe.lua"), 0).status, 25)
fs.unlinkSync(file("probe.lua.omamotion.bak"))

// Multibyte content round-trips: the byte count QML computes is the count the
// helper checks against.
const utf8 = '-- héllo →\nhl.animation({ leaf = "windowsIn" })\n'
assert.strictEqual(run("install", file("utf8.lua"), bytes(utf8), utf8).status, 0)
assert.strictEqual(fs.readFileSync(file("utf8.lua"), "utf8"), utf8)

// The file may change while either picker is open, even at the same length.
const live = file("edited.lua")
fs.writeFileSync(live, "newer")
fs.writeFileSync(live + ".omamotion.bak", "prior")
assert.strictEqual(run("checked", live, bytes(utf8), utf8 + "older").status, 26)
assert.strictEqual(fs.readFileSync(live, "utf8"), "newer")
assert.strictEqual(fs.readFileSync(live + ".omamotion.bak", "utf8"), "prior")
assert.strictEqual(run("checked", live, bytes(utf8), utf8 + "newer").status, 0)
assert.strictEqual(fs.readFileSync(live, "utf8"), utf8)
assert.strictEqual(run("checked", live, 0, utf8).status, 0)
assert.strictEqual(fs.readFileSync(live, "utf8"), "")

// A restore reviewed while the config was missing creates it, and leaves the
// backup alone.
const late = file("late.lua")
fs.writeFileSync(late + ".omamotion.bak", "backup\n")
assert.strictEqual(run("absent", late, 7, "backup\n").status, 0)
assert.strictEqual(fs.readFileSync(late, "utf8"), "backup\n")
assert.strictEqual(mode(late), "644")
assert.strictEqual(fs.readFileSync(late + ".omamotion.bak", "utf8"), "backup\n")

// If a config has appeared since, neither it nor the backup is touched.
fs.writeFileSync(late, "appeared\n")
assert.strictEqual(run("absent", late, 7, "backup\n").status, 26)
assert.strictEqual(fs.readFileSync(late, "utf8"), "appeared\n")
assert.strictEqual(fs.readFileSync(late + ".omamotion.bak", "utf8"), "backup\n")

// The same holds when it appears after the first check. Hold the helper at
// each later step with a shell function, and create the file there.
for (const tool of ["cat", "sync", "mv"]) {
  fs.unlinkSync(late)
  const racing = helper.replace("mode=$1",
    tool + "() { printf 'appeared\\n' > \"$target\"; command " + tool + " \"$@\"; }\nmode=$1")
  assert.notStrictEqual(racing, helper)
  const raced = spawnSync("sh", ["-c", racing, "omamotion-file", "absent", late, "7", "1"],
                          { input: "backup\n" })
  assert.strictEqual(raced.status, 26, "file created during " + tool)
  assert.strictEqual(fs.readFileSync(late, "utf8"), "appeared\n")
  assert.strictEqual(fs.readFileSync(late + ".omamotion.bak", "utf8"), "backup\n")
}

// A dangling symlink that appears is refused too, not replaced.
fs.unlinkSync(late)
fs.symlinkSync(file("nowhere"), late)
assert.strictEqual(run("absent", late, 7, "backup\n").status, 11)
assert.ok(fs.lstatSync(late).isSymbolicLink())

// A large config is delivered through the pipe in pieces.
const large = file("large.lua")
fs.writeFileSync(large, "a".repeat(400000))
assert.strictEqual(run("checked", large, 400000, "b".repeat(400000) + "a".repeat(400000)).status, 0)
assert.strictEqual(fs.readFileSync(large, "utf8"), "b".repeat(400000))

// The comparison is not skipped for files that keep no backup.
fs.writeFileSync(file("nobak"), "theirs\n")
assert.strictEqual(run("checked", file("nobak"), 4, "new\n" + "old\n", 0).status, 26)
assert.strictEqual(fs.readFileSync(file("nobak"), "utf8"), "theirs\n")
assert.strictEqual(run("checked", file("nobak"), 4, "new\n" + "theirs\n", 0).status, 0)
assert.strictEqual(fs.existsSync(file("nobak.omamotion.bak")), false)

// Shell code to run ahead of the helper, standing in for bad timing.
const patched = (shim, target, want, input) => spawnSync("sh",
  ["-c", helper.replace("mode=$1", shim + "\nmode=$1"), "omamotion-file", "checked", target, String(want), "1"],
  { input, timeout: 15000 })

// A save landing after the comparison is put back, where mv can swap files.
const canSwap = (() => {
  fs.writeFileSync(file("x"), "x"); fs.writeFileSync(file("y"), "y")
  return spawnSync("mv", ["--exchange", "-T", file("x"), file("y")],
                   { env: { PATH: "/usr/bin:/bin" } }).status === 0
})()
const lateEdit = "mv() { [ -e \"$target.once\" ] || { : > \"$target.once\"; printf 'outside\\n' > \"$target\"; }; command mv \"$@\"; }"
const swapped = file("swap.lua")
fs.writeFileSync(swapped, "old\n")
fs.writeFileSync(swapped + ".omamotion.bak", "prior\n")
const outcome = patched(lateEdit, swapped, 4, "new\nold\n").status
if (canSwap) {
  assert.strictEqual(outcome, 26)
  assert.strictEqual(fs.readFileSync(swapped, "utf8"), "outside\n")
  assert.strictEqual(fs.readFileSync(swapped + ".omamotion.bak", "utf8"), "prior\n")
} else console.log("skipped: this mv cannot swap files (needs coreutils 9.5)")

// Without that support the write still goes ahead.
const noSwap = "mv() { case $1 in --exchange) return 1;; esac; command mv \"$@\"; }"
fs.writeFileSync(swapped, "old\n")
assert.strictEqual(patched(noSwap, swapped, 4, "new\nold\n").status, 0)
assert.strictEqual(fs.readFileSync(swapped, "utf8"), "new\n")
assert.strictEqual(fs.readFileSync(swapped + ".omamotion.bak", "utf8"), "old\n")

// Closing the studio kills the helper with SIGKILL. The write still completes.
const orphan = file("orphan.lua")
fs.writeFileSync(orphan, "current\n")
fs.writeFileSync(orphan + ".omamotion.bak", "backup\n")
spawnSync("sh", ["-c", `sh -c "$1" omamotion-file checked "$2" 7 1 & sleep 0.2; kill -9 $!`, "x",
  helper.replace("mode=$1", "sync() { sleep 0.5; command sync \"$@\"; }\nmode=$1"), orphan],
  { input: "", stdio: ["pipe", "ignore", "ignore"] })
// A background job reads /dev/null, so the input above was cut short.
execFileSync("sleep", ["1.2"])
assert.strictEqual(fs.readFileSync(orphan, "utf8"), "current\n")
assert.strictEqual(fs.readFileSync(orphan + ".omamotion.bak", "utf8"), "backup\n")
fs.writeFileSync(file("input"), "backup\n" + "current\n")
spawnSync("sh", ["-c", `sh -c "$1" omamotion-file checked "$2" 7 1 < "$3" & sleep 0.2; kill -9 $!`, "x",
  helper.replace("mode=$1", "sync() { sleep 0.5; command sync \"$@\"; }\nmode=$1"), orphan, file("input")],
  { stdio: "ignore" })
assert.strictEqual(fs.readFileSync(orphan, "utf8"), "current\n", "still in progress when killed")
execFileSync("sleep", ["1.2"])
assert.strictEqual(fs.readFileSync(orphan, "utf8"), "backup\n")
assert.strictEqual(fs.readFileSync(orphan + ".omamotion.bak", "utf8"), "current\n")

// No staging files are left behind by any of the above.
assert.deepStrictEqual(fs.readdirSync(work).filter((n) => n.startsWith(".omamotion.")), [])

// keepbak=0 regenerated files (the launcher entry) leave no stray .bak.
fs.writeFileSync(file("entry.desktop"), "old\n")
assert.strictEqual(run("install", file("entry.desktop"), bytes("new\n"), "new\n", 0).status, 0)
assert.strictEqual(fs.readFileSync(file("entry.desktop"), "utf8"), "new\n")
assert.strictEqual(fs.existsSync(file("entry.desktop.omamotion.bak")), false)

// Disabling and removing the plugin both run this command. It goes by what the
// launcher entry holds at that moment, not by what was read earlier.
const service = fs.readFileSync(path.join(__dirname, "..", "Service.qml"), "utf8")
const removal = JSON.parse(service.match(/execDetached\(\["sh", "-c",\s*("(?:[^"\\]|\\.)*")/)[1])
const marker = JSON.parse(service.match(/string marker: (".*")/)[1])
const launcher = file("omamotion.desktop")
const removeEntry = () => spawnSync("sh", ["-c", removal, "omamotion-entry", launcher, marker], { timeout: 5000 })
fs.writeFileSync(launcher, "[Desktop Entry]\nName=Mine\n")
removeEntry()
assert.strictEqual(fs.readFileSync(launcher, "utf8"), "[Desktop Entry]\nName=Mine\n")
fs.writeFileSync(launcher, "[Desktop Entry]\n" + marker + "\n")
removeEntry()
assert.strictEqual(fs.existsSync(launcher), false)
fs.writeFileSync(file("elsewhere.desktop"), marker + "\n")
fs.symlinkSync(file("elsewhere.desktop"), launcher)
removeEntry()
assert.ok(fs.lstatSync(launcher).isSymbolicLink() && fs.existsSync(file("elsewhere.desktop")))

// The helper resolves its tools from a fixed PATH, so a hostile PATH entry
// cannot stand in for dd, mktemp or mv.
const evil = path.join(work, "evilbin")
fs.mkdirSync(evil)
for (const tool of ["dd", "mktemp", "mv", "stat", "cat", "rm", "sync"]) {
  fs.writeFileSync(path.join(evil, tool), "#!/bin/sh\nexit 42\n")
  fs.chmodSync(path.join(evil, tool), 0o755)
}
fs.writeFileSync(file("path.lua"), "before\n")
const hijack = spawnSync("sh",
  ["-c", helper, "omamotion-file", "install", file("path.lua"), String(bytes("after\n")), "1"],
  { input: "after\n", env: { ...process.env, PATH: evil + ":" + process.env.PATH } })
assert.strictEqual(hijack.status, 0, "helper must ignore a hostile PATH")
assert.strictEqual(fs.readFileSync(file("path.lua"), "utf8"), "after\n")

fs.rmSync(work, { recursive: true, force: true })
console.log("config-writer tests passed")
