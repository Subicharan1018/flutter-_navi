import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;

// The browser owns its connection pool (and speaks HTTP/2 itself).
HttpClientAdapter createPooledAdapter() => Dio().httpClientAdapter;

http.Client createPooledClient() => http.Client();
