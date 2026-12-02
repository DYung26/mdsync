#!/usr/bin/env node
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import yaml from 'js-yaml';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const PORTAL_ROOT = path.resolve(__dirname, '..');
const CONTENT_DIR = path.join(PORTAL_ROOT, 'content');
const VITEPRESS_DIR = path.join(PORTAL_ROOT, '.vitepress');
const SIDEBAR_PATH = path.join(VITEPRESS_DIR, 'generated-sidebar.json');

const IGNORED_DIRS = new Set([
  'node_modules',
  '.git',
  '.obsidian',
  '.mdsync-state',
  '.vitepress',
  'dist',
  'build',
]);

function expandHome(inputPath) {
  if (!inputPath) return inputPath;
  if (inputPath === '~') return os.homedir();
  if (inputPath.startsWith('~/')) {
    return path.join(os.homedir(), inputPath.slice(2));
  }
  return inputPath;
}

function slugify(value) {
  return String(value)
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9._-]+/g, '-')
    .replace(/^-+|-+$/g, '') || 'docs';
}

function humanizeName(filename) {
  const stem = filename.replace(/\.md$/i, '');
  if (stem.toLowerCase() === 'index' || stem.toLowerCase() === 'readme') {
    return 'Overview';
  }
  return stem
    .replace(/[-_]+/g, ' ')
    .replace(/\b\w/g, (ch) => ch.toUpperCase());
}

function extractTitle(filePath, fallbackName) {
  try {
    const raw = fs.readFileSync(filePath, 'utf8');
    // Skip optional YAML frontmatter
    let body = raw;
    if (body.startsWith('---\n') || body.startsWith('---\r\n')) {
      const fmEnd = body.indexOf('\n---', 3);
      if (fmEnd !== -1) {
        const fmBlock = body.slice(4, fmEnd);
        const titleMatch = fmBlock.match(/^title:\s*["']?(.+?)["']?\s*$/m);
        if (titleMatch && titleMatch[1].trim()) {
          return titleMatch[1].trim();
        }
        body = body.slice(fmEnd + 4);
      }
    }
    const h1Match = body.match(/^#\s+(.+?)\s*$/m);
    if (h1Match && h1Match[1].trim()) {
      return h1Match[1].trim().replace(/\s+#+$/, '');
    }
  } catch {
    // Fall back to filename
  }
  return humanizeName(fallbackName);
}

function toRoute(slug, relPath) {
  const posixRel = relPath.split(path.sep).join('/');
  const withoutExt = posixRel.replace(/\.md$/i, '');
  const segments = [slug, ...withoutExt.split('/')].filter(Boolean);
  if (segments.length > 1 && segments[segments.length - 1].toLowerCase() === 'index') {
    segments.pop();
    return '/' + segments.map(encodeURIComponent).join('/') + '/';
  }
  return '/' + segments.map(encodeURIComponent).join('/');
}

function buildSidebarTree(rootDir, slug, currentRel = '') {
  const absDir = currentRel ? path.join(rootDir, currentRel) : rootDir;
  let entries;
  try {
    entries = fs.readdirSync(absDir, { withFileTypes: true });
  } catch {
    return { items: [], count: 0 };
  }

  const dirs = [];
  const files = [];

  for (const entry of entries) {
    if (entry.name.startsWith('.') || IGNORED_DIRS.has(entry.name)) {
      continue;
    }
    const fullPath = path.join(absDir, entry.name);
    let stat;
    try {
      stat = fs.statSync(fullPath);
    } catch {
      continue;
    }
    if (stat.isDirectory()) {
      dirs.push(entry.name);
    } else if (stat.isFile() && /\.md$/i.test(entry.name)) {
      files.push(entry.name);
    }
  }

  files.sort((a, b) => {
    const aPriority = /^(index|readme)\.md$/i.test(a) ? 0 : 1;
    const bPriority = /^(index|readme)\.md$/i.test(b) ? 0 : 1;
    if (aPriority !== bPriority) return aPriority - bPriority;
    return a.localeCompare(b);
  });
  dirs.sort((a, b) => a.localeCompare(b));

  const items = [];
  let count = 0;

  for (const file of files) {
    const relPath = currentRel ? path.join(currentRel, file) : file;
    const absFile = path.join(rootDir, relPath);
    items.push({
      text: extractTitle(absFile, file),
      link: toRoute(slug, relPath),
    });
    count += 1;
  }

  for (const dir of dirs) {
    const relDir = currentRel ? path.join(currentRel, dir) : dir;
    const child = buildSidebarTree(rootDir, slug, relDir);
    if (child.count > 0) {
      items.push({
        text: humanizeName(dir),
        collapsed: false,
        items: child.items,
      });
      count += child.count;
    }
  }

  return { items, count };
}

function firstLink(items) {
  for (const item of items) {
    if (item.link) return item.link;
    if (item.items) {
      const nested = firstLink(item.items);
      if (nested) return nested;
    }
  }
  return null;
}

function resolveProjectEntry(rawName, rawConfig, registryDir) {
  const config =
    typeof rawConfig === 'string'
      ? { path: rawConfig }
      : rawConfig && typeof rawConfig === 'object'
        ? rawConfig
        : {};

  const name = config.name || rawName || path.basename(config.docs_path || config.docs_dir || config.path || 'docs');
  const resolveRel = (p) => {
    const expanded = expandHome(p);
    return path.isAbsolute(expanded) ? expanded : path.resolve(registryDir, expanded);
  };

  let docsDir = null;
  const explicitDocs = config.docs_path || config.docs_dir || config.docs;
  if (typeof explicitDocs === 'string' && explicitDocs.trim()) {
    docsDir = resolveRel(explicitDocs.trim());
  } else {
    const projectPath = config.path || config.root || path.join(os.homedir(), 'Projects', name);
    docsDir = path.join(resolveRel(projectPath), 'docs');
  }

  return {
    name,
    slug: slugify(config.slug || name),
    docsDir,
    description: config.description || '',
  };
}

function discoverFromRegistry(registryPath) {
  const resolvedRegistry = path.resolve(expandHome(registryPath));
  if (!fs.existsSync(resolvedRegistry)) {
    console.warn(`[prepare-docs] Registry file not found: ${resolvedRegistry}`);
    return { mode: 'registry', source: resolvedRegistry, projects: [] };
  }

  const raw = fs.readFileSync(resolvedRegistry, 'utf8');
  const parsed = yaml.load(raw);
  const registryDir = path.dirname(resolvedRegistry);
  const candidates = [];

  if (Array.isArray(parsed)) {
    for (const item of parsed) {
      candidates.push(resolveProjectEntry(item?.name, item, registryDir));
    }
  } else if (parsed && typeof parsed === 'object') {
    const projectsField = parsed.projects ?? parsed;
    if (Array.isArray(projectsField)) {
      for (const item of projectsField) {
        candidates.push(resolveProjectEntry(item?.name, item, registryDir));
      }
    } else if (projectsField && typeof projectsField === 'object') {
      for (const [key, value] of Object.entries(projectsField)) {
        candidates.push(resolveProjectEntry(key, value, registryDir));
      }
    }
  }

  const projects = candidates.filter((project) => {
    if (!fs.existsSync(project.docsDir)) {
      return false;
    }
    try {
      return fs.statSync(project.docsDir).isDirectory();
    } catch {
      return false;
    }
  });

  return { mode: 'registry', source: resolvedRegistry, projects };
}

function discoverFromDocsDir(docsDirEnv) {
  const resolvedDir = path.resolve(expandHome(docsDirEnv));
  if (!fs.existsSync(resolvedDir) || !fs.statSync(resolvedDir).isDirectory()) {
    throw new Error(`DOCS_DIR does not exist or is not a directory: ${resolvedDir}`);
  }

  const base = path.basename(resolvedDir);
  const name = base.toLowerCase() === 'docs' ? path.basename(path.dirname(resolvedDir)) : base;
  return {
    mode: 'docs_dir',
    source: resolvedDir,
    projects: [
      {
        name,
        slug: slugify(name),
        docsDir: resolvedDir,
        description: `Local preview of ${resolvedDir}`,
      },
    ],
  };
}

function main() {
  const docsDirEnv = process.env.DOCS_DIR?.trim();
  const registryPathEnv = process.env.REGISTRY_PATH?.trim() || '~/Projects/mes-projets/registry.yaml';

  const discovery = docsDirEnv
    ? discoverFromDocsDir(docsDirEnv)
    : discoverFromRegistry(registryPathEnv);

  fs.rmSync(CONTENT_DIR, { recursive: true, force: true });
  fs.mkdirSync(CONTENT_DIR, { recursive: true });
  fs.mkdirSync(VITEPRESS_DIR, { recursive: true });

  const sidebar = [];
  const indexedProjects = [];
  const usedSlugs = new Set();

  for (const project of discovery.projects) {
    let slug = project.slug;
    let suffix = 2;
    while (usedSlugs.has(slug)) {
      slug = `${project.slug}-${suffix++}`;
    }
    usedSlugs.add(slug);

    const linkTarget = path.join(CONTENT_DIR, slug);
    fs.symlinkSync(project.docsDir, linkTarget, 'dir');

    const tree = buildSidebarTree(project.docsDir, slug);
    if (tree.count > 0) {
      sidebar.push({
        text: project.name,
        collapsed: discovery.projects.length > 3,
        items: tree.items,
      });
    }

    indexedProjects.push({
      ...project,
      slug,
      docCount: tree.count,
      entryLink: firstLink(tree.items),
    });
  }

  fs.writeFileSync(SIDEBAR_PATH, JSON.stringify(sidebar, null, 2) + '\n', 'utf8');

  const lines = [
    '---',
    'title: Docs Portal',
    '---',
    '',
    '# Local Docs Portal',
    '',
    `Source mode: \`${discovery.mode}\` (\`${discovery.source}\`)`,
    '',
  ];

  if (indexedProjects.length === 0) {
    lines.push(
      'No Markdown documentation directories were discovered.',
      '',
      '## Quick Start',
      '',
      '- Preview a single local docs folder:',
      '  ```bash',
      '  DOCS_DIR=~/Projects/google_docs npm run dev',
      '  ```',
      '- Or point to a `mes-projets` registry:',
      '  ```bash',
      '  REGISTRY_PATH=~/Projects/mes-projets/registry.yaml npm run dev',
      '  ```',
      ''
    );
  } else {
    lines.push('## Discovered Documentation', '');
    for (const proj of indexedProjects) {
      const label = proj.entryLink ? `[${proj.name}](${proj.entryLink})` : `**${proj.name}**`;
      const desc = proj.description ? ` — ${proj.description}` : '';
      lines.push(`- ${label} (${proj.docCount} docs)${desc}`);
      lines.push(`  - Source: \`${proj.docsDir}\``);
    }
    lines.push('');
  }

  fs.writeFileSync(path.join(CONTENT_DIR, 'index.md'), lines.join('\n'), 'utf8');

  const publicSrc = path.join(PORTAL_ROOT, 'public');
  const publicLink = path.join(CONTENT_DIR, 'public');
  if (fs.existsSync(publicSrc) && !fs.existsSync(publicLink)) {
    fs.symlinkSync(publicSrc, publicLink, 'dir');
  }

  console.log(
    `[prepare-docs] Indexed ${indexedProjects.length} project(s) (${sidebar.reduce(
      (acc, g) => acc + g.items.length,
      0
    )} top-level sidebar entries) from ${discovery.source}`
  );
}

main();
