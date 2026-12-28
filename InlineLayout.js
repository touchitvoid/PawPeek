const threadMarker = "[data-response-update-thread]";
const activityMarker = '[role="status"][data-shimmer-visibility-root],[role="status"][data-response-starting]';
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

function pulseEdge(host, desktop) {
    const row = pulseInputRow(host);
    if (desktop) return row && (desktop.edge?.(row) ?? row.getBoundingClientRect().top);
    const card = row?.matches(composerSurface) ? row : row?.querySelector(composerSurface) || row;
    let top = card?.getBoundingClientRect().top;
    // A visible queue covers the card's top edge. Rest on the queue until it disappears.
    for (let rail = host?.nextElementSibling; rail && rail !== row; rail = rail.nextElementSibling) {
        const box = rail.getBoundingClientRect();
        if (box.height && pulseVisible(rail)) top = Math.min(top, box.top);
    }
    return top;
}

function pulseTimerBottom(host) {
    const timer = host?.parentElement.querySelector('[data-above-composer-portal] [role="timer"]');
    const pill = timer?.closest(".border") || timer;
    return pill && pulseVisible(pill) ? pill.getBoundingClientRect().bottom : -Infinity;
}

function pulseThinking(host, thread) {
    const root = host.closest("[data-request-input-activity-root]") || host.ownerDocument;
    for (const status of root.querySelectorAll(activityMarker)) {
        const owner = status.closest(threadMarker)?.dataset.responseUpdateThread;
        if (threadUUID.test(owner) && threadUUID.test(thread) && owner.toLowerCase() !== thread) continue;
        if (!pulseVisible(status)) continue;
        // Codex marks its thinking and thinking-pause lines as non-selectable.
        // Tool progress shares the same status element, but has a selectable title.
        if (status.hasAttribute("data-shimmer-visibility-root") &&
            status.classList.contains("select-none") && status.querySelector("[data-activity-title]")) return true;
        if (status.hasAttribute("data-response-starting")) {
            // The initial label may also say "Starting chat". Ignore old labels
            // and the extra copy rendered for the shimmer animation.
            const label = status.cloneNode(true);
            label.querySelectorAll('[aria-hidden="true"],[inert],[hidden]').forEach(node => node.remove());
            if (/^(正在思考|思考中|Thinking|생각\s*중)[.…。]*$/i.test(label.textContent.trim())) return true;
        }
    }
    return false;
}

function attachPulse(render, desktop = null, kind = "codex") {
    const host = document.createElement("div");
    host.setAttribute("data-paw-peek", "");
    host.style.cssText = "display:block;position:static;flex:none;grid-column:1/-1;box-sizing:border-box;width:100%;min-width:0;pointer-events:none!important";
    const shadow = host.attachShadow({ mode: "open" });
    let thread = null, pending = null, details = null, disposed = false, artOnly = false;
    let scheduled = null, rendered = null, cast = null;
    const currentThread = desktop ? () => desktop.thread() : pulseThread;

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
        if (desktop) return desktop.composerRow();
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
        if (thread === null) return;
        stopObserving();
        rendered = null;
        thread = null;
        pending = null;
        details?.reset();
        if (cast) {
            cast.dispose();
            cast = null;
            shadow.querySelector(".companions")?.removeAttribute("data-selection");
        }
        host.remove();
    }

    function sync(current = currentThread()) {
        clearTimeout(scheduled);
        scheduled = null;
        if (thread === null || disposed) return;
        if (desktop && !desktop.accepts()) return clear();
        if (current !== thread && !artOnly) return clear();
        thread = current;
        const row = composerRow();
        if (!row) {
            details?.close();
            cast?.pause();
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
        const data = pending?.data;
        if (pending !== null) {
            const {liveMask, variant} = pending;
            if (cast && (liveMask !== cast.liveMask || variant !== cast.variant)) {
                cast.dispose();
                cast = null;
            }
            if (liveMask) cast ??= liveCompanions(shadow, variant, liveMask);
            render(shadow, data, variant, pending.fields, pending.styles, cast, kind);
            if (!artOnly) {
                details ??= pulseDetails(shadow);
                details.update(pending.data, pending.version, pending.trigger);
            }
            rendered = pending.signature;
            pending = null;
        }
        const timer = !desktop && (artOnly || cast) ? pulseTimerBottom(host) : -Infinity;
        cast?.update(current, desktop ? desktop.activity() :
            pulseThinking(host, current) ? "think" : Number.isFinite(timer) ? "work" : "idle", data);
        if (artOnly || Number.isFinite(timer)) {
            // Measure the unshifted wrapper so nested margins and row gaps never accumulate.
            const art = shadow.querySelector(".companions");
            const box = art.parentElement.getBoundingClientRect();
            const gap = artOnly ? pulseEdge(host, desktop) - box.bottom : 0;
            const headroom = cast ? art.getBoundingClientRect().height / 4 : 0;
            const overlap = timer - host.getBoundingClientRect().top - gap + headroom;
            if (artOnly) art.style.translate = `0 ${gap}px`;
            host.style.paddingTop = `${Math.min(box.height, Math.max(0, overlap))}px`;
        } else host.style.paddingTop = "";
    }

    const hasMarker = node => {
        const selector = cast ? threadMarker + "," + activityMarker : threadMarker;
        return node.matches?.(selector) || node.querySelector?.(selector);
    };
    const observer = new MutationObserver(records => {
        if (scheduled !== null) return;
        if (records.some(record => {
            const node = record.target;
            if (desktop) return node !== host && (record.type !== "characterData" || !!cast);
            if (record.type === "characterData") return cast && node.parentElement?.closest("[data-response-starting]");
            if (node === host) return false;
            if (cast && (node.closest(activityMarker) || record.attributeName === "data-response-starting" ||
                record.attributeName === "data-shimmer-visibility-root")) return true;
            if ((artOnly || cast) && host.parentElement?.contains(node) &&
                ((artOnly && node.matches(composerSurface)) || node.closest("[data-above-composer-portal]"))) return true;
            if (record.type === "attributes") {
                return record.attributeName === "data-response-update-thread" || node.contains(host) ||
                    (!host.isConnected && ["hidden", "inert", "aria-hidden"].includes(record.attributeName)) ||
                    (node.parentElement === host.parentElement && (node === pulseInputRow(host) || node.matches(aboveRail))) || hasMarker(node);
            }
            return !host.isConnected || node === host.parentElement || node.nodeName === "TITLE" ||
                [...record.addedNodes, ...record.removedNodes].some(hasMarker);
        })) scheduled = setTimeout(sync, 80);
    });

    function observe() {
        if (document.hidden || thread === null) return;
        observer.observe(document.documentElement, {
            childList: true, subtree: true, characterData: true,
            attributeFilter: ["hidden", "inert", "aria-hidden", "class", "style", ...(desktop ? desktop.attributes ?? [] :
                ["data-response-update-thread", "data-response-starting", "data-shimmer-visibility-root"])]
        });
    }

    function visibilityChanged() {
        if (document.hidden) {
            cast?.pause();
            return stopObserving();
        }
        if (thread === null) return;
        observe();
        sync();
        syncFocus();
    }
    document.addEventListener("visibilitychange", visibilityChanged);

    return {
        get animated() { return !!cast; },
        update(data, current = currentThread(), version = null, theme = "system", trigger = "hover", variant = "classic", fields, styles, companionScale = 100, language = "zh-Hans", live2D = false, liveDisabledMask = 0) {
            if (disposed) return;
            const hideBar = fields?.length === 0;
            if (data == null || (!current && !hideBar)) return clear();
            if (host.dataset.theme !== theme) host.dataset.theme = theme;
            if (host.lang !== language) host.lang = language;
            const scale = Number.isFinite(companionScale) ? Math.max(75, Math.min(125, companionScale)) : 100;
            if (host.style.getPropertyValue("--paw-companion-scale") !== String(scale / 100)) {
                host.style.setProperty("--paw-companion-scale", scale / 100);
            }
            if (thread !== current || artOnly !== hideBar) {
                details?.reset();
                rendered = null;
                thread = current;
                artOnly = hideBar;
                host.style.paddingBottom = artOnly ? "0" : "calc(var(--spacing,4px) * 1.5)";
                host.style.paddingTop = "";
                shadow.querySelector(".companions")?.style.removeProperty("translate");
                observe();
            }
            const liveMask = live2D ? liveActorMask(variant, liveDisabledMask) : 0;
            // Swift's encoder can return identical metrics in a different key order.
            const signature = JSON.stringify([Object.entries(data).sort(),
                version?.current, version?.latest, version?.busy, theme, trigger, variant, fields, styles, language, liveMask]);
            // Download ticks only affect the update popover, not the meter or its history.
            if (signature === rendered && version?.busy && !hideBar) details?.progress(version);
            pending = signature === rendered ? null : {data, version, trigger, variant, fields, styles, liveMask, signature};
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

function installPulse(kind = "codex") {
    const desktop = kind === "deepseek" ? deepSeekHarness() : kind === "antigravity" ? antigravity() : null;
    if (window !== window.top || (desktop ? !desktop.accepts() : kind !== "codex" || !location.href.startsWith("app://-/"))) return false;
    globalThis.pawPeek?.dispose();
    const view = attachPulse(renderPulse, desktop, kind);
    let expiry;
    globalThis.pawPeek = {
        refresh(expected, data, version, theme, trigger, variant, fields, styles = {}, companionScale, language, live2D, liveDisabledMask = 0) {
            if (desktop && !desktop.accepts()) {
                view.update(null);
                return {key: "", mounted: false};
            }
            const current = desktop ? desktop.thread() : pulseThread();
            if (desktop) {
                // Other clients expose different subsets. Never carry a previous session's metrics into a new composer.
                const native = current && fields?.length ? desktop.usage() : null;
                data = {...(current && expected === current ? data : null)};
                // Both desktop adapters report model TTFT in the shared latency field and history.
                data.firstReplyMs = data.firstTokenMs;
                if (kind === "deepseek") {
                    // Keep the checkpoint's precision while it agrees with the live, rounded dock.
                    const speed = data.tps < 10 ? Math.round(data.tps * 10) / 10 : Math.round(data.tps);
                    if (native?.tps != null && native.tps !== speed) data.tps = native.tps;
                    // DSH reserves 100% for a full hit and adds decimals for near misses.
                    const tolerance = native?.cache > .99 ? .0005 : .005;
                    if (native?.cache != null && (data.cache == null || Math.abs(native.cache - data.cache) > tolerance + Number.EPSILON ||
                        (native.cache === 1) !== (data.cache === 1))) data.cache = native.cache;
                }
                if (kind === "antigravity" && native?.turns != null && data.turns != null && data.turns !== native.turns) {
                    delete data.output;
                    delete data.context;
                    delete data.contextTokens;
                    delete data.window;
                }
                // A live context ring can get ahead of the on-disk checkpoint during streaming.
                if (native?.context != null) {
                    const changed = (kind !== "antigravity" || data.context != null) &&
                        Math.round(100 * native.context) !== Math.round(100 * data.context);
                    if (changed) {
                        delete data.contextTokens;
                        delete data.window;
                    }
                    if (changed || kind === "antigravity") data.context = native.context;
                }
                if (native?.turns != null) data.turns = native.turns;
                // Hub may omit both indicators, including on a new conversation. Only settings hide its bar.
                fields ??= [];
                if (!desktop.keepEmpty) fields = fields.filter(key => Number.isFinite(data[key]) && data[key] >= 0);
            }
            const artOnly = fields?.length === 0;
            // Keep a confirmed local thread's row in place while its log is unavailable.
            const local = !artOnly && data == null && document.querySelector('[data-codex-composer-root] [data-composer-body]');
            const visible = artOnly ? {} : current && (current === expected || desktop?.keepEmpty) && (data ?? (local ? {} : null));
            const upgrade = view.update(visible || null, current, version, theme, trigger, variant, fields, styles, companionScale, language, live2D, liveDisabledMask);
            clearTimeout(expiry);
            if (visible) expiry = setTimeout(() => view.update(null), 15000);
            const host = document.querySelector("[data-paw-peek]");
            const bar = host?.shadowRoot?.querySelector(".pulse")?.getBoundingClientRect();
            const companions = host?.shadowRoot?.querySelector(".companions");
            const art = companions?.getBoundingClientRect();
            const edge = pulseEdge(host, desktop);
            const surface = artOnly ? edge : bar?.top;
            const mounted = !!(art?.height && art.width && (desktop || !host.closest(composerSurface)) &&
                [...companions.querySelectorAll("img:not([hidden])")].every(image => image.naturalWidth) &&
                art.bottom >= surface && art.bottom <= surface + 6 &&
                (artOnly ? !bar?.height : bar?.height && bar.width && bar.bottom < edge) &&
                (desktop || pulseTimerBottom(host) <= art.top - (view.animated ? art.height / 4 : 0) + 0.1));
            return {key: current, mounted, upgrade};
        },
        dispose() {
            clearTimeout(expiry);
            view.dispose();
        }
    };
    return true;
}
