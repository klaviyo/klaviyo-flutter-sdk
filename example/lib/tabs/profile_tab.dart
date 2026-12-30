import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:klaviyo_flutter_sdk/klaviyo_flutter_sdk.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../main.dart' show setupPushDataListener, setupPushActionListener;
import '../widgets/build_info_button.dart';
import '../widgets/test_id.dart';
import 'forms_tab.dart';
import 'geofencing_tab.dart';

final _logger = Logger('KlaviyoExample');

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  final KlaviyoSDK _klaviyo = KlaviyoSDK();
  final TextEditingController _apiKeyController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _externalIdController = TextEditingController();
  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();
  final TextEditingController _listIdController = TextEditingController();
  final TextEditingController _customSourceController = TextEditingController();

  final Set<EmailConsent> _emailConsent = {};
  final Set<MessagingConsent> _smsConsent = {};
  final Set<MessagingConsent> _whatsappConsent = {};
  bool _allAvailableMarketing = false;

  bool _isInitialized = false;
  String? _initializedApiKey;
  String _status = 'Enter your Klaviyo API key to initialize';
  String? _currentEmail;
  String? _currentPhoneNumber;
  String? _currentExternalId;

  static const String _apiKeyPrefsKey = 'klaviyo_api_key';

  //#region Lifecycle

  @override
  void initState() {
    super.initState();
    _loadSavedApiKey();
  }

  Future<void> _loadSavedApiKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedApiKey = prefs.getString(_apiKeyPrefsKey);
      if (!mounted) return;

      if (savedApiKey != null && savedApiKey.isNotEmpty) {
        setState(() {
          _apiKeyController.text = savedApiKey;
        });
        // Only initialize if not already initialized
        if (!_klaviyo.isInitialized) {
          await _initializeSDK();
        } else {
          await _syncCurrentProfile();
          if (!mounted) return;
          setState(() {
            _isInitialized = true;
            _initializedApiKey = savedApiKey;
            _status = 'SDK already initialized';
          });
        }
      }
    } catch (e) {
      _logger.warning('Failed to load saved API key: $e');
    }
  }

  /// Updates the status line, dropping the update if the tab was disposed
  /// while an awaited SDK call was in flight.
  void _setStatus(String status) {
    if (!mounted) return;
    setState(() {
      _status = status;
    });
  }

  //#endregion

  //#region Business Logic

  Future<void> _initializeSDK() async {
    final apiKey = _apiKeyController.text.trim();

    if (apiKey.isEmpty) {
      _setStatus('Please enter an API key');
      return;
    }

    try {
      await _klaviyo.initialize(apiKey: apiKey);

      // Save API key
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_apiKeyPrefsKey, apiKey);

      // Register FCM token with Klaviyo (Android only)
      if (Platform.isAndroid) {
        try {
          final messaging = FirebaseMessaging.instance;
          final token = await messaging.getToken();
          if (token != null) {
            await _klaviyo.setPushToken(token);
          }
        } catch (e) {
          _logger.warning('Failed to register FCM token: $e');
        }
      }

      // Set up push data listener now that SDK is initialized
      setupPushDataListener();

      // Set up push action (open_url / action button) listener
      setupPushActionListener();

      // Sync current profile values
      await _syncCurrentProfile();
      if (!mounted) return;

      setState(() {
        _isInitialized = true;
        _initializedApiKey = apiKey;
        _status = 'SDK initialized successfully!';
      });
    } catch (e) {
      _setStatus('Failed to initialize: $e');
    }
  }

  Future<void> _syncCurrentProfile() async {
    try {
      final email = await _klaviyo.getEmail();
      final phoneNumber = await _klaviyo.getPhoneNumber();
      final externalId = await _klaviyo.getExternalId();
      if (!mounted) return;

      setState(() {
        _currentEmail = email;
        _currentPhoneNumber = phoneNumber;
        _currentExternalId = externalId;
      });
    } catch (e) {
      _setStatus('Failed to sync profile: $e');
    }
  }

  Future<void> _setEmail() async {
    if (!_isInitialized) return;

    try {
      await _klaviyo.setEmail(_emailController.text);
      await _syncCurrentProfile();
      _setStatus('Email set successfully');
    } catch (e) {
      _setStatus('Failed to set email: $e');
    }
  }

  Future<void> _setPhoneNumber() async {
    if (!_isInitialized) return;

    try {
      await _klaviyo.setPhoneNumber(_phoneController.text);
      await _syncCurrentProfile();
      _setStatus('Phone number set successfully');
    } catch (e) {
      _setStatus('Failed to set phone number: $e');
    }
  }

  Future<void> _setExternalId() async {
    if (!_isInitialized) return;

    try {
      await _klaviyo.setExternalId(_externalIdController.text);
      await _syncCurrentProfile();
      _setStatus('External ID set successfully');
    } catch (e) {
      _setStatus('Failed to set external ID: $e');
    }
  }

  Future<void> _setFullProfile() async {
    if (!_isInitialized) return;

    try {
      await _klaviyo.setProfile(
        KlaviyoProfile(
          email:
              _emailController.text.isNotEmpty ? _emailController.text : null,
          phoneNumber:
              _phoneController.text.isNotEmpty ? _phoneController.text : null,
          externalId: _externalIdController.text.isNotEmpty
              ? _externalIdController.text
              : null,
          firstName: _firstNameController.text.isNotEmpty
              ? _firstNameController.text
              : null,
          lastName: _lastNameController.text.isNotEmpty
              ? _lastNameController.text
              : null,
          properties: {'example_app_source': 'flutter_profile_tab'},
        ),
      );
      await _syncCurrentProfile();
      _setStatus('Full profile set successfully');
    } catch (e) {
      _setStatus('Failed to set profile: $e');
    }
  }

  Future<void> _resetProfile() async {
    if (!_isInitialized) return;

    try {
      await _klaviyo.resetProfile();
      await _syncCurrentProfile();
      if (!mounted) return;

      setState(() {
        _emailController.clear();
        _phoneController.clear();
        _externalIdController.clear();
        _firstNameController.clear();
        _lastNameController.clear();
        _status = 'Profile reset successfully';
      });
    } catch (e) {
      _setStatus('Failed to reset profile: $e');
    }
  }

  Future<void> _createSubscription() async {
    if (!_isInitialized) return;

    final listId = _listIdController.text.trim();
    if (listId.isEmpty) {
      _setStatus('Please enter a list ID');
      return;
    }

    final customSource = _customSourceController.text.trim();

    try {
      await _klaviyo.createSubscription(
        _allAvailableMarketing
            ? KlaviyoSubscription.allAvailableMarketing(
                listId: listId,
                customSource: customSource.isNotEmpty ? customSource : null,
              )
            : KlaviyoSubscription(
                listId: listId,
                channels: KlaviyoSubscriptionChannels(
                  email: _emailConsent.isNotEmpty ? _emailConsent : null,
                  sms: _smsConsent.isNotEmpty ? _smsConsent : null,
                  whatsapp:
                      _whatsappConsent.isNotEmpty ? _whatsappConsent : null,
                ),
                customSource: customSource.isNotEmpty ? customSource : null,
              ),
      );
      _setStatus('Subscription requested for list $listId');
    } catch (e) {
      _setStatus('Failed to create subscription: $e');
    }
  }

  Future<void> _resetSDK() async {
    try {
      // Reset profile first if initialized
      if (_isInitialized) {
        await _klaviyo.resetProfile();
      }

      // Clear saved API key
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_apiKeyPrefsKey);

      // Clear all controllers
      _apiKeyController.clear();
      _emailController.clear();
      _phoneController.clear();
      _externalIdController.clear();
      _firstNameController.clear();
      _lastNameController.clear();
      _listIdController.clear();
      _customSourceController.clear();
      _emailConsent.clear();
      _smsConsent.clear();
      _whatsappConsent.clear();
      _allAvailableMarketing = false;

      // Reset static state in other tabs
      FormsTab.resetState();
      GeofencingTab.resetState();
      if (!mounted) return;

      setState(() {
        _isInitialized = false;
        _initializedApiKey = null;
        _currentEmail = null;
        _currentPhoneNumber = null;
        _currentExternalId = null;
        _status = 'SDK reset. Enter API key to initialize';
      });
    } catch (e) {
      _setStatus('Failed to reset SDK: $e');
    }
  }

  //#endregion

  //#region View

  /// Checkbox that toggles [value] in [consentSet].
  Widget _buildConsentCheckbox<T>(
    String testId,
    String label,
    T value,
    Set<T> consentSet,
  ) {
    return TestId(
      testId,
      child: CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(label),
        value: consentSet.contains(value),
        // Channel selection is meaningless once the broad grant is requested.
        onChanged: _allAvailableMarketing
            ? null
            : (checked) {
                setState(() {
                  if (checked ?? false) {
                    consentSet.add(value);
                  } else {
                    consentSet.remove(value);
                  }
                });
              },
      ),
    );
  }

  Widget _buildProfileValueRow(String testId, String label, String? value) {
    return TestId(
      testId,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 120,
              child: Text(
                '$label:',
                style: const TextStyle(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value ?? '(not set)',
                style: TextStyle(
                  color: value != null ? Colors.black : Colors.grey.shade600,
                  fontStyle:
                      value != null ? FontStyle.normal : FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: const [BuildInfoButton()],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _isInitialized
                    ? Colors.green.shade100
                    : Colors.orange.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: TestId(
                'profile_status_text',
                child: Text(
                  _status,
                  style: TextStyle(
                    color: _isInitialized
                        ? Colors.green.shade900
                        : Colors.orange.shade900,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Current Profile Values Section
            if (_isInitialized) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Current Profile Values',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.blue.shade900,
                          ),
                        ),
                        TestId(
                          'profile_refresh_button',
                          child: IconButton(
                            icon: const Icon(Icons.refresh, size: 20),
                            onPressed: _syncCurrentProfile,
                            tooltip: 'Refresh profile values',
                          ),
                        ),
                      ],
                    ),
                    const Divider(),
                    _buildProfileValueRow(
                      'profile_current_company_id_text',
                      'Company ID',
                      _initializedApiKey,
                    ),
                    _buildProfileValueRow(
                      'profile_current_email_text',
                      'Email',
                      _currentEmail,
                    ),
                    _buildProfileValueRow(
                      'profile_current_phone_text',
                      'Phone Number',
                      _currentPhoneNumber,
                    ),
                    _buildProfileValueRow(
                      'profile_current_external_id_text',
                      'External ID',
                      _currentExternalId,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // API Key Section
            if (!_isInitialized) ...[
              TestId(
                'profile_api_key_field',
                child: TextField(
                  controller: _apiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'API Key',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'profile_initialize_button',
                child: ElevatedButton(
                  onPressed: _initializeSDK,
                  child: const Text('Initialize SDK'),
                ),
              ),
            ],

            // Profile Fields (only show when initialized)
            if (_isInitialized) ...[
              TestId(
                'profile_email_field',
                child: TextField(
                  controller: _emailController,
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.emailAddress,
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'profile_set_email_button',
                child: ElevatedButton(
                  onPressed: _setEmail,
                  child: const Text('Set Email'),
                ),
              ),
              const SizedBox(height: 20),
              TestId(
                'profile_phone_field',
                child: TextField(
                  controller: _phoneController,
                  decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.phone,
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'profile_set_phone_button',
                child: ElevatedButton(
                  onPressed: _setPhoneNumber,
                  child: const Text('Set Phone Number'),
                ),
              ),
              const SizedBox(height: 20),
              TestId(
                'profile_external_id_field',
                child: TextField(
                  controller: _externalIdController,
                  decoration: const InputDecoration(
                    labelText: 'External ID',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'profile_set_external_id_button',
                child: ElevatedButton(
                  onPressed: _setExternalId,
                  child: const Text('Set External ID'),
                ),
              ),
              const SizedBox(height: 20),
              TestId(
                'profile_first_name_field',
                child: TextField(
                  controller: _firstNameController,
                  decoration: const InputDecoration(
                    labelText: 'First Name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TestId(
                'profile_last_name_field',
                child: TextField(
                  controller: _lastNameController,
                  decoration: const InputDecoration(
                    labelText: 'Last Name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              TestId(
                'profile_set_full_profile_button',
                child: ElevatedButton(
                  onPressed: _setFullProfile,
                  child: const Text('Set Full Profile'),
                ),
              ),
              const SizedBox(height: 20),
              TestId(
                'profile_reset_profile_button',
                child: ElevatedButton(
                  onPressed: _resetProfile,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Reset Profile'),
                ),
              ),
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 10),

              // Subscription Section
              // Lives beside the profile identifiers because consent is validated
              // natively against the email/phone already set on the profile.
              TestId(
                'profile_subscription_section',
                merge: false,
                child: ExpansionTile(
                  title: TestId(
                    'profile_subscription_toggle',
                    child: const Text(
                      'Subscription',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  tilePadding: const EdgeInsets.all(2),
                  shape: const Border(),
                  childrenPadding: const EdgeInsets.symmetric(vertical: 8),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TestId(
                      'profile_subscription_list_id_field',
                      child: TextField(
                        controller: _listIdController,
                        decoration: const InputDecoration(
                          labelText: 'List ID',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TestId(
                      'profile_subscription_custom_source_field',
                      child: TextField(
                        controller: _customSourceController,
                        decoration: const InputDecoration(
                          labelText: 'Custom Source (optional)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    TestId(
                      'profile_subscription_all_marketing_switch',
                      child: SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('All available marketing'),
                        subtitle: const Text(
                          'Marketing consent on every identified channel',
                        ),
                        value: _allAvailableMarketing,
                        onChanged: (value) {
                          setState(() {
                            _allAvailableMarketing = value;
                          });
                        },
                      ),
                    ),
                    const Text('Email'),
                    _buildConsentCheckbox(
                      'profile_subscription_email_marketing_checkbox',
                      'Marketing',
                      EmailConsent.marketing,
                      _emailConsent,
                    ),
                    _buildConsentCheckbox(
                      'profile_subscription_email_open_tracking_checkbox',
                      'Open tracking',
                      EmailConsent.openTracking,
                      _emailConsent,
                    ),
                    const Text('SMS'),
                    _buildConsentCheckbox(
                      'profile_subscription_sms_marketing_checkbox',
                      'Marketing',
                      MessagingConsent.marketing,
                      _smsConsent,
                    ),
                    _buildConsentCheckbox(
                      'profile_subscription_sms_transactional_checkbox',
                      'Transactional',
                      MessagingConsent.transactional,
                      _smsConsent,
                    ),
                    const Text('WhatsApp'),
                    _buildConsentCheckbox(
                      'profile_subscription_whatsapp_marketing_checkbox',
                      'Marketing',
                      MessagingConsent.marketing,
                      _whatsappConsent,
                    ),
                    _buildConsentCheckbox(
                      'profile_subscription_whatsapp_transactional_checkbox',
                      'Transactional',
                      MessagingConsent.transactional,
                      _whatsappConsent,
                    ),
                    const SizedBox(height: 10),
                    TestId(
                      'profile_subscription_create_button',
                      child: ElevatedButton(
                        onPressed: _createSubscription,
                        child: const Text('Create Subscription'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 10),
              TestId(
                'profile_reset_sdk_button',
                child: ElevatedButton(
                  onPressed: _resetSDK,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.grey.shade700,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Reset SDK & Change API Key'),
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
    _apiKeyController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _externalIdController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _listIdController.dispose();
    _customSourceController.dispose();
    super.dispose();
  }
}
