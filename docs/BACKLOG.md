# Backlog

Deferred, well-scoped work items. Each item should have enough context to pick up cold.

---

## Agent: `selectedQuality` label-mismatch fallback

**Status:** Deferred (queued 2026-12-02)
**Area:** Agent (`pmvhavencli`)
**Effort:** ~1–2 h | **Risk:** Low–Medium (quality selection is central, so add tests)
**Depends on:** Agent rebuild + reinstall + restart (interrupts active downloads), plus a
`LUSTRECLI_REVISION` bump and app re-embed/DMG. **Deferred because downloads were running.**

### Context / problem

Downloads are Agent-owned. The app sends a `qualitySelector` (`provider` + `mediaKind`) and a
`preferredQualityLabel` (the label the user saw in the app's extraction pane). The Agent resolves the
source page itself and then matches the app's request against its own resolution in:

- `pmvhavencli/Sources/LustreAgent/AgentService.swift` → `selectedQuality(in:selector:preferredLabel:)`
  (~line 963), called from ~line 588:

```swift
guard var quality = selectedQuality(in: resolution, selector: active.qualitySelector, preferredLabel: active.preferredQualityLabel) else {
    throw AgentServiceError.noSelectedQuality   // "The requested quality was not available after resolving the source page."
}
```

```swift
private func selectedQuality(in resolution: ProviderResolution, selector: StableQualitySelector?, preferredLabel: String?) -> ResolvedQuality? {
    if let selector, selector.provider == resolution.provider {
        let candidates = resolution.qualities.filter { quality in
            quality.mediaKind == selector.mediaKind &&
            (selector.formatSelector == nil || quality.formatSelector == selector.formatSelector)
        }
        if let exact = candidates.first(where: { $0.label == preferredLabel }) { return exact }
        if let first = candidates.first { return first }
    }
    guard let preferredLabel = preferredLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !preferredLabel.isEmpty else {
        return resolution.qualities.first
    }
    return resolution.qualities.first { $0.label == preferredLabel }   // ← returns nil on label mismatch
}
```

If the app's `provider` does **not** equal the Agent's resolved provider, and the labels differ
(e.g. the app labels StreamCash's single media playlist `HLS` while the Agent labels it `master`,
or any provider whose labels drift), this returns `nil` → `noSelectedQuality` → the download fails
and nothing sticks in the queue.

Observed real failure (StreamCash, app build that sent `provider: "direct"`):

```
selector: {'provider': 'direct', 'mediaKind': 'hls'}   preferredLabel: "HLS"   assisted: no
→ failed: The requested quality was not available after resolving the source page.
```

**Interim mitigation already shipped (app-side, no Agent change):**
`PMVDL/PMVDL/AgentIntegration.swift`
- `LustreAgentProvider.identifier` maps `streamcash` → `streamCash`.
- `LustreAgentAssistedResolution.loopback` hands the Agent the exact resolved HLS URL for
  `.luluStream` and `.streamCash`, bypassing label matching entirely.

This works for app-initiated jobs but doesn't help other clients (web panel, cloud, watchlist, or
future providers whose labels drift), so the Agent-side fallback is still worth doing.

### Proposed change

In `selectedQuality`, after the exact-label lookup fails, fall back deterministically instead of
returning `nil`, while preserving genuine "requested quality not available" behavior:

1. If a `selector` is present, prefer the first quality whose `mediaKind == selector.mediaKind`
   (and `formatSelector` when provided).
2. Otherwise fall back to `resolution.qualities.first`.
3. Only surface `noSelectedQuality` when the resolution has **no** qualities at all (or when the
   caller explicitly requires an exact match — none do today).

Sketch:

```swift
private func selectedQuality(in resolution: ProviderResolution, selector: StableQualitySelector?, preferredLabel: String?) -> ResolvedQuality? {
    guard !resolution.qualities.isEmpty else { return nil }

    let label = preferredLabel?.trimmingCharacters(in: .whitespacesAndNewlines)

    if let selector, selector.provider == resolution.provider {
        let candidates = resolution.qualities.filter {
            $0.mediaKind == selector.mediaKind &&
            (selector.formatSelector == nil || $0.formatSelector == selector.formatSelector)
        }
        if let exact = candidates.first(where: { $0.label == label }) { return exact }
        if let first = candidates.first { return first }
    }

    if let label, !label.isEmpty {
        if let exact = resolution.qualities.first(where: { $0.label == label }) { return exact }
        // Provider mismatch / drifted label: fall back by media kind, then to the first quality.
        if let selector, let byKind = resolution.qualities.first(where: { $0.mediaKind == selector.mediaKind }) {
            return byKind
        }
    }
    return resolution.qualities.first
}
```

Notes:
- Consider whether to keep strictness for multi-quality providers. If you want to avoid silently
  downgrading a user's explicit quality choice, gate the fallback to `resolution.qualities.count == 1`
  **or** to `label` values in a small generic set (`HLS`, `master`, `stream`, `Video`, `MP4`).
  Pick one and document it.
- Log the fallback at `.notice` with provider + requested/given labels so drift is visible:
  e.g. `record(&job, level: .info, message: "Quality '\(label)' not found; using '\(chosen.label)'.")`.

### Tests

Add to `pmvhavencli/Tests/LustreCoreTests/` (mirror existing provider/resolver tests):
- Label mismatch with a **matching** provider → returns the single/first quality.
- Label mismatch with a **non-matching** provider (`direct` vs resolved `streamCash`) → returns the
  first quality instead of throwing `noSelectedQuality`.
- Multi-quality resolution with an unknown label → returns the first quality of the selector's
  media kind (or the first quality, per the chosen policy).
- Empty resolution → still throws `noSelectedQuality`.

### Rollout checklist

1. `pmvhavencli`: implement + `swift test` green (note: `AgentServiceTests.testFeedEndpointsExposeSitesAndRequestedPage`
   fails on the base commit — pre-existing `browserExtensionRequired`).
2. Commit to `pmvhavencli` and bump `LUSTRECLI_REVISION` in `pmvhavendownloader`.
3. Rebuild the Agent runtime (`swift build -c release`) and reinstall into
   `~/Library/Application Support/LustreStudioAgent/Runtime/<version>` (or re-embed via
   `scripts/embed-lustre-agent-runtime.sh` / `scripts/build-dmg.sh`).
4. Restart the LaunchAgent (this interrupts active downloads — do it when idle).
5. Re-verify with `./.build/out/Products/Release/lustre extract <url>` and an app download.
6. Remove the app-side `loopback` special-cases only if you want to rely on the Agent fallback;
   otherwise keep both (belt and suspenders).

### Acceptance criteria

- Requesting a quality label the Agent doesn't expose no longer fails the job when a usable
  quality exists for the requested media kind.
- Existing label-exact matches are unchanged.
- Only genuinely unusable resolutions surface `noSelectedQuality`.

### References

- App interim fix + session write-up: `docs/SESSION_2026_12_01_LPLAYGO_LULUSTREAM_MISROUTE_FIX.md`
- App file: `PMVDL/PMVDL/AgentIntegration.swift` (`loopback`, `LustreAgentProvider.identifier`)
- Agent commits: `e3ec3e5`, `081c12b`, `b3c362a`, `de4a8a9` (`pmvhavencli`)
