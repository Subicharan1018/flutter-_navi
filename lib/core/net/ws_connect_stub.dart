import 'package:web_socket_channel/web_socket_channel.dart';

/// A browser cannot put headers on a WebSocket: null means "use the address".
WebSocketChannel? connectWithToken(Uri uri, String token) => null;
