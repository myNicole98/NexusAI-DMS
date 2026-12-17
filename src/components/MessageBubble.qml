import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import qs.Common
import qs.DCommon.Widgets
import qs.Widgets
import "../lib/Markdown.js" as Markdown
import "../lib/SyntaxHighlight.js" as SyntaxHighlight
import "../lib/TextReveal.js" as TextReveal
import "../lib/ModelIcons.js" as ModelIcons
import "../lib/NativeToolMeta.js" as NativeToolMeta
import "../lib/ActivityModel.js" as ActivityModel
import "../lib/FileSave.js" as FileSave

Rectangle {
    id: bubble

    property var service: null
    // The owning ListView (wired by MessageList's delegate): used for
    // viewport-relative sizing and tall-code-block copy registration.
    property var listView: null
    property real viewportHeight: listView ? listView.height : 0

    // NOTE: plain (non-required) properties on purpose — MessageList binds
    // them via the delegate's `model.*` context object, and a delegate that
    // declares required properties loses context-property access (Qt 6).
    property string msgId: ""
    property string role: ""         // "user" | "assistant" | "system"
    property string content: ""
    property string thinking: ""
    property string modelUsed: ""    // logical model id (what the API got)
    // Provider the message was sent through — model renames are
    // stored per provider instance, so resolving the display label
    // needs both ids.
    property string modelProviderId: ""
    // JSON string of [{mime, data}] image attachments (user messages).
    property string attachments: "[]"
    // toolLog is a JSON string (QML ListModel does not persist JS
    // object arrays in roles). The bubble parses it on the fly via
    // the toolLogArr computed property below.
    property string toolLog: "[]"
    property string msgState: ""     // streaming | done | error | cancelled
    property string stats: ""
    property real msgTimestamp: 0    // ms epoch, from the model role

    readonly property bool isUser: role === "user"
    readonly property bool isStreaming: msgState === "streaming"
    // Live tok/s while streaming, else final stats.
    readonly property string footerStats: bubble.isStreaming
        ? (bubble.service ? bubble.service.streamingStats : "")
        : stats
    // Pause the reveal while the panel is hidden.
    readonly property bool _winVisible:
        Window.window ? Window.window.visible : true

    // Display label for the assistant header: the user's custom
    // rename when one exists, else the logical id. Resolves live, so
    // later renames update existing bubbles too.
    readonly property string modelLabel: {
        var _v = bubble.service ? bubble.service.providersVersion : 0;
        return bubble.service
            ? bubble.service.modelLabel(bubble.modelProviderId, bubble.modelUsed)
            : bubble.modelUsed;
    }

    // Parsed attachments (safely [] on parse error).
    readonly property var attachmentsArr: {
        try {
            var v = JSON.parse(bubble.attachments || "[]");
            return Array.isArray(v) ? v : [];
        } catch (e) { return []; }
    }

    // theme-driven palette for markdown. Background tints are pre-blended
    // to OPAQUE colors against the panel surface: messages live inside the
    // panel's layer texture, and Qt repaints table cells/lines in place —
    // a translucent brush gets composited again on every repaint (table
    // headers visibly brighten toward the accent when a cell is clicked).
    readonly property var mdColors: ({
        codeBg: Theme.surfaceContainerHigh,
        inlineCodeBg: bubble.blendOver(Theme.surfaceText, Theme.surfaceContainer, 0.10),
        inlineCodeColor: Theme.primary,
        blockquoteBg: bubble.blendOver(Theme.surfaceContainerHighest, Theme.surfaceContainer, 0.5),
        blockquoteBorder: Theme.outlineVariant,
        blockquoteText: Theme.surfaceVariantText,
        linkColor: Theme.primary,
        linkHoverColor: Theme.primary,
        linkHoverBg: bubble.blendOver(Theme.surfaceText, Theme.surfaceContainer, 0.14),
        headingColor: Theme.surfaceText,
        tableHeaderBg: bubble.blendOver(Theme.primary, Theme.surfaceContainer, 0.08),
        tableRowAltBg: bubble.blendOver(Theme.surfaceText, Theme.surfaceContainer, 0.03),
        tableBorderColor: Theme.outlineVariant,
        syntax: ({
            comment: Theme.surfaceVariantText,
            string: Theme.success,
            number: Theme.warning,
            keyword: Theme.secondary,
            "function": Theme.info,
            type: Theme.tertiary
        })
    })

    // Small icon button used in message footers and the code-block
    // sticky bar. Rest color follows surfaceVariantText; hover shifts
    // to the accent (Theme.primary). HoverHandler + cursorShape — the
    // exact recipe of the working bottom-bar chips; the base must be
    // a Rectangle like those chips (plain Item ignored the cursor).
    component HoverIcon : Rectangle {
        id: hov
        color: "transparent"
        property string iconName: ""
        property int iconSize: 18
        property string iconColor: Theme.surfaceVariantText
        signal clicked()
        property bool _hovered: false
        HoverHandler {
            id: hover
            cursorShape: Qt.PointingHandCursor
            onHoveredChanged: parent._hovered = hovered
        }
        TapHandler { onTapped: hov.clicked() }
        DIcon {
            anchors.centerIn: parent
            name: hov.iconName
            size: hov.iconSize
            color: hov._hovered ? Theme.primary : hov.iconColor
            Behavior on color { ColorAnimation { duration: 180 } }
        }
        // Touch target matches the icon; the glyph paints at
        // iconSize inside.
        implicitWidth: 18
        implicitHeight: 18
    }

    function _highlight(code, lang) {
        return SyntaxHighlight.highlightCode(code, lang, mdColors.syntax);
    }

    // Opaque pre-blend of fg over bg at alpha (see mdColors).
    function blendOver(fg, bg, alpha) {
        return Qt.rgba(
            bg.r + (fg.r - bg.r) * alpha,
            bg.g + (fg.g - bg.g) * alpha,
            bg.b + (fg.b - bg.b) * alpha,
            1);
    }

    // Re-render one markdown segment with the hovered link styled.
    // Deliberately bypasses _segCache: the hover variant must not evict
    // the settled, hover-free html.
    function markdownHoverHtml(text, hoverUrl) {
        return Markdown.markdownToHtml(text, mdColors, _highlight, hoverUrl);
    }

    // ── Chronological flow (grouped into activity rows) ───────────
    // The flow role records the response structure in production
    // order: k = thinking box, n = one model-written status line,
    // x = text segment, c = tool chip (toolLog index). k/n/x hold
    // [a,b) offsets into the thinking/narration/content strings.
    // Runs of work between text segments collapse into one activity
    // row (ActivityModel.group); messages without a flow (old chats)
    // synthesize the legacy layout: one box with chips interleaved by
    // thinkingAt, then the whole content.
    property string flow: "[]"
    // The model's own status lines (one per line, "\n"-terminated).
    property string narration: ""

    readonly property var flowArr: {
        try { var v = JSON.parse(bubble.flow || "[]");
              return Array.isArray(v) ? v : []; }
        catch (e) { return []; }
    }

    readonly property var effectiveFlow: {
        if (flowArr.length > 0) return flowArr;
        // User rows render through the dedicated user bubble — no
        // flow entries (would double-render the text).
        if (bubble.isUser) return [];
        var segs = [];
        var log = bubble.toolLogArr;
        var prev = 0;
        for (var i = 0; i < log.length; i++) {
            var e = log[i];
            var at = e && e.thinkingAt ? e.thinkingAt : 0;
            if (at > thinking.length) at = thinking.length;
            if (at < prev) at = prev;
            if (at > prev) segs.push({ t: "k", a: prev, b: at, ms: 0 });
            segs.push({ t: "c", i: i });
            prev = at;
        }
        if (thinking.length > prev)
            segs.push({ t: "k", a: prev, b: thinking.length, ms: 0 });
        if (segs.length === 0 && thinking.length > 0)
            segs.push({ t: "k", a: 0, b: thinking.length, ms: 0 });
        if (content.length > 0)
            segs.push({ t: "x", a: 0, b: content.length });
        return segs;
    }

    // Activity expansion state (flow index of the block → bool). Reassigned
    // on toggle so var-property bindings re-evaluate.
    property var _openActivity: ({})

    function isActivityOpen(idx) {
        return _openActivity[idx] === true;
    }

    function toggleActivity(idx) {
        var m = Object.assign({}, _openActivity);
        m[idx] = !isActivityOpen(idx);
        _openActivity = m;
    }

    // Render model: the live entry's range extends to the current mirror
    // length (the service persists open entries with a stale b), then the
    // prepared entries collapse into one activity block per working phase.
    readonly property var flowRender: {
        var src = bubble.effectiveFlow;
        var streaming = bubble.msgState === "streaming";
        var prepared = [];
        for (var i = 0; i < src.length; i++) {
            var e = src[i];
            if (!e) continue;
            var live = streaming && i === src.length - 1;
            if (e.t === "k") {
                prepared.push({ t: "k", a: e.a,
                                b: live ? bubble.thinking.length : e.b,
                                ms: e.ms || 0 });
            } else if (e.t === "n") {
                prepared.push({ t: "n", a: e.a,
                                b: live ? bubble.narration.length : e.b });
            } else if (e.t === "x") {
                prepared.push({ t: "x", a: e.a,
                                b: live ? bubble.content.length : e.b });
            } else if (e.t === "c") {
                prepared.push({ t: "c", i: e.i });
            }
        }
        return ActivityModel.group(prepared, bubble.toolLogArr,
            streaming && prepared.length > 0 ? prepared.length - 1 : -1,
            NativeToolMeta.label, bubble.content);
    }

    // Settled-render cache: closed boxes/segments re-evaluate their
    // bindings whenever the flow rebuilds; exact-text caching keeps
    // those re-renders free. Cleared on theme change (colors are
    // baked into the html).
    property var _segCache: ({ keys: [], htmls: [] })

    function _cachedSegHtml(text) {
        if (!text) return "";
        var c = _segCache;
        for (var i = 0; i < c.keys.length; i++)
            if (c.keys[i] === text) return c.htmls[i];
        var html = Markdown.markdownToHtml(text, mdColors, _highlight);
        c.keys.push(text);
        c.htmls.push(html);
        if (c.keys.length > 40) { c.keys.shift(); c.htmls.shift(); }
        return html;
    }

    function staticThinkHtml(text) {
        return _cachedSegHtml(text);
    }

    // Closed flow entries render from the final strings.
    function entryThinkHtml(a, b) {
        return _cachedSegHtml(thinking.substring(a, b));
    }

    function entrySegs(a, b) {
        var segs = Markdown.splitCodeSegments(content.substring(a, b));
        for (var i = 0; i < segs.length; i++)
            if (segs[i].type === "text")
                segs[i].html = _cachedSegHtml(segs[i].text);
        return segs;
    }

    // Per-box expansion state (srcIdx → bool). Default: the live box
    // is open, closed boxes collapsed; a manual toggle sticks.
    property var _openBoxes: ({})

    function isBoxOpen(idx, live) {
        if (_openBoxes[idx] === undefined) return live;
        return _openBoxes[idx];
    }

    function toggleBox(idx, live) {
        var m = Object.assign({}, _openBoxes);
        m[idx] = !isBoxOpen(idx, live);
        _openBoxes = m;
    }

    // Per-tool-entry expansion state (index in toolLog → bool).
    // Reassigned on toggle so var-property bindings re-evaluate.
    property var _expandedTools: ({})

    // Parsed toolLog (the role is a JSON string because QML
    // ListModel can't store JS object arrays in roles). Re-evaluates
    // when toolLog changes; safely returns [] on parse error.
    readonly property var toolLogArr: {
        try { var v = JSON.parse(bubble.toolLog || "[]");
              return Array.isArray(v) ? v : []; }
        catch (e) { return []; }
    }

    function isToolExpanded(idx) {
        return !!_expandedTools[idx];
    }

    function toggleToolExpand(idx) {
        var m = Object.assign({}, _expandedTools);
        m[idx] = !m[idx];
        _expandedTools = m;
    }

    // Pretty-print a tool's raw detail: recursively unescape nested
    // JSON strings, re-stringify with 2-space indent; raw text falls
    // through. Never truncated (lives in a collapsible block).
    function formatToolDetail(raw) {
        if (!raw) return "";
        var text = String(raw);
        function unescapeStrings(v) {
            if (typeof v === "string") {
                try {
                    var inner = JSON.parse(v);
                    if (inner && typeof inner === "object")
                        return unescapeStrings(inner);
                } catch (e) { /* not JSON, keep as-is */ }
                return v;
            }
            if (Array.isArray(v)) {
                var out = [];
                for (var i = 0; i < v.length; i++)
                    out.push(unescapeStrings(v[i]));
                return out;
            }
            if (v && typeof v === "object") {
                var r = {};
                for (var k in v)
                    if (Object.prototype.hasOwnProperty.call(v, k))
                        r[k] = unescapeStrings(v[k]);
                return r;
            }
            return v;
        }
        try {
            var parsed = JSON.parse(text);
            var unescaped = unescapeStrings(parsed);
            text = JSON.stringify(unescaped, null, 2);
        } catch (e) { /* not JSON, show as-is */ }
        if (text.length > 300)
            text = text.replace(/([^\n]{300})/g, "$1\n");
        return text;
    }

    function ponderedLabel(entry) {
        var ms = entry ? (entry.ms || 0) : 0;
        if (ms < 5000) return "Pondered briefly";
        return "Pondered for " + Math.round(ms / 1000) + " seconds";
    }

    // The collapsed line is model-written free text, and SweepLabel lays
    // out one Text per character: clamp before it gets there. Cut on a
    // code-point boundary so a surrogate pair (emoji) never splits.
    function clampActivityLabel(s) {
        var text = String(s || "");
        var max = 90;
        if (text.length <= max) return text;
        var cut = max;
        var code = text.charCodeAt(cut - 1);
        if (code >= 0xD800 && code <= 0xDBFF) cut--;
        return text.substring(0, cut) + "…";
    }

    // ── Segmented body rendering + batch reveal ───────────────────
    // Output flushes in discrete batches, each tinted via
    // Markdown.spliceIntoLastBlock and brightening to full color over
    // fadeMs (span-alpha re-render — the only way Qt rich text allows).
    // Fragments are cached at batch landing; frames just rewrap.
    property string renderedThinkingHtml: ""
    property var segments: []
    property string shownText: ""
    // Cap new chars per flush: giant stall-bursts would throw the
    // ListView's anchor stale (flicker + dead follow).
    readonly property int flushChars: 300
    property string shownThinking: ""

    readonly property int fadeMs: 240

    // fade-span caches for the batches currently brightening: the
    // content body (last text segment) and the thinking body. Empty
    // tail = no active fade for that region.
    property string _fadePrefix: ""
    property string _fadeTail: ""
    property string _fadeSuffix: ""
    property real _fadeStartMs: 0
    property string _thinkFadePrefix: ""
    property string _thinkFadeTail: ""
    property string _thinkFadeSuffix: ""
    property real _thinkFadeStartMs: 0

    function _fadeColor(k) {
        // dim → full, ease-out (surfaceText alpha)
        return Theme.withAlpha(Theme.surfaceText,
                               0.45 + 0.55 * (k * (2 - k)));
    }

    function _thinkFadeColor(k) {
        // thinking text settles at surfaceTextMedium (0.7 alpha);
        // start bright enough to stay readable while scrolling in
        return Theme.withAlpha(Theme.surfaceText,
                               0.3 + 0.4 * (k * (2 - k)));
    }

    // Splits rendered html at the batch start and returns the initial
    // faded html; when no safe anchor exists (a spaceless-script run
    // walks back to 0, or the block splice finds no anchor) renders
    // the text UN-faded — never blank, and a fadeless region cannot
    // re-dim, so no blink.
    function _fadeSplit(cache, text, batchStart) {
        var ph = "\x01F\x01";   // 3 chars — suffix must cut at ph.length
        var i = batchStart;
        if (i <= 0) i = 0;
        while (i > 0 && !/\s/.test(text[i - 1])) i--;
        var head = Markdown.markdownToHtml(text.substring(0, i),
                                           mdColors, _highlight);
        if (!head) return { prefix: "", tail: "", suffix: "",
                            html: Markdown.markdownToHtml(text, mdColors, _highlight) };
        var tail = Markdown.escapeHtml(text.substring(i));
        var spliced = Markdown.spliceIntoLastBlock(head, ph);
        var cut = spliced.indexOf(ph);
        if (cut < 0) return { prefix: "", tail: "", suffix: "",
                              html: Markdown.markdownToHtml(text, mdColors, _highlight) };
        var parts = {
            prefix: spliced.substring(0, cut),
            tail: tail,
            suffix: spliced.substring(cut + ph.length),
            html: ""
        };
        parts.html = parts.prefix
            + '<span style="color: ' + cache(0) + ';">'
            + tail + "</span>" + parts.suffix;
        return parts;
    }

    // fadeFrom: offset where the newest batch began (-1 = settled),
    // relative to the LIVE flow entry. Streaming renders at most
    // shownText/shownThinking (advanced ≤flushChars/tick).
    function flushBatches(contentFrom, thinkFrom) {
        var streaming = msgState === "streaming";
        var last = (flowRender && flowRender.length > 0)
            ? flowRender[flowRender.length - 1] : null;
        // The batch fade works on the live RAW entry: when the phase is
        // still working, that entry sits inside the live activity block.
        var live = last && last.t === "act"
            ? (last.items && last.items.length > 0
               ? last.items[last.items.length - 1] : null)
            : last;
        segments = [];
        renderedThinkingHtml = "";
        if (isUser || !live) return;
        if (live.t === "x") {
            var end = streaming
                ? Math.min(shownText.length, content.length) : live.b;
            if (end <= live.a) return;
            var renderText = content.substring(live.a, end);
            if (streaming && contentFrom >= 0
                    && contentFrom - live.a < renderText.length) {
                var rel = contentFrom - live.a;
                if (rel < 0) rel = 0;
                var segs = Markdown.splitCodeSegments(renderText);
                for (var i = 0; i < segs.length; i++) {
                    if (segs[i].type !== "text") continue;
                    var r = -1;
                    if (i === segs.length - 1) {
                        r = rel - (renderText.length - segs[i].text.length);
                        if (r < 0) r = 0;
                        if (r >= segs[i].text.length) r = -1;
                    }
                    if (r >= 0) {
                        var parts = _fadeSplit(_fadeColor, segs[i].text, r);
                        _fadePrefix = parts.prefix;
                        _fadeTail = parts.tail;
                        _fadeSuffix = parts.suffix;
                        segs[i].html = parts.html;
                    } else {
                        segs[i].html = Markdown.markdownToHtml(
                            segs[i].text, mdColors, _highlight);
                    }
                }
                segments = segs;
            } else {
                segments = buildSegments(renderText);
            }
        } else if (live.t === "k") {
            var endT = streaming
                ? Math.min(shownThinking.length, thinking.length) : live.b;
            if (endT <= live.a) return;
            var renderThink = thinking.substring(live.a, endT);
            if (streaming && thinkFrom >= 0
                    && thinkFrom - live.a < renderThink.length) {
                var relT = thinkFrom - live.a;
                if (relT < 0) relT = 0;
                var tp = _fadeSplit(_thinkFadeColor, renderThink, relT);
                _thinkFadePrefix = tp.prefix;
                _thinkFadeTail = tp.tail;
                _thinkFadeSuffix = tp.suffix;
                renderedThinkingHtml = tp.html;
            } else {
                renderedThinkingHtml = Markdown.markdownToHtml(
                    renderThink, mdColors, _highlight);
            }
        }
    }

    function buildSegments(text) {
        var segs = Markdown.splitCodeSegments(text);
        for (var i = 0; i < segs.length; i++)
            if (segs[i].type === "text")
                segs[i].html = Markdown.markdownToHtml(
                    segs[i].text, mdColors, _highlight);
        return segs;
    }

    // Read msgState directly, never the derived isStreaming binding —
    // inside change handlers QML serves stale dependent values.
    // Word-aligned reveal: advance only through the last COMPLETED word
    // (TextReveal.cut), so a fragment never fades twice — an unfinished
    // trailing token holds until its whitespace lands, and finalize
    // shows the remainder instantly.
    function revealTick() {
        if (isUser || msgState !== "streaming") return;
        var prevC = shownText.length;
        var prevT = shownThinking.length;
        // render cap: ≤flushChars new chars enter the layout per tick
        shownText = content.substring(0, TextReveal.cut(content, prevC, flushChars));
        shownThinking = thinking.substring(0, TextReveal.cut(thinking, prevT, flushChars));
        if (shownText.length === prevC && shownThinking.length === prevT) return;
        flushBatches(prevC, prevT);
        _fadeStartMs = Date.now();
        _thinkFadeStartMs = Date.now();
        fadeTimer.start();
    }

    // One brightening frame per active region; stops itself when both
    // fades complete (before the next batch lands).
    function fadeFrame() {
        if (msgState !== "streaming") { fadeTimer.stop(); return; }
        var now = Date.now();
        var active = false;
        if (_fadeTail.length > 0) {
            var k = Math.min(1, (now - _fadeStartMs) / fadeMs);
            var html = _fadePrefix
                + '<span style="color: ' + _fadeColor(k) + ';">'
                + _fadeTail + "</span>" + _fadeSuffix;
            if (k >= 1) {
                html = _fadePrefix + _fadeTail + _fadeSuffix;
                _fadeTail = "";
            } else active = true;
            var segs = segments.slice();
            var last = segs[segs.length - 1];
            var copy = {};
            for (var key in last) copy[key] = last[key];
            copy.html = html;
            segs[segs.length - 1] = copy;
            segments = segs;
        }
        if (_thinkFadeTail.length > 0) {
            var kt = Math.min(1, (now - _thinkFadeStartMs) / fadeMs);
            renderedThinkingHtml = _thinkFadePrefix
                + '<span style="color: ' + _thinkFadeColor(kt) + ';">'
                + _thinkFadeTail + "</span>" + _thinkFadeSuffix;
            if (kt >= 1) {
                renderedThinkingHtml = _thinkFadePrefix + _thinkFadeTail
                    + _thinkFadeSuffix;
                _thinkFadeTail = "";
            } else active = true;
        }
        if (!active) fadeTimer.stop();
    }

    onMsgStateChanged: {
        if (msgState === "streaming") {
            shownText = "";
            shownThinking = "";
        } else {
            shownText = content;
            shownThinking = thinking;
        }
        fadeTimer.stop();
        flushBatches(-1, -1);
    }
    onContentChanged: {
        if (msgState !== "streaming") flushBatches(-1, -1);
    }
    onThinkingChanged: {
        if (msgState !== "streaming") flushBatches(-1, -1);
    }
    onMdColorsChanged: {   // live theme switch → recolor completed bubbles
        _segCache = ({ keys: [], htmls: [] });   // html bakes theme colors
        shownText = content;
        shownThinking = thinking;
        flushBatches(-1, -1);
    }
    Component.onCompleted: {
        flushBatches(-1, -1);
        _maybePlayEntrance();
    }

    // Batch ticker: one reveal per interval. The final render is
    // synchronous via onMsgStateChanged, never the timer. Never for
    // user rows: they are plain text and terminal from creation.
    Timer {
        id: renderTimer
        interval: 20
        repeat: true
        running: bubble.isStreaming && !bubble.isUser && bubble._winVisible
        onTriggered: bubble.revealTick()
    }

    // Brightening frames while a batch fades in.
    Timer {
        id: fadeTimer
        interval: 20
        repeat: true
        running: false
        onTriggered: bubble.fadeFrame()
    }

    // User: hug-width bubble; assistant: bare content on the panel.
    // Root stays full-width/transparent so footers align below.
    readonly property real maxBubbleWidth: parent ? parent.width * 2 / 3 : 300

    width: parent ? parent.width : 300
    // Rectangle defaults to solid white — must stay explicitly
    // transparent; all painted surfaces live in the children.
    color: "transparent"
    implicitHeight: layout.implicitHeight + 20

    // ── Entrance animation (fresh user messages) ──────────────────
    // Fade + slide-up only for freshly appended delegates; recreated
    // ones stay static. Imperative writes are safe here (no opacity
    // binding on root; Translate never disturbs ListView layout).
    transform: Translate { id: entranceShift }

    ParallelAnimation {
        id: entranceAnim
        NumberAnimation {
            target: bubble; property: "opacity"
            from: 0; to: 1
            duration: 300; easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: entranceShift; property: "y"
            from: 12; to: 0
            duration: 300; easing.type: Easing.OutCubic
        }
    }

    function _maybePlayEntrance() {
        if (!isUser) return;
        if (!(msgTimestamp > 0) || Date.now() - msgTimestamp > 2000) return;
        bubble.opacity = 0;
        entranceShift.y = 12;
        entranceAnim.start();
    }

    ColumnLayout {
        id: layout
        anchors { left: parent.left; right: parent.right; top: parent.top }
        anchors.margins: 10
        spacing: 6

        // Model label (custom name if renamed) + brand logo keyed off
        // the raw model id.
        Row {
            visible: !bubble.isUser && bubble.modelUsed.length > 0
            spacing: 5

            BrandIcon {
                anchors.verticalCenter: parent.verticalCenter
                size: 13
                stem: ModelIcons.iconForModel(bubble.modelUsed, "")
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: bubble.modelLabel
                color: Theme.surfaceVariantText
                font.pixelSize: 11
            }
        }

        // Chronological flow: one activity row per working phase, answer
        // text as its own segment. Count-based Repeater — delegates are
        // reused across ticks.
        Repeater {
            model: bubble.flowRender ? bubble.flowRender.length : 0

            delegate: Loader {
                id: flowLoader
                required property int index
                readonly property var entry:
                    (bubble.flowRender && index < bubble.flowRender.length)
                    ? bubble.flowRender[index] : null
                Layout.fillWidth: true
                sourceComponent:
                    entry && entry.t === "act" ? activityRowComp : textEntryComp
                onLoaded: {
                    flowLoader.item.entry = Qt.binding(
                        function () { return flowLoader.entry; });
                }
            }
        }

        // Streaming indicator before first content: the same travelling
        // glyph highlight as the tool chips — the characters of the
        // status label brighten as it passes left → right.
        Rectangle {
            id: promptChip
            visible: isStreaming && bubble.flowRender.length === 0
            Layout.fillWidth: false
            implicitWidth: promptLabel.implicitWidth + 12
            implicitHeight: promptLabel.implicitHeight + 6
            radius: 8
            color: "transparent"
            readonly property real half: Math.max(40, width * 0.35)
            property real sweep: 0
            SequentialAnimation on sweep {
                running: promptChip.visible
                loops: Animation.Infinite
                NumberAnimation {
                    from: -promptChip.half
                    to: promptChip.width + promptChip.half
                    duration: 1500
                    easing.type: Easing.InOutSine
                }
                PauseAnimation { duration: 450 }
            }
            function colorAt(px) {
                var k = Math.max(0, 1 - Math.abs(px - promptChip.sweep)
                                 / promptChip.half);
                k = k * k * 0.95;
                var base = Theme.surfaceVariantText;
                var acc = Theme.primary;
                return Qt.rgba(
                    base.r + (acc.r - base.r) * k,
                    base.g + (acc.g - base.g) * k,
                    base.b + (acc.b - base.b) * k, 1);
            }
            SweepLabel {
                id: promptLabel
                anchors.centerIn: parent
                label: "Processing prompt"
                offsetX: promptLabel.x
                colorAt: promptChip.colorAt
            }
        }

        // User bubble: right-aligned, fades during edit; attachments
        // render as thumbnails above the text.
        Rectangle {
            id: userBubble
            visible: isUser
            Layout.alignment: Qt.AlignRight
            readonly property bool hasImages: bubble.attachmentsArr.length > 0
            // Hidden no-wrap Text measures the natural line width —
            // the TextArea's own implicitWidth is circular and
            // collapses under Qt's binding loop guard.
            Text {
                id: userTextMeasure
                visible: false
                text: bubble.content
                font.pixelSize: 13
            }
            Layout.preferredWidth: Math.min(
                Math.max(userTextMeasure.implicitWidth,
                         thumbRow.implicitWidth) + 22,
                bubble.maxBubbleWidth)
            Layout.maximumWidth: bubble.maxBubbleWidth
            implicitHeight: userCol.implicitHeight + 20
            radius: 16
            color: Theme.withAlpha(Qt.darker(Theme.surfaceContainerHighest, 1.15),
                                   Theme.popupTransparency)
            opacity: bubble.service && bubble.msgId.length > 0
                     && bubble.service.editingMessageId === bubble.msgId
                     ? 0.35 : 1
            Behavior on opacity { NumberAnimation { duration: 180 } }

            Column {
                id: userCol
                anchors { left: parent.left; right: parent.right; top: parent.top }
                anchors.margins: 10
                spacing: 8

                Row {
                    id: thumbRow
                    visible: userBubble.hasImages
                    spacing: 6

                    Repeater {
                        model: bubble.attachmentsArr.length

                        delegate: Rectangle {
                            required property int index
                            readonly property var entry:
                                bubble.attachmentsArr[index] || null
                            width: 120
                            height: 84
                            radius: 6
                            color: Theme.withAlpha(Theme.surfaceContainerLowest, 0.6)
                            clip: true

                            Image {
                                anchors.fill: parent
                                asynchronous: true
                                fillMode: Image.PreserveAspectCrop
                                visible: entry && !entry.stripped
                                         && (entry.data || "").length > 0
                                source: visible
                                    ? "data:" + entry.mime + ";base64," + entry.data
                                    : ""
                            }

                            // Persisted chats strip base64 payloads —
                            // show a placeholder chip instead.
                            DIcon {
                                anchors.centerIn: parent
                                name: "image"
                                size: 22
                                visible: entry && entry.stripped
                                color: Theme.surfaceVariantText
                            }
                        }
                    }
                }

                TextArea {
                    id: userText
                    width: parent.width
                    text: bubble.content
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    readOnly: true
                    selectByMouse: true
                    persistentSelection: true
                    color: Theme.surfaceText
                    font.pixelSize: 13
                    background: null
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                }
            }
        }

        // Footer: assistant rows hug left, user rows hug right; the
        // fillers carry the slack width.
        RowLayout {
            Layout.fillWidth: true
            // Visible mid-stream for the live tok/s readout.
            visible: bubble.content.length > 0 || bubble.footerStats.length > 0
            spacing: 8

            Item {
                Layout.fillWidth: true
                visible: isUser
            }

            // User: copy + edit (edit hands the text to the composer).
            HoverIcon {
                visible: isUser && bubble.content.length > 0
                iconName: "content_copy"
                onClicked: Quickshell.execDetached(
                    ["dms", "cl", "copy", bubble.content])
            }
            HoverIcon {
                visible: isUser
                iconName: "edit"
                onClicked: if (bubble.service && bubble.msgId.length > 0)
                    bubble.service.beginEditUserMessage(bubble.msgId)
            }

            // Assistant: regenerate (hidden on error — the Retry
            // button covers that state) + copy.
            HoverIcon {
                visible: !isUser && msgState !== "error" && !bubble.isStreaming
                iconName: "restart_alt"
                onClicked: if (bubble.service && bubble.msgId.length > 0)
                    bubble.service.regenerateMessage(bubble.msgId)
            }
            HoverIcon {
                visible: !isUser && bubble.content.length > 0 && !bubble.isStreaming
                iconName: "content_copy"
                onClicked: Quickshell.execDetached(
                    ["dms", "cl", "copy", bubble.content])
            }

            Text {
                visible: bubble.footerStats.length > 0
                text: bubble.footerStats
                color: Theme.surfaceVariantText
                font.pixelSize: 11
            }

            Item {
                Layout.fillWidth: true
                visible: !isUser
            }
        }

        // Retry affordance for errors
        DButton {
            visible: msgState === "error"
            text: "Retry"
            iconName: "refresh"
            buttonHeight: 32
            onClicked: if (bubble.service) bubble.service.retryLast()
        }
    }

    // Markdown text segment (the proven themed rich-text TextArea)
    Component {
        id: textSegComp
        TextArea {
            id: segText
            property var seg: null
            // Qt emits linkHovered only when the TextArea accepts hover
            // events (hoverEnabled, set explicitly below) AND the signal
            // has a connection — this handler drives the hand cursor and
            // the hover style.
            property string hoverUrl: ""
            readonly property bool hoverStyled: hoverUrl.length > 0
                && seg && seg.type !== "code"
                && bubble.msgState !== "streaming"
            readOnly: true
            textFormat: TextEdit.RichText
            // Qt gates link hover on the item receiving hover events at
            // all: with the Controls default, linkHovered never fired in
            // the panel (no hover style, no hand cursor). Set explicitly.
            hoverEnabled: true
            wrapMode: TextEdit.Wrap
            text: hoverStyled
                ? bubble.markdownHoverHtml(seg.text, hoverUrl)
                : (seg ? seg.html : "")
            color: bubble.msgState === "error" ? Theme.error : Theme.surfaceText
            background: null
            leftPadding: 0
            rightPadding: 0
            topPadding: 0
            bottomPadding: 0
            onSegChanged: hoverUrl = ""
            // Restyling replaces the document, so never do it while the
            // user has a selection (it would be wiped).
            onLinkHovered: (link) => {
                if (selectedText.length === 0)
                    hoverUrl = link || "";
            }
            onSelectedTextChanged: {
                if (selectedText.length === 0 && hoverUrl.length > 0
                        && hoveredLink.length === 0)
                    hoverUrl = "";
            }
            onLinkActivated: (link) => {
                if (/^https?:\/\//i.test(link)) Qt.openUrlExternally(link);
            }

            HoverHandler {
                cursorShape: segText.hoverUrl.length > 0
                    ? Qt.PointingHandCursor : undefined
            }
        }
    }

    // Code segment: a sticky language bar (language + copy) that is
    // ALWAYS visible — it sticks to the viewport top while a tall
    // block is scrolled, with a touch of contrast so code slides
    // under it legibly — and the code below it.
    Component {
        id: codeSegComp
        Rectangle {
            id: codeRect
            property var seg: null
            readonly property string rawCode: seg ? seg.code : ""
            readonly property bool tall: bubble.viewportHeight > 0
                && height >= bubble.viewportHeight - 40
            readonly property int headerH: 34
            // Block top in viewport coords; walk the ancestor chain and
            // subtract the scroll offset.
            readonly property real _viewY: {
                var y = 0;
                var it = codeRect;
                while (it && it !== bubble) {
                    y += it.y;
                    it = it.parent;
                }
                if (bubble.parent) y += bubble.parent.y;
                return y - (bubble.listView ? bubble.listView.contentY : 0);
            }
            // the bar sticks to the viewport top while the block is
            // scrolled, clamped inside the block
            readonly property real headerY:
                Math.max(0, Math.min(height - headerH, -_viewY))

            // Header toggles the code body (settings-menu style).
            property bool collapsed: false

            color: Theme.withAlpha(Theme.surfaceContainerLowest, 0.75)
            radius: 8
            implicitHeight: collapsed
                ? headerH
                : codeCol.implicitHeight + headerH + 10
            clip: true

            ColumnLayout {
                id: codeCol
                visible: !codeRect.collapsed
                anchors { left: parent.left; right: parent.right; top: parent.top }
                anchors.margins: 6
                anchors.topMargin: headerH + 8
                spacing: 4

                TextArea {
                    Layout.fillWidth: true
                    readOnly: true
                    textFormat: TextEdit.RichText
                    wrapMode: TextEdit.Wrap
                    // pre-wrap keeps newlines and wraps long lines.
                    text: codeRect.seg
                        ? "<pre style=\"white-space: pre-wrap; margin: 0;\">"
                          + SyntaxHighlight.highlightCode(
                              codeRect.seg.code, codeRect.seg.lang,
                              bubble.mdColors.syntax) + "</pre>"
                        : ""
                    color: Theme.surfaceText
                    font.family: "monospace"
                    font.pixelSize: 12
                    background: null
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                }
            }

            // Sticky language bar: declared after the code so it sits
            // on top while code slides under it.
            Rectangle {
                id: langBar
                x: 0
                y: codeRect.headerY
                width: parent.width
                height: codeRect.headerH
                radius: 8
                color: Theme.surfaceContainerHigh

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 4

                    // Toggle zone: chevron + language; whole area clickable.
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        RowLayout {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            DIcon {
                                name: "expand_more"
                                size: 16
                                color: codeBarHover.hovered
                                    ? Theme.primary : Theme.surfaceVariantText
                                rotation: codeRect.collapsed ? -90 : 0
                                Behavior on rotation {
                                    NumberAnimation {
                                        duration: 180
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }

                            // The model's filename when the fence carried
                            // one — that is the file this block is — else
                            // the language label.
                            Text {
                                readonly property string label: codeRect.seg
                                    ? (FileSave.safeBaseName(codeRect.seg.name)
                                       || codeRect.seg.lang)
                                    : ""
                                visible: label.length > 0
                                text: label
                                color: Theme.surfaceVariantText
                                font.pixelSize: 13
                                elide: Text.ElideMiddle
                                Layout.maximumWidth: 360
                            }
                        }

                        HoverHandler {
                            id: codeBarHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: codeRect.collapsed = !codeRect.collapsed
                        }
                    }

                    // Save the block as a file. Hidden while the turn is
                    // still streaming (the code isn't finished) and for an
                    // empty block (nothing to write).
                    HoverIcon {
                        visible: !bubble.isStreaming && codeRect.rawCode.length > 0
                        iconName: "save"
                        iconColor: Theme.surfaceVariantText
                        onClicked: {
                            if (bubble.service)
                                bubble.service.requestFileSave(codeRect.seg);
                        }
                    }

                    HoverIcon {
                        iconName: "content_copy"
                        iconColor: Theme.surfaceVariantText
                        onClicked: Quickshell.execDetached(
                            ["dms", "cl", "copy", codeRect.rawCode])
                    }
                }
            }
        }
    }


    // One pondering box per think entry: collapsible header chip
    // (live = "Pondering…", closed = stamped duration), capped
    // auto-scrolling content. Rendered inside an expanded activity row.
    Component {
        id: ponderBoxComp
        ColumnLayout {
            id: ponderPane
            property var entry: null
            readonly property bool live: entry ? entry.live === true : false
            readonly property bool busy: entry ? entry.busy === true : false
            readonly property int srcIdx: entry && entry.srcIdx !== undefined
                ? entry.srcIdx : -1
            readonly property bool expanded:
                bubble.isBoxOpen(srcIdx, live || busy)
            spacing: 4

            Rectangle {
                id: ponderHeader
                Layout.fillWidth: false
                implicitWidth: pHeaderRow.implicitWidth + 16
                implicitHeight: pHeaderRow.implicitHeight + 8
                radius: 8
                color: pHeaderHover.hovered
                    ? Theme.withAlpha(Theme.primary, 0.14) : "transparent"
                Behavior on color { ColorAnimation { duration: 220 } }

                HoverHandler {
                    id: pHeaderHover
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    onTapped: bubble.toggleBox(ponderPane.srcIdx,
                                               ponderPane.live)
                }

                RowLayout {
                    id: pHeaderRow
                    anchors.centerIn: parent
                    spacing: 6

                    Item {
                        width: 16; height: 16
                        DIcon {
                            anchors.centerIn: parent
                            name: "emoji_objects"
                            size: 16
                            color: Theme.surfaceVariantText
                            opacity: pHeaderHover.hovered ? 0 : 1
                            Behavior on opacity {
                                NumberAnimation { duration: 220 }
                            }
                        }
                        DIcon {
                            anchors.centerIn: parent
                            name: "expand_more"
                            size: 16
                            color: Theme.primary
                            opacity: pHeaderHover.hovered ? 1 : 0
                            Behavior on opacity {
                                NumberAnimation { duration: 220 }
                            }
                        }
                    }

                    Text {
                        text: ponderPane.live || ponderPane.busy
                            ? "Pondering..."
                            : (ponderPane.expanded
                               ? "Hide thinking"
                               : bubble.ponderedLabel(ponderPane.entry))
                        color: pHeaderHover.hovered
                            ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: 11
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }
                }
            }

            // Box content: 220px cap + smoothed height; auto-scroll
            // pinned to the bottom while this box is the live one,
            // free after.
            Flickable {
                id: pFlick
                visible: ponderPane.expanded
                Layout.fillWidth: true
                Layout.preferredHeight: pSmoothH
                readonly property int maxH: 220
                property real pSmoothH: Math.min(contentHeight, maxH)
                Behavior on pSmoothH {
                    NumberAnimation { duration: 150; easing.type: Easing.OutQuad }
                }
                contentHeight: pContent.implicitHeight
                clip: true

                property bool pinned: true

                function chase() {
                    if (!pinned || !ponderPane.live) return;
                    if (height <= 0) return;
                    // Scroll ONLY on real overflow of the capped box.
                    // While the box is still growing, growth itself
                    // reveals the new text — chasing here would scroll
                    // content that the height animation is about to
                    // reveal (the per-flush nudge).
                    if (contentHeight - maxH < 10) return;
                    var target = contentHeight - maxH;
                    // huge backlog: snap (safe — plain Flickable has no
                    // item-anchor machinery to fight)
                    if (target - contentY > height) {
                        contentY = target;
                        return;
                    }
                    if (Math.abs(contentY - target) < 0.5) return;
                    pChaseAnim.to = target;
                    pChaseAnim.restart();
                }

                function unpin() {
                    pinned = false;
                    pChaseAnim.stop();
                }

                onContentHeightChanged: chase()

                onDraggingChanged: if (dragging) unpin()
                onFlickingChanged: if (flicking) unpin()
                onContentYChanged: {
                    // the chase only ever increases contentY; any
                    // decrease is the user scrolling up
                    if (contentY < pFlick._lastY - 2) unpin();
                    pFlick._lastY = contentY;
                    if (atYEnd) pinned = true;
                }
                property real _lastY: 0

                NumberAnimation {
                    id: pChaseAnim
                    target: pFlick
                    property: "contentY"
                    // Linear conveyor, same rationale as the message
                    // list follow: eased restarts spike per flush.
                    duration: 200
                    easing.type: Easing.Linear
                }

                WheelHandler {
                    onWheel: (event) => {
                        pFlick.unpin();
                        event.accepted = false;
                    }
                }

                Column {
                    id: pContent
                    width: pFlick.width
                    spacing: 8

                    // This box's thinking text: the live box streams
                    // through the fade machinery; closed boxes render
                    // cached static markdown. Same link-hover treatment as
                    // the body segments (settled text only).
                    TextArea {
                        id: ponderText
                        width: pContent.width
                        property string hoverUrl: ""
                        readonly property bool hoverStyled: hoverUrl.length > 0
                            && !ponderPane.live && !ponderPane.busy
                            && bubble.msgState !== "streaming"
                        readOnly: true
                        textFormat: TextEdit.RichText
                        // Same hover gate as the body text — see
                        // textSegComp.
                        hoverEnabled: true
                        wrapMode: TextEdit.Wrap
                        text: ponderPane.live
                            ? bubble.renderedThinkingHtml
                            : (hoverStyled
                                ? bubble.markdownHoverHtml(
                                      bubble.thinking.substring(
                                          ponderPane.entry ? ponderPane.entry.a : 0,
                                          ponderPane.entry ? ponderPane.entry.b : 0),
                                      hoverUrl)
                                : bubble.entryThinkHtml(
                                      ponderPane.entry ? ponderPane.entry.a : 0,
                                      ponderPane.entry ? ponderPane.entry.b : 0))
                        color: Theme.surfaceTextMedium
                        font.pixelSize: 12
                        background: null
                        leftPadding: 0
                        rightPadding: 0
                        topPadding: 0
                        bottomPadding: 0
                        onVisibleChanged: if (!visible) hoverUrl = ""
                        onLinkHovered: (link) => {
                            if (selectedText.length === 0)
                                hoverUrl = link || "";
                        }
                        onSelectedTextChanged: {
                            if (selectedText.length === 0 && hoverUrl.length > 0
                                    && hoveredLink.length === 0)
                                hoverUrl = "";
                        }

                        HoverHandler {
                            cursorShape: ponderText.hoverUrl.length > 0
                                ? Qt.PointingHandCursor : undefined
                        }
                    }
                }
            }
        }
    }

    // One working phase: a single collapsed status line — what the model
    // said it was doing, or what its steps imply — that expands to the
    // block's narration lines, pondering boxes and tool chips.
    Component {
        id: activityRowComp

        ColumnLayout {
            id: activityPane
            property var entry: null
            readonly property bool live: entry ? entry.live === true : false
            readonly property int srcIdx: entry && entry.srcIdx !== undefined
                ? entry.srcIdx : -1
            readonly property bool expanded: bubble.isActivityOpen(srcIdx)

            readonly property string label: {
                var e = activityPane.entry;
                if (!e) return "";
                return bubble.clampActivityLabel(
                    ActivityModel.narrationLabel(e, bubble.narration)
                    || ActivityModel.deriveLabel(e, activityPane.live)
                    || "Working…");
            }
            readonly property string meta:
                activityPane.entry ? ActivityModel.metaLabel(activityPane.entry) : ""

            // The newest tool this phase touched gives the row its glyph;
            // a phase of pure thinking keeps the idea bulb.
            readonly property string glyph: {
                var items = activityPane.entry ? activityPane.entry.items : [];
                var name = "";
                for (var i = 0; i < items.length; i++)
                    if (items[i] && items[i].t === "c" && items[i].name)
                        name = items[i].name;
                return name ? NativeToolMeta.icon(name) : "emoji_objects";
            }

            spacing: 4

            Rectangle {
                id: activityRow
                Layout.fillWidth: true
                implicitHeight: 30
                radius: 8
                // A long model-written label must not escape the bubble.
                clip: true
                color: activityHover.hovered
                    ? Theme.withAlpha(Theme.primary, 0.14) : "transparent"
                Behavior on color { ColorAnimation { duration: 220 } }

                // Same travelling highlight as the chips: the glyphs
                // brighten left → right while this phase is live, and rest
                // the moment it isn't.
                readonly property real half: Math.max(40, width * 0.30)
                property real sweep: 0
                SequentialAnimation on sweep {
                    running: activityPane.live
                    loops: Animation.Infinite
                    NumberAnimation {
                        from: -activityRow.half
                        to: activityRow.width + activityRow.half
                        duration: 1500
                        easing.type: Easing.InOutSine
                    }
                    PauseAnimation { duration: 450 }
                }
                function colorAt(px) {
                    if (activityHover.hovered) return Theme.primary;
                    if (!activityPane.live) return Theme.surfaceVariantText;
                    var k = Math.max(0, 1 - Math.abs(px - activityRow.sweep)
                                     / activityRow.half);
                    k = k * k * 0.95;
                    var base = Theme.surfaceVariantText;
                    var acc = Theme.primary;
                    return Qt.rgba(
                        base.r + (acc.r - base.r) * k,
                        base.g + (acc.g - base.g) * k,
                        base.b + (acc.b - base.b) * k, 1);
                }
                function iconColor() {
                    return activityRow.colorAt(activityGlyph.x + activityGlyph.width / 2);
                }

                HoverHandler { id: activityHover; cursorShape: Qt.PointingHandCursor }
                TapHandler {
                    onTapped: bubble.toggleActivity(activityPane.srcIdx)
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 6

                    DIcon {
                        id: activityGlyph
                        width: 16; height: 16
                        Layout.alignment: Qt.AlignVCenter
                        name: activityPane.glyph
                        size: 14
                        color: activityRow.iconColor()
                    }

                    SweepLabel {
                        id: activityLabel
                        label: activityPane.label
                        offsetX: activityLabel.x
                        colorAt: activityRow.colorAt
                        Layout.alignment: Qt.AlignVCenter
                    }

                    Text {
                        text: activityPane.meta
                        visible: text.length > 0
                        color: activityHover.hovered
                            ? Theme.primary : Theme.surfaceVariantText
                        font.pixelSize: 11
                        Layout.alignment: Qt.AlignVCenter
                        Behavior on color { ColorAnimation { duration: 220 } }
                    }

                    Item { Layout.fillWidth: true }

                    // Right edge: crossfades between the "expand" chevron
                    // and the "collapse" chevron.
                    Item {
                        width: 16; height: 16
                        Layout.alignment: Qt.AlignVCenter
                        DIcon {
                            anchors.centerIn: parent
                            name: "chevron_right"
                            size: 14
                            color: activityRow.iconColor()
                            opacity: activityPane.expanded ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 220 } }
                        }
                        DIcon {
                            anchors.centerIn: parent
                            name: "expand_more"
                            size: 14
                            color: activityRow.iconColor()
                            opacity: activityPane.expanded ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 220 } }
                        }
                    }
                }
            }

            // Expanded detail: the phase's steps in production order —
            // status lines, then thinking boxes, then tool chips.
            Repeater {
                model: activityPane.expanded && activityPane.entry
                    ? activityPane.entry.items.length : 0

                delegate: Loader {
                    id: stepLoader
                    required property int index
                    // NOT `item`: Loader.item is the loaded object, and a
                    // same-named property shadows it — `stepLoader.item.entry`
                    // then writes onto the model item instead of the
                    // component, leaving every pondering box and chip with a
                    // null entry (empty thinking, unlabelled chips).
                    readonly property var stepItem:
                        (activityPane.entry
                         && index < activityPane.entry.items.length)
                            ? activityPane.entry.items[index] : null
                    readonly property int chipIdx:
                        stepItem && stepItem.t === "c" ? stepItem.i : -1
                    readonly property var chipRow:
                        (chipIdx >= 0 && chipIdx < bubble.toolLogArr.length)
                            ? bubble.toolLogArr[chipIdx] : null
                    Layout.fillWidth: true
                    sourceComponent:
                        !stepItem ? emptyStepComp
                        : stepItem.t === "n" ? narrationStepComp
                        : stepItem.t === "k" ? ponderBoxComp
                        : stepItem.t === "c" ? toolChipComp
                        : emptyStepComp
                    onLoaded: {
                        if (stepLoader.chipIdx >= 0) {
                            stepLoader.item.index = Qt.binding(
                                function () { return stepLoader.chipIdx; });
                            stepLoader.item.entry = Qt.binding(
                                function () { return stepLoader.chipRow; });
                        } else {
                            stepLoader.item.entry = Qt.binding(
                                function () { return stepLoader.stepItem; });
                        }
                    }
                }
            }
        }
    }

    // A step with no visual weight (a narration line that never filled,
    // an entry type this build doesn't render).
    Component {
        id: emptyStepComp
        Item {
            width: 0; height: 0
            property var entry: null
        }
    }

    // One status line the model wrote, as a quiet row inside the expanded
    // activity block.
    Component {
        id: narrationStepComp
        Text {
            property var entry: null
            text: entry && bubble
                ? bubble.narration.substring(entry.a, entry.b).trim() : ""
            visible: text.length > 0
            color: Theme.surfaceVariantText
            font.pixelSize: 11
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
        }
    }

    // Reusable glyph-sweep label: each character of `label` is a Text
    // laid out at the mono advance (measured from a hidden probe), and
    // every glyph's color comes from `colorAt(px)` — px is the glyph
    // center in the OWNER's coordinate space, so the icon slot and the
    // label share one travelling highlight. Empty label → zero width.
    component SweepLabel: Item {
        id: sl
        property string label: ""
        property var colorAt: null
        property real offsetX: 0
        property int fontSize: 11
        readonly property real adv: advProbe.implicitWidth / 2
        implicitWidth: label.length * adv
        implicitHeight: advProbe.implicitHeight

        Text {
            id: advProbe
            text: "WW"
            visible: false
            font.pixelSize: sl.fontSize
            font.family: Theme.monoFontFamily
        }
        Repeater {
            model: sl.label.length
            delegate: Text {
                required property int index
                x: index * sl.adv
                anchors.verticalCenter: parent.verticalCenter
                text: sl.label.charAt(index)
                color: sl.colorAt
                    ? sl.colorAt(sl.offsetX + index * sl.adv + sl.adv / 2)
                    : Theme.surfaceVariantText
                font.pixelSize: sl.fontSize
                font.family: Theme.monoFontFamily
            }
        }
    }

    // A named fence as an attachment-style chip: file glyph + filename
    // (SweepLabel) with the travelling highlight while the block is
    // still being written, a meta line, and save/copy actions once the
    // message settles. Clicking a settled chip opens the in-panel
    // viewer. Unnamed fences never reach this component.
    // NOTE: a `component Name: Type {}` inline component CANNOT be used
    // as a Loader `sourceComponent` value in this Qt/Quickshell build —
    // the reference evaluates to null and the Loader stays empty (the
    // chip silently never renders). It must be a `Component { id: … }`
    // block, like codeSegComp / textSegComp / toolChipComp below.
    Component {
        id: fileChipComp

        Rectangle {
            id: fileChip
            property var seg: null
            property bool live: false

            // SweepLabel lays out one Text per glyph and cannot elide,
            // so the name is capped in JS (safeBaseName already caps at
            // 80); the viewer shows the full name.
            readonly property string displayName: {
                var n = FileSave.safeBaseName(seg ? seg.name : "");
                return n.length > 40 ? n.slice(0, 39) + "…" : n;
            }
            readonly property string code: seg ? String(seg.code || "") : ""
            readonly property bool empty: code.length === 0
            readonly property bool settled: !bubble.isStreaming && !empty
            readonly property string metaLabel:
                ((seg && seg.lang) ? seg.lang : "text") + " · "
                + FileSave.lineCount(code) + " ln"

            implicitWidth: chipRow.implicitWidth + 32
            implicitHeight: chipRow.implicitHeight + 34
            radius: 12
            color: Theme.surfaceContainerHigh
            border.width: 1
            border.color: Theme.withAlpha(Theme.outline, 0.3)

            // Same sweep language as the tool chips: a travelling glyph
            // highlight gated on `live`. Color is pure state+position
            // math, so a settled chip rests the instant the stream ends.
            readonly property bool inFlight: live
            readonly property real half: Math.max(40, width * 0.30)
            property real sweep: 0
            SequentialAnimation on sweep {
                running: fileChip.inFlight
                loops: Animation.Infinite
                NumberAnimation {
                    from: -fileChip.half
                    to: fileChip.width + fileChip.half
                    duration: 1500
                    easing.type: Easing.InOutSine
                }
                PauseAnimation { duration: 450 }
            }
            function colorAt(px) {
                if (chipHover.hovered) return Theme.primary;
                if (!fileChip.inFlight) return Theme.surfaceVariantText;
                var k = Math.max(0, 1 - Math.abs(px - fileChip.sweep)
                                 / fileChip.half);
                k = k * k * 0.95;
                var base = Theme.surfaceVariantText;
                var acc = Theme.primary;
                return Qt.rgba(
                    base.r + (acc.r - base.r) * k,
                    base.g + (acc.g - base.g) * k,
                    base.b + (acc.b - base.b) * k, 1);
            }

            HoverHandler {
                id: chipHover
                cursorShape: fileChip.settled
                    ? Qt.PointingHandCursor : Qt.ArrowCursor
            }
            TapHandler {
                onTapped: if (fileChip.settled && bubble.service)
                    bubble.service.requestFileView(seg);
            }

            RowLayout {
                id: chipRow
                anchors.centerIn: parent
                spacing: 10

                DIcon {
                    id: fileGlyph
                    name: "description"
                    size: 20
                    // The glyph rides the sweep at its own position.
                    color: fileChip.colorAt(chipRow.x + fileGlyph.x
                                            + fileGlyph.width / 2)
                }

                SweepLabel {
                    label: fileChip.displayName
                    fontSize: 13
                    // Chip-space position of this label's first glyph.
                    offsetX: chipRow.x + x
                    colorAt: fileChip.colorAt
                }

                Text {
                    text: fileChip.metaLabel
                    color: Theme.surfaceVariantText
                    font.pixelSize: 12
                }

                HoverIcon {
                    visible: !fileChip.empty && !bubble.isStreaming
                    iconName: "save"
                    iconColor: Theme.surfaceVariantText
                    // Breathing room so the action group reads as its
                    // own unit, separated from the meta text.
                    Layout.leftMargin: 12
                    onClicked: if (bubble.service)
                        bubble.service.requestFileSave(seg);
                }

                HoverIcon {
                    visible: !fileChip.empty
                    iconName: "content_copy"
                    iconColor: Theme.surfaceVariantText
                    onClicked: Quickshell.execDetached(
                        ["dms", "cl", "copy", fileChip.code])
                }
            }
        }
    }

    Component {
        id: toolChipComp

        ColumnLayout {
            id: toolEntry
            property int index: 0
            property var entry: null
            readonly property bool expanded: bubble.isToolExpanded(index)
                readonly property bool hasDetail:
                    entry && entry.detail && entry.detail.length > 0
                // Sub-second calls collapse to "in less than a
                // second" so the chip never shows 0 seconds.
                readonly property string chipLabel: {
                    var e = toolEntry.entry;
                    var name = e && e.name
                        ? " (" + NativeToolMeta.label(e.name) + ")" : "";
                    if (!e) return "";
                    if (e.draft === true) {
                        var n = e.chars || 0;
                        var shown = n >= 1000
                            ? (n / 1000).toFixed(1).replace(".0", "") + "k"
                            : String(n);
                        var base = "Writing " + NativeToolMeta.label(e.name);
                        return n > 0 ? base + "\u2026 " + shown + " chars"
                                     : base + "\u2026";
                    }
                    if (e.state === "running")
                        return "Calling Tool" + name;
                    var ms = Math.max(0,
                                      (e.endMs || 0) - (e.startMs || 0));
                    if (ms < 1000)
                        return "Tool called in less than a second"
                            + name;
                    return "Tool called for "
                        + Math.round(ms / 1000) + " seconds" + name;
                }

                Layout.fillWidth: true
                spacing: 2

                // Tool chip: generic label (real name is in the
                // detail); hover crossfades the icon to a
                // chevron; the in-flight highlight sweeps the glyphs
                // themselves left → right.
                Rectangle {
                    id: toolChip
                    Layout.fillWidth: false
                    implicitWidth: toolChipRow.implicitWidth + 16
                    implicitHeight: toolChipRow.implicitHeight + 8
                    radius: 8
                    color: chipHover.hovered
                        ? Theme.withAlpha(Theme.primary, 0.14) : "transparent"
                    Behavior on color { ColorAnimation { duration: 220 } }

                    // Highlight travel position (chip coordinates).
                    // Color is computed per glyph from the sweep, so a
                    // stamped chip rests at the plain text color the
                    // moment `inFlight` goes false — nothing persists.
                    readonly property bool inFlight: toolEntry.entry
                        && toolEntry.entry.state === "running"
                    readonly property real half: Math.max(40,
                                                          toolChip.width * 0.30)
                    property real sweep: 0
                    SequentialAnimation on sweep {
                        running: toolChip.inFlight
                        loops: Animation.Infinite
                        NumberAnimation {
                            from: -toolChip.half
                            to: toolChip.width + toolChip.half
                            duration: 1500
                            easing.type: Easing.InOutSine
                        }
                        PauseAnimation { duration: 450 }
                    }
                    function colorAt(px) {
                        if (chipHover.hovered) return Theme.primary;
                        if (!toolChip.inFlight) return Theme.surfaceVariantText;
                        var k = Math.max(0, 1 - Math.abs(px - toolChip.sweep)
                                         / toolChip.half);
                        k = k * k * 0.95;
                        var base = Theme.surfaceVariantText;
                        var acc = Theme.primary;
                        return Qt.rgba(
                            base.r + (acc.r - base.r) * k,
                            base.g + (acc.g - base.g) * k,
                            base.b + (acc.b - base.b) * k, 1);
                    }

                    // Icon rides the same sweep at its own position.
                    function iconColor() {
                        return toolChip.colorAt(glyphSlot.x
                                                + glyphSlot.width / 2);
                    }

                    HoverHandler { id: chipHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: if (toolEntry.hasDetail)
                            bubble.toggleToolExpand(toolEntry.index)
                    }

                    RowLayout {
                        id: toolChipRow
                        anchors.centerIn: parent
                        spacing: 6

                        // Left slot: handyman glyph crossfading
                        // to a chevron on hover.
                        Item {
                            id: glyphSlot
                            width: 16; height: 16
                            DIcon {
                                anchors.centerIn: parent
                                name: NativeToolMeta.icon(toolEntry.entry ? toolEntry.entry.name : "")
                                size: 14
                                color: toolChip.iconColor()
                                opacity: chipHover.hovered ? 0 : 1
                                Behavior on opacity {
                                    NumberAnimation { duration: 220 }
                                }
                            }
                            DIcon {
                                anchors.centerIn: parent
                                name: "expand_more"
                                size: 14
                                color: toolChip.iconColor()
                                opacity: chipHover.hovered ? 1 : 0
                                rotation: toolEntry.expanded ? 180 : 0
                                Behavior on opacity {
                                    NumberAnimation { duration: 220 }
                                }
                                Behavior on rotation {
                                    RotationAnimation {
                                        duration: 200
                                        easing.type: Easing.OutCubic
                                    }
                                }
                            }
                        }

                        SweepLabel {
                            label: toolEntry.chipLabel
                            // Chip-space position of this label's first
                            // glyph: the row's offset plus our own.
                            offsetX: toolChipRow.x + x
                            colorAt: toolChip.colorAt
                        }
                    }
                }

                // Collapsible detail: real tool name + pretty-
                // printed response. Flickable caps the height;
                // body is NoWrap to keep the JSON indent intact.
                ColumnLayout {
                    id: toolDetail
                    visible: toolEntry.expanded && toolEntry.hasDetail
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: toolEntry.entry ? NativeToolMeta.label(toolEntry.entry.name) : ""
                        color: Theme.surfaceVariantText
                        font.pixelSize: 12
                        font.family: Theme.monoFontFamily
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    Flickable {
                        id: toolFlick
                        Layout.fillWidth: true
                        // At least one line: a one-line detail used to
                        // collapse to a sliver while the height animated.
                        property real smoothH:
                            Math.max(30, Math.min(toolDetailBody.contentHeight, 260))
                        Behavior on smoothH {
                            NumberAnimation { duration: 150; easing.type: Easing.OutQuad }
                        }
                        Layout.preferredHeight: smoothH
                        contentHeight: toolDetailBody.contentHeight
                        contentWidth: toolDetailBody.contentWidth
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        TextArea {
                            id: toolDetailBody
                            width: Math.max(toolFlick.width,
                                             toolDetailBody.contentWidth)
                            readOnly: true
                            textFormat: TextEdit.PlainText
                            wrapMode: TextEdit.NoWrap
                            text: toolEntry.entry
                                ? bubble.formatToolDetail(toolEntry.entry.detail)
                                : ""
                            color: Theme.surfaceTextMedium
                            font.pixelSize: 12
                            font.family: Theme.monoFontFamily
                            background: null
                            leftPadding: 8
                            rightPadding: 8
                            topPadding: 8
                            bottomPadding: 8
                            selectByMouse: true
                        }
                    }
                }
            }
    }

    // One text flow entry: closed entries render their range from
    // the cached segment split; the live entry renders the segment
    // list the fade machinery maintains (bubble.segments).
    Component {
        id: textEntryComp
        ColumnLayout {
            id: textEntry
            property var entry: null
            readonly property bool live: entry ? entry.live : false
            readonly property var segs: live
                ? bubble.segments
                : bubble.entrySegs(entry ? entry.a : 0,
                                   entry ? entry.b : 0)
            spacing: 0
            Layout.fillWidth: true

            Repeater {
                model: textEntry.segs ? textEntry.segs.length : 0

                delegate: Loader {
                    id: segLoader
                    required property int index
                    readonly property var seg:
                        (textEntry.segs && index < textEntry.segs.length)
                        ? textEntry.segs[index] : null
                    // A named fence is a compact chip, not a full-width
                    // block: it sizes to its content. The ColumnLayout
                    // spacing is 0, so the chip also carries its own
                    // vertical margin or it sits flush against the text.
                    readonly property bool isFileChip: !!(seg
                        && seg.type === "code"
                        && FileSave.safeBaseName(seg.name).length > 0)
                    Layout.fillWidth: !isFileChip
                    Layout.topMargin: isFileChip ? 8 : 0
                    Layout.bottomMargin: isFileChip ? 8 : 0
                    sourceComponent:
                        seg && seg.type === "code"
                            ? (isFileChip ? fileChipComp : codeSegComp)
                            : textSegComp
                    onLoaded: {
                        item.seg = Qt.binding(
                            function () { return segLoader.seg; });
                        // The chip sweeps only while its block is the
                        // last segment of the live message; components
                        // without a `live` property skip the binding.
                        if (item.live !== undefined)
                            item.live = Qt.binding(function () {
                                return bubble.isStreaming && index ===
                                    (textEntry.segs
                                     ? textEntry.segs.length - 1 : -1);
                            });
                    }
                }
            }
        }
    }
}
