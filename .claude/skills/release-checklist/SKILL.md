---
name: release-checklist
description: Use after an AMRAP stage PR is merged to main, to verify that the release the merge started (Cloudflare Workers Builds and the Supabase GitHub integration) is live and working on the hosted project, smoke-test it and record it - not for feature branches.
---

# Release checklist

A merge to `main` is the release ([ADR 0022](../../../docs/adr/0022-merge-to-main-deploys.md)).
Cloudflare Workers Builds builds `app/` and deploys it. The Supabase GitHub integration applies
the new migrations and deploys `send-push`. The two run on their own, in no fixed order. This
list checks after every stage that both finished and the app works. Hosted project:
`etzkbwqgjuipihypokjp`. The commands and dashboard steps behind each item are in
`docs/runbook.md` ("Deploy migrations after merge", "Cloudflare Workers deploy"); this list is
the order and the checks.

Rules:

- Only from an up-to-date `main`, after the PR is merged. Never from a feature branch.
- The Supabase CLI stays at the version CI pins (`.github/workflows/ci.yml`); do not upgrade it.
- Every command in steps 1-5 only reads. Secrets never go on the command line or into the repo.
  Never print a key and never open an `.env` file.
- The manual fallbacks (`supabase db push`, `supabase functions deploy`, `npx wrangler deploy`)
  change the hosted project: run them only when a check failed and the owner has approved it.

## 1. Confirm the merge and CI

```sh
git fetch origin
git checkout main && git pull --ff-only
gh pr view <number> --json state,mergeCommit --jq '.state + " " + .mergeCommit.oid'
gh run list --branch main --limit 3
gh api repos/{owner}/{repo}/commits/<sha>/check-runs \
  --jq '.check_runs[] | .name + " " + .status + " " + (.conclusion // "-")'
```

- The PR is `MERGED` and `HEAD` is its merge commit `<sha>` (or later).
- The `main` CI run for `<sha>` is green: `db`, `app`, `functions`, `docs` and `e2e`.
- On `<sha>`, the check runs `Workers Builds: amrap` and `Supabase Preview` are `completed
  success`. If one is still `in_progress`, wait and run the command again.

Note the previous release's merge commit (from the last release record) as `<previous>`. If
there is no record yet, use the previous stage's merge commit (Stage 3: `e305f91`).

## 2. See what the release contains

```sh
git diff --name-only <previous>..HEAD -- supabase/migrations supabase/functions app
```

This decides steps 3-5: which migrations to look for, whether `send-push` changed, what to
smoke-test.

## 3. Verify the migrations and the function

```sh
supabase link --project-ref etzkbwqgjuipihypokjp   # once per machine
supabase migration list --remote                    # Local vs Remote
supabase functions list                             # only when supabase/functions/ changed
curl -s -X POST https://etzkbwqgjuipihypokjp.supabase.co/functions/v1/send-push -d '{}'
```

- Every local version has the same remote version, including the new files from step 2. A
  local version with no remote version means the Supabase integration did not apply it. A
  remote-only version means stop and investigate; do not use `migration repair` without
  understanding why.
- When `supabase/functions/` changed, `send-push` is `ACTIVE` and its `updated_at` is after the
  merge. The curl answers `{"error":"unauthorized"}` (the function's own 401). Any other 401
  body is the gateway: see the `apikey` note in runbook "Turn on push notifications". New
  function secrets, if the release needs any, are set by the owner (runbook "Turn on
  push notifications").

## 4. Verify on the hosted database

In the dashboard SQL editor:

```sql
select version from supabase_migrations.schema_migrations order by version desc limit 5;
select jobname, schedule, active from cron.job order by jobname;
select extnamespace::regnamespace from pg_extension where extname = 'pg_net';
select public.prune_cron_history();
```

- The newest versions are this release's migrations.
- `cron.job` has `charge_due_appointments` and `send_cutoff_reminders` (`*/15 * * * *`) and
  `materialize_recurring` (`0 2 * * *`) and `prune_cron_history` (`7 3 * * *`), all active,
  plus any job the release added (`docs/jobs.md`).
- `select public.prune_cron_history();` returns an integer (the rows it deleted), not an error
  such as `42501`. Run once after the release that adds it: it proves that `postgres` may
  delete from `cron.job_run_details` on the hosted project before the first 03:07 UTC run.
- pg_net is in `extensions`.
- Any table, function or trigger the release added exists (the migration's entry in
  `docs/schema.md` / `docs/rpcs.md` lists them).

## 5. Verify the live app

Run the commands in runbook "Check what is live" against the workers.dev URL, once the build
has finished:

- The page loads `/assets/….js`, not `/src/main.tsx`. `/src/main.tsx` means Cloudflare
  published the source folder, not the build.
- `/sw.js` returns `200`, with `Cache-Control: public, max-age=0, must-revalidate`.
- A deep link such as `/login` returns `200` (the app shell, not a 404).
- On a phone (or at 360 px) the sign-in page loads, with no start-up error page.
- The installed app on a phone shows the new version only after it is closed and opened again.

If a `VITE_*` value changed in the release, it is set in the Cloudflare build variables before
the merge (runbook "Build environment"). Vite inlines them at build time, so a change needs a
new build.

## 6. If a check fails

- Migrations missing or the function not updated: runbook "Fallback: apply migrations by hand".
- The build failed, or the source folder is live: runbook "Fallback: deploy by hand".
- The live app is broken: roll back the Worker (runbook "Roll back"). A rollback does not undo
  migrations.

Until the Supabase integration finishes, the new app can call RPCs the hosted database does not
have yet. Fix a failed Supabase run at once, or roll back the Worker.

## 7. Smoke-test both roles

On a phone (or Chrome at 360 × 800) against production, with a test customer and the trainer:

1. Customer: sign in; **Domov** shows the balance; **Koledar**, next week, »Rezerviraj« a free
   slot; on **Domov** »Odpovej«, »Odpovej termin« (before the cutoff, free).
2. Trainer: the booking and the cancel arrived as notifications (when push is on); **Stranke**,
   the test customer, »Dodaj kredite« `1` with the note "release smoke", then »Popravi stanje«
   `-1` with the same note. The customer got two notifications; the balance is back where it was.
3. Anything the release changed, checked on the screen it changed.

## 8. Record the release

A comment on the stage PR (or its owner-actions issue):

```text
Release <stage>, <date>
- merge commit: <sha>
- checks: CI green, Workers Builds: amrap ok, Supabase Preview ok
- migrations applied: <files> (verified: migration list, versions, cron.job, pg_net)
- send-push updated: yes/no (<why>)
- Workers: <url>, /assets js, sw.js and deep link ok
- fallback used: none / <which and why>
- smoke test: customer book/cancel ok, trainer +1/-1 ok, notifications ok/not checked
- notes: <anything odd>
```

This record is the `<previous>` for the next release.
