# Feed browser multi-tab support — design plan

**Status:** Proposed, not implemented  
**Date:** 2026-12-09  
**Area:** App feed browser (`PornHubBrowserView.swift`, `FeedView.swift`)  
**Effort:** Medium | **Risk:** Medium (WebKit ownership and lifecycle)

## Goal

Let Cmd-click, middle-click, `target="_blank"`, and the custom Control-click menu
open same-site links in additional tabs inside the Feed browser, similar to a
normal browser. Cross-site links remain blocked by the existing
`URLTrustPolicy` + `FeedBrowserSite.allows` policy.

## Current architecture

- `PornHubBrowserWebView.makeNSView` creates exactly one
  `PornHubContextMenuWebView` (a `WKWebView` subclass).
- `PornHubBrowserViewModel` owns one page's URL/title/progress/detected items and
  a weak reference to that web view.
- `PornHubBrowserChrome` shows one title pill and the extract/current-page
  actions.
- Navigation is restricted in the coordinator's
  `webView(_:decidePolicyFor:decisionHandler:)`; the custom right-click menu is
  driven by injected JavaScript and a `viddlContext` message handler.
- `PornHubContextMenuWebView.menu(for:)` suppresses the native menu.

## Proposed design

### 1. Tab state and container model

Keep `PornHubBrowserViewModel` as the object that `FeedView` and the chrome
observe, but move per-page UI state into tabs:

```swift
struct FeedBrowserTab: Identifiable {
    let id = UUID()
    var currentURL: URL?
    var pageTitle: String
    var estimatedProgress = 0.0
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var detectedItems: [FeedItem] = []
}
```

The model publishes `tabs` and `activeTabID`, keeps non-published maps for each
tab's `WKWebView` and pending URL, and forwards `currentURL`, `pageTitle`,
`isLoading`, `canGoBack`, and `canGoForward` from the active tab. Keep `site`
global: all tabs stay on the same feed-site allow-list.

Maintain a non-empty tab invariant. Closing the last tab opens a fresh home tab
rather than leaving an empty browser.

### 2. Web-view host

Replace the single `WKWebView` returned by the representable with an `NSView`
host that owns one `WKWebView` per tab:

- Create web views lazily with the existing configuration, user scripts,
  `PornHubContextMenuWebView`, and coordinator.
- Use `WKWebsiteDataStore.default()` for every tab so cookies/login state is
  shared.
- Keep all tab web views as subviews, with `isHidden = true` for inactive tabs,
  so history, video position, and page state survive tab switches.
- Only rebuild the subview hierarchy when the tab set or active tab changes; use
  a cheap signature rather than every progress tick.
- On close, stop loading, remove the subview, invalidate KVO, and remove the
  `viddlContext` script-message handler so the web view deallocates.
- Avoid mutating `@Published` state inside `makeNSView`/`updateNSView`; register
  web views in non-published storage and defer initial state sync.

### 3. Navigation policy

Add a pure, unit-testable helper:

```swift
enum FeedBrowserNavigationDecision {
    case allow
    case cancel
    case openTab(foreground: Bool)
}
```

Rules:

- Allow only `http`/`https` URLs passing `URLTrustPolicy.isAllowed` and
  `site.allows(url)`.
- Cmd-click → **background** tab.
- Cmd+Shift-click → **foreground** tab.
- Middle click (`buttonNumber == 2`) → background tab.
- `target="_blank"` / `window.open` → foreground tab through
  `WKUIDelegate.webView(_:createWebViewWith:for:windowFeatures:)`.
- In `decidePolicyFor`, return `.allow` for new-window actions and let
  `createWebViewWith` create the tab once. This avoids duplicate tabs.
- Set `webView.uiDelegate` to the coordinator.

### 4. Control-click

On macOS Control-click is a right-click. The existing custom context menu gets
an **Open in New Tab** action using the already-resolved target URL, so the
literal Control-click flow is covered alongside Cmd/middle-click.

### 5. Tab strip UI

Add a compact horizontal strip to `PornHubBrowserChrome` above the navigation
row:

- One pill per tab with a site icon, truncated page title, close button, and
  active accent styling.
- `+` button opens a fresh home tab.
- `ScrollViewReader` scrolls the active tab into view.
- Disable close on the last tab or replace it with a fresh home tab.

### 6. Lifecycle and policy

- Changing the feed site resets to a single home tab for the new site.
- `Extract Current Page`, `Open in Library`, downloaded badges, and session
  sync continue to use the active tab and the shared cookie store.
- Do not persist tabs across app restarts (privacy).
- Each tab is a full WebKit page; consider a soft cap around 8–10 tabs.

## Files

- `PMVDL/PMVDL/Feed/PornHubBrowserView.swift` — tab model, host view, navigation
  policy, `WKUIDelegate`, tab strip, context-menu action.
- `PMVDL/PMVDL/Feed/FeedView.swift` — tab model wiring, new-tab closure,
  site-reset behavior.
- `PMVDL/PMVDLTests/PornHubBrowserTests.swift` — tab open/close/selection and
  navigation-policy tests.

## Verification

- Debug build and targeted `PornHubBrowserTests`.
- Manual Cmd-click, Cmd+Shift-click, middle-click, `target="_blank"`,
  Control-click menu action, tab switching/closing, shared login state,
  downloaded badges per tab, and site switching.
