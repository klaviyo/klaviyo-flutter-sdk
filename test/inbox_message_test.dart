import 'package:flutter_test/flutter_test.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

/// A complete push content map, in the shape the native layers send.
Map<String, dynamic> fullPushContentMap() => {
      'type': 'push',
      'title': 'Your order shipped (full title)',
      'body': 'Track your package (full body)',
      'media': {'url': 'https://cdn.example.com/hero.png', 'type': 'image/png'},
      'actions': [
        {
          'id': 'btn-track',
          'label': 'Track',
          'destination': {
            'type': 'open_url',
            'url': 'https://example.com/track',
          },
        },
        {
          'id': 'btn-home',
          'label': 'Home',
          'destination': {'type': 'open_app', 'url': null},
        },
      ],
      'customData': {'order_id': 'A123', 'kind': 'shipping'},
      'badge': {
        'apsBadge': 3,
        'config': 'set_count',
        'value': 5,
        'notificationCount': 7,
      },
      'receivedAt': 1700000005000,
    };

/// A complete bridge map, in exactly the shape the native layers send:
/// camelCase keys, epoch-millisecond timestamps, a nested destination, state
/// and typed content.
Map<String, dynamic> fullMessageMap() => {
      'id': 'msg-1',
      'title': 'Your order shipped',
      'body': 'Track your package',
      'thumbnailUrl': 'https://cdn.example.com/hero.png',
      'defaultDestination': {'type': 'deep_link', 'url': 'myapp://orders/1'},
      'sentAt': 1700000000000,
      'delivery': 'captured',
      'state': {'isRead': true, 'isArchived': false},
      'attribution': {'tm': 'tm-1', 'c': 'AbC123', r'$flow': 'F1'},
      'content': fullPushContentMap(),
    };

/// A message whose type this version of the SDK has no case for.
Map<String, dynamic> unknownMessageMap() => fullMessageMap()
  ..['content'] = {
    'type': 'unknown',
    'rawType': 'coupon',
    'json': '{"code":"SAVE10"}',
  };

PushContent pushContent(InboxMessage message) {
  final content = message.content;
  expect(content, isA<PushContent>());
  return content as PushContent;
}

void main() {
  group('InboxMessage.fromMap', () {
    test('maps every envelope field from the native bridge shape', () {
      final message = InboxMessage.fromMap(fullMessageMap());

      expect(message.id, 'msg-1');
      expect(message.title, 'Your order shipped');
      expect(message.body, 'Track your package');
      expect(message.thumbnailUrl, 'https://cdn.example.com/hero.png');
      expect(message.defaultDestination.type, InboxDestinationType.deepLink);
      expect(message.defaultDestination.url, 'myapp://orders/1');
      expect(message.sentAt, DateTime.utc(2023, 11, 14, 22, 13, 20));
      expect(message.delivery, InboxMessageDelivery.captured);
      expect(message.state.isRead, isTrue);
      expect(message.state.isArchived, isFalse);
      expect(message.attribution, {
        'tm': 'tm-1',
        'c': 'AbC123',
        r'$flow': 'F1',
      });
    });

    test('maps push content, and derives the type from it', () {
      final message = InboxMessage.fromMap(fullMessageMap());
      final push = pushContent(message);

      expect(message.type, InboxMessageType.push);
      expect(push.title, 'Your order shipped (full title)');
      expect(push.body, 'Track your package (full body)');
      expect(push.media?.url, 'https://cdn.example.com/hero.png');
      expect(push.media?.type, 'image/png');
      expect(push.customData, {'order_id': 'A123', 'kind': 'shipping'});
      expect(push.receivedAt, DateTime.utc(2023, 11, 14, 22, 13, 25));
      expect(push.receivedAt.isUtc, isTrue);
    });

    test('keeps an unknown type as its raw type string and JSON', () {
      final message = InboxMessage.fromMap(unknownMessageMap());

      expect(message.type, InboxMessageType.unknown);
      expect(message.content, isA<UnknownContent>());
      final content = message.content as UnknownContent;
      expect(content.rawType, 'coupon');
      expect(content.json, '{"code":"SAVE10"}');
      // The envelope is intact.
      expect(message.title, 'Your order shipped');
      expect(message.state.isRead, isTrue);
      expect(message.sentAt, DateTime.utc(2023, 11, 14, 22, 13, 20));
    });

    test('converts epoch milliseconds to UTC DateTimes', () {
      final message = InboxMessage.fromMap(fullMessageMap());

      expect(message.sentAt.isUtc, isTrue);
      expect(message.sentAt.millisecondsSinceEpoch, 1700000000000);
    });

    test('preserves action order', () {
      final push = pushContent(InboxMessage.fromMap(fullMessageMap()));

      expect(push.actions.map((a) => a.id), ['btn-track', 'btn-home']);
      expect(push.actions.first.label, 'Track');
      expect(
        push.actions.first.destination.type,
        InboxDestinationType.openUrl,
      );
      expect(
        push.actions.last.destination.type,
        InboxDestinationType.openApp,
      );
      expect(push.actions.last.destination.url, isNull);
    });

    test('tolerates every optional field being absent', () {
      final message = InboxMessage.fromMap({
        'id': 'msg-2',
        'defaultDestination': {'type': 'open_app'},
        'sentAt': 1700000000000,
        'delivery': 'server',
        'state': {'isRead': false, 'isArchived': false},
        'content': {'type': 'push', 'receivedAt': 1700000005000},
      });
      final push = pushContent(message);

      expect(message.id, 'msg-2');
      expect(message.title, isNull);
      expect(message.body, isNull);
      expect(message.thumbnailUrl, isNull);
      expect(message.attribution, isEmpty);
      expect(message.delivery, InboxMessageDelivery.server);
      expect(push.title, isNull);
      expect(push.body, isNull);
      expect(push.media, isNull);
      expect(push.actions, isEmpty);
      expect(push.customData, isEmpty);
      expect(push.badge, isNull);
    });

    test('keeps an unknown delivery as a raw value', () {
      final message = InboxMessage.fromMap(
        fullMessageMap()..['delivery'] = 'some-future-delivery',
      );

      expect(message.delivery.rawValue, 'some-future-delivery');
    });

    test('keeps an unknown destination type as a raw value', () {
      final message = InboxMessage.fromMap(
        fullMessageMap()
          ..['defaultDestination'] = {'type': 'future_type', 'url': null},
      );

      expect(message.defaultDestination.type.rawValue, 'future_type');
    });

    test('throws when a required field is missing', () {
      for (final key in [
        'id',
        'defaultDestination',
        'sentAt',
        'delivery',
        'state',
        'content',
      ]) {
        final map = fullMessageMap()..remove(key);
        expect(
          () => InboxMessage.fromMap(map),
          throwsArgumentError,
          reason: 'removing $key should throw',
        );
      }
    });

    test('throws when the state lacks a flag', () {
      for (final key in ['isRead', 'isArchived']) {
        final map = fullMessageMap()
          ..['state'] = (Map<String, dynamic>.from(
            fullMessageMap()['state'] as Map,
          )..remove(key));
        expect(
          () => InboxMessage.fromMap(map),
          throwsArgumentError,
          reason: 'removing state.$key should throw',
        );
      }
    });

    test('throws when the content is not a shape this version knows', () {
      expect(
        () => InboxMessage.fromMap(
          fullMessageMap()..['content'] = {'type': 'coupon'},
        ),
        throwsArgumentError,
      );
      expect(
        () => InboxMessage.fromMap(fullMessageMap()..['content'] = {}),
        throwsArgumentError,
      );
    });

    test('throws when push content has no receivedAt', () {
      final content = fullPushContentMap()..remove('receivedAt');

      expect(
        () => InboxMessage.fromMap(fullMessageMap()..['content'] = content),
        throwsArgumentError,
      );
    });

    test('throws when unknown content lacks its raw type or JSON', () {
      for (final key in ['rawType', 'json']) {
        final content = Map<String, dynamic>.from(
          unknownMessageMap()['content'] as Map,
        )..remove(key);
        expect(
          () => InboxMessage.fromMap(fullMessageMap()..['content'] = content),
          throwsArgumentError,
          reason: 'removing $key should throw',
        );
      }
    });

    test('throws when the destination has no type', () {
      final map = fullMessageMap()
        ..['defaultDestination'] = {'url': 'https://example.com'};

      expect(() => InboxMessage.fromMap(map), throwsArgumentError);
    });
  });

  group('InboxBadge', () {
    test('keeps the four iOS fields as the push set them', () {
      final push = pushContent(InboxMessage.fromMap(fullMessageMap()));

      expect(push.badge?.apsBadge, 3);
      expect(push.badge?.config, 'set_count');
      expect(push.badge?.value, 5);
      expect(push.badge?.notificationCount, 7);
    });

    test('allows the Android shape: only the notification count is set', () {
      final content = fullPushContentMap()
        ..['badge'] = {'notificationCount': 4};
      final push = pushContent(
        InboxMessage.fromMap(fullMessageMap()..['content'] = content),
      );

      expect(push.badge?.notificationCount, 4);
      expect(push.badge?.apsBadge, isNull);
      expect(push.badge?.config, isNull);
      expect(push.badge?.value, isNull);
    });

    test('is null when the push carried no badge', () {
      final content = fullPushContentMap()..remove('badge');
      final push = pushContent(
        InboxMessage.fromMap(fullMessageMap()..['content'] = content),
      );

      expect(push.badge, isNull);
    });
  });

  group('InboxMessage removed fields', () {
    test('the bridge map has none of the old flat keys', () {
      final map = InboxMessage.fromMap(fullMessageMap()).toMap();

      for (final key in [
        'mediaUrl',
        'mediaType',
        'customData',
        'actions',
        'receivedAt',
        'collapseId',
        'badge',
        'isRead',
        'isArchived',
        'source',
      ]) {
        expect(map.containsKey(key), isFalse, reason: '$key is gone');
      }
    });

    test('a stray collapseId on the wire is ignored', () {
      final message = InboxMessage.fromMap(
        fullMessageMap()..['collapseId'] = 'collapse-1',
      );

      expect(message, InboxMessage.fromMap(fullMessageMap()));
      expect(message.toMap().containsKey('collapseId'), isFalse);
    });
  });

  group('InboxMessage round trip', () {
    test('toMap then fromMap yields an equal push message', () {
      final original = InboxMessage.fromMap(fullMessageMap());
      final restored = InboxMessage.fromMap(original.toMap());

      expect(restored, original);
      expect(restored.hashCode, original.hashCode);
    });

    test('toMap then fromMap yields an equal unknown message', () {
      final original = InboxMessage.fromMap(unknownMessageMap());
      final restored = InboxMessage.fromMap(original.toMap());

      expect(restored, original);
      expect(restored.hashCode, original.hashCode);
    });

    test('toMap emits epoch milliseconds and the typed content', () {
      final map = InboxMessage.fromMap(fullMessageMap()).toMap();
      final content = map['content'] as Map;

      expect(map['sentAt'], 1700000000000);
      expect(map['delivery'], 'captured');
      expect(map['state'], {'isRead': true, 'isArchived': false});
      expect(content['type'], 'push');
      expect(content['receivedAt'], 1700000005000);
      expect((map['defaultDestination'] as Map)['type'], 'deep_link');
    });
  });

  group('InboxMessage equality', () {
    test('two messages from the same map are equal', () {
      expect(
        InboxMessage.fromMap(fullMessageMap()),
        InboxMessage.fromMap(fullMessageMap()),
      );
    });

    test('messages differing in a scalar field are not equal', () {
      final base = InboxMessage.fromMap(fullMessageMap());
      final changed =
          InboxMessage.fromMap(fullMessageMap()..['title'] = 'Another title');

      expect(base, isNot(changed));
    });

    test('messages differing in state are not equal', () {
      final base = InboxMessage.fromMap(fullMessageMap());
      final changed = InboxMessage.fromMap(
        fullMessageMap()..['state'] = {'isRead': true, 'isArchived': true},
      );

      expect(base, isNot(changed));
    });

    test('messages differing in attribution are not equal', () {
      final base = InboxMessage.fromMap(fullMessageMap());
      final changed = InboxMessage.fromMap(
        fullMessageMap()..['attribution'] = {'tm': 'tm-1'},
      );

      expect(base, isNot(changed));
    });

    test('messages differing in customData are not equal', () {
      final base = InboxMessage.fromMap(fullMessageMap());
      final changed = InboxMessage.fromMap(
        fullMessageMap()
          ..['content'] =
              (fullPushContentMap()..['customData'] = {'order_id': 'A123'}),
      );

      expect(base, isNot(changed));
    });

    test('messages differing only in action order are not equal', () {
      final base = InboxMessage.fromMap(fullMessageMap());
      final reordered = InboxMessage.fromMap(
        fullMessageMap()
          ..['content'] = (fullPushContentMap()
            ..['actions'] =
                (fullPushContentMap()['actions'] as List).reversed.toList()),
      );

      expect(base, isNot(reordered));
    });

    test('a push and an unknown message are not equal', () {
      expect(
        InboxMessage.fromMap(fullMessageMap()),
        isNot(InboxMessage.fromMap(unknownMessageMap())),
      );
    });
  });

  group('InboxDestination', () {
    test('exposes the three known types', () {
      expect(InboxDestinationType.openApp.rawValue, 'open_app');
      expect(InboxDestinationType.deepLink.rawValue, 'deep_link');
      expect(InboxDestinationType.openUrl.rawValue, 'open_url');
    });

    test('equality is by raw value', () {
      expect(
        const InboxDestinationType('deep_link'),
        InboxDestinationType.deepLink,
      );
      expect(
        const InboxDestinationType('deep_link').hashCode,
        InboxDestinationType.deepLink.hashCode,
      );
    });

    test('round trips through a map', () {
      const destination = InboxDestination(
        type: InboxDestinationType.openUrl,
        url: 'https://example.com',
      );

      expect(InboxDestination.fromMap(destination.toMap()), destination);
    });
  });

  group('inbox filters', () {
    test('read filter wire values match the native contract', () {
      expect(InboxReadFilter.all.wireValue, 'all');
      expect(InboxReadFilter.unread.wireValue, 'unread');
      expect(InboxReadFilter.read.wireValue, 'read');
    });

    test('archive filter wire values match the native contract', () {
      // Archived messages are hidden by default, so `active` is what a caller
      // gets without asking.
      expect(InboxArchiveFilter.active.wireValue, 'active');
      expect(InboxArchiveFilter.archived.wireValue, 'archived');
      expect(InboxArchiveFilter.all.wireValue, 'all');
    });

    test('each filter has exactly the values the native SDKs expose', () {
      expect(
        InboxReadFilter.values.map((f) => f.wireValue),
        ['all', 'unread', 'read'],
      );
      expect(
        InboxArchiveFilter.values.map((f) => f.wireValue),
        ['active', 'archived', 'all'],
      );
    });
  });

  group('InboxMessage timestamps', () {
    test('rejects a malformed timestamp', () {
      // Both native SDKs guarantee these fields and drop a push without a valid
      // one, so a message that arrives without them is unusable rather than
      // carrying a null timestamp. InboxPage.fromMap skips such a message and
      // keeps the rest of the page.
      final cases = <dynamic>[
        'not-a-number',
        '',
        true,
        <String, dynamic>{},
        <dynamic>[],
        1.5,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        9223372036854775807,
        null,
      ];

      for (final bad in cases) {
        expect(
          () => InboxMessage.fromMap(fullMessageMap()..['sentAt'] = bad),
          throwsArgumentError,
          reason: 'sentAt: $bad',
        );
        expect(
          () => InboxMessage.fromMap(
            fullMessageMap()
              ..['content'] = (fullPushContentMap()..['receivedAt'] = bad),
          ),
          throwsArgumentError,
          reason: 'receivedAt: $bad',
        );
      }
    });

    test('accepts a whole-valued double as epoch milliseconds', () {
      final message = InboxMessage.fromMap(
        fullMessageMap()
          ..['sentAt'] = 1700000000000.0
          ..['content'] =
              (fullPushContentMap()..['receivedAt'] = 1700000005000.0),
      );

      expect(message.sentAt, DateTime.utc(2023, 11, 14, 22, 13, 20));
      expect(
        pushContent(message).receivedAt,
        DateTime.utc(2023, 11, 14, 22, 13, 25),
      );
    });

    test('differing timestamps make messages unequal', () {
      final first =
          InboxMessage.fromMap(fullMessageMap()..['sentAt'] = 1700000010000);
      final second =
          InboxMessage.fromMap(fullMessageMap()..['sentAt'] = 1700000020000);

      expect(first, isNot(second));
    });
  });

  group('InboxMessage.tryFromMap', () {
    test('returns the message when every required field is present', () {
      final message = InboxMessage.tryFromMap(fullMessageMap());

      expect(message, isNotNull);
      expect(message!.id, 'msg-1');
    });

    test('returns null instead of throwing for an unusable message', () {
      expect(InboxMessage.tryFromMap(fullMessageMap()..remove('id')), isNull);
      expect(
        InboxMessage.tryFromMap(fullMessageMap()..remove('sentAt')),
        isNull,
      );
      expect(
        InboxMessage.tryFromMap(fullMessageMap()..['sentAt'] = 'soon'),
        isNull,
      );
      expect(
        InboxMessage.tryFromMap(fullMessageMap()..['sentAt'] = double.infinity),
        isNull,
      );
      expect(
        InboxMessage.tryFromMap(
          fullMessageMap()..['sentAt'] = double.negativeInfinity,
        ),
        isNull,
      );
      expect(
        InboxMessage.tryFromMap(fullMessageMap()..remove('content')),
        isNull,
      );
    });

    test('returns null for an optional field of the wrong type', () {
      expect(
        InboxMessage.tryFromMap(fullMessageMap()..['title'] = 42),
        isNull,
      );
    });

    test('returns the unknown message instead of dropping it', () {
      final message = InboxMessage.tryFromMap(unknownMessageMap());

      expect(message?.type, InboxMessageType.unknown);
    });
  });

  group('InboxMessageState', () {
    test('equality is by both flags', () {
      expect(
        const InboxMessageState(isRead: true, isArchived: false),
        const InboxMessageState(isRead: true, isArchived: false),
      );
      expect(
        const InboxMessageState(isRead: true, isArchived: false),
        isNot(const InboxMessageState(isRead: true, isArchived: true)),
      );
    });
  });

  group('InboxMessageStateChange', () {
    test('wire values match the native contract', () {
      expect(InboxMessageStateChange.read.wireValue, 'read');
      expect(InboxMessageStateChange.unread.wireValue, 'unread');
      expect(InboxMessageStateChange.archived.wireValue, 'archived');
      expect(InboxMessageStateChange.unarchived.wireValue, 'unarchived');
    });
  });
}
