import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:trade_bot/data/market/official_market_data.dart';
import 'package:trade_bot/presentation/macro/official_market_sheet.dart';
import 'package:trade_bot/providers/macro_provider.dart';

const csv = 'DATE,OPEN,HIGH,LOW,CLOSE\n11/30/2026,23,24,21,21.96\n';
const sofr =
    '{"refRates":[{"type":"SOFR","effectiveDate":"2026-11-27","percentRate":4.02}]}';
final clock = DateTime.utc(2026, 11, 30, 23);

void main() {
  setUpAll(tz.initializeTimeZones);

  test('validates publisher, dates, duplicates and finite values', () {
    final parsed = parseOfficialObservation(OfficialMarketFeed.vix, csv, clock);
    expect(parsed.value, 21.96);
    expect(parsed.day, DateTime.utc(2026, 11, 30));
    expect(parsed.digest, hasLength(64));
    for (final broken in [
      csv.replaceAll('11/30', '11/31'),
      csv.replaceAll('11/30', '12/01'),
      csv.replaceAll('CLOSE', 'ADJCLOSE'),
      '${csv}11/30/2026,23,24,21,20\n',
      csv.replaceAll('21.96', 'NaN'),
    ]) {
      expect(
        () => parseOfficialObservation(OfficialMarketFeed.vix, broken, clock),
        throwsFormatException,
      );
    }
    for (final broken in [
      sofr.replaceAll('SOFR', 'EFFR'),
      sofr.replaceAll('11-27', '11-30'),
    ]) {
      expect(
        () => parseOfficialObservation(OfficialMarketFeed.sofr, broken, clock),
        throwsFormatException,
      );
    }
  });

  test(
    'separate sources and durable last success survive outages and date regressions',
    () async {
      final dir = await Directory.systemTemp.createTemp('dongpa-official-');
      addTearDown(() => dir.delete(recursive: true));
      var failVix = false, vixBody = csv, count = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              count++;
              if (o.uri.host == 'cdn.cboe.com' && failVix) {
                h.reject(DioException(requestOptions: o));
              } else {
                h.resolve(
                  Response<String>(
                    requestOptions: o,
                    data: o.uri.host == 'cdn.cboe.com' ? vixBody : sofr,
                  ),
                );
              }
            },
          ),
        );
      OfficialMarketRepository repo() => OfficialMarketRepository(
        dio: dio,
        directory: () async => dir.path,
        clock: () => clock,
      );
      final first = repo();
      final both = await Future.wait([
        first.refresh(OfficialMarketFeed.vix),
        first.refresh(OfficialMarketFeed.vix),
      ]);
      expect(count, 1);
      expect(both.last.observation?.value, 21.96);
      failVix = true;
      final restarted = repo();
      final cached = await restarted.refresh(OfficialMarketFeed.vix);
      expect(cached.cached, isTrue);
      expect(cached.observation?.digest, both.first.observation?.digest);
      final fresh = await restarted.refresh(OfficialMarketFeed.sofr);
      expect(fresh.cached, isFalse);
      expect(fresh.observation?.value, 4.02);
      failVix = false;
      vixBody = csv.replaceAll('11/30', '11/27');
      expect(
        (await restarted.refresh(OfficialMarketFeed.vix)).observation?.day,
        DateTime.utc(2026, 11, 30),
      );
    },
  );

  testWidgets(
    'open on demand, show separate source failures and retry only failed feed',
    (tester) async {
      int requests = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            officialMarketObservationProvider.overrideWith((ref, feed) async {
              if (feed == OfficialMarketFeed.sofr && requests++ == 0) {
                return (
                  observation: null,
                  cached: false,
                  notice: '출처에 연결할 수 없습니다.',
                );
              }
              return (
                observation: parseOfficialObservation(
                  feed,
                  feed == OfficialMarketFeed.vix ? csv : sofr,
                  clock,
                ),
                cached: false,
                notice: null,
              );
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(body: OfficialMarketButton()),
          ),
        ),
      );
      expect(requests, 0);
      await tester.tap(find.text('공식 시장 자료'));
      await tester.pumpAndSettle();
      expect(find.text('공표값 21.96포인트'), findsOneWidget);
      expect(find.text('확인된 값 없음'), findsOneWidget);
      await tester.ensureVisible(find.text('SOFR 다시 조회'));
      await tester.tap(find.text('SOFR 다시 조회'));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(find.text('공표값 4.02%'), findsOneWidget);
    },
  );
}
