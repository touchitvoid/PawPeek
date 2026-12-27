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
            // The native context ring remains available while a checkpoint is pending.
            const dock = composerRow()?.nextElementSibling;
            if (!dock?.matches("[data-composer-dock]")) return null;
            const meter = dock.querySelector('button[aria-haspopup="dialog"]:is([aria-label^="上下文已用 "],[aria-label$="% of context used"])');
            if (!meter || !pulseVisible(meter)) return null;
            const label = meter.getAttribute("aria-label").match(/^(?:上下文已用 (\d{1,3})%|(\d{1,3})% of context used)$/);
            const percent = Number(label?.[1] ?? label?.[2]);
            return percent <= 100 ? {context: percent / 100} : null;
        }
    };
}
