import 'package:bagistruk/domain/entities/assignment.dart';
import 'package:bagistruk/domain/entities/bill.dart';
import 'package:bagistruk/domain/entities/item.dart';
import 'package:bagistruk/domain/entities/participant.dart';
import 'package:bagistruk/l10n/generated/app_l10n_en.dart';
import 'package:bagistruk/presentation/bills/providers/split_notifier.dart';
import 'package:bagistruk/presentation/bills/utils/settlement_message_builder.dart';
import 'package:bagistruk/presentation/bills/utils/settlement_share_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../../helpers/widget_test_harness.dart';

const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
const _urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  final l10n = AppL10nEn();
  final currency = NumberFormat.currency(
    locale: 'id',
    symbol: 'Rp',
    decimalDigits: 0,
  );
  const participantWithPhone = Participant(
    id: 'p1',
    billId: 'b1',
    name: 'Budi',
    phone: '081234567890',
  );
  final state = SplitState(
    bill: Bill(
      id: 'b1',
      title: 'Makan Siang',
      totalAmount: 50000,
      currencyCode: 'IDR',
      createdAt: DateTime.utc(2026, 12, 25),
    ),
    items: const [
      Item(id: 'i1', billId: 'b1', name: 'Nasi Goreng', price: 50000, qty: 1),
    ],
    participants: const [participantWithPhone],
    assignments: const [
      Assignment(id: 'a1', itemId: 'i1', participantId: 'p1'),
    ],
  );

  late List<MethodCall> shareCalls;
  late List<MethodCall> urlCalls;

  setUp(() {
    shareCalls = [];
    urlCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, (call) async {
          shareCalls.add(call);
          return 'ok';
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_urlLauncherChannel, (call) async {
          urlCalls.add(call);
          return true;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_urlLauncherChannel, null);
  });

  testWidgets(
    'allParticipants opens system share sheet even when participant has phone number',
    (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        buildTestApp(
          child: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await launchSettlementShare(
        context: capturedContext,
        participant: participantWithPhone,
        state: state,
        currency: currency,
        l10n: l10n,
        template: SettlementMessageTemplate.allParticipants,
        subject: 'Bill Makan Siang',
      );

      expect(shareCalls, hasLength(1));
      expect(shareCalls.single.method, 'share');
      expect(urlCalls, isEmpty);
    },
  );

  testWidgets(
    'basic template opens WhatsApp directly when participant has phone number',
    (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        buildTestApp(
          child: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await launchSettlementShare(
        context: capturedContext,
        participant: participantWithPhone,
        state: state,
        currency: currency,
        l10n: l10n,
        template: SettlementMessageTemplate.basic,
        subject: 'Bill Makan Siang',
      );

      expect(urlCalls, hasLength(1));
      expect(urlCalls.single.method, 'launch');
      final args = urlCalls.single.arguments as Map<Object?, Object?>?;
      expect(
        args?['url'],
        isA<String>().having(
          (url) => url,
          'url',
          startsWith('https://wa.me/6281234567890?text='),
        ),
      );
      expect(shareCalls, isEmpty);
    },
  );
}
