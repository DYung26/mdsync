# Local Docs Portal (VitePress)

A lightweight, self-contained VitePress preview portal for local Markdown documentation with full-text search and Mermaid diagram rendering.

## Setup

```bash
cd portal
npm install
```

## Usage

### Preview a single local Markdown folder (`DOCS_DIR`)

Use `DOCS_DIR` to preview any local Markdown directory directly (for example, a Google Docs export or a single project's `docs/` folder):

```bash
DOCS_DIR=~/Projects/google_docs npm run dev
```

### Preview all registered projects (`REGISTRY_PATH`)

By default, `npm run dev` reads `~/Projects/mes-projets/registry.yaml` and symlinks every registered project's `docs/` directory into `portal/content/<project>/`:

```bash
npm run dev
```

You can also override the registry path:

```bash
REGISTRY_PATH=/path/to/registry.yaml npm run dev
```

### Static build & preview

```bash
DOCS_DIR=~/Projects/google_docs npm run build
npm run preview
```

## Why Cloudflare Pages is Optional (and Private Sharing via `cloudflared`)

This portal is designed to be **local-first**: your project docs and Google Docs mirrors stay on your machine without needing a public CI pipeline or Cloudflare Pages deployment.

If you ever want private remote access to your local docs portal without publishing anything to Cloudflare Pages, run the preview server locally and expose it behind a private [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/) protected by Cloudflare Access:

```bash
# Terminal 1: start the local portal
npm run dev -- --host 127.0.0.1 --port 5173

# Terminal 2: tunnel privately via cloudflared
cloudflared tunnel --url http://127.0.0.1:5173
```

For persistent private access, bind a named tunnel to a hostname gated by a Cloudflare Access policy (e.g., email OTP / GitHub SSO) rather than a public Pages site.
