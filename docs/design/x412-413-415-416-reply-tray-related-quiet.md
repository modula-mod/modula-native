# X audit round 2 — finds 412, 413, 415, 416

Checked against native main 0f426a32 and server main 5dcd38f1 on
2026-12-15. Original Modula adaptations only.

## 412 Floating reply pill and live dock — pill already real, dock deliberately not built

- Chats: `ConversationComposerDock` sits in a bottom `safeAreaInset`,
  so the thread reserves its height and the last message is never
  covered; the thread adds its own bottom content margin. Real
  participants only: the typing bubble shows the actual typing people
  from the typing route (avatars and names), and typing signals obey
  find 168 privacy (a switched-off signal is not sent). No presence
  bubbles were invented above the composer.
- Comments: the comment composer is also a bottom safe-area inset with
  reserved headroom. There is no comment-presence source, so no
  participant bubbles are shown there. That file was also being edited
  by the 402/403/405 track and open PR #770 during this work.
- Live dock: not built, because there is no app-scoped live session to
  dock. Live video owns its room engine in the viewer and disconnects
  on disappear; audio rooms have no media client in this build
  (`hasMediaClient` is false and joining is refused, preview only).
  A dock over either would be a false control. Recorded video already
  has `ModulaVideoDock`. Revisit only when a live session is lifted to
  app scope with real leave and mute.

## 413 One expanding tray — info built

React and act already existed as one tray (shared reaction picker,
Respond/Keep/Manage groups, More). This change adds Info inside the
same tray: sender, sent/written time, edited, per-message encryption
truth, own delivery, disappearance and forwarding. Only an envelope
id proves a message travelled as ciphertext; a plain message in an
encrypted chat is named plain; a local bubble has not travelled.
Read is shown only when receipts are available and shown, and the
tray never names who read a message or when. Tapping a message (which
already showed its time) now also shows a visible Actions button into
the identical tray, and VoiceOver gets a named action, so long-press
is an accelerator only.

Not built here: the comments tray. `PostCommentsView.swift` was in the
402/403/405 worktree and open PR #770, so comments keep their existing
long-press menu plus VoiceOver actions until those land. Comments are
not encrypted and have no receipts; a later comments info row must say
exactly that. Two-phone E2EE proof is still owed; nothing here claims
E2EE is proven working.

## 415 Related after the thread — deliberately not built

No permission-checked related-posts source exists on server main.
Discovery has co-occurring hashtags only; there is no related ranking,
no reasons, and no audience/block-checked related query to reuse.
Inventing a ranking or reasons would be false, and a hashtag rail
would need its own visibility proof before it could be honest. If a
real source lands later: only after comments truly end, clearly
separated and labelled with its real reason, off in Focus, no ads,
chronological comments untouched, cautious default.

## 416 Mute this conversation — deferred to the Quiet system, not a silo

During this work the 401/404/407 track was actively building the Quiet
system in unpushed files (`domains/quiet/`, a provisional quiet-rules
migration, quiet registry routes, feed and worker notification
changes). Building a second conversation-mute table, routes and list
here would create exactly the silo the brief forbids, and the shared
files (route registration, database types, feed service, worker
social notifications) were all in that track.

Contract to add to that system once it lands, as one more Quiet rule
kind rather than a new subsystem:

- Rule: per acting identity, one post conversation (the root post id),
  created from the post or thread menu as "Mute this conversation",
  never muting the person. Idempotent, with undo on creation.
- Scope, as far as real: notifications whose resource is that post
  (comments, reactions, quotes already carry resource type and id),
  feed replies into that conversation, and search results for that
  conversation, each checked where that surface already applies Quiet
  rules. Direct opening of the post always works; mute is quiet, not
  deletion or a block.
- Mentions policy, explicit in the UI copy: a direct mention of the
  muting identity still notifies unless the person chooses "including
  mentions" when muting. Safety and moderation notices are never
  muted.
- Reviewable: the same Quiet list shows conversation rules with the
  root post author and a short excerpt, when it was muted, its mentions
  choice, and unmute. No count of "missed" replies as pressure.
- Identity: rules belong to the acting identity, so a Company or Page
  mute never silences the person, and account change carries nothing
  across.

Existing and distinct: chat conversation mute, per-person mute and
block, hidden replies (210) and context notes (165). None of those is
a per-post-conversation mute.
