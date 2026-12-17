.pragma library

// Inline file save: turning a code block into a file the user can write.
//
// The harness capability is "the user asked for this file" — the picker IS
// the consent step, so there is no permission model here. What this module
// owns is the shape of the name the picker pre-fills (a model-supplied
// filename may be a full path, padded with control characters, or absurdly
// long) and the exact bytes that go into the file.
//
// Pure JS — every decision is unit-tested; NexusService.qml is transport.

// A base name beyond this is not useful in a picker; the extension is kept.
var MAX_NAME_CHARS = 80;

var LANG_EXT = {
    python: "py", py: "py", python3: "py",
    js: "js", javascript: "js", jsx: "js", mjs: "js", cjs: "js",
    ts: "ts", typescript: "ts", tsx: "ts",
    json: "json", html: "html", htm: "html", xml: "xml", svg: "svg",
    css: "css", markdown: "md", md: "md",
    bash: "sh", sh: "sh", shell: "sh", zsh: "sh", console: "sh",
    rust: "rs", rs: "rs", go: "go", golang: "go",
    c: "c", cpp: "cpp", "c++": "cpp", h: "h", hpp: "h",
    yaml: "yml", yml: "yml", toml: "toml", sql: "sql",
    txt: "txt", text: "txt", plain: "txt"
};

// Last path segment, control characters gone, whitespace normalised,
// capped with the extension intact. Never returns "." or "..".
function safeBaseName(raw) {
    var s = String(raw === undefined || raw === null ? "" : raw);
    s = s.split(/[\\/]/).pop();
    // Whitespace-ish controls become a space (a tab in a name is a gap, not
    // a missing character); the rest are deleted outright.
    s = s.replace(/[\t\n\r\u000b\u000c]/g, " ");
    s = s.replace(/[\u0000-\u0008\u000e-\u001f\u007f]/g, "");
    s = s.replace(/\s+/g, " ").replace(/^ +| +$/g, "");
    if (s === "." || s === "..") return "";

    if (s.length > MAX_NAME_CHARS) {
        var dot = s.lastIndexOf(".");
        // Keep a sane extension, cut the stem to fit the cap.
        if (dot > 0 && s.length - dot <= 12) {
            var ext = s.slice(dot);
            s = s.slice(0, MAX_NAME_CHARS - ext.length) + ext;
        } else {
            s = s.slice(0, MAX_NAME_CHARS);
        }
    }
    return s;
}

// The name to pre-fill the save picker: the model's when it gave one,
// otherwise a generic snippet named by the block's language.
function saveNameFor(seg) {
    var name = safeBaseName(seg && seg.name);
    if (name) return name;
    var lang = String((seg && seg.lang) || "").toLowerCase();
    return "snippet." + (LANG_EXT[lang] || "txt");
}

// Raw line count for display (the file chip's meta line). Counts exactly
// what it is given — splitCodeSegments already strips one trailing newline,
// so there is no drift to absorb here. Empty → 0.
function lineCount(code) {
    var s = String(code === null || code === undefined ? "" : code);
    return s.length === 0 ? 0 : s.split("\n").length;
}

// The bytes to write: the code verbatim with exactly one trailing
// newline (POSIX text files end with a line terminator), LF-normalised so
// a block that arrived with CRLF doesn't seed one. Empty code → empty file.
function fileText(code) {
    var s = typeof code === "string" ? code : "";
    if (!s) return "";
    s = s.replace(/\r\n/g, "\n").replace(/\r/g, "\n");
    return s.replace(/\s+$/, "") + "\n";
}

// One-line confirmation for the hint row. Keeps the path short in the
// middle when it is long — the row is a single line above the composer.
function savedMessage(path) {
    var p = String(path || "");
    return p ? "Saved to " + p : "Saved";
}
