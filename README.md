# hyperframes v0.7.60 — GCP Cloud Run adapter Docker build failure (minimal repro)

Reproduction for: **`packages/gcp-cloud-run/Dockerfile` cannot build from a fresh clone.** It fails three successive ways, all one root cause: the Dockerfile's hand-maintained manifest-`COPY` list, source-`COPY` list, and build steps have drifted behind the workspace. First failure is `bun install --frozen-lockfile` (five workspace manifests missing); fixing each layer surfaces the next.

The Dockerfile on `main` is identical (checked 2026-07-16), so this affects `main` as well as `v0.7.60`.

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

See [`error.log`](./error.log) — all three failures captured from real Cloud Build runs. The unmodified Dockerfile fails at `bun install`:

```
error: Workspace dependency "@hyperframes/sdk" not found
       Searched in "./*"
error: Workspace dependency "@hyperframes/studio-server" not found
error: @hyperframes/lint@workspace:* failed to resolve
error: @hyperframes/parsers@workspace:* failed to resolve
...
The command '/bin/sh -c bun install --frozen-lockfile' returned a non-zero code: 1
```

Fixing that surfaces a source-COPY failure, and fixing *that* surfaces a missing-dist failure (layers 2 and 3 below).

## Root cause — three layers of the same drift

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

**Layer 3 (build stage, missing dist).** With all manifests and sources supplied,
the same step still fails — now with 56 esbuild errors across 11 specifiers, all
one shape: the workspace packages' `exports` route the `node` condition to built
`./dist/*.js` files that no Dockerfile step ever builds:

```
✘ [ERROR] Could not resolve "@hyperframes/parsers"
  The module "./dist/index.js" was not found on the file system:
    ../core/node_modules/@hyperframes/parsers/package.json:20:14:
      20 │       "node": "./dist/index.js",
```

Affected: `@hyperframes/parsers` (+ `asset-paths`, `slideshow`,
`sub-composition-validity`), `@hyperframes/lint`,
`@hyperframes/studio-server/manual-edits-render-script`, and
`@hyperframes/core`'s own dist self-references (`core/compiler`,
`core/fonts/aliases`, `core/fonts/system-locator`,
`core/media-volume-envelope`, `core/runtime/position-edits-render`).
The root `package.json` `build` script encodes the required order —
`{parsers,lint,studio-server}` → `core` → the rest (`engine` before
`producer`) — but the Dockerfile jumps straight to
`build:hyperframes-runtime:modular`.

See [`error.log`](./error.log) for all three captures.

## Fix

All three lists need to catch up with the workspace:

1. Manifest COPYs for every `packages/*/package.json` before
   `RUN bun install --frozen-lockfile` (five missing at `v0.7.60`).
2. Source COPYs for the packages the bundle graph reaches (at least
   `parsers`, `lint`, `studio-server`) before the build stage.
3. A pre-build of the dependency packages' `dist`, in the root `build`
   script's order, before `build:hyperframes-runtime:modular`:

   ```dockerfile
   RUN bun run --filter '@hyperframes/{parsers,lint,studio-server}' build \
    && bun run --filter @hyperframes/core build \
    && bun run --filter @hyperframes/engine build
   ```

   (`engine` because the Dockerfile builds `producer` next, and the root
   script builds `engine` before `producer`.)

**Verified:** with all three fixes applied, the `v0.7.60` image builds and
pushes successfully (Cloud Build, E2_HIGHCPU_8, 5m04s).

Longer-term: generate the COPY blocks and the build-step list from
`packages/*` (or CI-check them against the workspace) so none of the three
can drift again.
