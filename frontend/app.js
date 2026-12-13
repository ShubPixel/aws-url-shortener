(function () {
  "use strict";

  var API = (window.API_BASE || "").replace(/\/+$/, "");
  var $ = function (id) { return document.getElementById(id); };

  var form = $("shorten-form");
  var urlInput = $("url");
  var submitBtn = $("submit-btn");
  var result = $("result");
  var shortLink = $("short-link");
  var originalLink = $("original-link");
  var copyBtn = $("copy-btn");
  var message = $("message");
  var stats = $("stats");
  var statLinks = $("stat-links");
  var statClicks = $("stat-clicks");
  var linksBody = $("links-body");
  var refreshBtn = $("refresh-btn");
  var apiStatus = $("api-status");

  var lastShortUrl = "";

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
    submitBtn.textContent = "Shortening…";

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
      submitBtn.textContent = "Shorten";
    }
  }

  async function copyLink() {
    if (!lastShortUrl) return;
    await copyText(lastShortUrl);
    copyBtn.textContent = "Copied!";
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

  function renderLinks(data) {
    var items = (data && data.items) || [];
    statLinks.textContent = (data && data.count) || 0;
    statClicks.textContent = (data && data.total_clicks) || 0;
    stats.hidden = false;

    if (!items.length) {
      linksBody.innerHTML =
        '<tr><td colspan="5" class="empty">No links yet. Shorten your first URL above.</td></tr>';
      return;
    }

    linksBody.innerHTML = items.map(function (item) {
      return (
        "<tr>" +
          '<td><a class="code-link" href="' + escapeHtml(item.short_url) +
            '" target="_blank" rel="noopener">' + escapeHtml(item.code) + "</a></td>" +
          '<td class="dest" title="' + escapeHtml(item.original_url) + '">' +
            escapeHtml(item.original_url) + "</td>" +
          '<td class="num"><span class="badge-clicks">' + escapeHtml(item.clicks) + "</span></td>" +
          "<td>" + escapeHtml(formatDate(item.created_at)) + "</td>" +
          '<td class="row-actions"><button type="button" class="ghost small" data-copy="' +
            escapeHtml(item.short_url) + '">Copy</button></td>' +
        "</tr>"
      );
    }).join("");
  }

  async function loadLinks() {
    try {
      var data = await request("/api/links", { method: "GET" });
      renderLinks(data);
      apiStatus.className = "status ok";
      apiStatus.textContent = "API connected" + (API ? " · " + API : " · local mode");
    } catch (err) {
      apiStatus.className = "status err";
      apiStatus.textContent = "API unreachable — is the server running?";
      linksBody.innerHTML =
        '<tr><td colspan="5" class="empty">Could not load links.</td></tr>';
    }
  }

  linksBody.addEventListener("click", async function (event) {
    var btn = event.target.closest("[data-copy]");
    if (!btn) return;
    var ok = await copyText(btn.getAttribute("data-copy") || "");
    if (ok) {
      var original = btn.textContent;
      btn.textContent = "Copied";
      setTimeout(function () { btn.textContent = original; }, 1200);
    }
  });

  form.addEventListener("submit", shorten);
  copyBtn.addEventListener("click", copyLink);
  refreshBtn.addEventListener("click", loadLinks);

  loadLinks();
})();