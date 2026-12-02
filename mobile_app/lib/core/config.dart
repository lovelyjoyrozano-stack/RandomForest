
import 'package:flutter/foundation.dart';

const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

const String _renderApiUrl =
    'https://cropwise-api-ohhx.onrender.com';

String get apiBaseUrl {
  if (_envBaseUrl.isNotEmpty) return _envBaseUrl;

  if (kIsWeb) {
    return _renderApiUrl;
  }

  if (defaultTargetPlatform == TargetPlatform.android) {
    return _renderApiUrl;
  }

  return 'http://127.0.0.1:8000';
}

const Duration requestTimeout = Duration(seconds: 20);
