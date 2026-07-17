# hyperframes v0.7.60 — GCP Cloud Run adapter Docker build failure (minimal repro)

Reproduction for: **`packages/gcp-cloud-run/Dockerfile` fails `bun install --frozen-lockfile` on a fresh clone** because its hand-maintained workspace-manifest `COPY` list is missing five packages that exist in the workspace and are referenced by `bun.lock`.

## Why this repro doesn't start from `hyperframes init`

The bug is not in a user project — it's in the monorepo's **own Dockerfile**. A scaffolded project never touches it. The minimal reproduction is therefore: fresh clone of `heygen-com/hyperframes` at `v0.7.60`, run the adapter's documented image build. This repo contains exactly that, as one script.

## Repro (one command)

```bash
./repro.sh
```

Which does only this:

```bash
git clone --depth 1 --branch v0.7.60 https://github.com/heygen-com/hyperframes.git
cd hyperframes
docker build -f packages/gcp-cloud-run/Dockerfile -t hyperframes-gcp:repro .
```

No modifications to the clone. The build fails in the `bun install --frozen-lockfile` layer.

`cloudbuild.yaml` is the equivalent Cloud Build invocation (context = repo root), which is how `examples/gcp-cloud-run/scripts/smoke.sh` drives the same Dockerfile — so the adapter's own smoke fails identically on a fresh clone.

## Expected

Image builds.

## Actual

See [`error.log`](./error.log) (captured from a real Cloud Build run):

```
error: Workspace dependency "@hyperframes/sdk" not found
       Searched in "./*"
error: Workspace dependency "@hyperframes/studio-server" not found
error: @hyperframes/lint@workspace:* failed to resolve
error: @hyperframes/parsers@workspace:* failed to resolve
...
The command '/bin/sh -c bun install --frozen-lockfile' returned a non-zero code: 1
```

## Root cause — two layers of the same drift

**Layer 1 (install stage).** At `v0.7.60` the Dockerfile copies nine manifests before the install
(`core, engine, player, producer, cli, studio, shader-transitions, aws-lambda, gcp-cloud-run`)
but the workspace also contains **`lint, parsers, sdk, sdk-playground, studio-server`** —
all referenced by `bun.lock`, which `--frozen-lockfile` requires to be present.
(`sdk-playground` is absent from the error output only because the install aborts first.)

**Layer 2 (build stage).** With the five manifests supplied, the build still fails:
`@hyperframes/core`'s source imports `@hyperframes/parsers/slideshow` and
`@hyperframes/studio-server/draft-markers`, resolved through workspace symlinks to
package **sources** — and the Dockerfile's source COPY list only ships
`core, engine, producer, gcp-cloud-run`:

```
Could not resolve "@hyperframes/parsers/slideshow"
Could not resolve "@hyperframes/studio-server/draft-markers"
  The module "./src/helpers/draftMarkers.ts" was not found on the file system
```

See [`error.log`](./error.log) for both captures.

## Fix

Both COPY lists need to catch up with the workspace — five
`COPY packages/<name>/package.json …` lines before `RUN bun install --frozen-lockfile`,
and source COPYs for at least `parsers` and `studio-server` before the
`@hyperframes/core` build step. Longer-term: generate both COPY blocks from
`packages/*` (or CI-check them against the workspace) so the lists can't drift again.
