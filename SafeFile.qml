import QtQuick
import Quickshell.Io
import "LuaConfig.js" as LuaConfig

// Bounded, no-follow reads and same-directory atomic replacement.
// Checked writes compare the last read with the staged backup before
// replacing either file. Another editor may have saved since we opened.
// If that read found no file, there must still be none when we write.
QtObject {
    id: gate

    // Absolute path of the file to manage.
    property string path: ""

    // Whether a write snapshots what it replaces. Off for files that are
    // regenerated rather than edited, so they leave no stray .bak behind.
    property bool keepBackup: true
    property bool checkChanges: false

    // True while a helper run is in flight.
    property bool busy: false
    readonly property bool reading: !!readProc && readProc.running

    signal written(bool ok, string message)
    // text is the config's contents, already bounded by the helper.
    signal loaded(bool ok, string text, string message)
    signal probed(bool available)

    // Exit code of the last write. 26 means the file was not as last read.
    property int writeCode: 0

    // Internal run bookkeeping.
    property string pendingText: ""
    property string mode: "install"

    readonly property string helper: [
        "set -u",
        "IFS=' \t\n'",
        "# Resolve every tool from a fixed PATH. This helper is the security",
        "# boundary; inheriting PATH would let anything earlier on it stand in",
        "# for dd, mktemp or mv.",
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
        "export PATH",
        "mode=$1",
        "target=$2",
        "want=$3",
        "keepbak=${4-1}",
        "dir=${target%/*}",
        "[ \"$dir\" = \"$target\" ] && dir=.",
        "backup=$target.omamotion.bak",
        "",
        "# Path tests are a fast reject only. Every read below re-opens with",
        "# O_NOFOLLOW on the descriptor it actually reads, so a swap between the",
        "# check and the use cannot redirect us.",
        "if [ -L \"$target\" ]; then exit 11; fi",
        "if [ -e \"$target\" ] && [ ! -f \"$target\" ]; then exit 12; fi",
        "if [ ! -d \"$dir\" ]; then exit 13; fi",
        "",
        "# Bounded no-follow non-blocking read. 17 x 64KiB = 1114112 bytes, one block",
        "# past the 1 MiB limit so an oversized file reads back visibly over it rather",
        "# than silently truncated. O_NONBLOCK stops a planted fifo from hanging us.",
        "readguarded() {",
        "  dd if=\"$1\" iflag=nofollow,nonblock,fullblock bs=65536 count=17 status=none",
        "}",
        "",
        "if [ \"$mode\" = read ]; then",
        "  [ -e \"$target\" ] || exit 24",
        "  readguarded \"$target\" || exit 23",
        "  exit 0",
        "fi",
        "",
        "if [ \"$mode\" = probe ]; then",
        "  [ -L \"$backup\" ] && exit 25",
        "  [ -f \"$backup\" ] || exit 14",
        "  exit 0",
        "fi",
        "",
        "# Closing the studio kills this shell but not its children, so write from a",
        "# child. It then finishes, or stops untouched if its input was cut short,",
        "# instead of dying between replacing the backup and replacing the file.",
        "(",
        "tmp=$(mktemp -- \"$dir/.omamotion.XXXXXX\") || exit 18",
        "btmp=",
        "drop() { rm -f -- \"$tmp\" ${btmp:+\"$btmp\"}; exit \"$1\"; }",
        "bits=",
        "[ -f \"$target\" ] && { bits=$(stat -c %a -- \"$target\" 2>/dev/null) || bits=; }",
        "# A target swapped to a symlink between the check and here would give",
        "# stat the link target's mode; only octal digits are ever applied.",
        "case $bits in ''|*[!0-7]*) bits= ;; esac",
        "if [ -n \"$bits\" ]; then chmod \"$bits\" -- \"$tmp\" 2>/dev/null; else chmod 644 -- \"$tmp\" 2>/dev/null; fi",
        "",
        "if [ \"$mode\" = absent ] && [ -e \"$target\" ]; then drop 26; fi",
        "",
        "# Checked input is the new bytes followed by the previous file for cmp.",
        "if [ \"$mode\" = checked ]; then",
        "  [ -f \"$target\" ] || drop 26",
        "  # fullblock: a short read from the pipe must not count as a whole block.",
        "  dd iflag=count_bytes,fullblock count=\"$want\" bs=65536 status=none > \"$tmp\" || drop 20",
        "else",
        "  cat > \"$tmp\" || drop 20",
        "fi",
        "sync -- \"$tmp\" 2>/dev/null || sync",
        "got=$(stat -c %s -- \"$tmp\" 2>/dev/null) || got=",
        "[ \"$got\" = \"$want\" ] || drop 21",
        "",
        "# Nothing was there when the caller looked. Never replace, or snapshot over",
        "# the backup, a file that has appeared since. -n leaves the stage behind",
        "# when the target exists, whatever status this version of mv reports.",
        "if [ \"$mode\" = absent ]; then",
        "  mv -nT -- \"$tmp\" \"$target\" 2>/dev/null",
        "  if [ -e \"$tmp\" ]; then",
        "    rm -f -- \"$tmp\"",
        "    if [ -e \"$target\" ] || [ -L \"$target\" ]; then exit 26; fi",
        "    exit 22",
        "  fi",
        "  sync -- \"$dir\" 2>/dev/null",
        "  exit 0",
        "fi",
        "",
        "# Snapshot only once the stage is complete and verified, so an aborted write",
        "# never destroys the recovery point. mktemp is O_EXCL so the snapshot cannot",
        "# be a planted symlink, and mv replaces a symlink at $backup instead of",
        "# writing through it -- redirecting straight to $backup followed one.",
        "if [ \"$mode\" = checked ] || { [ \"$keepbak\" = 1 ] && [ -f \"$target\" ]; }; then",
        "  btmp=$(mktemp -- \"$dir/.omamotion.XXXXXX\") || drop 18",
        "  readguarded \"$target\" > \"$btmp\" || drop 19",
        "  if [ \"$mode\" = checked ] && ! cmp -s -- \"$btmp\" -; then drop 26; fi",
        "  [ -n \"$bits\" ] && chmod \"$bits\" -- \"$btmp\" 2>/dev/null",
        "fi",
        "",
        "# Someone may still save between that comparison and the replacement. Swap the",
        "# two files and look at what came out: if it is not what was compared, put it",
        "# back. The staged name is only removed while it holds our own text.",
        "putback() {",
        "  mv --exchange -T -- \"$tmp\" \"$target\" 2>/dev/null && drop \"$1\"",
        "  mv -nT -- \"$tmp\" \"$target\" 2>/dev/null",
        "  rm -f -- \"$btmp\"",
        "  exit \"$1\"",
        "}",
        "if [ \"$mode\" = checked ] && mv --exchange -T -- \"$tmp\" \"$target\" 2>/dev/null; then",
        "  if [ -L \"$tmp\" ] || [ ! -f \"$tmp\" ] || ! cmp -s -- \"$tmp\" \"$btmp\"; then putback 26; fi",
        "  if [ \"$keepbak\" = 1 ]; then mv -fT -- \"$btmp\" \"$backup\" || putback 19; fi",
        "  # Hyprland reloads when the file it was watching is deleted.",
        "  rm -f -- \"$tmp\" \"$btmp\"",
        "  sync -- \"$dir\" 2>/dev/null",
        "  exit 0",
        "fi",
        "",
        "# Without coreutils 9.5 or filesystem support for swapping, replace it directly.",
        "if [ \"$keepbak\" = 1 ] && [ -n \"$btmp\" ]; then mv -fT -- \"$btmp\" \"$backup\" || drop 19",
        "elif [ -n \"$btmp\" ]; then rm -f -- \"$btmp\"; fi",
        "mv -fT -- \"$tmp\" \"$target\" || drop 22",
        "sync -- \"$dir\" 2>/dev/null",
        "exit 0",
        ")",
        "exit $?"
    ].join("\n")

    function describe(code) {
        if (code === 11) return "target is a symlink — refusing to follow it"
        if (code === 12) return "target is not a regular file"
        if (code === 13) return "config directory is missing"
        if (code === 18) return "could not stage a temporary file"
        if (code === 19) return "could not snapshot the current file"
        if (code === 20) return "writing the staged file failed"
        if (code === 21) return "staged file was incomplete — original left untouched"
        if (code === 23) return "config could not be read safely"
        if (code === 24) return "config file not found"
        if (code === notText) return "file is not plain UTF-8 text, so it cannot be saved unchanged"
        if (code === 26) return "file changed on disk. Reload or reopen to load it."
        if (code === 25) return "backup path is a symlink — refusing to follow it"
        if (code === 22) return "could not install the new file"
        return "config helper failed (" + code + ")"
    }

    function command(runMode, bytes) {
        return ["sh", "-c", helper, "omamotion-file", runMode, path,
                String(bytes), keepBackup ? "1" : "0"]
    }

    // ---- reading ----------------------------------------------------------

    // Reported when decoding would alter the file: bytes that are not UTF-8, or
    // a byte order mark. Writing the decoded text back would lose them.
    readonly property int notText: 27
    property int readCode: 0
    property bool readCodeIn: false
    property bool readTextIn: false
    property string readText: ""

    // Load the config through the guarded helper. Fires loaded().
    function read() {
        if (path === "" || readProc.running) return
        readCodeIn = false
        readTextIn = false
        readText = ""
        readProc.command = command("read", 0)
        readProc.running = true
    }

    // Both the exit code and the collected stdout are needed, and they can
    // arrive in either order, so settle only once both are in.
    function settleRead() {
        if (!readCodeIn || !readTextIn) return
        if (readCode === 0 && !LuaConfig.exceedsLimit(readText)
            && readOut.data.byteLength !== LuaConfig.utf8Length(readText)) readCode = notText
        var ok = readCode === 0
        gate.loaded(ok, ok ? readText : "", ok ? "" : describe(readCode))
    }

    function probe() {
        if (path === "" || probeProc.running) return
        probeProc.command = command("probe", 0)
        probeProc.running = true
    }

    // ---- writing ----------------------------------------------------------

    // Replace the managed file with text. Fires written() when done.
    function write(text) {
        if (path === "") {
            gate.written(false, "no config path")
            return
        }
        if (LuaConfig.exceedsLimit(text)) {
            gate.written(false, "refusing to write more than 1 MiB to the config")
            return
        }
        if (busy) {
            gate.written(false, "write already in progress")
            return
        }
        pendingText = String(text)
        mode = !checkChanges ? "install" : readCode === 24 ? "absent" : "checked"
        busy = true
        proc.command = command(mode, LuaConfig.utf8Length(pendingText))
        // onStarted clears this to signal EOF, which also drops the binding,
        // so every run re-arms stdin before it launches.
        proc.stdinEnabled = true
        proc.running = true
    }

    function finish(code) {
        var ok = code === 0
        if (ok) {
            readText = pendingText
            readCode = 0        // the file exists now, even if it did not before
        }
        writeCode = code
        busy = false
        pendingText = ""
        gate.written(ok, ok ? "" : describe(code))
    }

    // ---- processes --------------------------------------------------------

    property Process proc: Process {
        id: proc
        stdinEnabled: false     // re-armed per run by write()
        onStarted: {
            // proc.write() is Process's stdin, not gate.write() above.
            if (gate.mode === "checked") proc.write(gate.pendingText + gate.readText)
            else proc.write(gate.pendingText)
            proc.stdinEnabled = false      // EOF: the helper's `cat` returns
        }
        onExited: function (exitCode, exitStatus) {
            gate.finish(exitStatus === 0 ? exitCode : 99)
        }
    }

    property Process readProc: Process {
        id: readProc
        stdout: StdioCollector {
            id: readOut
            onStreamFinished: {
                gate.readText = readOut.text
                gate.readTextIn = true
                gate.settleRead()
            }
        }
        onExited: function (exitCode, exitStatus) {
            gate.readCode = exitStatus === 0 ? exitCode : 99
            gate.readCodeIn = true
            gate.settleRead()
        }
    }

    property Process probeProc: Process {
        id: probeProc
        onExited: function (exitCode, exitStatus) {
            gate.probed(exitStatus === 0 && exitCode === 0)
        }
    }
}
