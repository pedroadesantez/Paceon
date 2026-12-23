import 'package:supabase_flutter/supabase_flutter.dart';

typedef JsonRow = Map<String, dynamic>;

extension TypedRpc on SupabaseClient {
  /// Calls a database function that returns a table.
  Future<List<JsonRow>> rows(String function, [Map<String, dynamic>? params]) async =>
      List<JsonRow>.from(await rpc<dynamic>(function, params: params));
}
