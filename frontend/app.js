/* CloudShelf front end: MSAL (Entra ID) + calls to the Azure Functions API + GA4 events. */
(function () {
  const cfg = window.CLOUDSHELF_CONFIG || {};
  const msalBrowser = window.msal; // global name exported by the msal-browser UMD bundle
  const $ = (id) => document.getElementById(id);
  const API_SCOPE = `api://${cfg.clientId}/access_as_user`;

  // ---------- Google Analytics 4 ----------
  window.dataLayer = window.dataLayer || [];
  function gtag() { window.dataLayer.push(arguments); }
  if (cfg.gaMeasurementId) {
    const s = document.createElement("script");
    s.async = true;
    s.src = `https://www.googletagmanager.com/gtag/js?id=${cfg.gaMeasurementId}`;
    document.head.appendChild(s);
    gtag("js", new Date());
    gtag("config", cfg.gaMeasurementId);
  }
  const track = (name, params) => { if (cfg.gaMeasurementId) gtag("event", name, params || {}); };

  // ---------- MSAL ----------
  const msal = new msalBrowser.PublicClientApplication({
    auth: {
      clientId: cfg.clientId,
      authority: `https://login.microsoftonline.com/${cfg.tenantId}`,
      redirectUri: window.location.origin + "/",
    },
    cache: { cacheLocation: "sessionStorage" },
  });
  let account = null;

  async function getToken() {
    const req = { scopes: [API_SCOPE], account };
    try {
      return (await msal.acquireTokenSilent(req)).accessToken;
    } catch (e) {
      if (e instanceof msalBrowser.InteractionRequiredAuthError) {
        await msal.acquireTokenRedirect(req);
      }
      throw e;
    }
  }

  async function api(path, options = {}) {
    const token = await getToken();
    const res = await fetch(`${cfg.apiBaseUrl}/api${path}`, {
      ...options,
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}`, ...(options.headers || {}) },
    });
    const body = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(body.error || `HTTP ${res.status}`);
    return body;
  }

  // ---------- UI ----------
  function setSignedIn(acc) {
    account = acc;
    const on = !!acc;
    $("btn-login").classList.toggle("hidden", on);
    $("btn-logout").classList.toggle("hidden", !on);
    $("welcome").classList.toggle("hidden", on);
    $("app").classList.toggle("hidden", !on);
    $("user-name").textContent = on ? acc.name || acc.username : "";
    if (on) loadItems();
  }

  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const fmtSize = (n) => (n ? (n > 1048576 ? (n / 1048576).toFixed(1) + " MB" : Math.ceil(n / 1024) + " KB") : "");

  let pollTimer = null;
  async function loadItems() {
    try {
      const { items } = await api("/items");
      const box = $("items");
      box.innerHTML = items.length ? "" : '<p class="muted">Your shelf is empty. Upload something!</p>';
      for (const it of items) {
        const isImg = it.contentType.startsWith("image/") && it.viewUrl;
        const el = document.createElement("article");
        el.className = "card item";
        el.innerHTML = `
          ${isImg ? `<img src="${esc(it.viewUrl)}" alt="${esc(it.title)}">` : `<div class="file-icon">📄</div>`}
          <h3>${esc(it.title)}</h3>
          <p class="muted">${esc(it.description)}</p>
          <p class="meta"><span class="badge ${esc(it.status)}">${esc(it.status)}</span>
            ${esc(it.fileName)} ${fmtSize(it.sizeBytes)}</p>
          ${it.sha256 ? `<p class="meta mono" title="SHA-256 computed by AWS Lambda">sha256 ${esc(it.sha256.slice(0, 16))}…</p>` : ""}
          <div class="actions">
            ${it.viewUrl ? `<a class="button secondary" data-open="${esc(it.itemId)}" href="${esc(it.viewUrl)}" target="_blank" rel="noopener">Open</a>` : ""}
            <button class="danger" data-del="${esc(it.itemId)}">Delete</button>
          </div>`;
        box.appendChild(el);
      }
      clearTimeout(pollTimer);
      if (items.some((i) => i.status === "pending")) pollTimer = setTimeout(loadItems, 3000);
    } catch (e) {
      $("items").innerHTML = `<p class="error">Could not load items: ${esc(e.message)}</p>`;
    }
  }

  $("items").addEventListener("click", async (ev) => {
    const del = ev.target.closest("[data-del]");
    const open = ev.target.closest("[data-open]");
    if (open) track("open_file", { item_id: open.dataset.open });
    if (del && confirm("Delete this item?")) {
      await api(`/items/${del.dataset.del}`, { method: "DELETE" });
      track("delete_file");
      loadItems();
    }
  });

  $("upload-form").addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const file = $("f-file").files[0];
    if (!file) return;
    if (file.size > 10 * 1024 * 1024) { $("form-msg").textContent = "File is larger than 10 MB."; return; }
    $("btn-upload").disabled = true;
    $("form-msg").textContent = "Creating item…";
    try {
      const { item, upload } = await api("/items", {
        method: "POST",
        body: JSON.stringify({
          title: $("f-title").value,
          description: $("f-desc").value,
          fileName: file.name,
          contentType: file.type || "application/octet-stream",
        }),
      });
      $("form-msg").textContent = "Uploading to private S3 bucket…";
      const form = new FormData();
      Object.entries(upload.fields).forEach(([k, v]) => form.append(k, v));
      form.append("file", file);
      const res = await fetch(upload.url, { method: "POST", body: form });
      if (!res.ok) throw new Error(`S3 upload failed (${res.status})`);
      // GA4 custom event
      track("upload_file", { file_type: item.contentType, file_size_kb: Math.ceil(file.size / 1024) });
      $("form-msg").textContent = "Uploaded! The AWS Lambda function is processing it…";
      ev.target.reset();
      loadItems();
    } catch (e) {
      $("form-msg").textContent = `Error: ${e.message}`;
    } finally {
      $("btn-upload").disabled = false;
    }
  });

  $("btn-refresh").addEventListener("click", loadItems);
  $("btn-login").addEventListener("click", () => msal.loginRedirect({ scopes: [API_SCOPE] }));
  $("btn-logout").addEventListener("click", () => {
    track("logout");
    msal.logoutRedirect({ account });
  });

  (async function init() {
    if (!cfg.clientId || !cfg.tenantId) {
      $("welcome").insertAdjacentHTML("beforeend", '<p class="error">Entra ID is not configured yet (config.js).</p>');
      $("btn-login").disabled = true;
      return;
    }
    await msal.initialize();
    const result = await msal.handleRedirectPromise();
    if (result && result.account) {
      msal.setActiveAccount(result.account);
      track("login", { method: "entra_id" });
    }
    setSignedIn(msal.getActiveAccount() || msal.getAllAccounts()[0] || null);
  })();
})();
