import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitepress';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const sidebarPath = path.join(__dirname, 'generated-sidebar.json');

function loadSidebar() {
  if (!fs.existsSync(sidebarPath)) {
    return [];
  }
  try {
    return JSON.parse(fs.readFileSync(sidebarPath, 'utf8'));
  } catch {
    return [];
  }
}

export default defineConfig({
  srcDir: 'content',
  title: 'Docs Portal',
  description: 'Lightweight local Markdown & Mermaid documentation preview portal',
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: '/favicon.svg' }],
  ],
  ignoreDeadLinks: true,
  cleanUrls: false,
  themeConfig: {
    logo: '/logo.svg',
    search: {
      provider: 'local',
    },
    nav: [{ text: 'Home', link: '/' }],
    sidebar: loadSidebar(),
    outline: {
      level: [2, 3],
    },
  },
  vite: {
    server: {
      allowedHosts: ['.ts.net', 'localhost', '127.0.0.1'],
    },
    resolve: {
      preserveSymlinks: true,
      dedupe: ['vue'],
    },
  },
});
