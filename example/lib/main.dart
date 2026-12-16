import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';

import 'firebase_background_handler.dart';
import 'klaviyo_background_handler.dart';
import 'tabs/profile_tab.dart';
import 'tabs/events_tab.dart';
import 'tabs/forms_tab.dart';
import 'tabs/push_tab.dart';
import 'tabs/geofencing_tab.dart';
import 'tabs/auth_tab.dart';
import 'tabs/inbox_tab.dart';
import 'screens/configure_auth_response.dart';
import 'widgets/test_id.dart';

final _logger = Logger('KlaviyoExample');

final RegExp _formsPreviewTokenLogPattern =
    RegExp('([?&#]$formsPreviewTokenKey=)[^&#]*');

String _redactFormsPreviewToken(String url) =>
    url.replaceAll(_formsPreviewTokenLogPattern, '\$1REDACTED');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Logger.root.onRecord.listen((record) {
    developer.log(
      record.message,
      time: record.time,
      level: record.level.value,
      name: record.loggerName,
      error: record.error,
      stackTrace: record.stackTrace,
    );
  });

  try {
    await KlaviyoSDK.onBackgroundPushData(klaviyoBackgroundPushDataHandler);
  } catch (e) {
    _logger.warning('Failed to register background push data handler: $e');
  }

  // Initialize Firebase for FCM (Android only)
  if (Platform.isAndroid) {
    try {
      await Firebase.initializeApp();
      _setupFCM();
    } catch (e) {
      _logger.warning('Firebase initialization failed: $e');
    }
  }

  runApp(const MyApp());
}

/// Set up Firebase Cloud Messaging for Android
Future<void> _setupFCM() async {
  try {
    // Runs alongside the Klaviyo background handler to cover a second
    // background engine. See firebase_background_handler.dart.
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);

    // Note: Permission is requested from the Push tab via permission_handler when
    // the user taps "Enable Push Notifications" — not at launch. firebase_messaging's
    // requestPermission() targets the same Android POST_NOTIFICATIONS permission and
    // would prompt the user before they've even initialized the SDK.

    // Listen for token refresh
    // Note: Initial token registration happens in ProfileTab after SDK initialization
    FirebaseMessaging.instance.onTokenRefresh.listen(
      (newToken) {
        _logger.info('FCM Token refreshed: $newToken');
        final klaviyo = KlaviyoSDK();
        if (klaviyo.isInitialized) {
          klaviyo.setPushToken(newToken).catchError((error) {
            _logger.warning(
              'Failed to register refreshed FCM token: $error',
            );
          });
        }
      },
      onError: (error) {
        _logger.warning('Error listening for token refresh: $error');
      },
    );

    // Handle foreground messages
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      _logger.info(
        'Foreground message received: ${message.notification?.title}',
      );
    });
  } catch (e) {
    _logger.warning('FCM setup failed: $e');
  }
}

/// Subscription for foreground push data.
/// Tracked to prevent duplicate subscriptions on SDK re-initialization.
StreamSubscription<KlaviyoPushData>? _pushDataSubscription;

/// Subscription for push open events, including action-button and web URL
/// taps. Tracked to prevent duplicate subscriptions on SDK re-initialization.
StreamSubscription<KlaviyoPushOpened>? _pushOpenedSubscription;

/// Set up listener for push opens (body taps, action buttons, web URLs).
/// Called from ProfileTab after SDK initialization.
void setupPushActionListener() {
  final klaviyo = KlaviyoSDK();
  if (!klaviyo.isInitialized) {
    _logger.warning(
      'Cannot set up push open listener: SDK not initialized',
    );
    return;
  }

  // Cancel any existing subscription to prevent duplicates
  _pushOpenedSubscription?.cancel();

  _pushOpenedSubscription = klaviyo.onPushOpened.listen((opened) {
    logPushTest('onPushOpened source=main ${describePushOpened(opened)}');
    switch (opened.tap) {
      case KlaviyoPushTap.webUrl:
        _logger.info('Push open_url tapped');
      case KlaviyoPushTap.actionButton:
        _logger.info(
          'Push action button tapped — id: ${opened.button?.id}, '
          'action: ${opened.button?.action.name}',
        );
      default:
        _logger.info('Push notification opened');
    }
    if (_customKeyValuePairs(opened).isNotEmpty) {
      _showPushDataAlert(
        opened.payload,
        title: 'Push Opened',
        okButtonTestId: 'push_opened_ok_button',
      );
    }
  });

  klaviyo.getInitialPushNotification().then(
        (launchTap) => logPushTest(
          'getInitialPushNotification source=main '
          '${describeLaunchTap(launchTap)}',
        ),
      );
}

/// Writes a `[push-test]` line to the device log (logcat on Android, the
/// unified log on iOS).
void logPushTest(String message) => debugPrint('[push-test] $message');

/// The push title on either platform: a top-level `title` on Android, or
/// `aps.alert.title` on iOS.
String? pushTitle(Map<String, dynamic> payload) {
  final title = payload['title'];
  if (title is String) return title;
  final aps = payload['aps'];
  final alert = aps is Map ? aps['alert'] : null;
  final alertTitle = alert is Map ? alert['title'] : null;
  return alertTitle is String ? alertTitle : null;
}

/// The key/value pairs set on [opened], minus the SDK's own `__`-prefixed keys
/// (such as action buttons).
Map<String, String> _customKeyValuePairs(KlaviyoPushOpened opened) => {
      for (final entry in (opened.keyValuePairs ?? const {}).entries)
        if (!entry.key.startsWith('__')) entry.key: entry.value,
    };

/// One-line summary of [opened] for `[push-test]` logs.
String describePushOpened(KlaviyoPushOpened opened) {
  final button = opened.button;
  final buttonText =
      button == null ? null : '${button.id}/${button.action.name}';
  return 'tap=${opened.tap.name} title=${pushTitle(opened.payload)} '
      'button=$buttonText webUrl=${opened.webUrl}';
}

/// One-line summary of a `getInitialPushNotification()` result.
String describeLaunchTap(KlaviyoPushOpened? launchTap) =>
    launchTap == null ? 'null' : describePushOpened(launchTap);

/// Set up listener for push data received in the foreground.
/// Background push data goes to klaviyoBackgroundPushDataHandler instead.
/// Called from ProfileTab after SDK initialization.
void setupPushDataListener() {
  final klaviyo = KlaviyoSDK();
  if (!klaviyo.isInitialized) {
    _logger.warning(
      'Cannot set up push data listener: SDK not initialized',
    );
    return;
  }

  // Cancel any existing subscription to prevent duplicates
  _pushDataSubscription?.cancel();

  _pushDataSubscription = klaviyo.onPushData.listen((pushData) {
    _logger.info('Push data received: ${pushData.payload}');
    _showPushDataAlert(pushData.payload);
  });
}

void _showPushDataAlert(
  Map<String, dynamic> userInfo, {
  String title = 'Push Data Received',
  String okButtonTestId = 'silent_push_ok_button',
}) {
  final context = _router.routerDelegate.navigatorKey.currentContext;
  if (context == null) {
    _logger.warning('Cannot show alert: context not available');
    return;
  }

  showAdaptiveDialog(
    context: context,
    builder: (BuildContext context) {
      return AlertDialog.adaptive(
        title: Text(title),
        content: SingleChildScrollView(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _formatUserInfo(userInfo),
              style: const TextStyle(
                fontFamily: 'Courier',
                fontSize: 12,
              ),
              textAlign: TextAlign.left,
            ),
          ),
        ),
        actions: [
          TestId(
            okButtonTestId,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ),
        ],
      );
    },
  );
}

String _formatUserInfo(Map<String, dynamic> userInfo) {
  const encoder = JsonEncoder.withIndent('  ');
  return encoder.convert(userInfo);
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Klaviyo Flutter SDK Example',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
        ),
        useMaterial3: true,
      ),
      routerConfig: _router,
    );
  }
}

// GoRouter configuration with bottom navigation
final GoRouter _router = GoRouter(
  initialLocation: '/profile',
  routes: [
    ShellRoute(
      builder: (context, state, child) {
        return ScaffoldWithNavBar(child: child);
      },
      routes: [
        GoRoute(
          path: '/profile',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: ProfileTab(),
          ),
        ),
        GoRoute(
          path: '/events',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: EventsTab(),
          ),
        ),
        GoRoute(
          path: '/forms',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: FormsTab(),
          ),
        ),
        GoRoute(
          path: '/push',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: PushTab(),
          ),
        ),
        GoRoute(
          path: '/inbox',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: InboxTab(),
          ),
        ),
        GoRoute(
          path: '/geofencing',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: GeofencingTab(),
          ),
        ),
        GoRoute(
          path: '/auth',
          pageBuilder: (context, state) => const NoTransitionPage(
            child: AuthTab(),
          ),
        ),
      ],
    ),
    // Pushed detail screen — sibling of the ShellRoute so it uses the root
    // navigator and covers the bottom nav bar.
    GoRoute(
      path: '/configure-auth-response/:id',
      builder: (context, state) => ConfigureAuthResponseScreen(
        responseId: state.pathParameters['id']!,
      ),
    ),
  ],
  redirect: (context, state) async {
    final url = state.uri.toString();
    _logger.info('Redirect called with URL: ${_redactFormsPreviewToken(url)}');
    _logger.fine(
      'URI scheme: ${state.uri.scheme}, path: ${state.uri.path}',
    );

    final klaviyo = KlaviyoSDK();

    // Start a draft in-app forms preview from the form editor's QR code or
    // copied preview link, then stay on the current page.
    final previewStarted = await klaviyo.handleFormsPreviewLink(state.uri);
    _logger.info('Forms preview link handled: $previewStarted');
    if (previewStarted) return state.matchedLocation;

    // Handle Klaviyo universal tracking links
    if (klaviyo.isInitialized) {
      _logger.fine('Checking if tracking link...');
      final isTrackingLink = klaviyo.handleUniversalTrackingLink(url);
      _logger.info('Is tracking link: $isTrackingLink');

      // If this is a tracking link, stay on current page (no navigation)
      // The SDK will resolve and broadcast the destination, triggering another redirect
      if (isTrackingLink) {
        _logger.fine(
          'Tracking link - staying on current location: ${state.matchedLocation}',
        );
        return state.matchedLocation;
      }
    }

    // Parse the path from custom scheme or universal link
    _logger.fine('URI authority: ${state.uri.authority}');
    final path = _parseDeepLinkPath(state.uri);
    _logger.fine('Parsed path: $path');

    // Redirect root to profile
    if (path == '/' || path.isEmpty) {
      _logger.fine(
        'Root path detected, redirecting to /profile',
      );
      return '/profile';
    }

    // Navigate to valid paths
    if (path != state.uri.path) {
      _logger.fine(
        'Path differs from state.uri.path, returning: $path',
      );
      return path;
    }

    _logger.fine('No redirect needed, returning null');
    return null;
  },
);

/// Parse deep link path from custom scheme or universal link URL
String _parseDeepLinkPath(Uri uri) {
  // For custom scheme URLs (e.g., com.klaviyo.flutterexample://product/123),
  // the URI parser treats the first segment as authority/host, not path
  if (uri.scheme.isNotEmpty && uri.scheme != 'http' && uri.scheme != 'https') {
    // Custom scheme: combine authority and path
    // For com.klaviyo.flutterexample://product/123:
    //   uri.authority = "product"
    //   uri.path = "/123"
    String path = uri.authority;

    // Append the path component if it exists and is not just "/"
    if (uri.path.isNotEmpty && uri.path != '/') {
      path = '$path${uri.path}';
    }

    // Remove trailing slash if present
    if (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }

    // Ensure path starts with /
    if (path.isNotEmpty && !path.startsWith('/')) {
      path = '/$path';
    }

    return path.isEmpty ? '/' : path;
  }

  // For universal links (http/https) or internal navigation (empty scheme),
  // go_router already parsed the path correctly
  return uri.path;
}

/// Scaffold with bottom navigation bar
class ScaffoldWithNavBar extends StatelessWidget {
  const ScaffoldWithNavBar({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: child,
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _calculateSelectedIndex(context),
        onTap: (index) => _onItemTapped(index, context),
        items: [
          BottomNavigationBarItem(
            icon: TestId(
              'nav_profile_tab',
              merge: false,
              child: const Icon(Icons.person),
            ),
            label: 'Profile',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_events_tab',
              merge: false,
              child: const Icon(Icons.send),
            ),
            label: 'Events',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_forms_tab',
              merge: false,
              child: const Icon(Icons.list_alt),
            ),
            label: 'Forms',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_push_tab',
              merge: false,
              child: const Icon(Icons.notifications),
            ),
            label: 'Push',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_geofencing_tab',
              merge: false,
              child: const Icon(Icons.location_on),
            ),
            label: 'Geofencing',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_inbox_tab',
              merge: false,
              child: const Icon(Icons.inbox),
            ),
            label: 'Inbox',
          ),
          BottomNavigationBarItem(
            icon: TestId(
              'nav_auth_tab',
              merge: false,
              child: const Icon(Icons.vpn_key),
            ),
            label: 'Auth',
          ),
        ],
      ),
    );
  }

  int _calculateSelectedIndex(BuildContext context) {
    final String location = GoRouterState.of(context).uri.path;
    if (location.startsWith('/profile')) {
      return 0;
    }
    if (location.startsWith('/events')) {
      return 1;
    }
    if (location.startsWith('/forms')) {
      return 2;
    }
    if (location.startsWith('/push')) {
      return 3;
    }
    if (location.startsWith('/geofencing')) {
      return 4;
    }
    if (location.startsWith('/inbox')) {
      return 5;
    }
    if (location.startsWith('/auth')) {
      return 6;
    }
    return 0;
  }

  void _onItemTapped(int index, BuildContext context) {
    switch (index) {
      case 0:
        context.go('/profile');
        break;
      case 1:
        context.go('/events');
        break;
      case 2:
        context.go('/forms');
        break;
      case 3:
        context.go('/push');
        break;
      case 4:
        context.go('/geofencing');
        break;
      case 5:
        context.go('/inbox');
        break;
      case 6:
        context.go('/auth');
        break;
    }
  }
}
