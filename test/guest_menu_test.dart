import 'package:diet_time/features/authentication/presentation/otp_auth_controller.dart';
import 'package:diet_time/app/router/app_router.dart';
import 'package:go_router/go_router.dart';
import 'dart:async';

import 'package:diet_time/features/language/presentation/language_controller.dart';
import 'package:diet_time/features/menu/data/guest_menu_repository.dart';
import 'package:diet_time/features/menu/data/meal_detail_repository.dart';
import 'package:diet_time/features/menu/domain/guest_home_models.dart';
import 'package:diet_time/features/menu/presentation/browse_menu_screen.dart';
import 'package:diet_time/features/menu/presentation/meal_detail_viewer.dart';
import 'package:diet_time/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

GuestMenuResponse _orderedBrowsingMenu(
  String code,
  DateTime date, {
  bool arabic = false,
  bool includeLunch = true,
}) {
  final fixture = _fixtureJson()['data'] as Map<String, dynamic>;
  final template =
      ((fixture['menuFixtures'] as List).first as Map)['slots'] as List;
  final base = Map<String, dynamic>.from(template.first as Map);
  final meal = Map<String, dynamic>.from((base['meals'] as List).first as Map);
  final types = [
    ('TYPE_C', 'Dinner', 'العشاء', 30),
    ('TYPE_D', 'Snack', 'وجبة خفيفة', 30),
    if (includeLunch) ('TYPE_B', 'Lunch', 'الغداء', 20),
    ('TYPE_A', 'AM Meal', 'وجبة صباحية', 10),
  ];
  return GuestMenuResponse.fromJson({
    'data': {
      'planId': 'plan-1',
      'planCode': code,
      'date': date.toIso8601String(),
      'slots': [
        for (var i = 0; i < types.length; i++)
          {
            ...base,
            'id': 'browse-slot-${types[i].$1}',
            'displayOrder': i,
            'mealTime': {
              'id': 'unchanged-id-${types[i].$1}',
              'code': types[i].$1,
              'name': arabic ? types[i].$3 : types[i].$2,
              'displayOrder': types[i].$4,
            },
            'meals': [
              {
                ...meal,
                'id': 'browse-meal-${types[i].$1}',
                'name': '${types[i].$2} dish',
              },
            ],
          },
      ],
    },
  });
}

void main() {
  for (final today in [
    DateTime(2026, 12, 31),
    DateTime(2027, 1, 1),
    DateTime(2027, 12, 30),
    DateTime(2027, 1, 31),
    DateTime(2027, 2, 28),
    DateTime(2028, 2, 28),
    DateTime(2028, 2, 29),
  ]) {
    for (final days in [7, 14]) {
      testWidgets('dashboard preserves $days API dates from $today', (
        tester,
      ) async {
        final response = _rollingHome(today, days);
        final repository = _FakeGuestMenuRepository(
          response,
          // Missing menus must not collapse the date selector.
          menuBuilder: (code, date) =>
              GuestMenuResponse.empty(planCode: code, date: date),
        );
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: TextButton(
                  onPressed: () => context.push('/menu'),
                  child: const Text('Open rollover menu'),
                ),
              ),
            ),
            GoRoute(
              path: '/menu',
              builder: (_, _) => const BrowseMenuScreen(fromDashboard: true),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              menuNowProvider.overrideWithValue(
                () => DateTime.utc(
                  today.year,
                  today.month,
                  today.day,
                ).subtract(const Duration(hours: 3)),
              ),
              guestMenuRepositoryProvider.overrideWithValue(repository),
              otpAuthControllerProvider.overrideWith(() => _MenuTestAuth(true)),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        );
        await tester.tap(find.text('Open rollover menu'));
        await tester.pumpAndSettle();
        expect(repository.calls.single.date, today);
        expect(repository.menuCalls.single.date, today);
        final scroller = tester.widget<ListView>(
          find.byKey(const ValueKey('guestDateScroller')),
        );
        expect(scroller.childrenDelegate.estimatedChildCount, days * 2 - 1);
        // Build the final lazy card, verifying the complete date (including year).
        scroller.controller!.jumpTo(
          scroller.controller!.position.maxScrollExtent,
        );
        await tester.pumpAndSettle();
        final last = today.add(Duration(days: days - 1));
        final lastCard = find.byKey(
          ValueKey('guest-date-${last.toIso8601String()}'),
        );
        expect(lastCard, findsOneWidget);
        await tester.tap(lastCard);
        await _load(tester);
        expect(repository.menuCalls.last.date, last);
        expect(
          tester
              .widget<ListView>(find.byKey(const ValueKey('guestDateScroller')))
              .childrenDelegate
              .estimatedChildCount,
          days * 2 - 1,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('missing meal nutrients remain unavailable rather than zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      _detailViewerApp(
        meal: GuestMeal.fromJson({
          'id': 'missing',
          'name': 'Meal',
          'mealTime': {'name': 'Snack'},
          'nutrition': {'protein': 6.8},
        }),
        locale: const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    final grid = find.byKey(const ValueKey('mealNutritionGrid'));
    expect(
      find.descendant(of: grid, matching: find.text('—')),
      findsNWidgets(3),
    );
    expect(
      find.descendant(of: grid, matching: find.text('6.8g')),
      findsOneWidget,
    );
    expect(find.text('0g'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('meal image and nutrition adapt to a $width phone', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _detailViewerApp(
          meal: _detailMeal(
            id: 'responsive',
            name: 'Cookies',
            mealTime: 'Snack',
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      final image = tester.getSize(
        find.byKey(const ValueKey('mealDetailHeroImage')),
      );
      expect(image.width / image.height, closeTo(16 / 9, .01));
      expect(find.text('Nutrition per portion'), findsOneWidget);
      expect(find.textContaining('Per serving:'), findsNothing);
      final grid = find.byKey(const ValueKey('mealNutritionGrid'));
      final tiles = find.descendant(of: grid, matching: find.byType(FittedBox));
      expect(tiles, findsNWidgets(4));
      final first = tester.getTopLeft(tiles.at(0));
      final third = tester.getTopLeft(tiles.at(2));
      expect(third.dy, width == 390 ? first.dy : greaterThan(first.dy));
      expect(find.byKey(const ValueKey('allergensSection')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final language in ['en', 'ar']) {
    testWidgets(
      'configured meal-type order overrides slot order and names in $language',
      (tester) async {
        await _useTallSurface(tester);
        final repository = _FakeGuestMenuRepository(
          _response(),
          menuBuilder: (code, date) =>
              _orderedBrowsingMenu(code, date, arabic: language == 'ar'),
        );
        await tester.pumpWidget(
          _app(repository: repository, locale: Locale(language)),
        );
        await _load(tester);
        final positions = [
          for (final code in ['TYPE_A', 'TYPE_B', 'TYPE_C', 'TYPE_D'])
            tester.getCenter(find.byKey(ValueKey('guest-filter-$code'))).dx,
        ];
        for (var i = 1; i < positions.length; i++) {
          expect(
            language == 'ar'
                ? positions[i] < positions[i - 1]
                : positions[i] > positions[i - 1],
            isTrue,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final selected in ['TYPE_A', 'TYPE_B']) {
    testWidgets(
      'date switch preserves valid type or selects first available after $selected disappears',
      (tester) async {
        await _useTallSurface(tester);
        final repository = _FakeGuestMenuRepository(
          _response(),
          menuBuilder: (code, date) =>
              _orderedBrowsingMenu(code, date, includeLunch: date.day != 26),
        );
        await tester.pumpWidget(_app(repository: repository));
        await _load(tester);
        await tester.tap(find.byKey(ValueKey('guest-filter-$selected')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('guest-date-2026-07-26T00:00:00.000')),
        );
        await _load(tester);
        final chip = tester.widget<ChoiceChip>(
          find.descendant(
            of: find.byKey(const ValueKey('guest-filter-TYPE_A')),
            matching: find.byType(ChoiceChip),
          ),
        );
        expect(chip.selected, isTrue);
        expect(find.text('AM Meal dish'), findsOneWidget);
        expect(repository.menuCalls.last.date, DateTime(2026, 7, 26));
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final scenario in ['today', 'unpublished', 'friday']) {
    testWidgets(
      'dashboard date uses Qatar rolling calendar and preserves $scenario availability',
      (tester) async {
        final now = scenario == 'friday'
            ? DateTime.utc(2026, 11, 5, 22)
            : DateTime.utc(2026, 10, 30, 22);
        final today = scenario == 'friday'
            ? DateTime(2026, 11, 6)
            : DateTime(2026, 10, 31);
        final repository = _FakeGuestMenuRepository(
          _rollingHome(today, 7),
          unavailableDate: scenario == 'today' ? null : today,
          menuBuilder: (code, date) => scenario == 'unpublished'
              ? GuestMenuResponse.empty(planCode: code, date: date)
              : GuestMenuResponse(
                  data: GuestMenuData(
                    planId: 'plan-1',
                    planCode: code,
                    date: date,
                    slots: _menuResponse(
                      code,
                      DateTime(2026, 7, 25),
                    ).data.slots,
                  ),
                  errors: const [],
                ),
        );
        final router = GoRouter(
          initialLocation: '/date-test',
          routes: [
            GoRoute(
              path: '/date-test',
              builder: (context, state) => Scaffold(
                body: TextButton(
                  onPressed: () => context.push('/menu', extra: 'dashboard'),
                  child: const Text('Open menu'),
                ),
              ),
            ),
            GoRoute(
              path: '/menu',
              builder: (context, state) =>
                  BrowseMenuScreen(fromDashboard: state.extra == 'dashboard'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              menuNowProvider.overrideWithValue(() => now),
              guestMenuRepositoryProvider.overrideWithValue(repository),
              otpAuthControllerProvider.overrideWith(() => _MenuTestAuth(true)),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        );
        await tester.tap(find.text('Open menu'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('backToDashboard')), findsNothing);
        expect(find.byKey(const ValueKey('guestStartPlan')), findsOneWidget);
        expect(repository.calls.first.date, today);
        expect(repository.calls.length, scenario == 'today' ? 1 : 2);
        expect(repository.menuCalls.single.date, today);
        final day = find.byKey(
          ValueKey('guest-date-${today.toIso8601String()}'),
        );
        expect(day, findsOneWidget);
        final ink = find.descendant(of: day, matching: find.byType(InkWell));
        expect(tester.widget<InkWell>(ink).onTap, isNotNull);
        final container = find.descendant(
          of: day,
          matching: find.byType(AnimatedContainer),
        );
        expect(
          (tester.widget<AnimatedContainer>(container).decoration
                  as BoxDecoration)
              .color,
          const Color(0xFF00674E),
        );
        // The API's entire rolling window survives unavailable-menu fallback.
        final scroller = tester.widget<ListView>(
          find.byKey(const ValueKey('guestDateScroller')),
        );
        expect(
          scroller.childrenDelegate.estimatedChildCount,
          13,
        ); // seven days plus separators
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final entry in [(true, true), (false, true), (true, false)]) {
    testWidgets(
      'dashboard return requires both origin and authentication: $entry',
      (tester) async {
        final repository = _FakeGuestMenuRepository(
          GuestHomeResponse.fromJson(_fixtureJson()),
        );
        final router = GoRouter(
          initialLocation: '/dashboard-test',
          routes: [
            GoRoute(
              path: '/dashboard-test',
              builder: (context, state) => Scaffold(
                body: TextButton(
                  onPressed: () => context.push(
                    AppRoutes.menu,
                    extra: entry.$2 ? 'dashboard' : null,
                  ),
                  child: const Text('Open existing menu'),
                ),
              ),
            ),
            GoRoute(
              path: AppRoutes.menu,
              builder: (context, state) =>
                  BrowseMenuScreen(fromDashboard: state.extra == 'dashboard'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              guestMenuRepositoryProvider.overrideWithValue(repository),
              otpAuthControllerProvider.overrideWith(
                () => _MenuTestAuth(entry.$1),
              ),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        );
        await tester.tap(find.text('Open existing menu'));
        await tester.pumpAndSettle();
        expect(find.byType(BrowseMenuScreen), findsOneWidget);
        expect(find.byKey(const ValueKey('guestStartPlan')), findsOneWidget);
        expect(find.byKey(const ValueKey('backToDashboard')), findsNothing);
        final reads = repository.calls.length;
        if (entry.$1 && entry.$2) {
          await tester.tap(find.byKey(const ValueKey('guestMenuBack')));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(find.text('Open existing menu'), findsOneWidget);
        expect(router.canPop(), isFalse);
        expect(repository.calls.length, reads);
      },
    );
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('home and menu models parse their separate payloads', () {
    final home = GuestHomeResponse.fromJson(_fixtureJson());
    final menu = _menuResponse('PLN_CLASSIC', DateTime(2026, 7, 25));

    expect(home.data.weeklyCalendar.first.date, DateTime(2026, 7, 25));
    expect(home.data.mealPlans.first.slots, isEmpty);
    expect(menu.data.meals.first.nutrition.fiber, isNull);
  });

  test('home slots remain metadata while menu slots contain meals', () {
    final home = GuestHomeResponse.fromJson(_nestedFixtureJson());
    final menu = _menuResponse('PLN_CLASSIC', DateTime(2026, 7, 25));

    expect(home.data.mealPlans.single.name, 'Balanced Living');
    expect(home.data.mealPlans.single.slots.single.mealTime.code, 'BREAKFAST');
    expect(menu.data.meals.first.name, 'Oatmeal Banana');
    expect(menu.data.meals.first.mealTime.name, 'Breakfast');
    expect(menu.data.meals.first.nutrition.calories, 522);
  });

  test('meal details parse optional ingredients and micronutrients', () {
    final detail = MealDetailData.fromJson({
      'fullDescription': 'Complete meal description.',
      'primaryImageUrl': 'https://cdn.example.com/detail.jpg',
      'nutrition': {'fiberGrams': 4, 'sodiumMg': 343},
      'ingredients': [
        {'name': 'Olive oil', 'quantity': 10, 'unit': 'ml'},
      ],
      'allergens': [
        {'code': 'EGG', 'name': 'Egg', 'level': 'MAY_CONTAIN'},
      ],
    });

    expect(detail.ingredients.single.name, 'Olive oil');
    expect(detail.fiberGrams, 4);
    expect(detail.sodiumMg, 343);
    expect(detail.allergens, ['Egg']);
    expect(detail.allergenLevels['Egg'], 'MAY_CONTAIN');
  });

  test('absolute media URLs are not prefixed', () {
    const url = 'https://cdn.example.com/meal.jpg';
    expect(resolveMediaUrl(url), url);
    expect(resolveMediaUrl('/media/meal.jpg'), contains('/media/meal.jpg'));
  });

  testWidgets('guest menu renders API hero, selectors, dates, and meals', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    expect(find.text('Meal Plan'), findsOneWidget);
    expect(find.text('Classic'), findsWidgets);
    expect(find.text('PLN_CLASSIC'), findsWidgets);
    expect(find.text('Oatmeal Banana'), findsOneWidget);
    expect(find.text('Breakfast'), findsWidgets);
    expect(
      find.byKey(const ValueKey('guest-plan-PLN_CLASSIC')),
      findsOneWidget,
    );
    expect(repository.calls.single.language, 'en');
    expect(repository.menuCalls, hasLength(1));
    expect(repository.menuCalls.single.planCode, 'PLN_CLASSIC');
    expect(repository.events, ['home', 'menu']);
  });

  testWidgets('plan selector uses compact one-line accessible chips', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final planChip = find.byKey(const ValueKey('guest-plan-PLN_CLASSIC'));
    final size = tester.getSize(planChip);
    expect(size.width, inInclusiveRange(150, 230));
    expect(size.height, lessThanOrEqualTo(73));
    expect(find.text('PLN_CLASSIC'), findsOneWidget);
    expect(
      find.descendant(of: planChip, matching: find.text('PLN_CLASSIC')),
      findsNothing,
    );
    final planName = tester.widget<Text>(
      find.descendant(of: planChip, matching: find.text('Classic')),
    );
    expect(planName.maxLines, 1);
    expect(planName.softWrap, isFalse);
    expect(planName.overflow, TextOverflow.ellipsis);
    expect(tester.getSemantics(planChip).label, 'Select Classic meal plan');
  });

  testWidgets('hero keeps full text and places its image directionally', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());

    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final title = tester.widget<Text>(
      find.byKey(const ValueKey('guestHeroTitle')),
    );
    final description = tester.widget<Text>(
      find.byKey(const ValueKey('guestHeroDescription')),
    );
    final header = find.byKey(const ValueKey('guestMealPlanHeader'));
    final image = find.byKey(const ValueKey('guestHeroImage'));
    expect(title.maxLines, 2);
    expect(title.overflow, TextOverflow.visible);
    expect(description.maxLines, 3);
    expect(
      tester.getCenter(image).dx,
      greaterThan(tester.getCenter(header).dx),
    );

    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar')),
    );
    await _load(tester);
    expect(image, findsOneWidget);
    expect(tester.getSize(image).width, greaterThan(0));
    expect(tester.getCenter(image).dx, lessThan(tester.getCenter(header).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone layout displays two meal cards in each row', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final firstCard = find.byKey(const ValueKey('guest-meal-meal-1'));
    final secondCard = find.byKey(const ValueKey('guest-meal-meal-2'));
    expect(firstCard, findsOneWidget);
    expect(secondCard, findsOneWidget);
    expect(tester.getTopLeft(firstCard).dy, tester.getTopLeft(secondCard).dy);
    expect(
      tester.getTopLeft(firstCard).dx,
      lessThan(tester.getTopLeft(secondCard).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a meal opens details at the tapped meal', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-meal-meal-2')));
    await tester.pumpAndSettle();

    expect(find.byType(MealDetailViewer), findsOneWidget);
    expect(find.byKey(const ValueKey('meal-detail-meal-2')), findsOneWidget);
    expect(find.text('SNACK / DESSERT'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('mealDetailPageIndicator')))
          .label,
      '2 / 2',
    );
    expect(
      find.byKey(const ValueKey('mealDetailImagePlaceholder')),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('meal-detail-meal-2')),
        matching: find.text('Allergens'),
      ),
      findsOneWidget,
    );
    expect(find.text('Contains Egg'), findsOneWidget);
    expect(find.bySemanticsLabel('Contains Egg'), findsOneWidget);
    expect(find.textContaining('Fiber'), findsOneWidget);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('meal detail swipes locally and closes without losing menu', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-meal-meal-1')));
    await tester.pumpAndSettle();
    expect(find.text('BREAKFAST'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('mealDetailPageView')),
      const Offset(-650, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('SNACK / DESSERT'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('mealDetailPageIndicator')))
          .label,
      '2 / 2',
    );
    expect(repository.calls, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('mealDetailClose')));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailViewer), findsNothing);
    expect(find.byKey(const ValueKey('guest-filter-ALL')), findsOneWidget);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('system back closes meal details and preserves menu state', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-meal-meal-1')));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailViewer), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(MealDetailViewer), findsNothing);
    expect(find.byType(BrowseMenuScreen), findsOneWidget);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('tapped meal opens at its index and close preserves menu state', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final card = find.byKey(const ValueKey('guest-meal-meal-2'));
    await tester.ensureVisible(card);
    final scrollController = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final offsetBeforeOpen = scrollController.offset;
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(find.byType(MealDetailViewer), findsOneWidget);
    final viewer = tester.widget<MealDetailViewer>(
      find.byType(MealDetailViewer),
    );
    expect(viewer.initialIndex, 1);
    expect(viewer.meals, hasLength(2));
    expect(find.bySemanticsLabel('2 / 2'), findsOneWidget);
    expect(repository.calls, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('mealDetailClose')));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailViewer), findsNothing);
    expect(scrollController.offset, closeTo(offsetBeforeOpen, .1));
    expect(repository.calls, hasLength(1));
  });

  testWidgets('meal detail swipe updates the page without an API request', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final card = find.byKey(const ValueKey('guest-meal-meal-1'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('1 / 2'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('2 / 2'), findsOneWidget);
    expect(find.text('Protein Bite'), findsWidgets);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('meal detail shows premium empty states and back closes it', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final card = find.byKey(const ValueKey('guest-meal-meal-1'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('mealDetailImagePlaceholder')),
      findsWidgets,
    );
    final firstDetail = find.byKey(const ValueKey('meal-detail-meal-1'));
    expect(
      find.descendant(of: firstDetail, matching: find.text('Ingredients')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: firstDetail,
        matching: find.text('No ingredient information available.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: firstDetail, matching: find.text('Allergens')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: firstDetail,
        matching: find.text('No allergens recorded.'),
      ),
      findsNothing,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailViewer), findsNothing);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('meal detail follows Arabic RTL direction', (tester) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar')),
    );
    await _load(tester);

    final card = find.byKey(const ValueKey('guest-meal-meal-1'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(
      Directionality.of(tester.element(find.byType(MealDetailViewer))),
      TextDirection.rtl,
    );
    expect(repository.calls, hasLength(1));
  });

  testWidgets('meal preview image and expandable description work in RTL', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final meal = _detailMeal(
      id: 'image-meal',
      name: 'Long Preview Meal',
      mealTime: 'Dinner',
      imageUrl: 'https://cdn.example.com/meal.jpg',
      description:
          'A deliberately longer meal description that provides useful '
          'information about flavors, preparation, ingredients and texture '
          'while remaining expandable inside the preview.',
    );

    await tester.pumpWidget(
      _detailViewerApp(meal: meal, locale: const Locale('en')),
    );
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('mealDetailHeroImage'))).width,
      greaterThan(0),
    );
    expect(find.text('Read more'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('mealDescriptionToggle')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('mealDescriptionToggle')));
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('mealDescription')))
          .maxLines,
      isNull,
    );

    await tester.pumpWidget(
      _detailViewerApp(meal: meal, locale: const Locale('ar')),
    );
    await tester.pump();
    expect(
      Directionality.of(tester.element(find.byType(MealDetailViewer))),
      TextDirection.rtl,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('mealDetailHeroImage'))).width,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('optional meal detail request is cached once per meal', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final detailRepository = _FakeMealDetailRepository();
    final meals = [
      _detailMeal(
        id: '11111111-1111-4111-8111-111111111111',
        name: 'First Meal',
        mealTime: 'Breakfast',
      ),
      _detailMeal(
        id: '22222222-2222-4222-8222-222222222222',
        name: 'Second Meal',
        mealTime: 'Lunch',
      ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mealDetailRepositoryProvider.overrideWithValue(detailRepository),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: MealDetailViewer(meals: meals, initialIndex: 0),
        ),
      ),
    );
    await _load(tester);
    expect(detailRepository.calls, [meals.first.id]);
    final firstDetail = find.byKey(
      const ValueKey('meal-detail-11111111-1111-4111-8111-111111111111'),
    );
    expect(
      find.descendant(of: firstDetail, matching: find.text('Ingredients')),
      findsOneWidget,
    );
    expect(find.text('Olive oil'), findsNothing);
    await tester.tap(
      find.descendant(of: firstDetail, matching: find.text('Ingredients')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Olive oil'), findsOneWidget);
    expect(find.textContaining('10 ml'), findsNothing);
    expect(find.text('Ingredient 9'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('showAllIngredients')));
    await tester.pumpAndSettle();
    expect(find.text('Ingredient 9'), findsOneWidget);
    expect(find.text('May contain Egg'), findsOneWidget);
    expect(find.bySemanticsLabel('May contain Egg'), findsOneWidget);
    expect(find.text('Contains Milk'), findsOneWidget);
    expect(find.text('Traces of Sesame'), findsOneWidget);
    expect(
      tester
          .widget<Chip>(find.byKey(const ValueKey('allergen-contains-Milk')))
          .backgroundColor,
      const Color(0xFFFFE5DF),
    );
    expect(
      tester
          .widget<Chip>(find.byKey(const ValueKey('allergen-mayContain-Egg')))
          .backgroundColor,
      const Color(0xFFFFF1CF),
    );
    expect(
      tester
          .widget<Chip>(find.byKey(const ValueKey('allergen-traces-Sesame')))
          .backgroundColor,
      const Color(0xFFFFEADB),
    );

    await tester.tap(
      find.descendant(of: firstDetail, matching: find.text('Ingredients')),
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      find.descendant(of: firstDetail, matching: find.text('Ingredient 9')),
      findsNothing,
    );
    await tester.tap(
      find.descendant(of: firstDetail, matching: find.text('Ingredients')),
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('Ingredient 9'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('mealDetailPageView')),
      const Offset(-650, 0),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('mealDetailPageView')),
      const Offset(650, 0),
    );
    await tester.pumpAndSettle();

    expect(detailRepository.calls, [meals.first.id, meals.last.id]);
  });

  testWidgets('complete filter panel pins while hero and plans scroll away', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final stickyPanel = find.byKey(const ValueKey('guestStickyFilterPanel'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    final initialPanelTop = tester.getTopLeft(stickyPanel).dy;
    expect(initialPanelTop, greaterThan(0));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();

    final pinnedTop = tester.getTopLeft(stickyPanel).dy;
    expect(pinnedTop, closeTo(0, 1));
    expect(
      find.byKey(const ValueKey('guestWeeklyMenuHeading')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('guestMealPlanHeader')), findsNothing);
    expect(find.byKey(const ValueKey('guest-plan-PLN_CLASSIC')), findsNothing);
    expect(repository.calls, hasLength(1));
  });

  testWidgets('date selector remains horizontally scrollable while sticky', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final json = _fixtureJson();
    final data = json['data']! as Map<String, dynamic>;
    final calendar = data['weeklyCalendar']! as List<dynamic>;
    for (var day = 27; day <= 31; day++) {
      calendar.add({
        'date': '2026-07-$day',
        'dayNumber': day,
        'dayName': 'Day $day',
        'shortDayName': 'D$day',
        'isToday': false,
        'isSelected': false,
        'isAvailable': true,
      });
    }
    final repository = _FakeGuestMenuRepository(
      GuestHomeResponse.fromJson(json),
    );
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
    await tester.pumpAndSettle();

    final dateScroller = find.byKey(const ValueKey('guestDateScroller'));
    final controller = tester.widget<ListView>(dateScroller).controller!;
    expect(controller.offset, 0);
    await tester.drag(dateScroller, const Offset(-260, 0));
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(0));
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('guestStickyFilterPanel')))
          .dy,
      closeTo(0, 1),
    );
  });

  testWidgets('meal chips remain usable without moving the sticky panel', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);
    final scrollView = find.byType(CustomScrollView);
    await tester.drag(scrollView, const Offset(0, -800));
    await tester.pumpAndSettle();

    final panel = find.byKey(const ValueKey('guestStickyFilterPanel'));
    final panelTop = tester.getTopLeft(panel).dy;
    final verticalOffset = tester
        .widget<CustomScrollView>(scrollView)
        .controller!
        .offset;
    final chipScroller = find.byKey(const ValueKey('guestMealTypeScroller'));
    await tester.drag(chipScroller, const Offset(-180, 0));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-filter-SNACK')),
    );
    await tester.tap(find.byKey(const ValueKey('guest-filter-SNACK')));
    await tester.pump();

    expect(find.text('Protein Bite'), findsOneWidget);
    expect(tester.getTopLeft(panel).dy, closeTo(panelTop, 1));
    expect(
      tester.widget<CustomScrollView>(scrollView).controller!.offset,
      closeTo(verticalOffset, 1),
    );
  });

  testWidgets('plan refresh preserves pinned scroll position', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _DeferredGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.drag(
      find.byKey(const ValueKey('guestPlanScroller')),
      const Offset(-220, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await tester.pump();
    final scrollView = find.byType(CustomScrollView);
    await tester.drag(scrollView, const Offset(0, -800));
    await tester.pump();
    final controller = tester.widget<CustomScrollView>(scrollView).controller!;
    final offsetWhileLoading = controller.offset;
    final panelTop = tester
        .getTopLeft(find.byKey(const ValueKey('guestStickyFilterPanel')))
        .dy;
    expect(
      find.byKey(const ValueKey('guestMealResultsLoading')),
      findsOneWidget,
    );

    repository.completePlanRequest(
      0,
      _planResponse(
        planCode: 'PLN_KETO',
        heroTitle: 'Keto response',
        mealName: 'Keto API Meal',
      ),
    );
    await _load(tester);

    expect(controller.offset, greaterThan(0));
    expect(controller.offset, greaterThan(offsetWhileLoading * .50));
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('guestStickyFilterPanel')))
          .dy,
      closeTo(panelTop, 1),
    );
  });

  testWidgets('menu has one vertical scroller and no nested-scroll overflow', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    expect(find.byType(CustomScrollView), findsOneWidget);
    final listViews = tester.widgetList<ListView>(find.byType(ListView));
    expect(listViews, isNotEmpty);
    expect(
      listViews.every((list) => list.scrollDirection == Axis.horizontal),
      isTrue,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arabic sticky panel stays pinned with large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar'), textScale: 1.4),
    );
    await _load(tester);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
    await tester.pumpAndSettle();

    final panel = find.byKey(const ValueKey('guestStickyFilterPanel'));
    expect(tester.getTopLeft(panel).dy, closeTo(0, 1));
    expect(Directionality.of(tester.element(panel)), TextDirection.rtl);
    expect(find.text('قائمة هذا الأسبوع'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unconfigured calendar dates remain selectable', (tester) async {
    await _useTallSurface(tester);
    final json = _fixtureJson();
    final data = json['data']! as Map<String, dynamic>;
    final calendar = data['weeklyCalendar']! as List<dynamic>;
    (calendar[1] as Map<String, dynamic>)['isAvailable'] = false;
    final repository = _FakeGuestMenuRepository(
      GuestHomeResponse.fromJson(json),
    );
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    final dateCard = find.byKey(
      const ValueKey('guest-date-2026-07-26T00:00:00.000'),
    );
    final inkWell = tester.widget<InkWell>(
      find.descendant(of: dateCard, matching: find.byType(InkWell)),
    );
    expect(inkWell.onTap, isNotNull);
    await tester.tap(dateCard);
    await tester.pumpAndSettle();
    expect(repository.menuCalls.last.date, DateTime(2026, 7, 26));
  });

  testWidgets('guest menu renders the new nested meal-plan response', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(
      GuestHomeResponse.fromJson(_nestedFixtureJson(includeImages: false)),
    );
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    expect(find.text('Balanced Living'), findsWidgets);
    expect(find.text('Oatmeal Banana'), findsOneWidget);
    expect(find.text('Breakfast'), findsWidgets);
    expect(find.byKey(const ValueKey('guest-meal-meal-1')), findsOneWidget);
  });

  testWidgets('plan selection requests its code and preserves request state', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-plan-PLN_KETO')),
    );
    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await _load(tester);
    expect(repository.calls, hasLength(2));
    expect(repository.calls.last.planCode, 'PLN_KETO');
    expect(repository.calls.last.language, 'en');
    expect(repository.calls.last.date, DateTime(2026, 7, 25));
    expect(repository.menuCalls.last.planCode, 'PLN_KETO');
    expect(repository.menuCalls.last.language, 'en');
    expect(repository.menuCalls.last.date, DateTime(2026, 7, 25));
    expect(find.text('Keto Omelette'), findsOneWidget);
    expect(find.text('Oatmeal Banana'), findsNothing);

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-date-2026-07-26T00:00:00.000')),
    );
    await tester.tap(
      find.byKey(const ValueKey('guest-date-2026-07-26T00:00:00.000')),
    );
    await _load(tester);
    expect(repository.calls, hasLength(3));
    expect(find.text('Keto Chicken'), findsOneWidget);
    expect(find.text('Keto Omelette'), findsNothing);

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-filter-LUNCH')),
    );
    await tester.tap(find.byKey(const ValueKey('guest-filter-LUNCH')));
    await _load(tester);
    expect(repository.calls, hasLength(3));
    expect(find.text('Keto Chicken'), findsOneWidget);
  });

  testWidgets('plan selection loads only the meal-results area', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _DeferredGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('guestMealResultsLoading')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('guestStickyFilterPanel')),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);

    repository.completePlanRequest(
      0,
      _planResponse(
        planCode: 'PLN_KETO',
        heroTitle: 'Keto response',
        mealName: 'Keto API Meal',
      ),
    );
    await _load(tester);

    expect(find.byKey(const ValueKey('guestMealResultsLoading')), findsNothing);
  });

  testWidgets(
    'selected plan and repeated in-flight taps do not request twice',
    (tester) async {
      await _useTallSurface(tester);
      final repository = _DeferredGuestMenuRepository(_response());
      await tester.pumpWidget(_app(repository: repository));
      await _load(tester);

      await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_CLASSIC')));
      expect(repository.calls, hasLength(1));

      await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
      await tester.pump();
      expect(repository.calls, hasLength(2));

      repository.completePlanRequest(
        0,
        _planResponse(
          planCode: 'PLN_KETO',
          heroTitle: 'Keto response',
          mealName: 'Keto API Meal',
        ),
      );
      await _load(tester);
      expect(find.text('Keto Omelette'), findsOneWidget);
    },
  );

  testWidgets('latest selected plan response wins', (tester) async {
    await _useTallSurface(tester);
    final repository = _DeferredGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_CLASSIC')));
    await tester.pump();
    expect(repository.calls, hasLength(3));

    repository.completePlanRequest(
      1,
      _planResponse(
        planCode: 'PLN_CLASSIC',
        heroTitle: 'Latest Classic Hero',
        mealName: 'Latest Classic Meal',
      ),
    );
    await _load(tester);
    repository.completePlanRequest(
      0,
      _planResponse(
        planCode: 'PLN_KETO',
        heroTitle: 'Stale Keto Hero',
        mealName: 'Stale Keto Meal',
      ),
    );
    await _load(tester);

    expect(find.text('Latest Classic Hero'), findsWidgets);
    expect(find.text('Oatmeal Banana'), findsOneWidget);
    expect(find.text('Keto Omelette'), findsNothing);
  });

  testWidgets('slower previous menu cannot replace latest date', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _DeferredMenuGuestRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('guest-date-2026-07-26T00:00:00.000')),
    );
    await tester.pump();
    expect(repository.menuCalls, hasLength(3));

    repository.completeMenuRequest(
      1,
      _menuResponse('PLN_KETO', DateTime(2026, 7, 26)),
    );
    await _load(tester);
    repository.completeMenuRequest(
      0,
      _menuResponse('PLN_KETO', DateTime(2026, 7, 25)),
    );
    await _load(tester);

    expect(find.text('Keto Chicken'), findsOneWidget);
    expect(find.text('Keto Omelette'), findsNothing);
  });

  testWidgets('failed plan request shows compact retry for the same code', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _DeferredGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.tap(find.byKey(const ValueKey('guest-plan-PLN_KETO')));
    await tester.pump();
    repository.failPlanRequest(0);
    await _load(tester);

    expect(find.text('Unable to load this meal plan.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(repository.calls, hasLength(3));
    expect(repository.calls.last.planCode, 'PLN_KETO');
  });

  testWidgets('Snack / Dessert is not truncated on cards or filter chips', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);
    expect(find.byIcon(Icons.apple_outlined), findsNothing);
    expect(find.byIcon(Icons.cookie_outlined), findsWidgets);

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-filter-SNACK')),
    );
    final chipLabel = tester.widget<Text>(find.text('Snack / Dessert').first);
    expect(chipLabel.maxLines, 1);
    expect(chipLabel.softWrap, isFalse);

    await tester.binding.setSurfaceSize(const Size(390, 1400));
    await tester.pump();
    final badge = find.byKey(const ValueKey('guest-meal-time-meal-2'));
    await tester.ensureVisible(badge);
    expect(badge, findsOneWidget);
    expect(tester.getSize(badge).width, greaterThan(92));
    expect(tester.takeException(), isNull);
  });

  test('SNACK_DESSERT and SNACK normalize to the same code', () {
    expect(normalizeMealTimeCode(' snack_dessert '), 'SNACK');
    expect(normalizeMealTimeCode('snack'), 'SNACK');
  });

  testWidgets('Arabic meal-time labels fit without clipping', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final json = _fixtureJson();
    final data = json['data']! as Map<String, dynamic>;
    final menus = data['menuFixtures']! as List<dynamic>;
    final firstMenu = menus.first as Map<String, dynamic>;
    final slots = firstMenu['slots']! as List<dynamic>;
    final snackSlot = slots[1] as Map<String, dynamic>;
    (snackSlot['mealTime']! as Map<String, dynamic>)['name'] =
        'وجبة خفيفة / حلوى';
    final repository = _FakeGuestMenuRepository(
      GuestHomeResponse.fromJson(json),
      menuBuilder: (planCode, date) =>
          _menuResponseFromJson(json, planCode, date),
    );
    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar')),
    );
    await _load(tester);

    final badge = find.byKey(const ValueKey('guest-meal-time-meal-2'));
    expect(badge, findsOneWidget);
    expect(tester.getSize(badge).width, lessThanOrEqualTo(150));
    expect(tester.takeException(), isNull);
  });

  testWidgets('snack filter includes SNACK_DESSERT meals locally', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-filter-SNACK')),
    );
    await tester.tap(find.byKey(const ValueKey('guest-filter-SNACK')));
    await _load(tester);

    expect(repository.calls, hasLength(1));
    expect(find.text('Protein Bite'), findsOneWidget);
    expect(find.text('Oatmeal Banana'), findsNothing);
  });

  testWidgets('404-style empty menu displays localized empty state', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(
      _response(),
      menuBuilder: (planCode, date) =>
          GuestMenuResponse.empty(planCode: planCode, date: date),
    );
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    expect(repository.calls, hasLength(1));
    expect(find.text('No meals available for this plan.'), findsOneWidget);
    expect(find.text('Try another date or meal category.'), findsOneWidget);
  });

  testWidgets('widget rebuild does not repeat the initial request', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(repository.calls, hasLength(1));
  });

  testWidgets('manual pull-to-refresh makes exactly one additional request', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(repository.calls, hasLength(2));
  });

  testWidgets('language change makes one request and preserves page state', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar')),
    );
    await _load(tester);

    expect(repository.calls, hasLength(2));
    expect(repository.calls.last.language, 'ar');
    expect(
      Directionality.of(tester.element(find.byType(BrowseMenuScreen))),
      TextDirection.rtl,
    );
  });

  testWidgets('top language selector changes locale and reloads API once', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(_languageAwareApp(repository: repository));
    await _load(tester);

    expect(find.byKey(const ValueKey('guestLanguageSelector')), findsOneWidget);
    expect(repository.calls, hasLength(1));
    expect(repository.calls.single.language, 'en');

    await tester.tap(find.byKey(const ValueKey('guestLanguageSelector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guest-language-ar')));
    await _load(tester);

    expect(repository.calls, hasLength(2));
    expect(repository.calls.last.language, 'ar');
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('preferredLanguage'), 'ar');
    expect(
      Directionality.of(tester.element(find.byType(BrowseMenuScreen))),
      TextDirection.rtl,
    );
  });

  testWidgets('local filtering preserves source data and stable meal element', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final response = _response();
    final repository = _FakeGuestMenuRepository(response);
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);
    final originalElement = tester.element(
      find.byKey(const ValueKey('guest-meal-meal-1')),
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('guest-filter-BREAKFAST')),
    );
    await tester.tap(find.byKey(const ValueKey('guest-filter-BREAKFAST')));
    await _load(tester);

    expect(repository.calls, hasLength(1));
    expect(
      tester.element(find.byKey(const ValueKey('guest-meal-meal-1'))),
      same(originalElement),
    );
    expect(repository.menuCalls, hasLength(1));
  });

  testWidgets('API failure displays retry and retry repeats the request', (
    tester,
  ) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(
      _response(),
      failuresRemaining: 1,
    );
    await tester.pumpWidget(_app(repository: repository));
    await _load(tester);

    expect(find.text('Unable to load the menu.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await _load(tester);
    expect(repository.calls, hasLength(2));
    expect(find.text('Oatmeal Banana'), findsOneWidget);
  });

  testWidgets('Arabic mode requests Arabic and applies RTL', (tester) async {
    await _useTallSurface(tester);
    final repository = _FakeGuestMenuRepository(_response());
    await tester.pumpWidget(
      _app(repository: repository, locale: const Locale('ar')),
    );
    await _load(tester);

    expect(repository.calls.single.language, 'ar');
    expect(repository.menuCalls.single.language, 'ar');
    expect(
      Directionality.of(tester.element(find.byType(BrowseMenuScreen))),
      TextDirection.rtl,
    );
    await tester.tap(find.byKey(const ValueKey('guest-meal-meal-1')));
    await tester.pumpAndSettle();
    expect(
      Directionality.of(tester.element(find.byType(MealDetailViewer))),
      TextDirection.rtl,
    );
    expect(repository.calls, hasLength(1));
  });
}

Future<void> _load(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _useTallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(800, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

GuestHomeResponse _rollingHome(DateTime start, int days) {
  final json = _fixtureJson();
  (json['data'] as Map<String, dynamic>)['weeklyCalendar'] = [
    for (var offset = 0; offset < days; offset++)
      {
        'date': start.add(Duration(days: offset)).toIso8601String(),
        'dayNumber': start.add(Duration(days: offset)).day,
        'dayName': 'Day $offset',
        'shortDayName': 'D$offset',
        'isToday': offset == 0,
        'isSelected': offset == 0,
        'isAvailable':
            start.add(Duration(days: offset)).weekday != DateTime.friday,
      },
  ];
  return GuestHomeResponse.fromJson(json);
}

Widget _app({
  required GuestMenuRepository repository,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) {
  return ProviderScope(
    overrides: [guestMenuRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(
      locale: locale,
      builder: textScale == 1
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const BrowseMenuScreen(),
    ),
  );
}

Widget _languageAwareApp({required GuestMenuRepository repository}) {
  return ProviderScope(
    overrides: [guestMenuRepositoryProvider.overrideWithValue(repository)],
    child: const _LanguageAwareTestApp(),
  );
}

class _LanguageAwareTestApp extends ConsumerWidget {
  const _LanguageAwareTestApp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(languageControllerProvider);
    return MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: const BrowseMenuScreen(),
    );
  }
}

class _FakeMealDetailRepository implements MealDetailRepository {
  final calls = <String>[];

  @override
  Future<MealDetailData?> getMealDetail({
    required String mealId,
    required String language,
  }) async {
    calls.add(mealId);
    return const MealDetailData(
      fullDescription:
          'Loaded detail description with enough thoughtful information '
          'to span several lines on a phone and demonstrate the premium '
          'inline description expansion without opening another screen.',
      fiberGrams: 4,
      sodiumMg: 343,
      ingredients: [
        MealDetailIngredient(name: 'Olive oil', quantity: 10, unit: 'ml'),
        MealDetailIngredient(name: 'Ingredient 2'),
        MealDetailIngredient(name: 'Ingredient 3'),
        MealDetailIngredient(name: 'Ingredient 4'),
        MealDetailIngredient(name: 'Ingredient 5'),
        MealDetailIngredient(name: 'Ingredient 6'),
        MealDetailIngredient(name: 'Ingredient 7'),
        MealDetailIngredient(name: 'Ingredient 8'),
        MealDetailIngredient(name: 'Ingredient 9'),
      ],
      allergens: ['Egg', 'Milk', 'Sesame'],
      allergenLevels: {
        'Egg': 'MAY_CONTAIN',
        'Milk': 'CONTAINS',
        'Sesame': 'TRACES',
      },
    );
  }
}

GuestMeal _detailMeal({
  required String id,
  required String name,
  required String mealTime,
  String? imageUrl,
  String? description,
}) {
  return GuestMeal.fromJson({
    'id': id,
    'code': id,
    'name': name,
    'description': description ?? '$name description.',
    'imageUrl': imageUrl,
    'mealTime': {'code': mealTime.toUpperCase(), 'name': mealTime},
    'nutrition': {'calories': 400, 'protein': 25, 'carbs': 30, 'fat': 12},
    'tags': <dynamic>[],
    'allergens': <dynamic>[],
    'isAvailable': true,
    'displayOrder': 0,
  });
}

Widget _detailViewerApp({required GuestMeal meal, required Locale locale}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MealDetailViewer(meals: [meal], initialIndex: 0),
    ),
  );
}

class _FakeGuestMenuRepository implements GuestMenuRepository {
  _FakeGuestMenuRepository(
    this.response, {
    this.failuresRemaining = 0,
    this.menuBuilder,
    this.unavailableDate,
  });

  final GuestHomeResponse response;
  final DateTime? unavailableDate;
  final GuestMenuResponse Function(String planCode, DateTime date)? menuBuilder;
  int failuresRemaining;
  final calls = <_Request>[];
  final menuCalls = <_MenuRequest>[];
  final events = <String>[];

  @override
  Future<GuestHomeResponse> getGuestHome({
    required String language,
    DateTime? date,
    String? planCode,
  }) async {
    events.add('home');
    calls.add(_Request(language: language, date: date, planCode: planCode));
    if (date != null &&
        unavailableDate != null &&
        _sameTestDate(date, unavailableDate!)) {
      throw const GuestMenuException(GuestMenuFailure.unavailable);
    }
    if (failuresRemaining > 0) {
      failuresRemaining--;
      throw const GuestMenuException();
    }
    return _selectHome(response, planCode: planCode, date: date);
  }

  @override
  Future<GuestMenuResponse> getGuestMenu({
    required String planCode,
    required DateTime date,
    required String language,
  }) async {
    events.add('menu');
    menuCalls.add(
      _MenuRequest(planCode: planCode, date: date, language: language),
    );
    return menuBuilder?.call(planCode, date) ?? _menuResponse(planCode, date);
  }
}

class _Request {
  const _Request({
    required this.language,
    required this.date,
    required this.planCode,
  });

  final String language;
  final DateTime? date;
  final String? planCode;
}

class _MenuRequest {
  const _MenuRequest({
    required this.planCode,
    required this.date,
    required this.language,
  });

  final String planCode;
  final DateTime date;
  final String language;
}

class _DeferredGuestMenuRepository implements GuestMenuRepository {
  _DeferredGuestMenuRepository(this.initialResponse);

  final GuestHomeResponse initialResponse;
  final calls = <_Request>[];
  final menuCalls = <_MenuRequest>[];
  final _planRequests = <Completer<GuestHomeResponse>>[];

  void completePlanRequest(int index, GuestHomeResponse response) {
    _planRequests[index].complete(response);
  }

  void failPlanRequest(int index) {
    _planRequests[index].completeError(const GuestMenuException());
  }

  @override
  Future<GuestHomeResponse> getGuestHome({
    required String language,
    DateTime? date,
    String? planCode,
  }) {
    calls.add(_Request(language: language, date: date, planCode: planCode));
    if (planCode == null) return Future.value(initialResponse);
    final completer = Completer<GuestHomeResponse>();
    _planRequests.add(completer);
    return completer.future;
  }

  @override
  Future<GuestMenuResponse> getGuestMenu({
    required String planCode,
    required DateTime date,
    required String language,
  }) {
    menuCalls.add(
      _MenuRequest(planCode: planCode, date: date, language: language),
    );
    return Future.value(_menuResponse(planCode, date));
  }
}

class _DeferredMenuGuestRepository implements GuestMenuRepository {
  _DeferredMenuGuestRepository(this.initialResponse);

  final GuestHomeResponse initialResponse;
  final calls = <_Request>[];
  final menuCalls = <_MenuRequest>[];
  final _menuRequests = <Completer<GuestMenuResponse>>[];

  void completeMenuRequest(int index, GuestMenuResponse response) {
    _menuRequests[index].complete(response);
  }

  @override
  Future<GuestHomeResponse> getGuestHome({
    required String language,
    DateTime? date,
    String? planCode,
  }) {
    calls.add(_Request(language: language, date: date, planCode: planCode));
    return Future.value(
      _selectHome(initialResponse, planCode: planCode, date: date),
    );
  }

  @override
  Future<GuestMenuResponse> getGuestMenu({
    required String planCode,
    required DateTime date,
    required String language,
  }) {
    menuCalls.add(
      _MenuRequest(planCode: planCode, date: date, language: language),
    );
    if (menuCalls.length == 1) {
      return Future.value(_menuResponse(planCode, date));
    }
    final completer = Completer<GuestMenuResponse>();
    _menuRequests.add(completer);
    return completer.future;
  }
}

GuestHomeResponse _response() => GuestHomeResponse.fromJson(_fixtureJson());

GuestHomeResponse _planResponse({
  required String planCode,
  required String heroTitle,
  required String mealName,
}) {
  final json = _fixtureJson();
  final data = json['data']! as Map<String, dynamic>;
  final plans = data['mealPlans']! as List<dynamic>;
  for (final item in plans) {
    final plan = item as Map<String, dynamic>;
    plan['isSelected'] = plan['code'] == planCode;
    if (plan['code'] == planCode) {
      plan['name'] = heroTitle;
    }
  }
  final calendar = data['weeklyCalendar']! as List<dynamic>;
  for (final item in calendar) {
    final day = item as Map<String, dynamic>;
    day['isSelected'] = day['date'] == '2026-07-25';
  }
  // Menu payloads are returned separately; this argument keeps older test
  // call sites descriptive while the home response only changes metadata.
  expect(mealName, isNotEmpty);
  return GuestHomeResponse.fromJson(json);
}

GuestHomeResponse _selectHome(
  GuestHomeResponse response, {
  String? planCode,
  DateTime? date,
}) {
  final plans = [
    for (final plan in response.data.mealPlans)
      GuestMealPlan(
        id: plan.id,
        code: plan.code,
        name: plan.name,
        description: plan.description,
        imageUrl: plan.imageUrl,
        iconUrl: plan.iconUrl,
        displayOrder: plan.displayOrder,
        isSelected: planCode == null ? plan.isSelected : plan.code == planCode,
        slots: plan.slots,
      ),
  ];
  final calendar = [
    for (final item in response.data.weeklyCalendar)
      GuestCalendarDate(
        date: item.date,
        dayNumber: item.dayNumber,
        dayName: item.dayName,
        shortDayName: item.shortDayName,
        isToday: item.isToday,
        isSelected: date == null
            ? item.isSelected
            : _sameTestDate(item.date, date),
        isAvailable: item.isAvailable,
      ),
  ];
  return GuestHomeResponse(
    data: GuestHomeData(mealPlans: plans, weeklyCalendar: calendar),
    errors: response.errors,
  );
}

GuestMenuResponse _menuResponse(String planCode, DateTime date) {
  return _menuResponseFromJson(_fixtureJson(), planCode, date);
}

GuestMenuResponse _menuResponseFromJson(
  Map<String, dynamic> json,
  String planCode,
  DateTime date,
) {
  final data = json['data']! as Map<String, dynamic>;
  final menus = (data['menuFixtures']! as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final matching = menus.where(
    (menu) => menu['planCode'] == planCode && menu['date'] == _testDate(date),
  );
  if (matching.isEmpty) {
    return GuestMenuResponse.empty(planCode: planCode, date: date);
  }
  final menu = matching.first;
  return GuestMenuResponse.fromJson({
    'data': {
      'planId': 'id-$planCode',
      'planCode': planCode,
      'date': _testDate(date),
      'slots': menu['slots'],
    },
    'errors': <dynamic>[],
  });
}

String _testDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

bool _sameTestDate(DateTime? a, DateTime b) =>
    a != null && a.year == b.year && a.month == b.month && a.day == b.day;

Map<String, dynamic> _fixtureJson() {
  return {
    'data': {
      'mealPlans': [
        {
          'id': 'plan-1',
          'code': 'PLN_CLASSIC',
          'name': 'Classic',
          'description': 'PLN_CLASSIC',
          'imageUrl': '',
          'displayOrder': 1,
          'isSelected': true,
        },
        {
          'id': 'plan-2',
          'code': 'PLN_KETO',
          'name': 'Keto',
          'description': 'PLN_KETO',
          'imageUrl': '',
          'displayOrder': 2,
          'isSelected': false,
        },
      ],
      'weeklyCalendar': [
        {
          'date': '2026-07-25',
          'dayNumber': 25,
          'dayName': 'Saturday',
          'shortDayName': 'Sat',
          'isToday': false,
          'isSelected': true,
          'isAvailable': true,
        },
        {
          'date': '2026-07-26',
          'dayNumber': 26,
          'dayName': 'Sunday',
          'shortDayName': 'Sun',
          'isToday': false,
          'isSelected': false,
          'isAvailable': true,
        },
      ],
      'menuFixtures': [
        {
          'planCode': 'PLN_CLASSIC',
          'date': '2026-07-25',
          'slots': [
            {
              'id': 'classic-breakfast',
              'mealTime': {'code': 'BREAKFAST', 'name': 'Breakfast'},
              'displayOrder': 1,
              'minimumSelection': 1,
              'maximumSelection': 1,
              'isRequired': true,
              'meals': [
                {
                  'id': 'meal-1',
                  'code': 'DT-001',
                  'name': 'Oatmeal Banana',
                  'description': 'Creamy oatmeal with banana.',
                  'imageUrl': '',
                  'thumbnailUrl': '',
                  'nutrition': {
                    'calories': 522.0,
                    'protein': 22.5,
                    'carbs': 82.2,
                    'fat': 12.4,
                  },
                  'tags': <dynamic>[],
                  'allergens': <dynamic>[],
                  'isAvailable': true,
                  'displayOrder': 0,
                },
              ],
            },
            {
              'id': 'classic-snack',
              'mealTime': {'code': 'SNACK_DESSERT', 'name': 'Snack / Dessert'},
              'displayOrder': 2,
              'minimumSelection': 1,
              'maximumSelection': 1,
              'isRequired': true,
              'meals': [
                {
                  'id': 'meal-2',
                  'code': 'DT-002',
                  'name': 'Protein Bite',
                  'description': 'A compact protein snack.',
                  'imageUrl': '',
                  'thumbnailUrl': '',
                  'nutrition': {
                    'calories': 180.0,
                    'protein': 12.0,
                    'carbs': 16.0,
                    'fat': 7.0,
                    'fiber': 4.0,
                  },
                  'tags': <dynamic>[],
                  'allergens': [
                    {'code': 'EGG', 'name': 'Egg'},
                  ],
                  'isAvailable': true,
                  'displayOrder': 0,
                },
              ],
            },
          ],
        },
        {
          'planCode': 'PLN_KETO',
          'date': '2026-07-25',
          'slots': [
            {
              'id': 'keto-breakfast',
              'mealTime': {'code': 'BREAKFAST', 'name': 'Breakfast'},
              'displayOrder': 1,
              'minimumSelection': 1,
              'maximumSelection': 1,
              'isRequired': true,
              'meals': [
                {
                  'id': 'meal-3',
                  'code': 'DT-003',
                  'name': 'Keto Omelette',
                  'description': 'Eggs, cheese, and greens.',
                  'imageUrl': '',
                  'thumbnailUrl': '',
                  'nutrition': {
                    'calories': 410.0,
                    'protein': 30.0,
                    'carbs': 8.0,
                    'fat': 28.0,
                  },
                  'tags': <dynamic>[],
                  'allergens': <dynamic>[],
                  'isAvailable': true,
                  'displayOrder': 0,
                },
              ],
            },
          ],
        },
        {
          'planCode': 'PLN_KETO',
          'date': '2026-07-26',
          'slots': [
            {
              'id': 'keto-lunch',
              'mealTime': {'code': 'LUNCH', 'name': 'Lunch'},
              'displayOrder': 1,
              'minimumSelection': 1,
              'maximumSelection': 1,
              'isRequired': true,
              'meals': [
                {
                  'id': 'meal-4',
                  'code': 'DT-004',
                  'name': 'Keto Chicken',
                  'description': 'Chicken with low-carb vegetables.',
                  'imageUrl': '',
                  'thumbnailUrl': '',
                  'nutrition': {
                    'calories': 560.0,
                    'protein': 42.0,
                    'carbs': 12.0,
                    'fat': 34.0,
                  },
                  'tags': <dynamic>[],
                  'allergens': <dynamic>[],
                  'isAvailable': true,
                  'displayOrder': 0,
                },
              ],
            },
          ],
        },
      ],
    },
    'errors': <dynamic>[],
  };
}

Map<String, dynamic> _nestedFixtureJson({bool includeImages = true}) {
  return {
    'data': {
      'mealPlans': [
        {
          'id': 'plan-1',
          'code': 'PLN_CLASSIC',
          'name': 'Balanced Living',
          'description': 'Fresh balanced meals for a healthy lifestyle.',
          'imageUrl': includeImages ? 'https://cdn.example.com/plan.png' : '',
          'displayOrder': 1,
          'isSelected': true,
          'slots': [
            {
              'id': 'slot-1',
              'mealTime': {
                'id': 'meal-time-1',
                'code': 'BREAKFAST',
                'name': 'Breakfast',
                'displayOrder': 5,
              },
              'displayOrder': 0,
              'minimumSelection': 1,
              'maximumSelection': 1,
              'isRequired': true,
            },
          ],
        },
      ],
      'weeklyCalendar': [
        {
          'date': '2026-07-25',
          'dayNumber': 25,
          'dayName': 'Saturday',
          'shortDayName': 'Sat',
          'isToday': false,
          'isSelected': true,
          'isAvailable': true,
        },
      ],
    },
    'errors': <dynamic>[],
  };
}

class _MenuTestAuth extends OtpAuthController {
  @override
  Future<bool> ensureCurrentSession() async => state.isAuthenticated;

  _MenuTestAuth(this.authenticated);
  final bool authenticated;
  @override
  OtpAuthState build() => OtpAuthState(isAuthenticated: authenticated);
}
