import 'dart:async';

import 'package:dio/dio.dart';
import 'package:get/get.dart' hide FormData;
import 'constants.dart';

typedef TokenRefreshCallback =
    Future<void> Function(String accessToken, String? refreshToken);
typedef SessionExpiredCallback = Future<void> Function();

class ApiClient extends GetxService {
  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient() => _instance;

  late Dio dio;
  String? _token;
  String? _refreshToken;
  Future<bool>? _refreshInFlight;

  TokenRefreshCallback? onTokensRefreshed;
  SessionExpiredCallback? onSessionExpired;

  static const _publicAuthPaths = <String>[
    '/auth/login',
    '/auth/register',
    '/auth/refresh',
    '/auth/logout',
    '/auth/forgot-password',
    '/auth/reset-password',
    '/auth/verify-email',
  ];

  ApiClient._internal() {
    dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 60),
        sendTimeout: const Duration(seconds: 60),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.data is FormData) {
            options.headers.remove('Content-Type');
            options.headers.remove('content-type');
            options.contentType = Headers.multipartFormDataContentType;
          }
          if (_token != null && !options.headers.containsKey('Authorization')) {
            options.headers['Authorization'] = 'Bearer $_token';
          }
          return handler.next(options);
        },
        onError: (DioException e, handler) async {
          final status = e.response?.statusCode;
          final path = e.requestOptions.path;
          final isPublicAuth = _publicAuthPaths.any((p) => path.endsWith(p));
          final alreadyRetried = e.requestOptions.extra['_retried'] == true;

          if (status == 401 && !isPublicAuth && !alreadyRetried) {
            if (_refreshToken != null && _refreshToken!.isNotEmpty) {
              final refreshed = await _attemptRefresh();
              if (refreshed && _token != null) {
                try {
                  final opts = e.requestOptions;
                  opts.headers['Authorization'] = 'Bearer $_token';
                  opts.extra['_retried'] = true;
                  final retryResponse = await dio.fetch(opts);
                  return handler.resolve(retryResponse);
                } catch (retryError) {
                  if (retryError is DioException) {
                    return handler.next(retryError);
                  }
                }
              }
            }
            if (_token != null) {
              await onSessionExpired?.call();
            }
          }
          return handler.next(e);
        },
      ),
    );
  }

  Future<bool> _attemptRefresh() async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!;
    }
    final completer = Completer<bool>();
    _refreshInFlight = completer.future;
    try {
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: dio.options.baseUrl,
          connectTimeout: dio.options.connectTimeout,
          receiveTimeout: dio.options.receiveTimeout,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
        ),
      );
      final resp = await refreshDio.post(
        '/auth/refresh',
        data: {'refresh_token': _refreshToken},
      );
      final data = resp.data;
      if (data is Map && data['access_token'] is String) {
        final newAccess = data['access_token'] as String;
        final newRefresh = data['refresh_token'] as String? ?? _refreshToken;
        _token = newAccess;
        _refreshToken = newRefresh;
        await onTokensRefreshed?.call(newAccess, newRefresh);
        completer.complete(true);
        return true;
      }
      completer.complete(false);
      return false;
    } catch (_) {
      completer.complete(false);
      return false;
    } finally {
      _refreshInFlight = null;
    }
  }

  void setToken(String? token) {
    _token = token;
  }

  void setTokens(String? accessToken, {String? refreshToken}) {
    _token = accessToken;
    _refreshToken = refreshToken;
  }

  String getErrorMessage(dynamic error) {
    if (error is DioException) {
      if (error.response?.data != null && error.response?.data is Map) {
        final data = error.response!.data as Map;
        if (data.containsKey('detail')) {
          return data['detail'].toString();
        }
        if (data.containsKey('message')) {
          return data['message'].toString();
        }
      }
      return error.message ?? "Network error occurred";
    }
    return error.toString();
  }
}
