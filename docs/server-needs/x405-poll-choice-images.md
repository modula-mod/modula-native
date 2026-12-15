# Find 405 — image per poll choice: server contract needed

2026-12-15. Native reading is done: a poll option that arrives with an
image renders it at a fixed size, and VoiceOver carries the real alt
text in the row label. Nothing is faked — an option without an image
looks exactly as it did before. The composer does not offer choice
images yet, because the server cannot store one: post polls
(migration 137) hold text options only, and the current create path
rejects non-string options.

## Contract native already reads

`PostPollOptionDto` gains one optional field:

    image: { attachmentId: string, url: string, altText: string } | null

Native reads `image.url` and `image.altText` (flat `imageUrl` /
`imageAltText` spellings are tolerated), loads http(s) only, and never
invents a description.

## What the server slice must do

1. Migration (provisional number, queued behind the active tip): nullable
   image attachment id and alt text on the poll option, with a check that
   they arrive together and alt text is 1-500 characters. Alt text is
   required, not encouraged — a choice only some people can perceive is
   not a fair choice.
2. Create input stays backwards compatible: an option is a string, or
   `{ text, imageAttachmentId, imageAltText }`. One image per choice,
   unique across the poll.
3. Attachment rules exactly as post content: owned by the author's
   account, ready, image kind, unattached, not reserved by a draft or a
   scheduled post; bound inside the poll transaction so a race cannot
   attach one image twice.
4. Attachment read authorisation must learn the poll binding: a poll
   image is visible wherever its post is visible, and nowhere else.
   Without this the URL would 403 for every reader but the author.
5. Moderation and deletion follow the post; vote integrity, results
   visibility and the one-poll-per-post rule are unchanged. E2EE and
   comment polls are separate systems and are not touched.
6. Atlas recapture for the route and migration tree, disposable-Postgres
   tests for ownership, alt-text, uniqueness, race and read authorisation.

## Then native

Composer picking per choice (photo, description required before posting,
upload through the existing attachment pipeline, poll media kept out of
the post's own content), gated on the server capability so an older
server never receives an option shape it rejects.
