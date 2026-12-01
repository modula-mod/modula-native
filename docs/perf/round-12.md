# Round 12: speed and memory, from reading the code

No Instruments run here (no device or Xcode on the box). Every claim below comes from reading the
code; numbers are budgets the code sets, not measurements. Check them on a device with the
`ModulaSignpost` intervals already in the app (`Launch`, `EnvironmentInit`, `LaunchToFeed`,
`ImageDecode`, `VideoAttach`).

## Launch path

| Found | Change |
|---|---|
| `ModuleRuntimeController.init` (built in `AppEnvironment.init`, before the first frame) decoded the bundled `manifests.json` twice, once as typed manifests and once as raw `JSONValue` keyed by id. The raw copy is only read when a module opens (integrity digest). | The raw JSON is decoded on first access (`manifestJSON` is now lazy; `manifestJSONByID` is pure and tested). |
| `refreshQuickActions()` ran on the first-frame path (`RootView.onAppear`), again from `bootstrapLaunch`'s deferred utility task, and on every foreground. Each call rebuilt the list and handed it to SpringBoard. | Removed from `onAppear`; the deferred task and foreground still refresh. The list is only re-set when its types or titles changed. |
| Already deferred (kept): catalogue load behind the boot gate with a 200 ms cap, cache trims, CallKit wiring, capability probe, `ModulaRuntimePreferences.apply` de-duplicated. | — |

## Memory

| Found | Change |
|---|---|
| Decoded-image cache: a flat 160 MB (large) + 40 MB (small) on every device. That's a big share of what a 3 GB phone gives a foreground app. Nothing was released in the background. | Limits scale with `physicalMemory`: 48/16 MB on ~2 GB, 96/32 MB on 3–4 GB, 140/40 MB on 6 GB and 180/48 MB above. On a memory warning and when entering the background, the large tier is dropped (feed photos re-decode from the disk cache, so there's no network) and avatars are kept. Purged keys become prefetchable again. |
| Feed video cells kept their `AVPlayer` and item (decoded buffers) attached while paused off-screen until the cell was destroyed. | Cells that own their controller give the player back to `ModulaPlayerPool` on disappear. The position is kept in memory (last 40), so scrolling back carries on. Reels and immersive cards with a host controller are unchanged. |
| Already handled (kept): `ModulaPlayerPool.drain()` on memory warning, `releasePrepared()` in the background. | — |

## Scrolling

| Found | Change |
|---|---|
| Home rows are already `ModulaEquatableRow`; Activity rows became Equatable in round 11. | — |
| Each Home row's `onAppear` called `prefetchAhead`, which did `firstIndex` over the whole feed (O(n²) across a long session). | Row positions are computed once per body pass. |
| Poll option bars (round 11) and the immersive audio progress bar used a `GeometryReader` per row. | `ModulaFractionFill`, an animatable `Shape`, fills its fraction with no extra layout pass. |
| Video posters weren't prefetched (only images), so video cards scrolled in grey. | Next-card video posters are prefetched under the same key and size the player uses. Round 11's prefetch budget applies. |
| Feed autoplay could flip between two half-visible videos on every 5% visibility step. | `FeedVideoHandoff.pick` adds hysteresis: the playing video continues until it drops below threshold − 0.1 or another is ≥ 0.2 more visible. |
| `SmartCropImage` keeps its `GeometryReader`: it needs the box size to crop, and it sits in a fixed frame, so it adds no extra pass. | Left as is. |

## Device checks

- Cold launch: compare the `EnvironmentInit` and `LaunchToFeed` signposts with main.
- Feed: scroll 200 posts with Allocations open. The `ModulaRemoteImageCache` total should stay under the tier limit, and video cells should drop `AVPlayerItem`s once off-screen.
- Background the app with Memory Graph and check that the large image tier empties and avatars stay.
- Two videos half on screen: playback shouldn't flip between them while you scroll slowly.
