# 0022. A merge to main deploys the app and the database

Status: Accepted
Date: 2026-11-28

## Context

ADR 0012 made the deploy manual: `cf deploy` from `app/deploy/`, run by the
`release-checklist` skill. Meanwhile the owner connected two Git integrations that run on
every merge to `main`:

- Cloudflare Workers Builds, with root directory `/app` and deploy command
  `npx wrangler deploy`.
- The Supabase GitHub integration, which applies new migrations and deploys the `send-push`
  function.

`app/` had no Wrangler configuration; the only one was the `cf` package in `app/deploy/`. So
for several merges Wrangler uploaded the source folder of `app/` as static assets. The live
site served the source `index.html` (which loads `/src/main.tsx`), `/package.json` and
`/vite.config.ts`, and `/sw.js` and deep links such as `/login` returned 404.

## Decision

This refines ADR 0012. The Worker, its Free plan and the SPA setting stay.

- `app/wrangler.jsonc` is the single deploy configuration: Worker `amrap`, compatibility date
  `2026-09-21`, workers.dev on, assets from `./dist`, `not_found_handling:
  "single-page-application"`. No Worker script and no bindings.
- `app/package.json` pins `wrangler` exactly, so `npx wrangler deploy` in the Cloudflare build
  uses the locked version.
- `app/deploy/` and the `cf` configuration are deleted. Two configurations for one Worker
  would drift.
- A merge to `main` is the release. Workers Builds runs `npm ci && npm run build`, then
  `npx wrangler deploy`. The build variables `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` and
  `VITE_VAPID_PUBLIC_KEY` are set in the Cloudflare dashboard, in the Worker's build settings.
- The manual commands stay as a fallback in the runbook: `npx wrangler login` once, then
  `npm run build` and `npx wrangler deploy` in `app/`.

## Consequences

- Nobody has to run a deploy after a merge. The runbook's "Check what is live" says how to
  confirm that the build, not the source, is live.
- The Cloudflare build and the Supabase integration run on their own, with no set order. The
  old runbook's rule "push the migrations first, then deploy the app" no longer holds. For a short time a new app can
  call RPCs that the hosted database does not have yet. A failed Supabase run leaves the new
  app against the old database until someone fixes it or rolls back the Worker.
- The build variables live in the Cloudflare dashboard, not in the repository. Changing one
  needs a new build.
- The `release-checklist` skill is now a list of checks to run after a merge, with the manual
  commands as fallbacks.
- Wrangler and its `workerd` binary are now dev dependencies of the app; `allowScripts` keeps
  the `workerd` install script off, as `app/deploy/` did.
