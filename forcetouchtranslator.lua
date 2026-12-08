-- ==============================================================================
-- ForceTouchTranslator for macOS
-- Powered by Hammerspoon
-- Modified for Claude (via Claude Code) translation, automatic direction, and tone-marked pinyin.
-- Based on the user's customised copy; see accompanying MIT LICENSE.
-- ==============================================================================
---@diagnostic disable: undefined-global

local CONFIG = {
    targetLanguage = "en",
    -- Path to Node 22.12+ (run `which node` to find yours).
    nodePath = "/opt/homebrew/bin/node",
    helperPath = os.getenv("HOME") .. "/.hammerspoon/claude-helper/helper.mjs",
    ignoredApps    = { "Finder", "Dock" },
    nativeBlacklist= { "Preview" },
    escKeyCode     = 53,
    -- Assign this keyboard shortcut to the MX Anywhere front thumb button.
    mouseShortcut = { mods = {"ctrl", "alt", "cmd"}, key = "t" },
    dragThreshold  = 10,
    dictBubbleSize = { w = 340, h = 280 },
    menubarSize    = { w = 350, h = 320 },
}

CONFIG._ignoredSet = {}
for _, name in ipairs(CONFIG.ignoredApps) do CONFIG._ignoredSet[name] = true end

CONFIG._nativeBlacklistSet = {}
for _, name in ipairs(CONFIG.nativeBlacklist) do CONFIG._nativeBlacklistSet[name] = true end

local LANGUAGES = {
    { code = "auto",  name = "Auto (Chinese ↔ English)", sourceOnly = true },
    { code = "en",    name = "English" },
    { code = "tr",    name = "Turkish" },
    { code = "es",    name = "Spanish" },
    { code = "fr",    name = "French" },
    { code = "de",    name = "German" },
    { code = "it",    name = "Italian" },
    { code = "ru",    name = "Russian" },
    { code = "zh-CN", name = "Chinese" },
    { code = "ja",    name = "Japanese" },
    { code = "ko",    name = "Korean" },
    { code = "ar",    name = "Arabic" },
}

-- ==============================================================================
-- APP STATE MANAGEMENT
-- ==============================================================================

local AppState = {
    provider = hs.settings.get("ForceTouchTranslator.provider") or "google",
    translationCache = {},
    translationPending = {},
    aiTasks = {},
    aiTaskId = 0,
    accountSession = nil,
    connectingClaude = false,
    requestId          = 0,
    forceClickDetected = false,
    ignoreCurrentClick = false,
    isWakingUp         = false,
    targetPos          = nil,
    
    lastSourceLang     = "auto",
    lastTargetLang     = CONFIG.targetLanguage,
    lastSourceText     = "",

    tap                = nil,
    watchdogTimer      = nil,
    wakeWatcher        = nil,
    ucc                = nil,
    menubar            = nil,
    
    bubbleWebview      = nil,
    bubbleMouseTap     = nil,
    bubbleEscapeTap    = nil,
    bubbleReadyData    = nil,

    menubarWebview     = nil,
    menubarMouseTap    = nil,
    previousApp        = nil
}

if AppState.provider ~= "google" and AppState.provider ~= "ai" then AppState.provider = "google" end

local function stopAndNil(key)
    if AppState[key] then pcall(function() AppState[key]:stop() end); AppState[key] = nil end
end

local function deleteAndNil(key)
    if AppState[key] then pcall(function() AppState[key]:delete() end); AppState[key] = nil end
end

-- ==============================================================================
-- UTILITIES
-- ==============================================================================

local function urlencode(str)
    if not str then return str end
    return str:gsub("\n", "\r\n")
              :gsub("([^%w %-%_%.%~])", function(c) return ("%%%02X"):format(c:byte()) end)
              :gsub(" ", "%%20")
end

local function escapeHTML(str)
    if not str then return "" end
    return str:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;"):gsub("'","&#39;")
end

local function escapeJSTemplate(str)
    if not str then return "[]" end
    return str:gsub("\\", "\\\\"):gsub("`","\\`"):gsub("%$","\\$"):gsub("<","\\u003c")
end

local function distance(p1, p2)
    return math.sqrt((p1.x - p2.x)^2 + (p1.y - p2.y)^2)
end

local function trim(s) return s and s:match("^%s*(.-)%s*$") end

-- Unicode codepoints, not UTF-8 byte patterns. Han takes priority in mixed text.
local function containsChinese(text)
    for _, cp in utf8.codes(text) do
        if cp == 0x3007 or (cp >= 0x3400 and cp <= 0x4DBF)
            or (cp >= 0x4E00 and cp <= 0x9FFF)
            or (cp >= 0xF900 and cp <= 0xFAFF)
            or (cp >= 0x20000 and cp <= 0x2EE5F)
            or (cp >= 0x2F800 and cp <= 0x2FA1F)
            or (cp >= 0x30000 and cp <= 0x3347F) then return true end
    end
    return false
end

local function translationDirection(text)
    if containsChinese(text) then return "zh-CN", "en" end
    if text:find("[A-Za-z]") then return "auto", "zh-CN" end
    return "auto", CONFIG.targetLanguage
end


-- ==============================================================================
-- HTML / CSS / JS TEMPLATES
-- ==============================================================================

local function buildLangOptions(kind, selected)
    local t = {}
    for _, l in ipairs(LANGUAGES) do
        if not (kind == "target" and l.sourceOnly) then
            local sel = l.code == selected and " selected" or ""
            t[#t + 1] = '<option value="' .. l.code .. '"' .. sel .. '>' .. l.name .. '</option>'
        end
    end
    return table.concat(t, "\n                        ")
end

local SHARED_CSS = [=[
    :root {
        color-scheme: light dark;
        --ink: #202733; --muted: #707886; --accent: #2274d9;
        --panel: rgba(246, 248, 252, .92); --surface: rgba(255, 255, 255, .43);
        --control: rgba(255, 255, 255, .6); --edge: rgba(255, 255, 255, .85);
        --line: rgba(36, 51, 75, .09); --hover: rgba(255, 255, 255, .85);
        --shadow: rgba(29, 42, 64, .16);
    }
    @media (prefers-color-scheme: dark) {
        :root {
            --ink: #f0f3f8; --muted: #a6afbd; --accent: #8abaff;
            --panel: rgba(30, 35, 44, .92); --surface: rgba(255, 255, 255, .035);
            --control: rgba(255, 255, 255, .055); --edge: rgba(255, 255, 255, .18);
            --line: rgba(255, 255, 255, .085); --hover: rgba(255, 255, 255, .11);
            --shadow: rgba(0, 0, 0, .28);
        }
    }
    * { box-sizing: border-box; }
    html, body { background: transparent; margin: 0; padding: 0; height: 100%; overflow: hidden; }
    body { color: var(--ink); font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; font-size: 14px; -webkit-font-smoothing: antialiased; }
    .container {
        background: linear-gradient(145deg, rgba(255,255,255,.13), transparent 50%), var(--panel);
        border-radius: 22px; border: 1px solid var(--edge);
        box-shadow: inset 0 1px 0 rgba(255,255,255,.14), inset 0 -1px 0 var(--line);
        backdrop-filter: blur(24px) saturate(125%); -webkit-backdrop-filter: blur(24px) saturate(125%);
        height: 100%; padding: 15px; overflow-y: auto; overscroll-behavior: contain;
        -webkit-user-select: text; cursor: default;
        display: flex; flex-direction: column; gap: 12px;
        animation: panel-arrive 180ms cubic-bezier(.2,.75,.25,1) both;
    }
    .controls {
        display: flex; align-items: center; justify-content: space-between; gap: 10px;
        background: var(--control); padding: 10px 12px; border-radius: 14px;
        border: 1px solid var(--line); flex-shrink: 0;
        box-shadow: 0 2px 8px rgba(0,0,0,.025), inset 0 1px 0 rgba(255,255,255,.08);
    }
    .controls > div { min-width: 0; flex: 1; }
    select {
        background: transparent; color: var(--accent); border: none; border-radius: 6px;
        font: inherit; font-size: 12px; font-weight: 600; min-width: 0; max-width: 66%;
        text-overflow: ellipsis; cursor: pointer; -webkit-appearance: none; padding: 3px 2px;
        transition: background-color 140ms ease, color 140ms ease;
    }
    select:hover { background: var(--hover); }
    select option { background: var(--panel); color: var(--ink); }
    button:focus-visible, select:focus-visible, a:focus-visible, textarea:focus-visible {
        outline: 2px solid var(--accent); outline-offset: 3px;
    }
    textarea:focus-visible { outline: none; box-shadow: inset 0 -1px 0 var(--accent); }
    .text-box {
        display: flex; flex-direction: column; gap: 6px; flex-shrink: 0;
        background: var(--surface); border: 1px solid var(--line); padding: 12px 13px; border-radius: 15px;
    }
    .header { font-weight: 600; font-size: 11px; color: var(--muted); letter-spacing: .015em; }
    .content { line-height: 1.55; font-weight: 400; white-space: pre-wrap; overflow-wrap: anywhere; }
    .source-pinyin { font-size: 12px; color: var(--muted); line-height: 1.55; white-space: pre-wrap; overflow-wrap: anywhere; }
    .translation-header { color: var(--accent); }
    .speech-controls { display: flex; flex-wrap: wrap; gap: 5px; align-items: center; margin-top: 4px; }
    .speech-controls[hidden], .account-controls[hidden] { display: none; }
    button { -webkit-tap-highlight-color: transparent; }
    .speech-controls button {
        color: var(--muted); background: transparent; border: 1px solid transparent;
        border-radius: 9px; padding: 5px 9px; cursor: pointer; font: inherit; font-size: 11px; font-weight: 500;
        transition: background-color 140ms ease, border-color 140ms ease, color 140ms ease, transform 100ms ease;
    }
    .speech-controls button:first-child { color: var(--accent); background: var(--control); border-color: var(--line); }
    .speech-controls button:hover { background: var(--hover); color: var(--accent); }
    .speech-controls button:active, .account-controls button:active { transform: scale(.96); }
    .provider-controls { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-shrink: 0; padding: 0 3px; font-size: 11px; color: var(--muted); }
    .provider-controls label { font-weight: 500; }
    .provider-controls select { font-size: 11px; font-weight: 500; color: var(--ink); padding: 5px 8px; border-radius: 9px; background: var(--control); border: 1px solid var(--line); max-width: 75%; }
    .account-controls { border-top: 1px solid var(--line); padding: 11px 3px 0; flex-shrink: 0; font-size: 11px; line-height: 1.5; color: var(--muted); }
    .account-controls button { border: 1px solid var(--line); border-radius: 10px; background: var(--control); color: var(--ink); padding: 8px 11px; cursor: pointer; display: inline-flex; gap: 7px; align-items: center; margin: 7px 0; font: inherit; transition: transform 100ms ease, background-color 140ms ease; }
    .account-controls button:hover { background: var(--hover); }
    .account-controls button[hidden] { display: none; }
    .account-controls a { color: var(--accent); cursor: pointer; margin-right: 12px; }
    #accountState { display: block; overflow-wrap: anywhere; }
    #speechStatus { font-size: 10px; padding: 0 3px; flex-shrink: 0; }
    #speechStatus:empty { display: none; }
    .dictionary-container { margin-top: 1px; border-top: 1px solid var(--line); padding: 11px 3px 0; display: none; }
    .dict-header { font-weight: 600; font-size: 11px; color: var(--muted); margin-bottom: 8px; }
    .dict-pos { font-style: italic; color: var(--muted); font-size: 12px; margin: 8px 0 4px; }
    .dict-entry { display: flex; align-items: baseline; margin-bottom: 6px; }
    .dict-word { font-weight: 500; font-size: 13px; color: var(--ink); width: 40%; flex-shrink: 0; padding-right: 8px; }
    .dict-reverse { font-size: 12px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .controls svg, .translation-header svg { fill: var(--accent) !important; flex-shrink: 0; transition: opacity 140ms ease, transform 140ms ease; }
    .controls svg:hover, .translation-header svg:hover { opacity: .7; transform: translateY(-1px); }
    #connectClaude svg { flex-shrink: 0; }
    #connectClaude svg path { fill: currentColor; }
    ::-webkit-scrollbar { width: 4px; }
    ::-webkit-scrollbar-track { background: transparent; margin: 20px 0; }
    ::-webkit-scrollbar-thumb { background: var(--line); border-radius: 8px; }
    ::-webkit-scrollbar-thumb:hover { background: var(--muted); }
    @keyframes panel-arrive { from { opacity: 0; transform: translateY(5px) scale(.992); } to { opacity: 1; transform: none; } }
    @media (prefers-reduced-motion: reduce) { *, *::before, *::after { animation: none !important; transition: none !important; scroll-behavior: auto !important; } }
    @media (prefers-reduced-transparency: reduce) { :root { --panel: #f6f8fc; } .container { backdrop-filter: none; -webkit-backdrop-filter: none; } }
    @media (prefers-reduced-transparency: reduce) and (prefers-color-scheme: dark) { :root { --panel: #1e232c; } }
]=]

local SHARED_JS = [=[
    let textHistory = [];
    let _currentRequestId = 0;
    function getSourceText() {
        const el = document.getElementById("sourceText");
        return el.tagName === "TEXTAREA" ? el.value : el.innerText;
    }
    function setSourceText(text) {
        const el = document.getElementById("sourceText");
        if (el.tagName === "TEXTAREA") el.value = text; else el.innerText = text;
    }
    function animateTranslation() {
        const el = document.getElementById("translatedText");
        if (!el || typeof el.animate !== "function") return;
        if (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
        if (window._translationAnimation) window._translationAnimation.cancel();
        window._translationAnimation = el.animate([{opacity:.35, transform:"translateY(2px)"}, {opacity:1, transform:"none"}], {duration:160, easing:"ease-out"});
    }
    function copyTranslation() {
        const textEl = document.getElementById("translatedText");
        if (textEl && textEl.innerText && window.webkit && window.webkit.messageHandlers.ftt) {
            window.webkit.messageHandlers.ftt.postMessage({ action: "copy", text: textEl.innerText });
        }
    }
    function updateSpeechControls(pending = false) {
        const source = document.getElementById("sourceSpeech");
        const target = document.getElementById("targetSpeech");
        if (source) source.hidden = !containsChinese(getSourceText());
        const text = document.getElementById("translatedText").innerText;
        if (target) target.hidden = pending || !containsChinese(text) || /^(Error:|Translating)/.test(text);
    }
    function speakChinese(which, slow = false) {
        const text = which === "source" ? getSourceText() : document.getElementById("translatedText").innerText;
        if (!containsChinese(text) || /^(Error:|Translating)/.test(text)) return;
        postNative({action:"speak", text, slow});
    }
    function stopPronunciation() { postNative({action:"speech_stop"}); }
    function receiveSpeechState(result) {
        const el = document.getElementById("speechStatus");
        if (el) { el.textContent = result.message || ""; emitRenderComplete(); }
    }
    function renderDictionary(data) {
        const dictContainer = document.getElementById("dictContainer");
        const dictContent = document.getElementById("dictContent");
        dictContent.innerHTML = "";

        if (data && data.dict && Array.isArray(data.dict)) {
            dictContainer.style.display = "block";
            data.dict.forEach(posGroup => {
                if (posGroup.pos) {
                    const el = document.createElement("div"); el.className = "dict-pos"; el.innerText = posGroup.pos;
                    dictContent.appendChild(el);
                }
                if (Array.isArray(posGroup.entry)) {
                    posGroup.entry.forEach(entry => {
                        const row = document.createElement("div"); row.className = "dict-entry";
                        const wordEl = document.createElement("div"); wordEl.className = "dict-word"; wordEl.innerText = entry.word;
                        const revEl = document.createElement("div"); revEl.className = "dict-reverse";
                        if (Array.isArray(entry.reverse_translation)) revEl.innerText = entry.reverse_translation.join(", ");
                        row.appendChild(wordEl); row.appendChild(revEl); dictContent.appendChild(row);
                    });
                } else if (Array.isArray(posGroup.terms)) {
                    const row = document.createElement("div"); row.className = "dict-entry"; row.innerText = posGroup.terms.join(", ");
                    dictContent.appendChild(row);
                }
            });
        } else if (data && data.length > 1 && Array.isArray(data[1])) {
            dictContainer.style.display = "block";
            data[1].forEach(posGroup => {
                if (!Array.isArray(posGroup)) return;
                if (posGroup[0]) {
                    const el = document.createElement("div"); el.className = "dict-pos"; el.innerText = posGroup[0];
                    dictContent.appendChild(el);
                }
                if (Array.isArray(posGroup[2])) {
                    posGroup[2].forEach(entry => {
                        const row = document.createElement("div"); row.className = "dict-entry";
                        const wordEl = document.createElement("div"); wordEl.className = "dict-word"; wordEl.innerText = entry[0];
                        const revEl = document.createElement("div"); revEl.className = "dict-reverse";
                        if (Array.isArray(entry[1])) revEl.innerText = entry[1].join(", ");
                        row.appendChild(wordEl); row.appendChild(revEl); dictContent.appendChild(row);
                    });
                } else if (Array.isArray(posGroup[1])) {
                    const row = document.createElement("div"); row.className = "dict-entry"; row.innerText = posGroup[1].join(", ");
                    dictContent.appendChild(row);
                }
            });
        } else {
            dictContainer.style.display = "none";
        }
    }

    // Keep these Han ranges in sync with containsChinese() in Lua.
    function containsChinese(text) {
        return /[\u3007\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\u{20000}-\u{2EE5F}\u{2F800}-\u{2FA1F}\u{30000}-\u{3347F}]/u.test(text || "");
    }
    function translationDirection(text) {
        if (containsChinese(text)) return { sl: "zh-CN", tl: "en" };
        return { sl: "auto", tl: /[A-Za-z]/.test(text) ? "zh-CN" : "en" };
    }
    function clearPinyin() {
        for (const id of ["sourcePinyin", "targetPinyin"]) {
            const el = document.getElementById(id);
            if (el) { el.textContent = ""; el.hidden = true; }
        }
    }
    // dt=rm supplies Unicode tone marks. src_translit belongs to the source;
    // translit belongs to the translation. Do not interchange them.
    function renderPinyin(data, sourceText, translatedText) {
        const objectBlocks = data && Array.isArray(data.sentences) ? data.sentences : null;
        const arrayBlocks = data && Array.isArray(data[0]) ? data[0] : [];
        for (const [id, text, field, index] of [
            ["sourcePinyin", sourceText, "src_translit", 3],
            ["targetPinyin", translatedText, "translit", 2]
        ]) {
            const el = document.getElementById(id);
            if (!el) continue;
            const chinese = containsChinese(text);
            const parts = objectBlocks ? objectBlocks.map(b => b && b[field])
                : arrayBlocks.map(b => Array.isArray(b) ? b[index] : null);
            const pinyin = parts.filter(p => typeof p === "string" && p.trim()).join(" ").trim();
            el.textContent = chinese ? (pinyin || "Pinyin unavailable") : "";
            el.hidden = !chinese;
        }
    }

    function updateBubbleContent(originalText, translatedText, rawJson, provider) {
        if (provider === "google" || provider === "ai") document.getElementById("providerSelect").value = provider;
        refreshProviderControls();
        ++_currentRequestId;
        clearPinyin();
        const direction = translationDirection(originalText);
        document.getElementById("sourceLang").value = "auto";
        document.getElementById("targetLang").value = direction.tl;
        document.getElementById('sourceText').innerText = originalText;
        document.getElementById('translatedText').innerText = translatedText;
        animateTranslation();
        updateSpeechControls();
        
        if (rawJson && rawJson.trim() !== "") {
            try {
                const data = JSON.parse(rawJson);
                renderPinyin(data, originalText, translatedText);
                renderDictionary(data);
            } catch(e) {
                document.getElementById('dictContainer').style.display = 'none';
            }
        } else {
            document.getElementById('dictContainer').style.display = 'none';
        }
        
        emitRenderComplete();
    }

    function emitRenderComplete() {
        if (window.webkit && window.webkit.messageHandlers.ftt) {
            const cont = document.querySelector('.container');
            const oldHeight = cont.style.height;
            cont.style.height = 'auto';
            const actualHeight = cont.offsetHeight;
            cont.style.height = oldHeight;
            window.webkit.messageHandlers.ftt.postMessage({ action: "render_complete", h: actualHeight });
        }
    }

    const aiPending = new Map();
    function postNative(body) {
        window.webkit.messageHandlers.ftt.postMessage({...body, view: window._fttView});
    }
    let accountStatusRequested = false;
    function selectedProvider() { return document.getElementById("providerSelect").value; }
    function loadingText() { return selectedProvider() === "google" ? "Translating with Google…" : "Translating with Claude…"; }
    function refreshProviderControls() {
        document.getElementById("accountControls").hidden = selectedProvider() !== "ai";
        requestAccountStatus();
    }
    function changeProvider() {
        postNative({action:"set_provider", provider:selectedProvider()});
        refreshProviderControls(); textHistory=[]; translateText();
    }
    function requestAccountStatus() {
        if (selectedProvider() === "ai" && !accountStatusRequested) {
            accountStatusRequested = true; postNative({action:"claude_status"});
        }
    }
    function connectClaude() {
        document.getElementById("accountState").textContent = "Finish setup in the Terminal window…";
        document.getElementById("connectClaude").disabled = true;
        postNative({action: "claude_connect"});
    }
    function receiveClaudeState(result) {
        const el = document.getElementById("accountState");
        const button = document.getElementById("connectClaude");
        const disconnect = document.getElementById("disconnectClaude");
        const session = result.session || {};
        const connected = session.status === "connected" && session.sharing;
        button.disabled = session.status === "connecting";
        button.hidden = connected;
        disconnect.hidden = !connected;
        el.textContent = result.error || (connected ? "Using your Claude plan" + (session.identity && session.identity.email ? " · " + session.identity.email : "")
            : session.status === "connecting" ? "Finish setup in the Terminal window…"
            : session.installed === false ? "Claude Code isn't installed yet. Set up Claude installs it and signs you in."
            : "Sign in to Claude to translate");
        emitRenderComplete();
    }
    function receiveAITranslation(id, result) {
        const pending = aiPending.get(id);
        if (!pending) return;
        clearTimeout(pending.timer); aiPending.delete(id);
        if (result.ok && result.data) pending.resolve(result.data);
        else pending.reject(new Error(result.error || "Claude translation failed."));
    }
    function doTranslate(text, sl, tl) {
        const id = _currentRequestId;
        return new Promise((resolve, reject) => {
            const timer = setTimeout(() => {
                aiPending.delete(id); reject(new Error("Claude took too long. Please try again."));
            }, 150000);
            aiPending.set(id, {resolve, reject, timer});
            postNative({action: "translate", text, sl, tl, id, provider:selectedProvider()});
        });
    }
    function extractTranslation(data) {
        let t = ""; 
        if (data && data.sentences) {
            data.sentences.forEach(b => { if (b.trans) t += b.trans; });
        } else if (data && data[0]) {
            data[0].forEach(b => { if (b[0]) t += b[0]; }); 
        }
        return t;
    }
    function swapLanguages() {
        const ss = document.getElementById("sourceLang");
        const ts = document.getElementById("targetLang");
        let newSrc = ts.value, newTgt = ss.value === "auto" ? "en" : ss.value;
        ss.value = newSrc; ts.value = newTgt;

        const currentSrc = getSourceText();
        const currentTgt = document.getElementById("translatedText").innerText;

        if (textHistory.length > 0) {
            const last = textHistory.pop();
            setSourceText(last.src);
            document.getElementById("translatedText").innerText = last.tgt;
        } else {
            textHistory.push({ src: currentSrc, tgt: currentTgt });
            if (currentTgt && !currentTgt.startsWith("Translating") && !currentTgt.startsWith("Error:")) {
                setSourceText(currentTgt);
            }
        }
        translateText();
    }
    async function translateText() {
        const sourceText = getSourceText().trim();
        let sl = document.getElementById("sourceLang").value;
        let tl = document.getElementById("targetLang").value;
        if (sl === "auto") {
            const direction = translationDirection(sourceText);
            sl = direction.sl; tl = direction.tl;
            document.getElementById("targetLang").value = tl;
        }
        const reqId = ++_currentRequestId;
        clearPinyin();
        updateSpeechControls(true);
        if (typeof saveState === "function") saveState();
        if (!sourceText) {
            document.getElementById("translatedText").innerText = "";
            document.getElementById("dictContainer").style.display = "none";
            return;
        }
        document.getElementById("translatedText").innerText = loadingText();
        document.getElementById("dictContainer").style.display = "none";
        
        try {
            const data = await doTranslate(sourceText, sl, tl);
            if (reqId !== _currentRequestId) return;
            document.getElementById("translatedText").innerText = extractTranslation(data);
            animateTranslation();
            renderPinyin(data, sourceText, extractTranslation(data));
            updateSpeechControls();
            renderDictionary(data);
            emitRenderComplete();
        } catch (err) {
            if (reqId !== _currentRequestId) return;
            document.getElementById("translatedText").innerText = "Error: " + err.message;
            updateSpeechControls();
            emitRenderComplete();
        }
    }
]=]

local function buildProviderHTML()
    return '<div class="provider-controls"><label for="providerSelect">Translator</label><select id="providerSelect" onchange="changeProvider()">'
        .. '<option value="google"' .. (AppState.provider == "google" and ' selected' or '') .. '>Google · Fast</option>'
        .. '<option value="ai"' .. (AppState.provider == "ai" and ' selected' or '') .. '>Claude · Natural</option></select></div>'
end

local ACCOUNT_SECTION = [=[
                <div class="account-controls" id="accountControls" hidden>
                    <span id="accountState">Claude translation</span>
                    <button id="connectClaude" onclick="connectClaude()">Set up Claude</button>
                    <div><a onclick="postNative({action:'claude_usage'})">Manage usage</a><a id="disconnectClaude" hidden onclick="postNative({action:'claude_disconnect'})">Disconnect</a></div>
                </div>
]=]

local DICT_SECTION = [=[
                <div class="dictionary-container" id="dictContainer">
                    <div class="dict-header">More translations</div>
                    <div id="dictContent"></div>
                </div>
]=]
local SWAP_SVG   = [=[<svg onclick="swapLanguages()" style="cursor:pointer; width:14px; height:14px; fill:#0A84FF; transition: transform 0.2s;" title="Swap languages" viewBox="0 0 512 512"><path d="M0 168v-16c0-13.3 10.7-24 24-24h360V80c0-21.4 25.9-32.1 41-17l71 71c9.4 9.4 9.4 24.6 0 33.9l-71 71c-15.1 15.1-41 4.4-41-17v-48H24c-13.3 0-24-10.7-24-24zm512 192v16c0 13.3-10.7 24-24 24H128v48c0 21.4-25.9 32.1-41 17l-71-71c-9.4-9.4-9.4-24.6 0-33.9l71-71c15.1-15.1 41-4.4 41 17v48h360c13.3 0 24 10.7 24 24z"/></svg>]=]
local CLEAR_SVG  = [=[<svg onclick="clearText()" style="cursor:pointer; width:12px; height:12px; fill:#8E8E93; opacity: 0.8;" title="Clear Text" viewBox="0 0 384 512"><path d="M342.6 150.6c12.5-12.5 12.5-32.8 0-45.3s-32.8-12.5-45.3 0L192 210.7 86.6 105.4c-12.5-12.5-32.8-12.5-45.3 0s-12.5 32.8 0 45.3L146.7 256 41.4 361.4c-12.5 12.5-12.5 32.8 0 45.3s32.8 12.5 45.3 0L192 301.3 297.4 406.6c12.5 12.5 32.8 12.5 45.3 0s12.5-32.8 0-45.3L237.3 256 342.6 150.6z"/></svg>]=]
local COPY_SVG   = [=[<svg onclick="copyTranslation()" style="cursor:pointer; width:13px; height:13px; fill:#0A84FF; opacity: 0.8; transition: opacity 0.2s;" onmouseover="this.style.opacity='1'" onmouseout="this.style.opacity='0.8'" title="Copy Translation" viewBox="0 0 448 512"><path d="M208 0H332.1c12.7 0 24.9 5.1 33.9 14.1l67.9 67.9c9 9 14.1 21.2 14.1 33.9V336c0 26.5-21.5 48-48 48H208c-26.5 0-48-21.5-48-48V48c0-26.5 21.5-48 48-48zM48 128h80v64H64V448H256V416h64v40c0 30.9-25.1 56-56 56H48c-30.9 0-56-25.1-56-56V184c0-30.9 25.1-56 56-56z"/></svg>]=]

local function buildBubbleHTML(orig, trans, json)
    return [=[<!DOCTYPE html><html><head><meta charset="utf-8">
        <style>]=] .. SHARED_CSS .. [=[</style>
        </head><body>
            <div class="container">
                ]=] .. buildProviderHTML() .. [=[
                <div class="controls">
                    <select id="sourceLang" onchange="textHistory=[]; translateText()">
                        ]=] .. buildLangOptions("source", "auto") .. [=[
                    </select>
                    ]=] .. SWAP_SVG .. [=[
                    <select id="targetLang" onchange="textHistory=[]; translateText()">
                        ]=] .. buildLangOptions("target", CONFIG.targetLanguage) .. [=[
                    </select>
                </div>
                <div class="text-box">
                    <div class="header">Original</div>
                    <div class="content" id="sourceText"></div>
                    <div class="source-pinyin" id="sourcePinyin" lang="zh-Latn" hidden></div>
                    <div class="speech-controls" id="sourceSpeech" hidden>
                        <button type="button" onclick="speakChinese('source')" title="Play Mandarin pronunciation">Listen</button>
                        <button type="button" onclick="speakChinese('source', true)" title="Play Mandarin slowly">Slow</button>
                        <button type="button" onclick="stopPronunciation()" title="Stop pronunciation">Stop</button>
                    </div>
                </div>
                <div class="text-box">
                    <div class="header translation-header" style="display: flex; justify-content: space-between; align-items: center;">
                        <span>Translation</span>
                        ]=] .. COPY_SVG .. [=[
                    </div>
                    <div class="content" id="translatedText"></div>
                    <div class="source-pinyin" id="targetPinyin" lang="zh-Latn" hidden></div>
                    <div class="speech-controls" id="targetSpeech" hidden>
                        <button type="button" onclick="speakChinese('target')" title="Play Mandarin pronunciation">Listen</button>
                        <button type="button" onclick="speakChinese('target', true)" title="Play Mandarin slowly">Slow</button>
                        <button type="button" onclick="stopPronunciation()" title="Stop pronunciation">Stop</button>
                    </div>
                </div>
]=] .. DICT_SECTION .. [=[
                <div id="speechStatus" class="source-pinyin" role="status" aria-live="polite"></div>
]=] .. ACCOUNT_SECTION .. [=[
            </div>
            <script>
                window._fttView = "bubble";
                ]=] .. SHARED_JS .. [=[
                updateBubbleContent(`]=] .. orig .. [=[`, `]=] .. trans .. [=[`, `]=] .. json .. [=[`, "]=] .. AppState.provider .. [=[");
                requestAccountStatus();
            </script>
        </body></html>]=]
end

local MENUBAR_EXTRA_CSS = [=[
    textarea {
        width: 100%; background: transparent; color: var(--ink); border: none;
        font-family: inherit; font-size: 14px; resize: none; outline: none;
        min-height: 70px; padding: 0; line-height: 1.4;
    }
    textarea::placeholder { color: var(--muted); opacity: .7; }
]=]

local function buildMenubarHTML()
    return [=[<!DOCTYPE html><html><head><meta charset="utf-8">
        <style>]=] .. SHARED_CSS .. MENUBAR_EXTRA_CSS .. [=[</style>
        </head><body>
            <div class="container">
                ]=] .. buildProviderHTML() .. [=[
                <div class="controls">
                    <div style="display: flex; align-items: center; gap: 8px;">
                        <svg onclick="window.webkit.messageHandlers.ftt.postMessage({action: 'quit'})" style="cursor:pointer; width:16px; height:16px; flex-shrink:0;" title="Quit ForceTouchTranslator" viewBox="0 0 24 24" fill="none" stroke="#FF3B30" stroke-width="2.5" stroke-linecap="round"><line x1="12" y1="2" x2="12" y2="12"/><path d="M18.36 6.64A9 9 0 1 1 5.64 6.64"/></svg>
                        <select id="sourceLang" onchange="textHistory=[]; translateText()">
                            ]=] .. buildLangOptions("source", AppState.lastSourceLang) .. [=[
                        </select>
                    </div>
                    ]=] .. SWAP_SVG .. [=[
                    <select id="targetLang" onchange="textHistory=[]; translateText()">
                        ]=] .. buildLangOptions("target", AppState.lastTargetLang) .. [=[
                    </select>
                </div>
                <div class="text-box">
                    <div class="header" style="display: flex; justify-content: space-between; align-items: center;">
                        <span>Original</span>
                        ]=] .. CLEAR_SVG .. [=[
                    </div>
                    <textarea id="sourceText" placeholder="Type text to translate..." oninput="debounceTranslate()">]=] .. escapeHTML(AppState.lastSourceText) .. [=[</textarea>
                    <div class="source-pinyin" id="sourcePinyin" lang="zh-Latn" hidden></div>
                    <div class="speech-controls" id="sourceSpeech" hidden>
                        <button type="button" onclick="speakChinese('source')" title="Play Mandarin pronunciation">Listen</button>
                        <button type="button" onclick="speakChinese('source', true)" title="Play Mandarin slowly">Slow</button>
                        <button type="button" onclick="stopPronunciation()" title="Stop pronunciation">Stop</button>
                    </div>
                </div>
                <div class="text-box">
                    <div class="header translation-header" style="display: flex; justify-content: space-between; align-items: center;">
                        <span>Translation</span>
                        ]=] .. COPY_SVG .. [=[
                    </div>
                    <div class="content" id="translatedText"></div>
                    <div class="source-pinyin" id="targetPinyin" lang="zh-Latn" hidden></div>
                    <div class="speech-controls" id="targetSpeech" hidden>
                        <button type="button" onclick="speakChinese('target')" title="Play Mandarin pronunciation">Listen</button>
                        <button type="button" onclick="speakChinese('target', true)" title="Play Mandarin slowly">Slow</button>
                        <button type="button" onclick="stopPronunciation()" title="Stop pronunciation">Stop</button>
                    </div>
                </div>
]=] .. DICT_SECTION .. [=[
                <div id="speechStatus" class="source-pinyin" role="status" aria-live="polite"></div>
]=] .. ACCOUNT_SECTION .. [=[
            </div>
            <script>
                window._fttView = "menubar";
                ]=] .. SHARED_JS .. [=[
                refreshProviderControls();
                let _debounceTimer = null;
                function debounceTranslate() {
                    ++_currentRequestId;
                    clearPinyin();
                    updateSpeechControls(true);
                    textHistory = [];
                    clearTimeout(_debounceTimer);
                    _debounceTimer = setTimeout(translateText, 400);
                }
                function saveState() {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ftt) {
                        window.webkit.messageHandlers.ftt.postMessage({
                            action: "save",
                            sl: document.getElementById("sourceLang").value,
                            tl: document.getElementById("targetLang").value,
                            text: document.getElementById("sourceText").value
                        });
                    }
                }
                function clearText() {
                    document.getElementById("sourceText").value = "";
                    saveState(); translateText(); document.getElementById("sourceText").focus();
                }
                setTimeout(() => {
                    document.getElementById("sourceText").focus();
                    if (document.getElementById("sourceText").value.trim() !== "") translateText();
                }, 100);
            </script>
        </body></html>]=]
end

-- ==============================================================================
-- UI TEARDOWN & LIFECYCLE
-- ==============================================================================

local function speechStatus(message)
    local result = {message=message or ""}
    local js = "receiveSpeechState(" .. hs.json.encode(result) .. ");"
    if AppState.bubbleWebview then AppState.bubbleWebview:evaluateJavaScript(js) end
    if AppState.menubarWebview then AppState.menubarWebview:evaluateJavaScript(js) end
end

local function stopSpeech()
    AppState.speechGeneration = (AppState.speechGeneration or 0) + 1
    local active = AppState.speechRenderTask or AppState.speechPlayTask
    for _, key in ipairs({"speechRenderTask", "speechPlayTask"}) do
        local task = AppState[key]
        AppState[key] = nil
        if task and task:isRunning() then task:terminate() end
    end
    if AppState.speechFile then os.remove(AppState.speechFile); AppState.speechFile = nil end
    if active then speechStatus("Stopped") end
end

local function speakChinese(text, slow)
    if type(text) ~= "string" or #text > 32000 or not containsChinese(text) then return end
    text = text:gsub("%[%[.-%]%]", "")
    stopSpeech()
    local generation = AppState.speechGeneration
    local temporary = os.tmpname()
    os.remove(temporary)
    local outputPath = temporary .. ".caf"
    AppState.speechFile = outputPath
    speechStatus("Preparing pronunciation…")
    local helper = os.getenv("HOME") .. "/.hammerspoon/pronunciation/pronunciation-helper"
    local function fail(message)
        os.remove(outputPath)
        if generation ~= AppState.speechGeneration then return end
        AppState.speechFile = nil
        speechStatus(message)
        hs.alert.show(message)
    end
    local task = hs.task.new(helper, function(code, stdout)
        if generation ~= AppState.speechGeneration then os.remove(outputPath); return end
        AppState.speechRenderTask = nil
        local ok, result = pcall(hs.json.decode, stdout or "")
        if code ~= 0 or not ok or type(result) ~= "table" or not result.ok then
            fail(ok and type(result) == "table" and result.error or "Pronunciation could not be prepared. Please try again.")
            return
        end
        local label = tostring(result.voice or "Mandarin")
        if result.quality == 3 then label = label .. " Premium" elseif result.quality == 2 then label = label .. " Enhanced" end
        local player = hs.task.new("/usr/bin/afplay", function(exitCode)
            os.remove(outputPath)
            if generation ~= AppState.speechGeneration then return end
            AppState.speechPlayTask, AppState.speechFile = nil, nil
            if exitCode ~= 0 then fail("Playback failed. Check your Mac's sound output and try again.")
            else speechStatus("Finished · " .. label) end
        end, {outputPath})
        if not player then fail("Audio playback could not start."); return end
        AppState.speechPlayTask = player
        if not player:start() then AppState.speechPlayTask = nil; fail("Audio playback could not start."); return end
        speechStatus("Playing · " .. label)
    end, {outputPath})
    if not task then fail("Pronunciation helper is missing. Reinstall the helper folder."); return end
    AppState.speechRenderTask = task
    task:setInput(hs.json.encode({text=text, slow=slow == true}))
    if not task:start() then AppState.speechRenderTask = nil; fail("Pronunciation helper could not start.") end
end

local function destroyBubble(preserveSpeech)
    if not preserveSpeech then stopSpeech() end
    stopAndNil("bubbleMouseTap")
    stopAndNil("bubbleEscapeTap")
    if AppState.bubbleWebview then
        AppState.bubbleWebview:alpha(0)
        AppState.bubbleWebview:hide()
    end
    AppState.bubbleReadyData = nil
end

local function destroyMenubar()
    stopSpeech()
    stopAndNil("menubarMouseTap")
    if AppState.menubarWebview then
        AppState.menubarWebview:alpha(0)
        deleteAndNil("menubarWebview")
    end
    if AppState.previousApp then
        AppState.previousApp:activate()
        AppState.previousApp = nil
    end
end

-- ==============================================================================
-- WEBVIEW MESSAGE HANDLER
-- ==============================================================================

local function runClaude(mode, payload, callback)
    AppState.aiTaskId = AppState.aiTaskId + 1
    local taskId = AppState.aiTaskId
    local task = hs.task.new(CONFIG.nodePath, function(_, stdout)
        AppState.aiTasks[taskId] = nil
        local ok, result = pcall(hs.json.decode, stdout or "")
        if not ok or type(result) ~= "table" then
            result = { ok = false, error = "Claude helper could not run. Check the helper installation and Node path." }
        end
        callback(result)
    end, {CONFIG.helperPath, mode})
    if not task then callback({ok=false, error="Claude helper could not start."}); return end
    -- No selected text or credentials in command-line arguments or a shell.
    task:setInput(hs.json.encode(payload or {}))
    task:setEnvironment({HOME=os.getenv("HOME"), USER=os.getenv("USER"), LOGNAME=os.getenv("USER"), SHELL="/bin/zsh", PATH="/usr/bin:/bin:/usr/sbin:/sbin", LANG="en_US.UTF-8", TMPDIR=os.getenv("TMPDIR")})
    AppState.aiTasks[taskId] = task
    if not task:start() then
        AppState.aiTasks[taskId] = nil
        callback({ok=false, error="Claude helper could not start. Check CONFIG.nodePath."})
    end
end

-- Session-only cache: selected text is never written to a translation cache on disk.
local function runTranslation(provider, payload, callback)
    local key = hs.json.encode({provider, payload.sl, payload.tl, payload.text})
    local cached = AppState.translationCache[key]
    local now = hs.timer.secondsSinceEpoch()
    if cached and now - cached.at < 1800 then callback(cached.result); return end
    if AppState.translationPending[key] then
        table.insert(AppState.translationPending[key], callback); return
    end
    AppState.translationPending[key] = {callback}
    local function finish(result)
        local listeners = AppState.translationPending[key] or {}
        AppState.translationPending[key] = nil
        if result.ok then
            local count, oldestKey, oldestTime = 0, nil, math.huge
            for cacheKey, entry in pairs(AppState.translationCache) do
                count = count + 1
                if entry.at < oldestTime then oldestKey, oldestTime = cacheKey, entry.at end
            end
            if count >= 100 and oldestKey then AppState.translationCache[oldestKey] = nil end
            AppState.translationCache[key] = {at=hs.timer.secondsSinceEpoch(), result=result}
        end
        for _, listener in ipairs(listeners) do listener(result) end
    end
    if provider == "ai" then runClaude("translate", payload, finish); return end
    local url = "https://translate.googleapis.com/translate_a/single?client=gtx&dt=t&dt=bd&dt=rm&dj=1&sl="
        .. urlencode(payload.sl) .. "&tl=" .. urlencode(payload.tl)
    hs.http.doAsyncRequest(url, "POST", "q=" .. urlencode(payload.text), {
        ["Content-Type"]="application/x-www-form-urlencoded", ["User-Agent"]="Mozilla/5.0"
    }, function(status, body)
        if status ~= 200 then finish({ok=false,error="Google translation error: " .. tostring(status)}); return end
        local ok, data = pcall(hs.json.decode, body or "")
        if not ok or type(data) ~= "table" or type(data.sentences) ~= "table" then
            finish({ok=false,error="Google returned an unexpected response. Please try again."}); return
        end
        finish({ok=true,data=data})
    end)
end

local function sendAccountState(result)
    if result.session then AppState.accountSession = result.session end
    local js = "receiveClaudeState(" .. hs.json.encode(result) .. ");"
    if AppState.bubbleWebview then AppState.bubbleWebview:evaluateJavaScript(js) end
    if AppState.menubarWebview then AppState.menubarWebview:evaluateJavaScript(js) end
end

local function connectClaude()
    if AppState.connectingClaude then return end
    AppState.connectingClaude = true
    AppState.translationCache = {}
    sendAccountState({ok=true, session={status="connecting", sharing=false}})
    runClaude("connect", nil, function(result)
        AppState.connectingClaude = false
        if not result.ok then
            result.session = {status="disconnected", sharing=false}
            hs.alert.show(result.error or "Claude sign-in failed.")
        else
            hs.alert.show("Claude connected. Force Click your text again to translate.")
        end
        sendAccountState(result)
    end)
end

-- Also callable from Hammerspoon's Console if the translator icon is hidden.
ForceTouchTranslatorConnectClaude = connectClaude

if AppState.ucc then pcall(function() AppState.ucc:removeAllCallbacks() end) end
AppState.ucc = hs.webview.usercontent.new("ftt")
AppState.ucc:setCallback(function(msg)
    if not msg.body then return end
    if msg.body.action == "speak" then
        speakChinese(msg.body.text, msg.body.slow == true)
    elseif msg.body.action == "speech_stop" then
        stopSpeech()
    elseif msg.body.action == "set_provider" then
        if msg.body.provider == "google" or msg.body.provider == "ai" then
            AppState.provider = msg.body.provider
            hs.settings.set("ForceTouchTranslator.provider", AppState.provider)
            AppState.requestId = AppState.requestId + 1
        end
    elseif msg.body.action == "claude_connect" then
        connectClaude()
    elseif msg.body.action == "claude_usage" then
        hs.urlevent.openURL("https://claude.ai/settings/usage")
    elseif msg.body.action == "claude_status" then
        if AppState.accountSession then sendAccountState({ok=true, session=AppState.accountSession})
        else runClaude("status", nil, sendAccountState) end
    elseif msg.body.action == "claude_disconnect" then
        AppState.translationCache = {}
        if not AppState.connectingClaude then runClaude("disconnect", nil, sendAccountState) end
    elseif msg.body.action == "translate" then
        local body = msg.body
        if type(body.text) ~= "string" or #body.text > 32000 or type(body.id) ~= "number" then return end
        local view = body.view == "bubble" and AppState.bubbleWebview or AppState.menubarWebview
        if not view then return end
        -- A manual request supersedes the popup's initial Force Click request.
        if body.view == "bubble" then AppState.requestId = AppState.requestId + 1 end
        if body.provider ~= "google" and body.provider ~= "ai" then return end
        runTranslation(body.provider, {text=body.text, sl=body.sl, tl=body.tl}, function(result)
            local current = body.view == "bubble" and AppState.bubbleWebview or AppState.menubarWebview
            if current == view then
                view:evaluateJavaScript("receiveAITranslation(" .. tostring(body.id) .. "," .. hs.json.encode(result) .. ");")
            end
        end)
    elseif msg.body.action == "quit" then
        hs.alert.show("Exiting ForceTouchTranslator...")
        stopAndNil("shortcutTimer")
        deleteAndNil("shortcutHotkey")
        stopAndNil("tap")
        stopAndNil("watchdogTimer")
        stopAndNil("wakeWatcher")
        destroyBubble()
        destroyMenubar()
        deleteAndNil("menubar")
    elseif msg.body.action == "save" then
        if msg.body.sl then AppState.lastSourceLang = msg.body.sl end
        if msg.body.tl then AppState.lastTargetLang = msg.body.tl end
        if msg.body.text ~= nil then AppState.lastSourceText = msg.body.text end
    elseif msg.body.action == "render_complete" then
        if AppState.bubbleWebview and AppState.bubbleReadyData and msg.body.h then
            local f = AppState.bubbleWebview:frame()
            f.h = math.min(msg.body.h, 420)
            
            if AppState.bubbleReadyData.screen then
                local s = AppState.bubbleReadyData.screen
                if f.y + f.h > s.y + s.h then f.y = s.y + s.h - f.h - 15 end
            end
            
            AppState.bubbleWebview:frame(f)
            AppState.bubbleWebview:alpha(1.0)
        elseif AppState.menubarWebview and msg.body.h then
            local f = AppState.menubarWebview:frame()
            f.h = math.min(msg.body.h, 420)
            AppState.menubarWebview:frame(f)
        end
    elseif msg.body.action == "copy" then
        if msg.body.text then
            hs.pasteboard.setContents(msg.body.text)
            hs.alert.show("Translation copied!")
        end
    end
end)

-- ==============================================================================
-- BUBBLE POPUP GENERATION
-- ==============================================================================

local function calcInitialBubbleWidth(originalText, translatedText, hasDictionary)
    if hasDictionary then return CONFIG.dictBubbleSize.w end
    local totalLen = #originalText + #translatedText
    return math.floor(math.min(420, math.max(320, 320 + (totalLen - 60) * 0.4)))
end

local function showTranslationBubble(originalText, translatedText, rawJsonBody, targetPos, reqId)
    if reqId and reqId ~= AppState.requestId then return end
    destroyBubble(true)

    local hasDictionary = false
    if rawJsonBody then
        local ok, data = pcall(hs.json.decode, rawJsonBody)
        if ok and data and (data.dict or data[2]) then hasDictionary = true end
    end
    
    local w = calcInitialBubbleWidth(originalText, translatedText, hasDictionary)
    local h = 420

    local s = hs.screen.find(targetPos) or hs.mouse.getCurrentScreen()
    if not s then return end
    local screen = s:frame()
    local x = targetPos.x + 15
    local y = targetPos.y + 15
    if x + w > screen.x + screen.w then x = targetPos.x - w - 15 end
    x = math.max(screen.x, x)
    if y + h > screen.y + screen.h then y = targetPos.y - h - 15 end
    y = math.max(screen.y, y)

    local escapedOriginal = escapeJSTemplate(originalText or "")
    local escapedTranslated = escapeJSTemplate(translatedText or "")
    local escapedJson = escapeJSTemplate(rawJsonBody or "")

    local rect = hs.geometry.rect(x, y, w, h)
    if not AppState.bubbleWebview then
        AppState.bubbleWebview = hs.webview.new(rect, {developerExtrasEnabled = true}, AppState.ucc)
        AppState.bubbleWebview:windowStyle({"borderless", "nonactivating", "utility"})
        AppState.bubbleWebview:transparent(true)
        AppState.bubbleWebview:level(hs.drawing.windowLevels.popUpMenu)
        AppState.bubbleWebview:html(buildBubbleHTML(escapedOriginal, escapedTranslated, escapedJson))
    else
        AppState.bubbleWebview:frame(rect)
        local jsCall = string.format("document.getElementById('sourceText').innerText=''; document.getElementById('translatedText').innerText=''; document.getElementById('dictContent').innerHTML=''; document.getElementById('dictContainer').style.display='none'; updateBubbleContent(`%s`, `%s`, `%s`, '%s');", escapedOriginal, escapedTranslated, escapedJson, AppState.provider)
        AppState.bubbleWebview:evaluateJavaScript(jsCall)
    end
    AppState.bubbleWebview:alpha(0.0)
    
    AppState.bubbleReadyData = { screen = screen }
    
    AppState.bubbleWebview:show()

    AppState.bubbleMouseTap = hs.eventtap.new(
        { hs.eventtap.event.types.leftMouseDown, hs.eventtap.event.types.rightMouseDown },
        function()
            if AppState.bubbleWebview then
                local p = hs.mouse.absolutePosition()
                local f = AppState.bubbleWebview:frame()
                if p.x >= f.x and p.x <= f.x + f.w and p.y >= f.y and p.y <= f.y + f.h then return false end
            end
            destroyBubble()
            return false
        end
    )
    AppState.bubbleMouseTap:start()

    AppState.bubbleEscapeTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(e)
        if e:getKeyCode() == CONFIG.escKeyCode then 
            destroyBubble() 
            return true
        end
        return false
    end)
    AppState.bubbleEscapeTap:start()
end

-- ==============================================================================
-- TEXT EXTRACTION
-- ==============================================================================

local function getWordAroundIndex(text, utf16_index)
    if not text or type(text) ~= "string" then return nil end

    local byteIdx
    if not text:match("[%z\128-\255]") then
        byteIdx = utf16_index + 1
    else
        local u8, u16 = 1, 0
        while u16 < utf16_index and u8 <= #text do
            local b = text:byte(u8)
            if not b then break end
            local n = (b < 0x80 and 1) or (b < 0xE0 and 2) or (b < 0xF0 and 3) or 4
            u8  = u8 + n
            u16 = u16 + (n == 4 and 2 or 1)
        end
        byteIdx = u8
    end

    if byteIdx < 1 or byteIdx > #text then return nil end

    local max_dist = 100
    local s = byteIdx
    while s > 1 and (byteIdx - s) < max_dist do
        local b = text:byte(s - 1)
        if b < 128 and string.char(b):match("[%s%p]") then break end
        s = s - 1
    end
    while s < byteIdx and text:byte(s) >= 0x80 and text:byte(s) < 0xC0 do
        s = s + 1
    end

    local e = byteIdx
    while e < #text and (e - byteIdx) < max_dist do
        local b = text:byte(e + 1)
        if b < 128 and string.char(b):match("[%s%p]") then break end
        e = e + 1
    end
    while e < #text and text:byte(e + 1) >= 0x80 and text:byte(e + 1) < 0xC0 do
        e = e + 1
    end

    return text:sub(s, e)
end

local function getElementWithRangeSupport(elem)
    while elem do
        local attrs = elem:parameterizedAttributeNames()
        if attrs then
            for _, a in ipairs(attrs) do
                if a == "AXRangeForPosition" then return elem end
            end
        end
        elem = elem:attributeValue("AXParent")
    end
    return nil
end

local function tryNativeAXExtraction(pos, preferSelection)
    local sys = hs.axuielement.systemWideElement()
    if not sys then return nil end
    
    local app = hs.application.frontmostApplication()
    local appName = app and app:name() or ""
    
    -- Check for manual selection first
    local selectedText = nil
    local focused = sys:attributeValue("AXFocusedUIElement")
    if focused then
        local sel = focused:attributeValue("AXSelectedText")
        if type(sel) == "string" and sel:match("%S") then
            selectedText = sel
        end
    end
    
    -- If selection is multi-word (contains space), it's a deliberate paragraph selection → use it
    if selectedText and (preferSelection or selectedText:find("%s")) then
        return selectedText
    end
    
    -- Now check if app is blacklisted for coordinate-based extraction
    if CONFIG._nativeBlacklistSet[appName] then return nil end
    
    -- Try coordinate-based extraction (accurate for the word under cursor)
    local elem = sys:elementAtPosition(pos)
    if elem then
        local rangeElem = getElementWithRangeSupport(elem)
        if rangeElem then
            local cr = rangeElem:parameterizedAttributeValue("AXRangeForPosition", pos)
            if type(cr) == "table" and cr.location and cr.length then
                local loc = cr.loc or cr.location
                local startLoc = math.max(0, loc - 50)
                local chunkRange = { loc = startLoc, len = 100, location = startLoc, length = 100 }
                local chunk = rangeElem:parameterizedAttributeValue("AXStringForRange", chunkRange)
                if type(chunk) == "string" then
                    local w = getWordAroundIndex(chunk, loc - startLoc)
                    if w and w:match("%S") then return w end
                end
            end
        end
    end
    
    -- Last resort: single-word AXSelectedText (could be stale but better than nothing)
    if selectedText then return selectedText end

    return nil 
end

local function translateAndShow(text, targetPos)
    text = trim(text)
    if not text or text == "" then return end

    if #text > 4000 then
        local limit = 4000
        while limit > 1 and text:byte(limit) >= 0x80 and text:byte(limit) < 0xC0 do
            limit = limit - 1
        end
        if limit > 0 and text:byte(limit) >= 0xC0 then limit = limit - 1 end
        text = text:sub(1, limit) .. "..."
    end

    AppState.requestId = AppState.requestId + 1
    local reqId = AppState.requestId
    local sourceLang, targetLang = translationDirection(text)
    local provider = AppState.provider
    showTranslationBubble(text, provider == "google" and "Translating with Google…" or "Translating with Claude…", nil, targetPos, reqId)
    runTranslation(provider, {text=text, sl=sourceLang, tl=targetLang}, function(result)
        if reqId ~= AppState.requestId or not AppState.bubbleReadyData then return end
        if result.ok and result.data and result.data.sentences then
            local translated = ""
            for _, block in ipairs(result.data.sentences) do
                if block.trans then translated = translated .. block.trans end
            end
            showTranslationBubble(text, translated, hs.json.encode(result.data), targetPos, reqId)
        else
            showTranslationBubble(text, "Error: " .. (result.error or "Claude translation failed."), nil, targetPos, reqId)
        end
    end)
end

-- ==============================================================================
-- DOUBLE-CLICK SIMULATOR
-- ==============================================================================

local function doDoubleClick(pos)
    local e1D = hs.eventtap.event.newMouseEvent(hs.eventtap.event.types.leftMouseDown, pos)
    e1D:setProperty(hs.eventtap.event.properties.mouseEventClickState, 1)
    local e1U = hs.eventtap.event.newMouseEvent(hs.eventtap.event.types.leftMouseUp, pos)
    e1U:setProperty(hs.eventtap.event.properties.mouseEventClickState, 1)
    
    local e2D = hs.eventtap.event.newMouseEvent(hs.eventtap.event.types.leftMouseDown, pos)
    e2D:setProperty(hs.eventtap.event.properties.mouseEventClickState, 2)
    local e2U = hs.eventtap.event.newMouseEvent(hs.eventtap.event.types.leftMouseUp, pos)
    e2U:setProperty(hs.eventtap.event.properties.mouseEventClickState, 2)
    
    e1D:post(); hs.timer.usleep(2000)
    e1U:post(); hs.timer.usleep(5000)
    e2D:post(); hs.timer.usleep(2000)
    e2U:post()
end

local function fallbackExtractionAndTranslate(pos)
    local oldClip = hs.pasteboard.readAllData()
    hs.pasteboard.clearContents()
    local initialCount = hs.pasteboard.changeCount()

    local function pollClipboard(maxTries, currentTry, callback)
        if currentTry > maxTries then
            callback(nil)
            return
        end
        if hs.pasteboard.changeCount() ~= initialCount then
            callback(hs.pasteboard.getContents())
        else
            hs.timer.doAfter(0.02, function()
                pollClipboard(maxTries, currentTry + 1, callback)
            end)
        end
    end

    hs.timer.doAfter(0.02, function()
        -- 1. Try to copy whatever is currently selected (e.g. manual selection)
        hs.eventtap.keyStroke({"cmd"}, "c", 10000)
    
        pollClipboard(10, 1, function(text)
            if text and type(text) == "string" and text:match("%S") then
                -- Manual selection found!
                if oldClip then hs.pasteboard.writeAllData(oldClip) else hs.pasteboard.clearContents() end
                translateAndShow(text, pos)
            else
                -- 2. No manual selection found. Fall back to double-clicking to select the word.
                doDoubleClick(pos)
                
                hs.timer.doAfter(0.05, function()
                    initialCount = hs.pasteboard.changeCount()
                    hs.eventtap.keyStroke({"cmd"}, "c", 10000)
                    
                    pollClipboard(10, 1, function(wordText)
                        if oldClip then hs.pasteboard.writeAllData(oldClip) else hs.pasteboard.clearContents() end
                        
                        if wordText and type(wordText) == "string" and wordText:match("%S") then
                            translateAndShow(wordText, pos)
                        else
                            hs.alert.show("No text found under cursor.")
                        end
                    end)
                end)
            end
        end)
    end)
end

-- ==============================================================================
-- MOUSE / KEYBOARD SHORTCUT (Logi Options+: Control + Option + Command + T)
-- ==============================================================================

local function translateAtPosition(pos, preferSelection)
    local nativeText = tryNativeAXExtraction(pos, preferSelection)
    if nativeText and type(nativeText) == "string" and nativeText:match("%S") then
        translateAndShow(nativeText, pos)
    else
        fallbackExtractionAndTranslate(pos)
    end
end

local function onShortcutReleased()
    local app = hs.application.frontmostApplication()
    if app and CONFIG._ignoredSet[app:name()] then return end
    local pos = AppState.shortcutPos or hs.mouse.absolutePosition()
    stopAndNil("shortcutTimer")
    destroyBubble()
    -- Invalidate any earlier popup request while extracting this selection.
    AppState.requestId = AppState.requestId + 1
    local attempt = AppState.requestId
    local function afterModifiersReleased(tries)
        AppState.shortcutTimer = hs.timer.doAfter(0.03, function()
            AppState.shortcutTimer = nil
            if not AppState.shortcutHotkey or attempt ~= AppState.requestId then return end
            local flags = hs.eventtap.checkKeyboardModifiers()
            if flags.cmd or flags.ctrl or flags.alt or flags.shift then
                if tries < 30 then afterModifiersReleased(tries + 1)
                else hs.alert.show("Release the shortcut keys, then try again.") end
                return
            end
            -- Button-triggered lookup deliberately prioritizes any selected text,
            -- including Chinese sentences without spaces.
            translateAtPosition(pos, true)
        end)
    end
    afterModifiersReleased(1)
end

deleteAndNil("shortcutHotkey")
AppState.shortcutHotkey = hs.hotkey.bind(CONFIG.mouseShortcut.mods, CONFIG.mouseShortcut.key,
    function() AppState.shortcutPos = hs.mouse.absolutePosition() end,
    onShortcutReleased)
if not AppState.shortcutHotkey then
    hs.alert.show("Translator shortcut could not be registered: Control + Option + Command + T")
end

-- ==============================================================================
-- MAIN EVENT TAP (FORCE TOUCH)
-- ==============================================================================

if AppState.tap then AppState.tap:stop() end
if AppState.watchdogTimer then AppState.watchdogTimer:stop() end
if AppState.wakeWatcher then AppState.wakeWatcher:stop() end

AppState.tap = hs.eventtap.new({ hs.eventtap.event.types.gesture }, function(event)
    local event_type = event:getType(true)
    if event_type ~= hs.eventtap.event.types.pressure then return false end

    local td = event:getTouchDetails()
    if not td then return false end

    if td.stage == 2 and td.pressure > 0.0 then
        if not AppState.forceClickDetected then
            destroyBubble()
            AppState.forceClickDetected = true
            AppState.ignoreCurrentClick = false
            AppState.targetPos = hs.mouse.absolutePosition()

            local app = hs.application.frontmostApplication()
            if app and CONFIG._ignoredSet[app:name()] then
                AppState.ignoreCurrentClick = true
                return false
            end
        elseif AppState.ignoreCurrentClick then
            return false
        end
        return true 
    end

    if AppState.forceClickDetected and (td.stage < 2 or td.pressure == 0.0) then
        AppState.forceClickDetected = false
        if AppState.ignoreCurrentClick then
            AppState.ignoreCurrentClick = false
            return false
        end
        
        if distance(AppState.targetPos, hs.mouse.absolutePosition()) > CONFIG.dragThreshold then return false end
        
        local currentTargetPos = AppState.targetPos 
        
        hs.timer.doAfter(0.01, function()
            translateAtPosition(currentTargetPos, false)
        end)
        
        return true 
    end

    return false
end)
AppState.tap:start()

AppState.watchdogTimer = hs.timer.doEvery(2, function()
    if AppState.tap and not AppState.tap:isEnabled() and not AppState.isWakingUp then AppState.tap:start() end
end)

AppState.wakeWatcher = hs.caffeinate.watcher.new(function(eventType)
    if eventType == hs.caffeinate.watcher.screensDidWake or eventType == hs.caffeinate.watcher.systemDidWake then
        AppState.isWakingUp = true
        if AppState.tap then
            AppState.tap:stop()
            hs.timer.doAfter(2, function() 
                if AppState.tap then AppState.tap:start() end
                AppState.isWakingUp = false
            end)
        end
    end
end)
AppState.wakeWatcher:start()

-- ==============================================================================
-- MENUBAR UI
-- ==============================================================================

if AppState.menubar then AppState.menubar:delete() end
AppState.menubar = hs.menubar.new()

local MENUBAR_ICON_B64 = "iVBORw0KGgoAAAANSUhEUgAAACQAAAAkCAQAAABLCVATAAABm0lEQVRIx+WUvUoDQRRGj2hQsTaFVbAPqFgEURQhiIVGEBv1HeIbbC/+IFgI9lpGUfANUogQOwuLgI2oaBL/iqD5LHZcNtnd7MZUwTvV3jtzZu/MYeAfhhDqdJBlFkUdVueAwqKXJ8Q93e0e+xpCbLeL6eIKUSPZ2rILhFhxZZYR4qzV/VPUEHcMmO9+bhE1xltv5QghNs3XFkIc/+VMhighvlkA0nwhnom76lmEeCQWjlpFiBLzvCDEel21YGzKRPmrQ5d++3WVESefiwKKkTfT8w0t7DqgKoNR7q5sppdJ1W3wiKiaC8mGYSaouFqrMOFUMghxwihCFJpjpnhDiCIzFBHilUlTyyHEEnCNECPBmGneDSYBJAzqjWFgkKpz8RsIsRuEmeXDhcFBlehzDNoDIO6CeiLtwfyiDlwGjZn8aZBNc3z6YGxU0jHoHcuMc3+bergJwHgNcg8fmxIUm2Bsg/yGj02JQMyvQZdOYxaWeRkKrb0JtkGLDdlQmxrDNujBc9khNnnDNmjHk29qk18UAlvIRX+bOjZ+AKiBMJJvYTH2AAAAAElFTkSuQmCC"
local iconImg = hs.image.imageFromURL("data:image/png;base64," .. MENUBAR_ICON_B64)
if iconImg then
    iconImg:size({w=18, h=18})
    iconImg:template(true)
    AppState.menubar:setIcon(iconImg)
end

local function toggleMenubar()
    if AppState.menubarWebview then destroyMenubar(); return end

    AppState.previousApp = hs.application.frontmostApplication()

    local frame = AppState.menubar:frame()
    if not frame then return end

    local w, h = CONFIG.menubarSize.w, CONFIG.menubarSize.h
    local x = frame.x - (w / 2) + (frame.w / 2)
    local y = frame.y + frame.h + 5

    local s = hs.mouse.getCurrentScreen()
    if not s then return end
    local screen = s:frame()
    if x + w > screen.x + screen.w then x = screen.x + screen.w - w - 10 end

    local rect = hs.geometry.rect(x, y, w, h)

    AppState.menubarWebview = hs.webview.new(rect, { developerExtrasEnabled = true }, AppState.ucc)
    AppState.menubarWebview:windowStyle({"borderless"})
    AppState.menubarWebview:transparent(true)
    AppState.menubarWebview:level(hs.drawing.windowLevels.popUpMenu)
    if AppState.menubarWebview.allowTextEntry then AppState.menubarWebview:allowTextEntry(true) end

    AppState.menubarWebview:html(buildMenubarHTML())
    AppState.menubarWebview:show()

    hs.timer.doAfter(0.05, function()
        if AppState.menubarWebview then
            hs.application.get("Hammerspoon"):activate()
            AppState.menubarWebview:bringToFront(true)
        end
    end)

    AppState.menubarMouseTap = hs.eventtap.new(
        { hs.eventtap.event.types.leftMouseDown, hs.eventtap.event.types.rightMouseDown },
        function()
            local p = hs.mouse.absolutePosition()
            -- Translation and pronunciation controls can resize the panel after opening.
            -- Use its live frame so clicks in the expanded area stay inside the panel.
            local view = AppState.menubarWebview
            if not view then return false end
            local bounds = view:frame()
            if p.x >= bounds.x and p.x <= bounds.x + bounds.w and p.y >= bounds.y and p.y <= bounds.y + bounds.h then return false end
            if p.y <= frame.y + frame.h and p.x >= frame.x and p.x <= frame.x + frame.w then return false end
            destroyMenubar()
            return false
        end
    )
    AppState.menubarMouseTap:start()
end

AppState.menubar:setClickCallback(toggleMenubar)
hs.alert.show("ForceTouchTranslator Active!")
