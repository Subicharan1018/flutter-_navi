import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/theme.dart';
import 'package:navivibe/models/artist.dart';
import 'package:navivibe/models/search_results.dart';
import 'package:navivibe/providers/library_provider.dart';
import 'package:navivibe/providers/settings_provider.dart';
import 'package:navivibe/screens/artist_screen.dart';
import 'package:navivibe/screens/stats/widgets/top_lists.dart';
import 'package:navivibe/services/subsonic_service.dart';
import 'package:navivibe/widgets/cover_art.dart';

class _Search extends Fake implements SubsonicService {
  @override
  Future<SearchResults> search(String query) async => const SearchResults(
    artists: [
      Artist(id: 'other', name: 'Echo Chamber'),
      Artist(id: 'second', name: 'ECHO'),
    ],
  );
}

class _Observer extends NavigatorObserver {
  MaterialPageRoute<void>? destination;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) destination = route as MaterialPageRoute<void>;
  }
}

void main() {
  for (final portrait in [true, false]) {
    testWidgets(portrait ? 'Top Artists portrait opens indexed artist' : 'Top Artists name opens exact search match', (tester) async {
      final observer = _Observer();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            artistCoverUrlProvider.overrideWith((ref, name) async => null),
            artistIdsByNameProvider.overrideWithValue(const AsyncData({'wave': 'first'})),
            subsonicServiceProvider.overrideWithValue(_Search()),
          ],
          child: ThemeTokens(
            tokens: AppThemeTokens.fallback,
            child: MaterialApp(
              navigatorObservers: [observer],
              home: const Scaffold(
                body: TopArtistsCard(artists: [
                  {'artist': 'Wave', 'play_count': 10},
                  {'artist': 'Echo', 'play_count': 5},
                ]),
              ),
            ),
          ),
        ),
      );
      await tester.tap(portrait ? find.byType(CoverArt).first : find.text('Echo'));
      // Inspect the pushed page without loading its independent music providers.
      final page = observer.destination!.builder(tester.element(find.byType(TopArtistsCard))) as ArtistScreen;
      expect(page.artistId, portrait ? 'first' : 'second');
      expect(page.name, portrait ? 'Wave' : 'Echo');
    });
  }
}
