(() => {
  const root = document.documentElement;
  const system = matchMedia('(prefers-color-scheme: dark)');
  let choice = 'system';
  try { choice = localStorage.getItem('kinisi-theme') || choice; } catch {}
  function apply() {
    const dark = choice === 'system' ? system.matches : choice === 'dark';
    root.dataset.theme = dark ? 'dark' : 'light';
    document.querySelector('[name=theme-color]').content = dark ? '#151518' : '#faf9f6';
    const button = document.getElementById('theme');
    if (button) {
      button.title = 'Switch to ' + (dark ? 'light' : 'dark') + ' mode';
      button.setAttribute('aria-label', button.title);
    }
  }
  apply();
  system.addEventListener('change', apply);
  document.addEventListener('DOMContentLoaded', () => {
    apply();
    document.getElementById('theme').onclick = event => {
      choice = root.dataset.theme === 'dark' ? 'light' : 'dark';
      try { localStorage.setItem('kinisi-theme', choice); } catch {}
      if (!document.startViewTransition || matchMedia('(prefers-reduced-motion: reduce)').matches) {
        apply();
        return;
      }
      const rect = event.currentTarget.getBoundingClientRect();
      root.style.setProperty('--origin', (rect.x + rect.width / 2)+'px '+(rect.y + rect.height / 2)+'px');
      document.startViewTransition(apply);
    };
  });
})();
