import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/settings/settings_provider.dart';

/// Apple'ın puan penceresini (StoreKit) doğru anda ister; yalnız iOS (NT-261227-02271074).
///
/// Kurallar (App Store İnceleme Kuralları 5.6.1): kendi ön sorumuz ya da penceremiz YOK, pencereyi
/// sistem çizer ve gösterip göstermeyeceğine o karar verir (365 günde en çok 3). İstek yalnız
/// kullanıcı bir işi BİTİRİNCE yapılır, hiçbir zaman açılışta değil:
/// - tarama sonucundan açtığı sikke sayfasını kapatınca,
/// - üçüncü farklı yazıyı okuyup kapatınca.
/// İki istek arasında en az [minGap] geçer.
class ReviewPrompt {
  ReviewPrompt(
    this._prefs, {
    Future<void> Function()? request,
    bool? supported,
    DateTime Function()? now,
  })  : _request = request ?? _requestFromStore,
        _supported = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS),
        _now = now ?? DateTime.now;

  static const lastAskedKey = 'review_prompt_last_asked_v1';
  static const readArticlesKey = 'review_prompt_read_articles_v1';
  static const minGap = Duration(days: 122);
  static const articlesNeeded = 3;

  /// Bundan kısa açık kalan yazı okunmuş sayılmaz.
  static const minReadTime = Duration(seconds: 20);

  final SharedPreferences _prefs;
  final Future<void> Function() _request;
  final bool _supported;
  final DateTime Function() _now;

  static Future<void> _requestFromStore() async {
    final review = InAppReview.instance;
    if (await review.isAvailable()) await review.requestReview();
  }

  Future<void> scanCoinClosed() => _ask();

  Future<void> articleClosed(int articleId, Duration openFor) async {
    if (!_supported || openFor < minReadTime) return;
    final read = {...?_prefs.getStringList(readArticlesKey), '$articleId'};
    if (read.length < articlesNeeded) {
      await _prefs.setStringList(readArticlesKey, read.toList());
      return;
    }
    if (await _ask()) await _prefs.remove(readArticlesKey);
  }

  Future<bool> _ask() async {
    if (!_supported) return false;
    final last = _prefs.getInt(lastAskedKey);
    final now = _now();
    if (last != null && now.difference(DateTime.fromMillisecondsSinceEpoch(last)) < minGap) return false;
    // Önce yazılır: iki olay üst üste gelirse pencere iki kez istenmez.
    await _prefs.setInt(lastAskedKey, now.millisecondsSinceEpoch);
    try {
      await _request();
    } catch (e) {
      debugPrint('[ReviewPrompt] $e');
    }
    return true;
  }
}

final reviewPromptProvider = Provider<ReviewPrompt>((ref) => ReviewPrompt(ref.watch(sharedPreferencesProvider)));
