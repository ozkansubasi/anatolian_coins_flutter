import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/locale_provider.dart';
import '../../models/story.dart';
import '../articles/articles_api.dart';

/// Yayındaki bütün hikâyeler (`GET /v1/stories?lang=`, API 1.35.0). Dil değişince yeniden çekilir.
final storiesProvider = FutureProvider.autoDispose<List<Story>>((ref) async {
  final lang = ref.watch(localeProvider).languageCode;
  final response = await ref.watch(apiClientProvider).dio.get('/stories', queryParameters: {'lang': lang});
  final data = response.data['data'];
  return data is List ? data.map(Story.tryParse).whereType<Story>().toList() : const [];
});

/// Tek hikâye: günün hikâyesiyse eldeki yanıttan (ek istek yok), değilse listeden. Bulunamazsa null.
final storyProvider = FutureProvider.autoDispose.family<Story?, int>((ref, id) async {
  final today = ref.watch(featuredArticleProvider).valueOrNull?.story;
  if (today != null && today.id == id) return today;
  final all = await ref.watch(storiesProvider.future);
  return all.where((s) => s.id == id).firstOrNull;
});
