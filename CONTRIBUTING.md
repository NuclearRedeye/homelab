# Contributing

## Tickets
- **Where:** GitHub Issues; sub-issues for tasks. Requirement IDs (e.g. `TEL-012`) are in `docs/requirements/`.
- **Linking:** branch is `<type>/<n>-<slug>`; PR body has `Refs #<n>`, as most changes need seeing in the cluster before the issue closes. Close the issue by hand with a comment linking the evidence.
- **Fetching:** `gh issue view <n> --json title,body,parent,comments`
- **Structure:** the title states the intent, as an outcome. The body starts with a `Progresses:` line: requirement IDs on top-level issues, parent proofs (`#<parent> P1, P2`) on sub-issues. Then one or two paragraphs, an optional `Not:` line, and a `## Proof` checklist labelled `P1`, `P2`. A parent closes when its own proofs pass. Issues raised before this section existed use `Problem`, `Outcome` and `Done when` instead; treat `Done when` as their proof.

## Definition of done
- [ ] Every proof is ticked, with a link to its evidence.
- [ ] Reviewed and merged to `main`.
- [ ] Deployed: Flux has applied it to the cluster, or the host has been rebuilt with it.
- [ ] Seen working where it runs, not only in tests.
- [ ] Docs, runbooks, ADRs and requirements updated where the change affects them.
