import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/pocket_nas_api.dart';
import 'package:pocket_nas/services/pocket_nas_api_error.dart';

DioException _failure(DioExceptionType type, {Object? error, String url = 'http://192.168.1.20:8787/api/v1/login'}) {
  return DioException(requestOptions: RequestOptions(path: url), type: type, error: error, message: 'raw dio text');
}

String _message(DioException e) => PocketNasApiException.fromDio(e).message;

void main() {
  group('normalizeBaseUrl', () {
    test('keeps a complete address', () {
      expect(normalizeBaseUrl('http://192.168.1.20:8787'), 'http://192.168.1.20:8787');
      expect(normalizeBaseUrl('https://home.example.com'), 'https://home.example.com');
    });

    test('drops trailing slashes and whitespace', () {
      expect(normalizeBaseUrl('  http://nas.local:8787//  '), 'http://nas.local:8787');
    });

    test('adds http and the default port when only a host is typed', () {
      expect(normalizeBaseUrl('192.168.1.20'), 'http://192.168.1.20:8787');
      expect(normalizeBaseUrl('my-pc.local'), 'http://my-pc.local:8787');
    });

    test('adds http but keeps a typed port', () {
      expect(normalizeBaseUrl('192.168.1.20:9000'), 'http://192.168.1.20:9000');
    });

    test('does not add a port to an explicit scheme', () {
      expect(normalizeBaseUrl('http://nas.local'), 'http://nas.local');
    });

    test('leaves an empty value empty', () {
      expect(normalizeBaseUrl('   '), '');
    });
  });

  group('connection failures name the problem', () {
    test('timeout points at the PC, firewall and address', () {
      final text = _message(_failure(DioExceptionType.connectionTimeout));
      expect(text, contains('192.168.1.20:8787'));
      expect(text.toLowerCase(), contains('firewall'));
      expect(text.toLowerCase(), contains('same network'));
    });

    test('refused connection says Pocket NAS is not listening there', () {
      const refused = SocketException('Connection refused', osError: OSError('Connection refused', 61));
      final text = _message(_failure(DioExceptionType.connectionError, error: refused));
      expect(text.toLowerCase(), contains('refused'));
      expect(text.toLowerCase(), contains('running'));
    });

    test('Windows refused code is understood too', () {
      const refused = SocketException('x', osError: OSError('x', 10061));
      expect(_message(_failure(DioExceptionType.connectionError, error: refused)).toLowerCase(), contains('refused'));
    });

    test('no route on macOS mentions the Local Network permission', () {
      const noRoute = SocketException('No route to host', osError: OSError('No route to host', 65));
      final text = _message(_failure(DioExceptionType.connectionError, error: noRoute));
      expect(text.toLowerCase(), contains('local network'));
      expect(text.toLowerCase(), contains('firewall'));
    });

    test('unknown host says the address was not found', () {
      const lookup = SocketException('Failed host lookup: nas.local', osError: OSError('nodename nor servname provided', 8));
      final text = _message(_failure(DioExceptionType.connectionError, error: lookup, url: 'http://nas.local:8787/x'));
      expect(text.toLowerCase(), contains("can't find"));
      expect(text, contains('nas.local'));
    });

    test('a bad certificate is explained', () {
      expect(_message(_failure(DioExceptionType.badCertificate, url: 'https://x.example/api')).toLowerCase(), contains('certificate'));
    });

    test('an answer from the server still wins over the type', () {
      final e = DioException(
        requestOptions: RequestOptions(path: 'http://h/x'),
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: RequestOptions(path: 'http://h/x'), statusCode: 401, data: {'error': 'invalid credentials'}),
      );
      expect(_message(e), 'invalid credentials');
    });

    test('other errors keep their own text', () {
      expect(_message(_failure(DioExceptionType.unknown)), 'raw dio text');
    });
  });
}
