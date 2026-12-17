.pragma library

// Display identity for the native tools: the friendly name and glyph the
// chat shows instead of the raw wire name. MCP tools have no entry —
// they keep their raw name and the generic tool glyph.
//
// Pure JS so the mapping is unit-tested; the icons are Material Symbols
// names used by DIcon.

var TOOLS = {
    "web_search": { label: "Web Search", icon: "travel_explore" },
    "webfetch": { label: "Web Fetch", icon: "download" },
    "take_screenshot": { label: "Screenshot", icon: "photo_camera" },
    "run_command": { label: "Shell", icon: "terminal" },
    "read_file": { label: "Read File", icon: "description" },
    "write_file": { label: "Write File", icon: "save" },
    "edit_file": { label: "Edit File", icon: "edit" },
    // Hermes server-executed tools — the chips these names drive come
    // from hermes.tool.progress events, not Nexus-side dispatch.
    "web_extract": { label: "Web Extract", icon: "download" },
    "search_files": { label: "Search Files", icon: "search" },
    "patch": { label: "Patch", icon: "edit" },
    "execute_code": { label: "Execute Code", icon: "code" },
    "delegate_task": { label: "Delegate Task", icon: "hub" },
    "browser_exec": { label: "Browser", icon: "language" },
    "vision_analyze": { label: "Vision", icon: "photo_camera" },
    "memory": { label: "Memory", icon: "psychology" },
    "skill_view": { label: "Skill View", icon: "extension" },
    "skill_manage": { label: "Skill Manage", icon: "extension" },
    "skills_list": { label: "Skills List", icon: "extension" },
    "tool_search": { label: "Tool Search", icon: "search" },
    "tool_describe": { label: "Tool Info", icon: "info" },
    "tool_call": { label: "Tool Call", icon: "handyman" }
};

var FALLBACK_ICON = "handyman";

function isNative(name) {
    return Object.prototype.hasOwnProperty.call(TOOLS, String(name || ""));
}

// Friendly label, or the raw name for MCP tools.
function label(name) {
    var key = String(name || "");
    var meta = TOOLS[key];
    return meta ? meta.label : key;
}

// Glyph name for DIcon.
function icon(name) {
    var key = String(name || "");
    var meta = TOOLS[key];
    return meta ? meta.icon : FALLBACK_ICON;
}
