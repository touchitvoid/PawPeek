function deepSeekHarness() {
    const sessionID = /^(?:session-)?[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

    function conversation() {
        // Embedded subagents also render a conversation and composer.
        const panels = [...document.querySelectorAll(
            '[data-slot="main.conversation"] [data-conversation-content][data-conversation-region="chat"]:not([data-conversation-variant="embedded"])'
        )].filter(panel => !panel.parentElement.closest("[data-conversation-content]") && pulseVisible(panel));
        return panels.length === 1 ? panels[0] : null;
    }

    function composerRow() {
        const panel = conversation();
        if (!panel || panel.dataset.contentPhase === "settling") return null;
        const inputs = [...panel.querySelectorAll(
            '[data-conversation-scroll] > [data-composer-seat] [data-composer-card] [data-composer-input][role="textbox"]'
        )].filter(input => input.closest("[data-conversation-content]") === panel && pulseVisible(input));
        return inputs.length === 1 ? inputs[0].closest("[data-composer-card]") : null;
    }

    return {
        accepts: () => window.top === window && location.href === "dsh-app://app/",
        attributes: ["data-conversation-session", "data-conversation-variant", "data-content-phase", "data-chat-running",
            "data-holding", "data-state", "data-variant", "aria-label"],
        composerRow,
        thread() {
            const id = conversation()?.dataset.conversationSession;
            return sessionID.test(id) ? id : "";
        },
        activity() {
            const panel = conversation();
            if (!panel?.dataset.conversationSession) return "idle";
            const active = selector => [...panel.querySelectorAll("[data-chat-flow] " + selector)].some(node =>
                node.closest("[data-conversation-content]") === panel && pulseVisible(node));
            if (!active('[data-chat-running="true"]:not([data-holding])')) return "idle";
            return active('[data-variant="think"][data-state="running"]') ? "think" : "work";
        },
        usage() {
            const dock = composerRow()?.nextElementSibling;
            if (!dock?.matches("[data-composer-dock]")) return null;
            const data = {};
            // DSH can hide the context ring while running. Both detailed and compact pills
            // still carry readings before the session checkpoint has reached disk.
            const pill = key => {
                const node = dock.querySelector('[data-composer-stat="' + key + '"]');
                if (!node || !pulseVisible(node)) return "";
                return (node.querySelector("button[aria-label]")?.getAttribute("aria-label") ?? node.textContent).trim();
            };
            const activity = pill("activity");
            const turns = activity.match(/^(\d+)\s*(?:轮|turns?)\s*\d+\s*(?:步|steps?)(?:\s*·|$)/);
            if (turns && Number.isSafeInteger(Number(turns[1]))) data.turns = Number(turns[1]);
            const rate = activity.match(/(?:^|·)\s*(\d+(?:\.\d+)?)\s*tok\/s$/);
            if (rate && Number(rate[1]) <= Number.MAX_SAFE_INTEGER) data.tps = Number(rate[1]);
            const cache = pill("usage").match(/(?:^|·)\s*(?:缓存命中|Cache hit)\s*(\d{1,3}(?:\.\d+)?)%$/);
            if (cache && Number(cache[1]) <= 100) data.cache = Number(cache[1]) / 100;
            const meter = dock.querySelector('button[aria-haspopup="dialog"]:is([aria-label^="上下文已用 "],[aria-label$="% of context used"])');
            if (meter && pulseVisible(meter)) {
                const label = meter.getAttribute("aria-label").match(/^(?:上下文已用 (\d{1,3})%|(\d{1,3})% of context used)$/);
                const percent = Number(label?.[1] ?? label?.[2]);
                if (percent <= 100) data.context = percent / 100;
            }
            return Object.keys(data).length ? data : null;
        }
    };
}
