# Aorta Webviews, Sidebar Views & Custom Editors

`aorta.webview` is the native extension webview engine. It models panels, sidebar views,
and custom editors as plain owned Blood data (`std.Storable`) and renders extension HTML
into native UI blocks without embedding a browser or JavaScript runtime.

## Webview host

`WebviewHost` is an in-memory registry of `WebviewPanel`, `ViewProvider`, and
`CustomEditorRegistration` values.

- `create_panel(id, view_type, title, kind, options)` creates a `Panel`, `SidebarView`,
  or `CustomEditor`. Shortcuts: `create_webview_panel`, `create_sidebar_view`,
  `create_custom_editor_panel`.
- `register_view_provider(view_id, title, panel_id)` binds a sidebar view id to a
  `SidebarView` panel. `view_provider` and `provider_for_panel` look registrations up.
- `register_custom_editor(view_type, display_name, selectors, priority, panel_id)`
  registers file selectors such as `*.md`, `.md`, `md`, or `README.md`.
  `resolve_custom_editor(filename_or_ext)` picks the matching registration; `Default`
  priority beats `Option`, and registration order breaks ties.
- `set_html(id, raw)` sanitizes and stores the panel markup using the panel's
  `enable_scripts` setting. `set_title`, `set_state_json`, and `state_json` manage panel
  metadata.
- `reveal(id)` makes a panel visible and active, deactivating other panels of the same
  kind. `hide(id)` clears markup, state, and queues unless `retain_context_when_hidden`
  is set. `dispose(id)` removes the panel and any view provider or custom editor bound
  to it.
- `post_message(id, payload)` queues host-to-webview messages in `outbox`;
  `receive_message(id, payload)` queues webview-to-host messages in `inbox`.
  `drain_outbox` and `drain_inbox` take and clear each queue independently.

`WebviewOptions` controls `enable_scripts`, `retain_context_when_hidden`,
`local_resource_roots`, and `csp_source`. `csp_header()` builds the matching
Content-Security-Policy string; scripts are `'none'` unless enabled.

## CSP and resource URI sandbox

`as_webview_uri(local_path, allowed_roots)` accepts an absolute path confined to one
of the authorized roots and returns a percent-encoded
`aorta-webview-resource://local/...` URI. Paths containing `..`, percent-encoded
traversal or separators, control characters, relative paths, or prefix-confusable
paths outside a root are rejected with a `WebviewError`. `WebviewHost.resource_uri`
applies the same check using a panel's `local_resource_roots`.

`sanitize_html(raw_html, allow_scripts)` removes `<script>` elements and `on*` event
handlers when scripts are disabled, strips `javascript:`, `vbscript:`, and dangerous
data URLs from URL attributes in all modes, and drops comments, `iframe`, `object`,
`embed`, `svg`, `srcdoc`, and similar embedding markup. Attribute values are re-quoted
and escaped.

## Native HTML blocks

`parse_html_blocks(html)` converts extension HTML into `Vec<HtmlBlock>` for direct
native drawing. It supports headings `h1`-`h6`, paragraphs, inline `strong`/`b`,
`em`/`i`, `code`, links, ordered and unordered lists, `pre`/`code` blocks with
`language-*` or `data-lang` hints, blockquotes, buttons with `data-cmd`, tables with
header and body cells, horizontal rules, images, and `<br>`. Script, style, and
embedded-document contents are skipped, HTML entities are decoded, and dangerous
URLs are dropped defensively. Block payloads live in flat `HtmlBlock` fields
(`text`, `spans`, `href`, `command`, `src`, `alt`, `lang`, `rows`).

## Native tests

```sh
blood check mods/webview --db db/w19-webview
blood test mods/webview --engine native --db db/w19-webview
```
