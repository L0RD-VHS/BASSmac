(() => {
  'use strict';
  const cfg = window.BASSMAC_SITE || {};
  const valid = value => typeof value === 'string' && /^[A-Za-z0-9_.-]+$/.test(value) && value !== '.' && value !== '..';
  let owner = cfg.owner, repository = cfg.repository;
  const hostMatch = location.hostname.match(/^([a-z0-9-]+)\.github\.io$/i);
  if (hostMatch) {
    if (!valid(owner)) owner = hostMatch[1];
    if (!valid(repository)) repository = location.pathname.split('/').filter(Boolean)[0] || `${hostMatch[1]}.github.io`;
  }
  if (valid(owner) && valid(repository)) {
    const base = `https://github.com/${owner}/${repository}`;
    const suffixes = {repository: '', releases: '/releases', issues: '/issues'};
    for (const link of document.querySelectorAll('[data-repo-link]')) {
      const kind = link.dataset.repoLink;
      if (!(kind in suffixes)) continue;
      link.href = base + suffixes[kind];
      link.hidden = false;
      if (link.closest('.release-links') && kind === 'releases') link.textContent = 'GitHub releases ↗';
      if (link.closest('.build-panel')) link.textContent = 'View source on GitHub ↗';
    }
  }
  for (const button of document.querySelectorAll('[data-copy]')) {
    button.addEventListener('click', async () => {
      const text = button.dataset.copy;
      let ok = false;
      try {
        if (navigator.clipboard && window.isSecureContext) {
          await navigator.clipboard.writeText(text); ok = true;
        } else {
          const box = document.createElement('textarea'); box.value = text;
          box.style.position = 'fixed'; box.style.opacity = '0'; document.body.append(box);
          box.select(); ok = document.execCommand('copy'); box.remove();
        }
      } catch (_) { ok = false; }
      button.textContent = ok ? 'Copied' : 'Select text';
      button.setAttribute('aria-label', ok ? 'Copied to clipboard' : 'Select and copy the command manually');
      window.setTimeout(() => { button.textContent = 'Copy'; button.setAttribute('aria-label', 'Copy command'); }, 1800);
    });
  }
})();
