import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/web_session.dart';
import 'package:navivibe/core/web_site_server.dart';

void main() {
  String? of(String page) => siteServerUrl(Uri.parse(page));

  test('a hosted page signs in to its own origin', () {
    expect(of('https://music.example'), 'https://music.example');
    expect(of('https://music.example/'), 'https://music.example');
    expect(of('https://MUSIC.example/'), 'https://music.example');
    expect(of('http://music.example/'), 'http://music.example');
  });

  test('a non-default port stays, a default one does not', () {
    expect(of('https://music.example:8443/'), 'https://music.example:8443');
    expect(of('https://music.example:443/'), 'https://music.example');
    expect(of('http://192.0.2.7:8090/'), 'http://192.0.2.7:8090');
    expect(of('https://[2001:db8::7]:8443/'), 'https://[2001:db8::7]:8443');
  });

  test('path, query, fragment and user info are not part of the server', () {
    expect(of('https://music.example/listen/index.html?jam=ABC#/home'), 'https://music.example');
    expect(of('https://someone:secret@music.example/'), 'https://music.example');
  });

  test('the origin goes through the login URL builder unchanged', () {
    expect(WebSession.navidromeBase(of('https://music.example:8443/listen/')!), 'https://music.example:8443');
  });

  test('a local development page has no server behind it', () {
    expect(of('http://localhost:5000/'), isNull);
    expect(of('http://LOCALHOST/'), isNull);
    expect(of('http://127.0.0.1:8090/'), isNull);
    expect(of('http://[::1]:8090/'), isNull);
    // Only the exact names: these are ordinary hosts.
    expect(of('https://localhost.example/'), 'https://localhost.example');
    expect(of('https://my-localhost/'), 'https://my-localhost');
  });

  test('a page that did not come from a web server has no origin to use', () {
    expect(of('file:///C:/app/index.html'), isNull);
    expect(of('about:blank'), isNull);
    expect(of(''), isNull);
  });
}
