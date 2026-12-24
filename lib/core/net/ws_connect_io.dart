import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Opens [uri] with the sign-in in a header, where no access log records it.
WebSocketChannel? connectWithToken(Uri uri, String token) =>
    IOWebSocketChannel.connect(uri, headers: {'Authorization': 'Bearer $token'});
