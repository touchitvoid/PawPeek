const threadMarker = "[data-response-update-thread]";
const threadUUID = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const composerSurface = '[data-composer-radius-variant],[data-composer-surface-variant],[class*="ComposerLayoutRoot-"]';
const aboveRail = '[data-composer-rail][data-composer-rail-placement="above"]';

function pulseInputRow(host) {
    let row = host?.nextElementSibling;
    while (row?.matches(aboveRail)) row = row.nextElementSibling;
    return row;
}

function pulseVisible(node) {
    return !node.closest('[hidden],[inert],[aria-hidden="true"]') &&
        node.getClientRects().length > 0 && getComputedStyle(node).visibility === "visible";
}

function attachPulse(render) {
    const host = document.createElement("div");
    host.setAttribute("data-paw-peek", "");
    host.style.cssText = "display:block;position:static;flex:none;grid-column:1/-1;box-sizing:border-box;width:100%;min-width:0;padding-bottom:calc(var(--spacing,4px) * 1.5);pointer-events:none!important";
    const shadow = host.attachShadow({ mode: "open" });
    let thread = "", pending = null, details = null, disposed = false;
    let scheduled = null, rendered = null;

    function syncFocus() {
        const editor = document.activeElement;
        const focused = document.hasFocus() && pulseInputRow(host)?.contains(editor) &&
            (editor?.isContentEditable || editor?.matches('textarea,[role="textbox"]'));
        host.toggleAttribute("data-focused", !!focused);
    }
    document.addEventListener("focusin", syncFocus);
    document.addEventListener("focusout", syncFocus);
    window.addEventListener("focus", syncFocus);
    window.addEventListener("blur", syncFocus);

    function composerRow() {
        const footerSelector = '[data-thread-scroll-footer="true"],[data-pip-obstacle="thread-footer"],[class^="footer-"],.thread-composer-column';
        let bodies = [...document.querySelectorAll('[data-composer-body],[class*="ComposerLayoutBody-"]')].filter(pulseVisible);
        if (!bodies.length) {
            bodies = [...document.querySelectorAll(
                `:is(${footerSelector}) :is([contenteditable="true"],[role="textbox"],textarea)`
            )].filter(pulseVisible);
        }
        const rows = new Set();
        for (const body of bodies) {
            const footer = body.closest(footerSelector);
            if (!footer && !body.hasAttribute("data-composer-body")) continue;
            const owner = body.closest(threadMarker)?.dataset.responseUpdateThread;
            if (threadUUID.test(thread) && threadUUID.test(owner) && owner.toLowerCase() !== thread) continue;
            // The progress portal and the whole input card are separate branches of this root.
            const root = body.closest("[data-codex-composer-root]");
            const card = body.closest(composerSurface);
            let row = card;
            if (root !== body && root?.querySelector(":scope > [data-above-composer-portal]")) {
                row = body;
                while (row.parentElement !== root) row = row.parentElement;
            } else if (!card) {
                row = root || body.closest(".contents > .flex.w-full.flex-col,.flex.w-full.flex-col.gap-2");
            }
            if (row && !row.parentElement.closest(composerSurface)) rows.add(row);
        }
        return rows.size === 1 ? rows.values().next().value : null;
    }

    function stopObserving() {
        observer.disconnect();
        clearTimeout(scheduled);
        scheduled = null;
    }

    function clear() {
        if (!thread) return;
        stopObserving();
        rendered = null;
        thread = "";
        pending = null;
        details?.reset();
        host.remove();
    }

    function sync(current = pulseThread()) {
        clearTimeout(scheduled);
        scheduled = null;
        if (!thread || disposed) return;
        if (current !== thread) return clear();
        const row = composerRow();
        if (!row) {
            details?.close();
            return host.remove();
        }
        // The queue overlaps the top of the card. Keep the native rail and card adjacent.
        let anchor = row;
        for (let prev = row.previousElementSibling; prev; prev = prev.previousElementSibling) {
            if (prev === host) continue;
            if (!prev.matches(aboveRail)) break;
            anchor = prev;
        }
        if (host.nextElementSibling !== anchor) {
            details?.close();
            const prior = anchor.previousElementSibling;
            if (prior?.hasAttribute("data-paw-peek")) prior.replaceWith(host);
            else anchor.before(host);
            syncFocus();
        }
        if (pending !== null) {
            render(shadow, pending.data, pending.variant);
            details ??= pulseDetails(shadow);
            details.update(pending.data, pending.version, pending.trigger);
            rendered = pending.signature;
            pending = null;
        }
    }

    const hasMarker = node => node.matches?.(threadMarker) || node.querySelector?.(threadMarker);
    const observer = new MutationObserver(records => {
        if (scheduled !== null) return;
        if (records.some(record => {
            const node = record.target;
            if (record.type === "attributes") {
                return record.attributeName === "data-response-update-thread" || node.contains(host) ||
                    (node.parentElement === host.parentElement && node === pulseInputRow(host)) || hasMarker(node);
            }
            return !host.isConnected || node === host.parentElement || node.nodeName === "TITLE" ||
                [...record.addedNodes, ...record.removedNodes].some(hasMarker);
        })) scheduled = setTimeout(sync, 80);
    });

    function observe() {
        if (document.hidden || !thread) return;
        observer.observe(document.documentElement, {
            childList: true, subtree: true,
            attributeFilter: ["data-response-update-thread", "hidden", "inert", "aria-hidden", "class", "style"]
        });
    }

    function visibilityChanged() {
        if (document.hidden) return stopObserving();
        if (!thread) return;
        observe();
        sync();
        syncFocus();
    }
    document.addEventListener("visibilitychange", visibilityChanged);

    return {
        update(data, current = pulseThread(), version = null, theme = "system", trigger = "hover", variant = "classic") {
            if (disposed) return;
            if (data == null || !current) return clear();
            if (host.dataset.theme !== theme) host.dataset.theme = theme;
            if (thread !== current) {
                details?.reset();
                rendered = null;
                thread = current;
                observe();
            }
            // Swift's encoder can return identical metrics in a different key order.
            const signature = JSON.stringify([Object.entries(data).sort(),
                version?.current, version?.latest, version?.busy, theme, trigger, variant]);
            pending = signature === rendered ? null : {data, version, trigger, variant, signature};
            sync(current);
            const upgrade = details?.takeUpgrade();
            if (upgrade) rendered = null;
            return upgrade;
        },
        dispose() {
            disposed = true;
            document.removeEventListener("visibilitychange", visibilityChanged);
            document.removeEventListener("focusin", syncFocus);
            document.removeEventListener("focusout", syncFocus);
            window.removeEventListener("focus", syncFocus);
            window.removeEventListener("blur", syncFocus);
            clear();
        }
    };
}

function pulseThread() {
    const ids = new Set(), hidden = new Set();
    for (const node of document.querySelectorAll(threadMarker)) {
        const id = node.dataset.responseUpdateThread.toLowerCase();
        if (threadUUID.test(id)) (pulseVisible(node) ? ids : hidden).add(id);
    }
    if (ids.size === 1) return ids.values().next().value;
    const route = location.href.match(/\/(?:local|c|threads)\/([0-9a-f-]{36})(?=[/?#]|$)/i)?.[1]?.toLowerCase();
    if (route && threadUUID.test(route)) {
        if (ids.size) return ids.has(route) ? route : "";
        return hidden.has(route) ? "" : route;
    }
    const title = document.title.trim();
    return ids.size || title === "Codex" || title === "ChatGPT" ? "" : title;
}

function installPulse() {
    if (location.protocol !== "app:" || location.hostname !== "-") return;
    globalThis.pawPeek?.dispose();
    const view = attachPulse(renderPulse);
    let expiry;
    globalThis.pawPeek = {
        refresh(expected, data, version, theme, trigger, variant) {
            const current = pulseThread();
            // Keep a confirmed local thread's row in place while its log is unavailable.
            const local = data == null && document.querySelector('[data-codex-composer-root] [data-composer-body]');
            const visible = current && current === expected && (data ?? (local ? {} : null));
            const upgrade = view.update(visible || null, current, version, theme, trigger, variant);
            clearTimeout(expiry);
            if (visible) expiry = setTimeout(() => view.update(null), 15000);
            const host = document.querySelector("[data-paw-peek]");
            const bar = host?.shadowRoot?.querySelector(".pulse")?.getBoundingClientRect();
            const companions = host?.shadowRoot?.querySelector(".companions");
            const art = companions?.getBoundingClientRect();
            const row = pulseInputRow(host);
            const card = row?.matches(composerSurface) ? row : row?.querySelector(composerSurface) || row;
            const edge = card?.getBoundingClientRect().top;
            const timer = host?.parentElement.querySelector('[data-above-composer-portal] [role="timer"]');
            const pill = timer?.closest(".border") || timer;
            const mounted = !!(bar?.height && bar.width && art?.height && !host.closest(composerSurface) &&
                [...companions.children].every(image => image.naturalWidth) &&
                art.bottom >= bar.top && art.bottom <= bar.top + 6 && bar.bottom < edge &&
                (!pill || !pulseVisible(pill) || pill.getBoundingClientRect().bottom < art.top));
            return {key: current, mounted, upgrade};
        },
        dispose() {
            clearTimeout(expiry);
            view.dispose();
        }
    };
}
