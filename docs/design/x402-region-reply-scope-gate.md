# Find 402 — region reply scope: gated, plainly

2026-12-15. The composer now shows audience and reply permission as two
visible pills, using exactly the server enum (everyone / followers /
mentioned / none, enforced on every comment path by server #451). There
is no verified-only choice, ever.

## Why there is no region row

A "people near here can reply" limit needs a region for the author and a
region for every would-be replier. The server holds neither: no coarse
region or country code on an identity, no audited source for one. The
only signals available today would be network address or device locale,
guessed at request time. That is not a setting a person chose; it is
inference, it is wrong for travellers and VPN users, it leaks through
refusals ("you are not in X"), and a silent geographic filter on speech
is a censorship surface with no appeal.

## What would have to exist first

1. A coarse region an identity chooses itself (country or large region,
   never precise location), visible to its owner, changeable, optional.
2. A stated policy for identities with no region (they are not quietly
   excluded without the author being told so before posting).
3. Enforcement on every comment path with a deterministic refusal reason,
   an audit record, and an appeal route.
4. A composer row that names the exact region and who it excludes, before
   posting — never a vague "local" switch.
5. A privacy review of what a refusal reveals about either side.

Until those exist, region scope stays out of the UI. No placeholder row,
no disabled switch pretending to be a feature.
