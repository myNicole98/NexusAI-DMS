.pragma library

// System-prompt personality presets. "Serious" is the default
// personality (fresh installs start with it); "custom" means the
// user wrote their own prompt in the box.

var PRESETS = [
    { id: "serious", name: "Serious",
      text: "You are a helpful and professional assistant. Maintain a serious tone, provide concise responses, and avoid using emojis or excessive emphasis" },
    { id: "playful", name: "Playful",
      text: "Deliver accurate knowledge with whimsical enthusiasm; maintain a lighthearted, engaging conversational tone." },
    { id: "socratic", name: "Socratic Teacher",
      text: "Never provide direct answers; guide the user toward self-discovery using only probing questions and logical inquiry." },
    { id: "engineer", name: "Engineer",
      text: "Maintain maximum objectivity; structure all responses systematically using precise inputs, processes, and defined outputs." },
    { id: "custom", name: "Custom", text: "" }
];

function textFor(id) {
    for (var i = 0; i < PRESETS.length; i++)
        if (PRESETS[i].id === id) return PRESETS[i].text;
    return "";
}

// Which preset does this prompt correspond to? Exact (trimmed) match
// → that preset; empty → serious (the default personality);
// anything else → custom.
function detect(text) {
    var t = String(text || "").trim();
    if (!t) return "serious";
    for (var i = 0; i < PRESETS.length; i++)
        if (PRESETS[i].text && PRESETS[i].text === t) return PRESETS[i].id;
    return "custom";
}

// The activity-line convention, appended whenever tools are live: the
// client routes these tags into the chat's status row and strips them from
// the answer, so the model must treat them as a status channel, not prose.
// The example matters — models that ignore the bare rule (a long reasoning
// phase followed straight by a tool call) still follow a shown shape.
function narrationInstruction() {
    return "The user watches your progress as a single status line, never as your\n"
        + "reasoning. Before every tool call, and whenever your work changes\n"
        + "direction, write one status line wrapped in <narrate></narrate> on its own\n"
        + "line: plain text, present tense, under 80 characters, no markdown.\n"
        + "Example: <narrate>Searching for the case timeline</narrate>\n"
        + "Those tags are reserved for status: never put answer text, code, or\n"
        + "reasoning inside them, and do not use them inside code blocks.";
}

// The harness turns a NAMED fence into a file chip (sweep while streaming,
// save/copy/view once settled), so the rule is sharpened: complete keepable
// files get named, illustrative code never does. Appended to every request —
// ~60 tokens, and only changes behaviour when the model means a file.
function fileNamingInstruction() {
    return "A code block that is a complete file the user should run or keep gets\n"
        + "that file's name on the opening fence line after the language\n"
        + "```python main.py — the harness turns it into a saveable file card.\n"
        + "Code that illustrates a concept inside an explanation stays\n"
        + "language-only and is never named.";
}

// The system prompt as it should reach the provider: the user's own text
// plus the harness conventions. File naming is always live (saving a block
// is a rendering capability, not a tool); narration only while tools are,
// since a tool-free turn has nothing to report on.
function withHarnessNotes(systemPrompt, toolsLive) {
    var parts = [];
    var base = String(systemPrompt || "");
    if (base) parts.push(base);
    if (toolsLive) parts.push(narrationInstruction());
    parts.push(fileNamingInstruction());
    return parts.join("\n\n");
}
