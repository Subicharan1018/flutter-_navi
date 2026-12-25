/// The server a browser page signs in to: the site it was opened from.
///
/// The hosted site passes Navidrome's paths through on its own origin (see
/// `tool/web/server/Caddyfile`), so scheme, host and port of [page] are the
/// server address; its path is not. Returns null when nothing sits behind the
/// page: a local development host, or a page no web server sent. The sign-in
/// then asks for an address.
String? siteServerUrl(Uri page) {
  if ((page.scheme != 'https' && page.scheme != 'http') || page.host.isEmpty) return null;
  if (const {'localhost', '127.0.0.1', '::1'}.contains(page.host)) return null;
  return page.origin;
}
