import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/account_api.dart';

/// 서버 교재 여러 권을 몇 권씩 동시에 받는다. 다음에 받을 책은 그때그때 [urgency] 가 작은 것부터 고르고,
/// 학생이 연 책([hurry])은 줄을 서지 않고 바로 받는다.
class BookDownloads extends ChangeNotifier {
  BookDownloads({
    required this.fetch,
    required this.store,
    required this.urgency,
    this.retryAfter = const Duration(seconds: 1),
  });

  final Future<List<int>> Function(ServerBook book, void Function(int bytes) onBytes) fetch;
  final Future<void> Function(ServerBook book, List<int> file) store;
  final int Function(ServerBook book) urgency;
  final Duration retryAfter;

  /// 동시에 받는 권수. 서버까지의 길(Tailscale)은 한 번에 하나씩 받을 때 가장 느리다.
  static const int lanes = 3;

  final List<ServerBook> _queue = [];
  final Map<String, int> _got = {};
  List<Future<void>> _running = [];
  Object? _error;

  int total = 0, done = 0;

  /// 받고 있는 책이 얼마나 왔는지 (0~1). 아직 차례가 아니면 0.
  double progressOf(ServerBook b) => b.bytes <= 0 ? 0 : ((_got[b.id] ?? 0) / b.bytes).clamp(0.0, 1.0);

  /// 모두 받을 때까지. 연결이 끊기면 남은 책은 그만두고 그 오류를 던진다. 한 권만 잘못됐으면 나머지는 다 받고 던진다.
  Future<void> run(List<ServerBook> books) async {
    _queue
      ..clear()
      ..addAll(books);
    _got.clear();
    _error = null;
    total = books.length;
    done = 0;
    _running = [for (var i = 0; i < lanes; i++) _lane()];
    while (_running.isNotEmpty) {
      final now = _running;
      _running = []; // 기다리는 동안 hurry 가 더할 수 있다
      await Future.wait(now);
    }
    _queue.clear();
    _got.clear();
    if (_error case final e?) throw e;
  }

  /// 줄 서 있는 책이면 지금 바로 받는다.
  void hurry(String id) {
    final i = _queue.indexWhere((b) => b.id == id);
    if (i >= 0) _running.add(_one(_queue.removeAt(i)));
  }

  Future<void> _lane() async {
    while (_queue.isNotEmpty) {
      var best = 0;
      for (var i = 1; i < _queue.length; i++) {
        if (urgency(_queue[i]) < urgency(_queue[best])) best = i;
      }
      await _one(_queue.removeAt(best));
    }
  }

  Future<void> _one(ServerBook b) async {
    try {
      await store(b, await _fetch(b));
      done++;
    } on ApiError catch (e) {
      // 402: 그사이 이용권이 끝났다, 404: 그사이 내려간 교재. 나머지는 계속 받는다
      if (e.status == 402 || e.status == 404) return;
      _error = e;
      _queue.clear();
    } catch (e) {
      debugPrint('book ${b.id}: $e');
      _error ??= e;
    } finally {
      _got.remove(b.id);
      notifyListeners();
    }
  }

  Future<List<int>> _fetch(ServerBook b) async {
    void onBytes(int n) {
      _got[b.id] = n;
      notifyListeners();
    }

    try {
      return await fetch(b, onBytes);
    } on ApiError catch (e) {
      if (e.status != 0) rethrow;
      await Future<void>.delayed(retryAfter); // 잠깐 끊긴 것이면 한 번 더
      return fetch(b, onBytes);
    }
  }
}
