(() => {
  // Theme preview switcher on landing page
  const switcher = document.querySelector('[data-preview-switcher]');
  if (switcher) {
    const tabs = [...switcher.querySelectorAll('[role="tab"]')];
    const panels = [...switcher.querySelectorAll('[role="tabpanel"]')];
    const activate = (id) => {
      tabs.forEach((t) => t.setAttribute('aria-selected', String(t.dataset.target === id)));
      panels.forEach((p) => { p.hidden = p.dataset.panel !== id; });
    };
    tabs.forEach((t) => t.addEventListener('click', () => activate(t.dataset.target)));
    if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
      activate('dark');
    }
  }

  // Copy-to-clipboard buttons (Homebrew install & SHA-256)
  document.querySelectorAll('[data-copy-text]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const text = btn.getAttribute('data-copy-text') || '';
      const copiedLabel = btn.getAttribute('data-copied') || 'Copied';
      const orig = btn.textContent;
      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = copiedLabel;
        const evt = btn.getAttribute('data-ml-track');
        if (window.umami && typeof window.umami.track === 'function' && evt) {
          const payload = {};
          if (activeSource) payload.utm_source = activeSource;
          if (activeCampaign) payload.utm_campaign = activeCampaign;
          window.umami.track(evt, payload);
        }
        setTimeout(() => { btn.textContent = orig; }, 1800);
      } catch {}
    });
  });

  // Share button (Web Share API with clipboard fallback)
  document.querySelectorAll('[data-share]').forEach((btn) => {
    btn.hidden = false;
    const status = document.querySelector('[data-share-status]');
    const copiedLabel = btn.getAttribute('data-copied') || 'Copied';
    const sharedMsg = btn.getAttribute('data-shared-msg') || 'Shared.';
    const copiedMsg = btn.getAttribute('data-copied-msg') || 'Link copied to clipboard.';
    btn.addEventListener('click', async () => {
      const data = {
        title: document.title || 'MarkLook: Native Markdown Quick Look for macOS',
        text: 'Fast, offline macOS Quick Look previews and Finder thumbnails for Markdown, Obsidian notes, and LaTeX math.',
        url: window.location.href.split('#')[0],
      };
      try {
        if (navigator.share) {
          await navigator.share(data);
          if (status) status.textContent = sharedMsg;
          return;
        }
        await navigator.clipboard.writeText(data.url);
        const orig = btn.textContent;
        btn.textContent = copiedLabel;
        if (status) status.textContent = copiedMsg;
        setTimeout(() => { btn.textContent = orig; }, 1800);
      } catch (err) {
        if (err && err.name !== 'AbortError' && status) {
          status.textContent = data.url;
        }
      }
    });
  });

  // Preserve UTM campaign attribution for Umami click events (using data-ml-track so Umami auto-tracking does not double-fire)
  const clean = (s) => (s || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 32);
  const params = new URLSearchParams(window.location.search);
  const utm = {
    source: clean(params.get('utm_source')),
    medium: clean(params.get('utm_medium')),
    campaign: clean(params.get('utm_campaign')),
  };
  try {
    if (utm.source) sessionStorage.setItem('ml_utm_source', utm.source);
    if (utm.medium) sessionStorage.setItem('ml_utm_medium', utm.medium);
    if (utm.campaign) sessionStorage.setItem('ml_utm_campaign', utm.campaign);
  } catch {}
  const activeSource = utm.source || (() => { try { return sessionStorage.getItem('ml_utm_source') || ''; } catch { return ''; } })();
  const activeCampaign = utm.campaign || (() => { try { return sessionStorage.getItem('ml_utm_campaign') || ''; } catch { return ''; } })();

  document.querySelectorAll('[data-ml-track]').forEach((el) => {
    if (el.hasAttribute('data-copy-text')) return;
    el.addEventListener('click', () => {
      if (window.umami && typeof window.umami.track === 'function') {
        const evt = el.getAttribute('data-ml-track');
        const payload = {};
        if (activeSource) payload.utm_source = activeSource;
        if (activeCampaign) payload.utm_campaign = activeCampaign;
        window.umami.track(evt, payload);
      }
    });
  });
})();
