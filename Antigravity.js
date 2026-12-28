function antigravity() {
    const input = '#root [data-testid="agent-input-box"] > [id="antigravity.agentSidePanelInputBox"]';
    const excluded = '[data-pane-unfocused],[data-split-overlaid="true"],[role="dialog"],' +
        '[data-side-panel-focus-scope],[data-side-panel-composer],[data-media-drop-scope="subpane"]';

    function route() {
        // The desktop Hub and ordinary local previews can both use loopback HTTP.
        if (window.top !== window || location.protocol !== "http:" || location.hostname !== "127.0.0.1" ||
            !Number(location.port) || location.hash || !document.head?.querySelector('link[rel="stylesheet"][href^="/jetbox.css?"]') ||
            !document.querySelector('body > #root ~ script[src^="/main.js?"]')) return null;
        const params = new URLSearchParams(location.search);
        if (["settingsOpen", "feedbackOpen", "login", "extensionView", "acpOnboarding"].some(key => params.has(key))) return null;
        const path = location.pathname;
        if (path !== "/" && !path.startsWith("/c/")) return null;
        const ids = (path === "/" ? params.get("cascadeId") || "_new" : path.slice(3)).split(/\+|%2b/i);
        if (!ids.every(id => threadUUID.test(id) || id === "_new" || /^_view(?::|%3a)[\w-]+$/i.test(id))) return null;
        const focused = params.get("focused");
        if (focused) return ids.includes(focused) && !focused.startsWith("_view") ? [focused] : null;
        return ids.some(id => !id.startsWith("_view")) ? ids : null;
    }

    function current() {
        const ids = route();
        if (!ids) return null;
        let active = null;
        // Split panes reuse the same card ID. The composer-root attribute is on the footer only.
        for (const row of document.querySelectorAll(input)) {
            if (row.closest(excluded) || !pulseVisible(row)) continue;
            const view = row.closest('[data-testid="conversation-view"]');
            const id = view?.dataset.cascadeId;
            if (view) {
                if (!threadUUID.test(id) || !ids.includes(id)) continue;
            } else if (!ids.includes("_new") || !row.closest('[data-chat-drop-id^="new-conversation"]')) continue;
            const editor = row.querySelector('[data-lexical-editor="true"]');
            if (!editor || !pulseVisible(editor) || !row.querySelector("[data-agent-composer-root]")) continue;
            if (active) return null;
            active = {row, view, id: id ?? "_new"};
        }
        return active;
    }

    return {
        accepts: () => route() !== null,
        keepEmpty: true,
        attributes: ["data-pane-unfocused", "data-split-overlaid", "data-cascade-id", "data-turn-content", "data-turn-count", "aria-label"],
        composerRow: () => current()?.row ?? null,
        thread: () => current()?.id ?? "",
        activity() {
            const active = current();
            if (!active?.view) return "idle";
            const {row, view} = active;
            const waiting = view.querySelector('[data-testid="interaction-takeover-card"]');
            if (waiting && pulseVisible(waiting)) return "idle";
            const latest = [...view.querySelectorAll('[data-turn-content="latest"]')].find(turn =>
                turn.closest("[data-cascade-id]") === view && !turn.closest(excluded) && pulseVisible(turn));
            // Compact thinking has no trigger. Tool labels shimmer too, but have their own test ID.
            const thinking = latest?.querySelector('[data-testid="thinking-collapsible-trigger"] > .animate-shimmer-text,' +
                '[data-step-rows] > div.w-full.text-left.tabular-nums.select-none:not([data-testid]) > .animate-shimmer-text');
            if (thinking && pulseVisible(thinking)) return "think";
            const cancel = row.querySelector('[data-agent-composer-root] [data-testid="input-cancel-button"]');
            if (cancel && pulseVisible(cancel)) return "work";
            // A draft can replace Stop with Send while the agent is still running.
            const status = latest?.querySelector('[data-testid="agent-loading"],[data-testid="tool-group-elapsed"],' +
                '[data-testid="ephemeral-tool-status"] > .animate-shimmer-text');
            if (status && pulseVisible(status)) return "work";
            const heading = latest?.querySelector('[data-testid="agent-response"] > h6.sr-only[data-find-ignore]');
            return heading && pulseVisible(heading) &&
                /^(Agent working|智能体正在工作|智能体正在处理|代理正在處理|エージェントが作業中|エージェントが処理中|에이전트 작업 중)$/.test(heading.textContent) ? "work" : "idle";
        },
        usage() {
            const active = current();
            if (!active?.view) return null;
            const data = {};
            const indicator = active.row.querySelector('[data-agent-composer-root] [data-testid="context-usage-indicator"][aria-label]');
            if (indicator && pulseVisible(indicator)) {
                const label = indicator.getAttribute("aria-label").normalize("NFKC");
                const match = label.match(/^[^\d%]*(?:(?<![-+.,−])(\d{1,3}(?:[.,]\d+)?)\s*%|%\s*(\d{1,3}(?:[.,]\d+)?))[^\d%]*$/);
                const percent = Number((match?.[1] ?? match?.[2])?.replace(",", "."));
                if (percent <= 100) data.context = percent / 100;
            }
            // The navigator counts turns even when older messages are not mounted.
            const nav = active.view.querySelector('nav[data-testid="conversation-navigator"][data-turn-count]');
            if (nav && nav.closest("[data-cascade-id]") === active.view && !nav.closest(excluded) &&
                pulseVisible(nav) && /^[1-9]\d*$/.test(nav.dataset.turnCount)) {
                const turns = Number(nav.dataset.turnCount);
                if (Number.isSafeInteger(turns)) data.turns = turns;
            }
            return Object.keys(data).length ? data : null;
        }
    };
}
