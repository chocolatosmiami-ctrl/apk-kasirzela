import 'package:http/http.dart' as http;
import '../lib/core/services/resilient_http_client.dart';
class FixtureClient extends http.BaseClient {
 int calls=0;
 @override Future<http.StreamedResponse> send(http.BaseRequest request)async {calls++;await Future<void>.delayed(const Duration(seconds:6));return http.StreamedResponse(Stream.value('{}'.codeUnits),200);}
}
Future<void> main()async{
 final transport=FixtureClient();final client=ResilientHttpClient(sharedClient:transport);
 final uri=Uri.parse('https://fixture.invalid/rest/v1/rpc/sync_qr_food_order_v1');
 if(client.deadlineFor(uri)!=const Duration(seconds:30)||ResilientHttpClient.safeRead('POST',uri))throw StateError('QR deadline/nonretry policy');
 if(client.deadlineFor(Uri.parse('https://fixture.invalid/rest/v1/menu_items'))!=const Duration(seconds:5))throw StateError('other deadline changed');
 final r=await client.post(uri,body:'{}');if(r.statusCode!=200||transport.calls!=1)throw StateError('slow QR response');client.close();
 print('PASS slow QR sync6s accepted once;30s bound; ordinary requests5s; write no automatic retries');
}
