import 'dart:async';
import 'package:flutter/material.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';

import '../widgets/test_id.dart';

class FormsTab extends StatefulWidget {
  const FormsTab({super.key});

  /// Reset the registration state (called when SDK is reset)
  static void resetState() {
    _FormsTabState.resetState();
  }

  @override
  State<FormsTab> createState() => _FormsTabState();
}

class _FormsTabState extends State<FormsTab> {
  final KlaviyoSDK _klaviyo = KlaviyoSDK();
  final TextEditingController _formIdController = TextEditingController();
  final TextEditingController _durationController = TextEditingController();

  // Forms preview: the pasted token is held in memory only and never logged.
  final TextEditingController _previewTokenController = TextEditingController();
  bool _previewEnabled = false;
  final TextEditingController _loadTimeoutController = TextEditingController();
  final TextEditingController _replayWindowController =
      TextEditingController(text: '10');
  bool _loadFailed = false;
  int _retryAttempts = 0;
  String _status = 'Manage in-app forms here';

  // Use a static variable to persist state across widget rebuilds
  static bool _isRegistered = false;

  // Lifecycle event tracking
  StreamSubscription<FormLifecycleEvent>? _lifecycleSubscription;
  bool _displayGateRequested = false;
  final List<String> _lifecycleEvents = [];

  /// Reset the static state (called when SDK is reset)
  static void resetState() {
    _isRegistered = false;
  }

  //#region Lifecycle

  @override
  void initState() {
    super.initState();
    // Update status based on current registration state
    if (_isRegistered) {
      _status = 'In-app forms are registered';
    }

    // Listen to form lifecycle events
    _lifecycleSubscription = _klaviyo.onFormLifecycleEvent.listen((event) {
      setState(() {
        final timestamp = DateTime.now().toIso8601String().substring(11, 19);
        final formIdInfo = event.formId.isNotEmpty ? ' (${event.formId})' : '';
        final formNameInfo =
            event.formName.isNotEmpty ? ' [${event.formName}]' : '';
        final extra = switch (event) {
          FormCtaClicked(:final buttonLabel, :final deepLinkUrl) =>
            ' button=$buttonLabel url=$deepLinkUrl',
          _ => '',
        };
        _lifecycleEvents.add(
          '[$timestamp] ${event.eventName}$formIdInfo$formNameInfo$extra',
        );
      });
    });

    if (_isRegistered) {
      _registerDisplayGate().ignore();
    }
  }

  Future<void> _registerDisplayGate() {
    _displayGateRequested = true;
    return _klaviyo.registerFormWillDisplayHandler((form) {
      if (!mounted) return true;
      setState(() {
        final timestamp = DateTime.now().toIso8601String().substring(11, 19);
        _lifecycleEvents.add(
          '[$timestamp] formWillDisplay (${form.formId}) '
          '[${form.formName}] type=${form.formType}',
        );
      });
      // Return form.formId != 'FORM_ID_TO_BLOCK' to block a specific form.
      return true;
    });
  }

  //#endregion

  //#region Business Logic

  Future<void> _registerForForms({bool retry = false}) async {
    if (!_klaviyo.isInitialized) {
      setState(() {
        _status =
            'SDK not initialized. Please initialize in Profile tab first.';
      });
      return;
    }

    try {
      final text = _durationController.text.trim();

      final InAppFormConfig? sessionConfig = switch (text) {
        '' => const InAppFormConfig(),
        '-1' => const InAppFormConfig.infinite(),
        _ => _parseFiniteConfig(text),
      };

      if (sessionConfig == null) {
        setState(() {
          _status = 'Invalid duration value. Please enter a number.';
        });
        return;
      }

      final loadText = _loadTimeoutController.text.trim();
      final replayText = _replayWindowController.text.trim();
      final loadSeconds = double.tryParse(loadText);
      final replaySeconds = double.tryParse(replayText);
      if ((loadText.isNotEmpty &&
              (loadSeconds == null ||
                  !loadSeconds.isFinite ||
                  loadSeconds <= 0)) ||
          replaySeconds == null ||
          !replaySeconds.isFinite ||
          replaySeconds < 0 ||
          replaySeconds > 30) {
        setState(() {
          _status =
              'Use a positive load timeout and a replay window from 0 to 30 seconds.';
        });
        return;
      }
      if (retry) {
        if (_retryAttempts >= 3) return;
        _retryAttempts++;
      } else {
        _retryAttempts = 0;
      }
      _loadFailed = false;
      final config = sessionConfig.copyWith(
        loadTimeout: loadSeconds == null
            ? null
            : Duration(microseconds: (loadSeconds * 1000000).round()),
        eventReplayWindow:
            Duration(microseconds: (replaySeconds * 1000000).round()),
        onFailure: () {
          if (!mounted) return;
          setState(() {
            _loadFailed = true;
            _isRegistered = false;
            _status =
                'Forms loading failed. Retry when ready ($_retryAttempts/3 retries used).';
            _lifecycleEvents.add(
              '[${DateTime.now().toIso8601String().substring(11, 19)}] Forms loading failed',
            );
          });
        },
      );
      await _registerDisplayGate();
      if (!mounted) return;
      await _klaviyo.registerForInAppForms(configuration: config);

      if (!mounted || _loadFailed) return;
      setState(() {
        _isRegistered = true;
        _status =
            'Forms registration command handled; awaiting native loading.';
      });
    } catch (e) {
      setState(() {
        _status = 'Failed to register for forms: $e';
      });
    }
  }

  Future<void> _applyPreviewToken() async {
    if (!_klaviyo.isInitialized) {
      setState(() {
        _status =
            'SDK not initialized. Please initialize in Profile tab first.';
      });
      return;
    }
    // An empty field ends the preview and returns to published forms.
    final token = _previewTokenController.text.trim();
    if (token.isNotEmpty && !isValidFormsPreviewToken(token)) {
      setState(() => _status = 'Malformed forms preview token');
      return;
    }
    if (token.isEmpty) {
      await _klaviyo.endFormsPreview();
    } else {
      await _klaviyo.startFormsPreview(token);
    }
    if (!mounted) return;
    setState(() {
      _status = token.isEmpty ? 'Forms preview ended' : 'Forms preview started';
    });
  }

  Future<void> _setPreviewEnabled(bool enabled) async {
    setState(() => _previewEnabled = enabled);
    if (!enabled) {
      _previewTokenController.clear();
      if (_klaviyo.isInitialized) {
        await _klaviyo.endFormsPreview();
      }
    }
  }

  InAppFormConfig? _parseFiniteConfig(String text) {
    final seconds = int.tryParse(text);
    if (seconds == null || seconds < 0) return null;

    return InAppFormConfig(
      sessionTimeoutDuration: Duration(seconds: seconds),
    );
  }

  Future<void> _openForm() async {
    if (!_klaviyo.isInitialized) {
      setState(() {
        _status = 'SDK not initialized.';
      });
      return;
    }
    final formId = _formIdController.text;
    await _klaviyo.openForm(formId);
    if (!mounted) return;
    setState(() {
      _status =
          'Open command handled; presentation is reported by lifecycle events.';
      _lifecycleEvents.add(
        '[${DateTime.now().toIso8601String().substring(11, 19)}] Open requested: $formId',
      );
    });
  }

  Future<void> _unregisterFromForms() async {
    if (!_klaviyo.isInitialized) {
      setState(() {
        _status = 'SDK not initialized.';
      });
      return;
    }

    try {
      await _klaviyo.unregisterFromInAppForms();
      setState(() {
        _isRegistered = false;
        _loadFailed = false;
        _status = 'Unregistered from in-app forms';
      });
    } catch (e) {
      setState(() {
        _status = 'Failed to unregister from forms: $e';
      });
    }
  }

  //#endregion

  //#region View

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Forms'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: [
            // Status
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isRegistered
                    ? Colors.green.shade100
                    : Colors.grey.shade200,
                borderRadius: BorderRadius.circular(8),
              ),
              child: TestId(
                'forms_status_text',
                child: Text(
                  _status,
                  style: TextStyle(
                    color: _isRegistered
                        ? Colors.green.shade900
                        : Colors.grey.shade800,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            if (!_isRegistered) ...[
              TestId(
                'forms_session_timeout_field',
                child: TextField(
                  controller: _durationController,
                  decoration: const InputDecoration(
                    labelText: 'Session Timeout (seconds)',
                    hintText: 'Leave empty for default (3600s)',
                    border: OutlineInputBorder(),
                    helperText:
                        'Enter -1 for infinite timeout, or number of seconds',
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(signed: true),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'forms_load_timeout_field',
                child: TextField(
                  controller: _loadTimeoutController,
                  decoration: const InputDecoration(
                    labelText: 'Load timeout (seconds)',
                    hintText: 'Blank uses the native network timeout',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'forms_event_replay_window_field',
                child: TextField(
                  controller: _replayWindowController,
                  decoration: const InputDecoration(
                    labelText: 'Event replay window (0–30 seconds)',
                    helperText: '0 keeps live events and disables history',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'forms_register_button',
                child: ElevatedButton(
                  onPressed: _loadFailed
                      ? (_retryAttempts < 3
                          ? () => _registerForForms(retry: true)
                          : null)
                      : _registerForForms,
                  child: Text(
                    _loadFailed
                        ? 'Retry Forms ($_retryAttempts/3)'
                        : 'Register for In-App Forms',
                  ),
                ),
              ),
            ] else ...[
              TestId(
                'forms_unregister_button',
                child: ElevatedButton(
                  onPressed: _unregisterFromForms,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Unregister from In-App Forms'),
                ),
              ),
            ],

            const SizedBox(height: 20),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Forms preview'),
              value: _previewEnabled,
              onChanged: _setPreviewEnabled,
            ),
            if (_previewEnabled)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _previewTokenController,
                      decoration: const InputDecoration(
                        labelText: 'Forms preview token',
                        hintText: 'Paste a token from Preview on device',
                        border: OutlineInputBorder(),
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _applyPreviewToken(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _applyPreviewToken,
                    child: const Text('Set'),
                  ),
                ],
              ),

            TestId(
              'forms_open_form_id_field',
              child: TextField(
                controller: _formIdController,
                decoration: const InputDecoration(
                  labelText: 'Form ID',
                  border: OutlineInputBorder(),
                  helperText: 'Register for forms before requesting a form.',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TestId(
              'forms_open_form_button',
              child: ElevatedButton(
                onPressed: _openForm,
                child: const Text('Open'),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Note: In-app forms will be displayed automatically based on your Klaviyo account configuration.',
              style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
            ),

            // Lifecycle Events Section
            if (_lifecycleEvents.isNotEmpty) ...[
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Form Activity',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  TestId(
                    'forms_clear_events_button',
                    child: IconButton(
                      icon: const Icon(Icons.clear_all),
                      onPressed: () {
                        setState(() {
                          _lifecycleEvents.clear();
                        });
                      },
                      tooltip: 'Clear events',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TestId(
                'forms_lifecycle_events_list',
                merge: false,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: ListView.builder(
                    itemCount: _lifecycleEvents.length,
                    itemBuilder: (context, index) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          _lifecycleEvents[index],
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  //#endregion

  @override
  void dispose() {
    _lifecycleSubscription?.cancel();
    if (_displayGateRequested) {
      _klaviyo.unregisterFormWillDisplayHandler().ignore();
    }
    _formIdController.dispose();
    _durationController.dispose();
    _previewTokenController.dispose();
    _loadTimeoutController.dispose();
    _replayWindowController.dispose();
    super.dispose();
  }
}
