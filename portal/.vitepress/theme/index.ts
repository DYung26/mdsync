import DefaultTheme from 'vitepress/theme';
import { nextTick, watch } from 'vue';

let mermaidPromise: Promise<any> | null = null;

function loadMermaid() {
  if (!mermaidPromise) {
    // Lazy-load Mermaid in the browser only when a page has Mermaid blocks,
    // avoiding heavy server-side bundling on low-RAM VPS hosts.
    const url = 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
    mermaidPromise = import(/* @vite-ignore */ url).then((m) => {
      const mermaid = m.default || m;
      mermaid.initialize({ startOnLoad: false, theme: 'default' });
      return mermaid;
    });
  }
  return mermaidPromise;
}

async function renderMermaidBlocks() {
  if (typeof document === 'undefined') return;
  const blocks = document.querySelectorAll<HTMLElement>(
    'div.language-mermaid pre code:not([data-mermaid-rendered])'
  );
  if (!blocks.length) return;

  const mermaid = await loadMermaid();
  let idx = 0;
  for (const codeEl of blocks) {
    codeEl.dataset.mermaidRendered = '1';
    const wrapper = codeEl.closest('div.language-mermaid');
    if (!wrapper) continue;
    const source = codeEl.textContent || '';
    try {
      const { svg } = await mermaid.render(`vp-mermaid-${Date.now()}-${idx++}`, source);
      const container = document.createElement('div');
      container.className = 'mermaid-diagram';
      container.style.margin = '1rem 0';
      container.style.overflowX = 'auto';
      container.innerHTML = svg;
      wrapper.replaceWith(container);
    } catch (err) {
      console.error('[portal] mermaid render failed:', err);
    }
  }
}

export default {
  extends: DefaultTheme,
  enhanceApp({ router }: { router: any }) {
    if (typeof window === 'undefined') return;
    const run = () => nextTick(() => void renderMermaidBlocks());
    run();
    watch(() => router.route.path, run);
  },
};
