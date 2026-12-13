import 'dart:convert';

import 'package:finance_app/data/tracker_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  test('makes a tracker with all four tabs and tags it', () async {
    final calls = <String>[];
    Map<String, dynamic>? created;
    Map<String, dynamic>? values;
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.host}${req.url.path}');
      if (req.url.path == '/drive/v3/files' && req.method == 'GET') return _json({'files': []});
      if (req.url.path == '/v4/spreadsheets' && req.method == 'POST') {
        created = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({'spreadsheetId': 'new-sheet'});
      }
      if (req.url.path.endsWith('/values:batchUpdate')) {
        values = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({});
      }
      if (req.url.path == '/drive/v3/files/new-sheet' && req.method == 'PATCH') return _json({'id': 'new-sheet'});
      return http.Response('unexpected', 404);
    });
    expect(await findOrCreateTracker(client), 'new-sheet');
    final tabs = [for (final s in created!['sheets'] as List) (s as Map)['properties']['title']];
    expect(tabs, ['Transactions', 'Rules', 'Credit Card', 'EMI']);
    final ranges = [for (final d in values!['data'] as List) (d as Map)['range']];
    expect(ranges, containsAll(['Transactions!A1:I1', 'Rules!A1:J', 'EMI!A1:P3']));
    expect(calls.last, startsWith('PATCH'));
  });

  test('uses the tracker it made before', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/drive/v3/files') {
        return _json({
          'files': [
            {'id': 'old-sheet'},
          ],
        });
      }
      return http.Response('unexpected', 404);
    });
    expect(await findOrCreateTracker(client), 'old-sheet');
  });

  test('still makes a sheet when the Drive API is off', () async {
    final client = MockClient((req) async {
      if (req.url.host == 'www.googleapis.com' && req.url.path.startsWith('/drive')) {
        return _json({
          'error': {'code': 403, 'message': 'Drive API has not been used'},
        }, 403);
      }
      if (req.url.path == '/v4/spreadsheets') return _json({'spreadsheetId': 'made'});
      return _json({});
    });
    expect(await findOrCreateTracker(client), 'made');
  });
}
