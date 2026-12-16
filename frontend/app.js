(function () {
  "use strict";

  var API = (window.API_BASE || "").replace(/\/+$/, "");
  var $ = function (id) { return document.getElementById(id); };

  var form = $("shorten-form");
  var urlInput = $("url");
  var submitBtn = $("submit-btn");
  var submitLabel = submitBtn.querySelector("span") || submitBtn;
  var result = $("result");
  var shortLink = $("short-link");
  var originalLink = $("original-link");
  var copyBtn = $("copy-btn");
  var message = $("message");
  var stats = $("stats");
  var statLinks = $("stat-links");
  var statClicks = $("stat-clicks");
  var linksBody = $("links-body");
  var apiStatus = $("api-status");

  var lastShortUrl = "";
  var sessionLinks = new Map();
  var reloadKey = "shortener.reload:" + API;
  var requestNumber = 0;

  // URLs stay in memory. Only carry them across a direct reload of this tab,
  // never a new navigation, duplicated tab or history/session restoration.
  try {
    var saved = sessionStorage.getItem(reloadKey);
    sessionStorage.removeItem(reloadKey);
    var navigation = performance.getEntriesByType("navigation")[0];
    if (saved && navigation && navigation.type === "reload") {
      var state = JSON.parse(saved);
      if (Date.now() < state.expires) {
        state.items.forEach(function (item) {
          if (/^[a-f0-9]{32}$/.test(item.stats_id) && /^[a-zA-Z0-9]{5}$/.test(item.code) &&
              item.short_url === (API || location.origin) + "/" + item.code) {
            sessionLinks.set(item.stats_id, item);
          }
        });
      }
    }
  } catch (_) { /* Storage unavailable: keep this page in memory only. */ }

  window.addEventListener("pagehide", function (event) {
    if (event.persisted || !sessionLinks.size) return;
    try {
      sessionStorage.setItem(reloadKey, JSON.stringify({
        expires: Date.now() + 30000, items: Array.from(sessionLinks.values())
      }));
    } catch (_) { /* Fail closed if session storage is blocked or full. */ }
  });

  function escapeHtml(value) {
    return String(value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function showMessage(text, ok) {
    message.textContent = text;
    message.classList.toggle("ok", !!ok);
    message.hidden = false;
  }

  function hideMessage() {
    message.hidden = true;
  }

  async function request(path, options) {
    var res = await fetch(API + path, options);
    var data;
    try {
      data = await res.json();
    } catch (e) {
      data = null;
    }
    if (!res.ok) {
      var msg = (data && data.error) || ("Request failed (" + res.status + ")");
      throw new Error(msg);
    }
    return data;
  }

  async function copyText(value) {
    try {
      await navigator.clipboard.writeText(value);
      return true;
    } catch (e) {
      var temp = document.createElement("textarea");
      temp.value = value;
      document.body.appendChild(temp);
      temp.select();
      var ok = document.execCommand("copy");
      document.body.removeChild(temp);
      return ok;
    }
  }

  async function shorten(event) {
    event.preventDefault();
    hideMessage();
    result.hidden = true;

    var value = urlInput.value.trim();
    if (!value) {
      showMessage("Please paste a URL first.");
      return;
    }

    submitBtn.disabled = true;
    submitLabel.textContent = "Shortening…";

    try {
      var data = await request("/shorten", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ url: value })
      });

      if (data.already_short) {
        result.hidden = true;
        showMessage(data.message || "This is already one of our short links.", true);
        urlInput.value = "";
        loadLinks();
        return;
      }

      lastShortUrl = data.short_url;
      if (data.stats_id) {
        sessionLinks.set(data.stats_id, Object.assign({ clicks: 0 }, data));
      }
      shortLink.href = data.short_url;
      shortLink.textContent = data.short_url;
      originalLink.textContent = "→ " + data.original_url;

      hideMessage();
      result.hidden = false;
      urlInput.value = "";
      loadLinks();
    } catch (err) {
      showMessage(err.message || "Something went wrong.");
    } finally {
      submitBtn.disabled = false;
      submitLabel.textContent = "Shorten";
    }
  }

  async function copyLink() {
    if (!lastShortUrl) return;
    var copied = await copyText(lastShortUrl);
    copyBtn.textContent = copied ? "Copied!" : "Copy failed";
    setTimeout(function () { copyBtn.textContent = "Copy"; }, 1500);
  }

  function formatDate(iso) {
    if (!iso) return "—";
    var d = new Date(iso);
    if (isNaN(d.getTime())) return iso;
    return d.toLocaleDateString(undefined, {
      day: "2-digit", month: "short", year: "numeric"
    });
  }

  function renderLinks(rows) {
    // Explicit allowlist: even a stale API response cannot reveal someone else's URLs.
    var items = rows.map(function (row) {
      var own = sessionLinks.get(row.stats_id);
      if (own) {
        own.clicks = row.clicks;
        return own;
      }
      return { created_at: row.created_at, clicks: row.clicks };
    });
    // The recent index is eventually consistent and limited to 20 rows.
    sessionLinks.forEach(function (own) {
      if (!items.includes(own)) items.push(own);
    });
    items.sort(function (a, b) { return Date.parse(b.created_at) - Date.parse(a.created_at); });
    statLinks.textContent = items.length;
    statClicks.textContent = items.reduce(function (sum, item) { return sum + item.clicks; }, 0);
    stats.hidden = false;

    if (!items.length) {
      linksBody.innerHTML =
        '<tr><td colspan="5" class="empty">No links yet. Shorten your first URL above.</td></tr>';
      return;
    }

    linksBody.innerHTML = items.map(function (item) {
      var metrics = '<td class="num"><span class="badge-clicks" title="Clicks">' +
        escapeHtml(item.clicks) + '</span></td><td class="date">' +
        escapeHtml(formatDate(item.created_at)) + '</td>';
      if (!item.short_url) {
        return '<tr><td class="masked" aria-label="Hidden short link">••••••••</td>' +
          '<td class="masked dest" aria-label="Hidden destination">••••••••••••</td>' +
          metrics + '<td class="row-actions"></td></tr>';
      }
      return (
        "<tr>" +
          '<td><a class="code-link" href="' + escapeHtml(item.short_url) +
            '" target="_blank" rel="noopener">' + escapeHtml(item.short_url.replace(/^https?:\/\//, "")) + "</a></td>" +
          '<td class="dest" title="' + escapeHtml(item.original_url) + '">' +
            escapeHtml(item.original_url.replace(/^https?:\/\//, "")) + "</td>" +
          metrics +
          '<td class="row-actions"><button type="button" title="Copy link" aria-label="Copy ' +
            escapeHtml(item.code) + '" data-copy="' + escapeHtml(item.short_url) +
            '"><svg viewBox="0 0 24 24" aria-hidden="true"><use href="#copy"/></svg></button>' +
          '<a title="Open link" aria-label="Open ' + escapeHtml(item.code) + '" href="' +
            escapeHtml(item.short_url) + '" target="_blank" rel="noopener"><svg viewBox="0 0 24 24" aria-hidden="true"><use href="#open"/></svg></a></td>' +
        "</tr>"
      );
    }).join("");
  }

  async function loadLinks() {
    var current = ++requestNumber;
    try {
      var data = await request("/api/links", { method: "GET", cache: "no-store" });
      if (current !== requestNumber) return;
      renderLinks(data.items);
      apiStatus.className = "status ok";
      apiStatus.textContent = "API connected" + (API ? " · " + API : " · local mode");
    } catch (err) {
      if (current !== requestNumber) return;
      apiStatus.className = "status err";
      apiStatus.textContent = "API unreachable — is the server running?";
      if (sessionLinks.size) return renderLinks([]);
      stats.hidden = true;
      linksBody.innerHTML =
        '<tr><td colspan="5" class="empty">Could not load links.</td></tr>';
    }
  }

  linksBody.addEventListener("click", async function (event) {
    var btn = event.target.closest("[data-copy]");
    if (!btn) return;
    var ok = await copyText(btn.getAttribute("data-copy") || "");
    btn.dataset.feedback = ok ? "Copied" : "Failed";
    setTimeout(function () { delete btn.dataset.feedback; }, 1500);
  });

  form.addEventListener("submit", shorten);
  copyBtn.addEventListener("click", copyLink);
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) loadLinks();
  });

  loadLinks();
})();
