(() => {
  "use strict";

  const preview = window.__APP_SHELF_PREVIEW__ != null;
  const main = document.querySelector("main");
  const nav = document.querySelector("nav");
  const developer = document.getElementById("developer");
  const contact = document.getElementById("feedback");
  const notice = document.getElementById("notice");
  const symbols = document.getElementById("templates").content;
  const reduced = matchMedia("(prefers-reduced-motion: reduce)");
  const labels = { game: "游戏", app: "应用" };
  const validCode = value => typeof value === "string" && /^[a-z0-9-]{1,64}$/.test(value);
  const channelOK = value => value === "ios-main" || value === "android-main";
  const plain = value => typeof value === "string" && !!value.trim();
  const expanded = new Set();
  let sourceKey = "";
  let snapshot;
  let pending;
  let toastTimer;
  let scrollToRestore = 0;

  function element(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text) node.textContent = text;
    return node;
  }

  function symbol(name) {
    return symbols.querySelector("." + name).cloneNode(true);
  }

  function toast(message) {
    clearTimeout(toastTimer);
    notice.textContent = message;
    toastTimer = setTimeout(() => { notice.textContent = ""; }, 3200);
  }

  function selection() {
    if (location.search) return null;
    const params = new URLSearchParams(location.hash.slice(1));
    const source = params.get("s");
    const channel = params.get("c");
    if ([...params].length !== 3 || !validCode(source) || !channelOK(channel) ||
        !["menu", "home", "profile"].includes(params.get("p"))) return null;
    return { source, channel };
  }

  // This is a deny list, so missing or malformed fields must not mean "no blocks".
  function pointerID(pointer) {
    if (!pointer || pointer.schema !== 1 || !validCode(pointer.version)) throw Error("schema");
    for (const entries of [pointer.blockedItems, pointer.blockedSources]) {
      if (!Array.isArray(entries) || !entries.every(key =>
        typeof key === "string" && /^[a-z0-9-]{1,64}\/(ios|android)-main$/.test(key))) throw Error("schema");
    }
    return JSON.stringify(pointer);
  }

  // Public data never supplies an arbitrary destination URL. Keep these rules
  // paired with the publisher's normalized app IDs and allowed campaign fields.
  function storeLink(channel, destination) {
    if (!destination) return null;
    const { store, id, market, campaign } = destination;
    if (typeof id !== "string" || typeof market !== "string" || !/^[a-z]{2}$/.test(market)) return null;
    if (channel === "ios-main" && store === "appstore" && /^[1-9][0-9]{5,11}$/.test(id)) {
      const url = new URL("https://apps.apple.com/" + market + "/app/id" + id);
      if (campaign != null) {
        if (Object.keys(campaign).length !== 3 || typeof campaign.pt !== "string" ||
            typeof campaign.ct !== "string" || !/^[0-9]{1,20}$/.test(campaign.pt) ||
            !/^[a-zA-Z0-9_-]{1,40}$/.test(campaign.ct) || campaign.mt !== "8") return null;
        for (const key of ["pt", "ct", "mt"]) url.searchParams.set(key, campaign[key]);
      }
      return url.href;
    }
    if (channel === "android-main" && store === "googleplay" && campaign == null && id.length <= 255 &&
        /^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$/.test(id)) {
      return "https://play.google.com/store/apps/details?id=" + id;
    }
    return null;
  }

  function visibleGroups(catalog, pointer, { source, channel }) {
    const key = source + "/" + channel;
    if (!catalog || catalog.schema !== 1 || catalog.version !== pointer.version ||
        !catalog.views || !catalog.items) throw Error("schema");
    if (pointer.blockedSources.includes(key) || !Object.hasOwn(catalog.views, key)) return null;
    const sections = catalog.views[key];
    if (!Array.isArray(sections) || sections.length > 2) throw Error("schema");
    const excluded = new Set(pointer.blockedItems);
    const ids = new Set([catalog.items[source]?.destinations?.[channel]?.id]);
    const categories = new Set();
    const groups = [];
    for (const section of sections) {
      const { category, items } = section;
      if (typeof category !== "string" || !Object.hasOwn(labels, category) ||
          categories.has(category) || !Array.isArray(items)) throw Error("schema");
      categories.add(category);
      const cards = [];
      for (const code of items) {
        if (code === source || !validCode(code) || excluded.has(code + "/" + channel)) continue;
        const item = catalog.items[code];
        const destination = item?.destinations?.[channel];
        const url = storeLink(channel, destination);
        if (!url || ids.has(destination.id) || !plain(item.name) || !plain(item.summary) ||
            typeof item.icon !== "string" || !/^icons\/[A-Za-z0-9_-]{1,128}\.png$/.test(item.icon)) continue;
        ids.add(destination.id);
        const path = preview ? item.icon : "releases/" + pointer.version + "/" + item.icon;
        cards.push({ code, url, path, name: item.name, summary: item.summary });
      }
      if (cards.length) groups.push({ category, cards });
    }
    return groups;
  }

  function showState(title, hint = "", canRetry = false) {
    snapshot = null;
    nav.hidden = true;
    nav.replaceChildren();
    const panel = element("div", "state");
    panel.setAttribute("role", "status");
    panel.append(element("strong", "", title));
    if (hint) panel.append(element("p", "", hint));
    if (canRetry && !preview) {
      const retry = element("button", "retry", "重新加载");
      retry.onclick = () => refresh();
      panel.append(retry);
    }
    main.replaceChildren(panel);
    main.setAttribute("aria-busy", "false");
  }

  function identity(catalog) {
    developer.textContent = plain(catalog?.developer) ? catalog.developer : "";
    const email = catalog?.feedback;
    const valid = typeof email === "string" && email.length <= 254 &&
      /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(email);
    contact.hidden = !valid;
    contact.removeAttribute("href");
    if (valid) contact.href = "mailto:" + email.replaceAll("%", "%25");
  }

  function card({ name, summary, code, url, path }) {
    const row = element("li");
    row.dataset.code = code;
    const icon = element("div", "icon");
    icon.setAttribute("aria-hidden", "true");
    const image = element("img");
    image.alt = "";
    image.loading = "lazy";
    image.decoding = "async";
    image.onerror = () => icon.replaceChildren(symbol("app"));
    image.src = path;
    icon.append(image);
    const copy = element("div");
    copy.append(element("h3", "", name), element("p", "", summary));
    const visit = element("button", "visit");
    visit.append(element("span", "", "查看商店"));
    visit.setAttribute("aria-label", "查看商店，" + name);
    visit.onclick = () => {
      if (preview) return toast("预览模式下不会打开商店");
      if (!pending && snapshot && row.isConnected) refresh({ url, visit, code });
    };
    row.append(icon, copy, visit);
    return row;
  }

  function shelf({ category, cards }) {
    const section = element("section");
    section.id = category;
    section.tabIndex = -1;
    section.setAttribute("aria-labelledby", category + "-title");
    const heading = element("div", "heading");
    const title = element("h2", "", labels[category]);
    title.id = category + "-title";
    title.prepend(symbol(category));
    heading.append(title);
    const list = element("ul");
    list.id = category + "-list";
    list.setAttribute("role", "list");
    for (const item of cards) list.append(card(item));
    if (cards.length > 3) {
      const button = element("button", "expand");
      button.setAttribute("aria-controls", list.id);
      function sync() {
        const all = expanded.has(category);
        list.classList.toggle("all", all);
        button.setAttribute("aria-expanded", String(all));
        const action = all ? "收起" : "展开全部 " + cards.length + " 款";
        button.setAttribute("aria-label", action + labels[category]);
        button.replaceChildren(action, symbol("down"));
      }
      sync();
      button.onclick = () => {
        if (expanded.has(category)) expanded.delete(category);
        else expanded.add(category);
        sync();
      };
      heading.append(button);
    }
    section.append(heading, list);
    return section;
  }

  function render({ pointer, catalog, source, channel }) {
    const id = pointerID(pointer);
    if (!validCode(source) || !channelOK(channel)) throw Error("schema");
    const groups = visibleGroups(catalog, pointer, { source, channel });
    identity(catalog);
    const key = source + "/" + channel;
    const same = key === sourceKey;
    if (!same) {
      sourceKey = key;
      expanded.clear();
      scrollToRestore = 0;
    }
    if (!groups) return showState("当前作品页暂不可用", "请稍后再从原应用打开。", true);
    if (!groups.length) return showState("暂时没有适合当前设备的作品", "", true);

    // Animate position changes in the editor without reloading its web view.
    const old = new Map();
    if (preview && same && !reduced.matches) {
      for (const row of main.querySelectorAll("li")) {
        if (row.offsetHeight) old.set(row.dataset.code, row.getBoundingClientRect().top);
      }
    }
    nav.hidden = groups.length < 2;
    nav.replaceChildren();
    const content = document.createDocumentFragment();
    for (const group of groups) {
      const section = shelf(group);
      content.append(section);
      if (!nav.hidden) {
        const jump = element("button");
        const chip = element("span", "", labels[group.category]);
        chip.append(symbol("down"));
        jump.append(chip);
        jump.setAttribute("aria-controls", section.id);
        jump.onclick = () => {
          section.focus({ preventScroll: true });
          section.scrollIntoView({ behavior: reduced.matches ? "auto" : "smooth" });
        };
        nav.append(jump);
      }
    }
    const y = same && snapshot ? scrollY : scrollToRestore;
    main.replaceChildren(content);
    main.setAttribute("aria-busy", "false");
    window.scrollTo(0, y);
    for (const row of old.size ? main.querySelectorAll("li") : []) {
      if (!old.has(row.dataset.code) || !row.offsetHeight) continue;
      row.getAnimations().forEach(animation => animation.cancel());
      const delta = old.get(row.dataset.code) - row.getBoundingClientRect().top;
      if (Math.abs(delta) > 1) row.animate(
        [{ transform: "translateY(" + delta + "px)" }, { transform: "none" }],
        { duration: 270, easing: "cubic-bezier(.2,.75,.3,1)" });
    }
    if (!preview && snapshot?.key !== key) count(key);
    snapshot = { id, key };
  }

  function count(key, target = "") {
    // Best effort: never block a store visit on the metrics service.
    try {
      void fetch("events", {
        method: "POST", credentials: "omit", keepalive: true, redirect: "error",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ key, target })
      }).catch(() => {});
    } catch {}
  }

  if (preview) {
    contact.onclick = event => { event.preventDefault(); toast("预览模式下不会打开邮件"); };
    document.getElementById("return").textContent = "预览模式 · 不会跳转到商店";
    window.appShelfRefresh = input => {
      try { render(input); }
      catch { showState("暂时无法预览", "请检查来源、渠道和作品资料。"); }
    };
    window.appShelfRefresh(window.__APP_SHELF_PREVIEW__);
    return;
  }

  async function request(path, controller, mutable) {
    const timer = setTimeout(() => controller.abort(), 7000);
    try {
      const response = await fetch(path, {
        cache: mutable ? "no-store" : "default",
        credentials: "omit", mode: "same-origin", redirect: "error", signal: controller.signal
      });
      if (!response.ok) throw Error("unavailable");
      return await response.json();
    } finally {
      clearTimeout(timer);
    }
  }

  function cancel() {
    pending?.abort();
    pending = null;
    main.querySelector(".visit[aria-busy]")?.removeAttribute("aria-busy");
  }

  // One current request wins. A click can only use the exact revision it displayed,
  // including the independently mutable blocklists. A changed pointer needs a new tap.
  async function refresh(click) {
    cancel();
    const route = selection();
    if (!route) {
      identity(null);
      return showState("无法识别此入口", "请从原应用的「更多作品」重新进入。");
    }
    if (snapshot) scrollToRestore = scrollY;
    const key = route.source + "/" + route.channel;
    if (sourceKey && sourceKey !== key) {
      identity(null);
      showState("正在加载作品…");
    }
    const controller = pending = new AbortController();
    main.setAttribute("aria-busy", "true");
    click?.visit.setAttribute("aria-busy", "true");
    const retry = main.querySelector(".retry");
    if (retry) { retry.disabled = true; retry.textContent = "正在加载…"; }
    try {
      const pointer = await request("current.json", controller, true);
      if (pending !== controller) return;
      const id = pointerID(pointer);
      const changed = snapshot && snapshot.key === key && snapshot.id !== id;
      if (snapshot?.id === id && snapshot.key === key) {
        if (click && click.visit.isConnected && !document.hidden) {
          savePosition();
          count(key, click.code);
          location.assign(click.url);
        }
        return;
      }
      if (pointer.blockedSources.includes(key)) {
        return showState("当前作品页暂不可用", "请稍后再从原应用打开。", true);
      }
      const catalog = await request("releases/" + pointer.version + "/catalog.json", controller, false);
      if (pending !== controller) return;
      render({ pointer, catalog, ...route });
      if (changed && click && snapshot) toast("作品列表有更新，请重新选择");
    } catch (error) {
      if (pending !== controller) return;
      if (error.message === "schema") showState("作品页需要更新", "请重新加载页面或稍后再试。", true);
      else showState("暂时无法加载作品", "请检查网络连接后重试。", true);
    } finally {
      if (pending === controller) {
        pending = null;
        main.setAttribute("aria-busy", "false");
        click?.visit.removeAttribute("aria-busy");
      }
    }
  }

  function savePosition() {
    if (!snapshot) return;
    scrollToRestore = scrollY;
    // Scope to this single visit. No cookies, persistent ID or cross-app storage.
    try { history.replaceState({ key: sourceKey, y: scrollY, expanded: [...expanded] }, ""); }
    catch { /* Some embedded browsers disable the History API. */ }
  }

  const saved = history.state;
  const initial = selection();
  if (initial && saved?.key === initial.source + "/" + initial.channel && Array.isArray(saved.expanded)) {
    sourceKey = saved.key;
    scrollToRestore = Number.isFinite(saved.y) ? saved.y : 0;
    for (const category of saved.expanded) expanded.add(category);
  }
  addEventListener("hashchange", () => refresh());
  addEventListener("pagehide", () => { savePosition(); cancel(); });
  addEventListener("pageshow", event => { if (event.persisted && !pending) refresh(); });
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) { savePosition(); cancel(); }
    else refresh();
  });
  refresh();
})();
