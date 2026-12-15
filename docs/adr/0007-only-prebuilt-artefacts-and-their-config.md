---
status: accepted
---

# This repo runs pre-built artefacts and holds only their configuration

This repo deploys pre-built artefacts, preferably container images pinned by digest, and holds only their configuration. Anything that has to be built lives in its own repo and arrives here as a published artefact, released on its own schedule.

## Considered Options

- **Build artefacts here, from source in this repo:** rejected, as it makes this repo a build pipeline and puts every app change through infra review.

## Consequences

- Changing something built elsewhere takes two PRs: one in its own repo, then the version or digest bump here, usually raised by Renovate.
- Configuring an off-the-shelf image here is fine, including mounted config files; adding what it serves, such as pages, means building a new artefact in its own repo.
