import 'dart:async';
import 'package:http/http.dart' as http;
import '../lib/core/services/resilient_http_client.dart';
class FakeClient extends http.BaseClient {
  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;
  FakeClient(this.handler);
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => handler(request);
}
void check(bool ok, String message) { if (!ok) throw StateError(message); }
Future<void> main() async {
  final url=Uri.parse('https://fixture.invalid/rest/v1/rpc/app_restaurant_tables');
  var calls=0;
  final read=ResilientHttpClient(sharedClient:FakeClient((request) async {
    calls++;
    await Future<void>.delayed(const Duration(seconds:6));
    return http.StreamedResponse(Stream.value('[ ]'.codeUnits),200);
  }));
  check(read.deadlineFor(url)==const Duration(seconds:15),'table deadline');
  check(read.deadlineFor(Uri.parse('https://fixture.invalid/rest/v1/menu_items'))==const Duration(seconds:5),'ordinary request unchanged');
  final response=await read.post(url,body:'{"p_action":"list"}');
  check(response.statusCode==200 && calls==1,'6 second table read must succeed once');
  read.close();
  calls=0;
  final write=ResilientHttpClient(sharedClient:FakeClient((_) async {
    calls++;
    return http.StreamedResponse(Stream.value('{}'.codeUnits),504);
  }));
  final failed=await write.post(url,body:'{"p_action":"save"}');
  check(failed.statusCode==504 && calls==1,'ambiguous write must never retry');
  write.close();
  print('PASS: 6s table read accepted; table writes not retried; normal deadline unchanged');
}
