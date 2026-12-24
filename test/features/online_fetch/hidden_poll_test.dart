// The queue sheet's 3 s refresh waits while nobody can see the app.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/features/online_fetch/data/fetch_queue_models.dart';
import 'package:navivibe/features/online_fetch/data/online_fetch_api.dart';
import 'package:navivibe/features/online_fetch/logic/fetch_queue_providers.dart';
import 'package:navivibe/features/online_fetch/logic/online_fetch_providers.dart';
import 'package:navivibe/services/app_notifier.dart';

class _Api extends Fake implements OnlineFetchApi {
  int asked = 0;
  @override
  Future<FetchQueue> queue() async {
    asked++;
    return const FetchQueue(items: []);
  }
}

void main() {
  test('nothing is asked while the app is hidden', () async {
    final was = AppNotifier.isHidden;
    final pace = FetchQueueController.pollEvery;
    addTearDown(() {
      AppNotifier.isHidden = was;
      FetchQueueController.pollEvery = pace;
    });
    FetchQueueController.pollEvery = const Duration(milliseconds: 10);
    var hidden = true;
    AppNotifier.isHidden = () => hidden;
    final api = _Api();
    final container = ProviderContainer(overrides: [onlineFetchApiProvider.overrideWithValue(api)]);
    addTearDown(container.dispose);
    final sub = container.listen(fetchQueueProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(api.asked, 1, reason: 'only the first load; before: one every 3 s');
    hidden = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(api.asked, greaterThan(1));
    sub.close();
  });
}
