// =============================================================================
//  VIMO  ·  My Ranch
//  Manage. Care. Grow.
//
//  A dairy-farm management app built on a golden-ratio design system with an
//  Apple-style Liquid Glass material layer.
//
//  Design foundations
//  ------------------
//  · Spacing sits on the 4-point grid (`Space`); corner radii, the type
//    ladder and proportions come from the phi ladder in `Gold`; colours are
//    the VIMO Milk palette in `Ink`. Nothing is an arbitrary number.
//  · All surfaces are squircles (superellipse corners), not circular-arc
//    rounded rectangles, matching Apple's continuous corner curvature.
//  · Glass surfaces carry a real specular rim, an inner sheen at the golden
//    minor (0.382) height, and layered ambient + key shadows.
//  · Physical motion runs on critically damped springs (`Motion`); fades and
//    colour changes use short ease-outs. Reduce Motion swaps both for fades.
// =============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as dart_ui show ImageFilter;

import 'package:audioplayers/audioplayers.dart' hide Source;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image_lib;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:record/record.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:latlong2/latlong.dart' as ll;
import 'package:geolocator/geolocator.dart' as geo;
import 'firebase_options.dart';
import 'web_runtime.dart';
import 'dance_native.dart' if (dart.library.js_interop) 'dance_web.dart';
import 'sync_support.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'voice_animal_check.dart';
import 'voice_parser.dart';
import 'milk_recognition_model.dart';
import 'mic_permission.dart';
import 'voice_diagnostics.dart';
import 'voice_journal.dart';
import 'voice_understanding.dart';
import 'voice_engine.dart';
import 'mascot/companion_moves.dart';
import 'mascot/companion_stage.dart';
import 'mascot/living_rig_renderer.dart';
import 'mascot/rig_model.dart';
import 'mascot/lip_sync.dart';
import 'voice_session.dart';
import 'voice_capture.dart';
import 'voice_capture_platform.dart';
import 'voice_capture_engine.dart';
import 'voice_speaker.dart';
import 'voice_speaker_platform.dart';
import 'voice_speaker_plugin.dart';
import 'milk_gemini.dart';
import 'voice_training_core.dart';
import 'package:crypto/crypto.dart';

part 'interface.dart';
part 'business.dart';
part 'social.dart';
part 'social_feed.dart';
part 'liquid_design.dart';
part 'design_tokens.dart';
part 'polish.dart';
part 'ui_sound.dart';
part 'google_account.dart';
part 'shop.dart';
part 'shop_screens.dart';
part 'shop_orders.dart';
part 'account.dart';
part 'social_profile.dart';
part 'requested_updates.dart';
part 'name_display.dart';
part 'ranch_inventory.dart';
part 'community.dart';
part 'vendor_stock_separation.dart';
part 'vendor_ride.dart';
part 'device_workspaces.dart';
part 'animal_roles.dart';
part 'onboarding.dart';
part 'share.dart';
part 'tamil_strings.dart';
part 'vendor_extras.dart';
part 'vendor_routes.dart';
part 'vimo_links.dart';
part 'milk_shop.dart';
part 'performance.dart';
part 'languages.dart';
part 'market.dart';
part 'location_gate.dart';
part 'vimo_team.dart';
part 'shop_reviews.dart';
part 'shop_social.dart';
part 'vendor_walkin_fridge.dart';
part 'voice_milk.dart';
part 'voice_out.dart';
part 'mascot/lab.dart';
part 'milk_entry.dart';
part 'voice_learning.dart';
part 'voice_bridge.dart';
part 'voice_conversations.dart';
part 'voice_training_screen.dart';

bool firebaseReady = false;
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();
final rootNavigatorKey = GlobalKey<NavigatorState>();
final appRouteObserver = RouteObserver<PageRoute<dynamic>>();
final vendorWorkspaceRevision = ValueNotifier<int>(0);
bool vendorSwipeInProgress = false;

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

/// Local visual-QA switch. Production builds keep this false unless the
/// developer explicitly passes --dart-define=VIMO_PREVIEW_MODE=true.
const bool vimoPreviewMode = bool.fromEnvironment('VIMO_PREVIEW_MODE');
// Local integration builds use an isolated demo project, never live ranch data.
const bool vimoUseEmulators = bool.fromEnvironment('VIMO_USE_EMULATORS');

/// One deliberate pre-launch reset. Keep this marker unchanged in every future
/// release: changing it would clear real customer data on the next app start.
const String prelaunchResetMarker = 'vimo_prelaunch_reset_20260826';

const List<String> backupBoxNames = [
  'animals',
  'milk_records',
  'food_records',
  'stock_records',
  'expense_records',
  'doctor_records',
  'purchase_records',
  'sale_records',
  'death_records',
  'calving_records',
  'settings',
  'family_users',
  'ranch_messages',
  'ranch_tasks',
  'notifications',
  'ranch_customers',
  'vendor_people',
  'vendor_entries',
  'shop_entries',
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Ink.canvasLow,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  try {
    await Firebase.initializeApp(
      options: vimoUseEmulators
          ? const FirebaseOptions(
              apiKey: 'demo-vimo-api-key',
              appId: '1:123456789:web:demo-vimo',
              messagingSenderId: '123456789',
              projectId: 'demo-vimo',
              authDomain: 'demo-vimo.firebaseapp.com',
            )
          : DefaultFirebaseOptions.currentPlatform,
    );
    // Test builds connect Auth to the emulator before anything else touches
    // it; otherwise restoring a saved sign-in calls the real service with
    // the demo key and the session is dropped.
    if (vimoUseEmulators) {
      await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
    }
    // Native Firebase Auth persists sessions automatically; setPersistence is
    // a web API and can make otherwise valid native initialization fail.
    if (kIsWeb) {
      try {
        await FirebaseAuth.instance.setPersistence(Persistence.LOCAL);
      } catch (_) {
        /* Storage restrictions must not disable Firebase itself. */
      }
    }
    if (kIsWeb) {
      FirebaseFirestore.instance.settings = const Settings(
        // Keep watch targets in IndexedDB across reconnects. The memory-only
        // cache plus forced long polling can hit the SDK's ca9/b815 target
        // teardown race and poison every subsequent read and write.
        persistenceEnabled: true,
        webExperimentalAutoDetectLongPolling: true,
      );
    }
    if (vimoUseEmulators) {
      FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8088);
    }
    // In the browser the saved sign-in is restored from the phone's storage
    // a moment after start. Wait for it (no network involved) so a
    // signed-in person goes straight to Home instead of flashing sign-in.
    if (kIsWeb) {
      try {
        await FirebaseAuth.instance.authStateChanges().first.timeout(
          const Duration(seconds: 3),
        );
      } catch (_) {}
    }
    firebaseReady = true;
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }
  } catch (_) {
    firebaseReady = false;
  }

  await Hive.initFlutter();
  // Open every box at once rather than one after another; each open is an
  // independent read of the phone's storage, so launch waits only for the
  // slowest one.
  await Future.wait([
    for (final name in backupBoxNames) Hive.openBox(name),
    // Private account messages must never enter a ranch backup or shared box.
    Hive.openBox('community_outbox'),
    Hive.openBox(ShopDrafts.boxName),
    // Route maps stay on this device and never enter ranch backups or sync.
    Hive.openBox(VendorRoutes.boxName),
  ]);

  // The voice log stays on this phone: never backed up or synced.
  await startVoiceDiagnostics();
  await openVoiceLearning();

  await applyPrelaunchResetOnce();
  await seedAnimals();
  await seedSettingsAndUsers();
  AutoSyncService.start();
  RanchNotificationService.start();
  // The chosen language's file is small and local; load it before the first
  // frame so the app never flashes English.
  await loadAppLanguage();

  runApp(const VimoApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _browserRuntime.markAppReady();
    // Load the interface sounds once the first frame is up, so launch never
    // waits on audio.
    unawaited(UiSound.preload());
    // Coming back from Google's page (sign-in where pop-ups are blocked):
    // a first-time Google account continues to its VIMO details.
    if (kIsWeb && firebaseReady) {
      unawaited(
        FirebaseAuth.instance
            .getRedirectResult()
            .then(completeGoogleProfile)
            .catchError((Object _) {}),
      );
    }
  });
}

// -----------------------------------------------------------------------------
//  Seeding
// -----------------------------------------------------------------------------

Future<void> applyPrelaunchResetOnce() async {
  if (vimoPreviewMode) return;
  final settings = Hive.box('settings');
  if (settings.get(prelaunchResetMarker) == true) return;

  final existingDeviceId = '${settings.get('deviceId', defaultValue: '')}';
  for (final name in backupBoxNames) {
    if (name == 'settings') continue;
    await Hive.box(name).clear();
  }
  await settings.clear();
  if (existingDeviceId.isNotEmpty) {
    await settings.put('deviceId', existingDeviceId);
  }
  await settings.put(prelaunchResetMarker, true);
}

Future<void> seedAnimals() async {
  final box = Hive.box('animals');
  if (box.isNotEmpty) return;
  // Production accounts start with an empty ranch. Demo animals are only
  // useful for explicit visual-QA builds and must never leak into a new user's
  // ranch or be uploaded to Firebase.
  if (!vimoPreviewMode) return;

  final base = <String, dynamic>{
    'status': 'Active',
    'mother': '',
    'arrivalDate': todayDate(),
    'source': 'Existing',
    'purchaseAmount': 0.0,
    'pregnancyStartDate': '',
    'pregnancyInjection': '',
    'milkingStopDate': '',
    'notes': '',
    'gender': '',
    'imageUrl': '',
    'imageData': '',
  };

  await box.add({
    ...base,
    'type': 'cow',
    'name': 'Lakshmi',
    'id': 'C001',
    'breed': 'HF Cross',
    'dob': '2021-05-01',
    'ageYears': 0,
    'ageMonths': 0,
    'ageDays': 0,
  });
  await box.add({
    ...base,
    'type': 'cow',
    'name': 'Ganga',
    'id': 'C002',
    'breed': 'Jersey Cross',
    'dob': '2022-02-10',
    'ageYears': 0,
    'ageMonths': 0,
    'ageDays': 0,
  });
  await box.add({
    ...base,
    'type': 'cow',
    'name': 'Ponni',
    'id': 'C003',
    'breed': 'Native Cow',
    'dob': '',
    'ageYears': 6,
    'ageMonths': 0,
    'ageDays': 0,
  });
  await box.add({
    ...base,
    'type': 'calf',
    'name': 'Kutty 1',
    'id': 'K001',
    'breed': 'HF Cross',
    'dob': todayDate(),
    'ageYears': 0,
    'ageMonths': 0,
    'ageDays': 0,
    'mother': 'Lakshmi',
    'source': 'Born',
    'gender': 'Female',
  });
}

Future<void> seedSettingsAndUsers() async {
  final settings = Hive.box('settings');

  Future<void> putIfMissing(String key, dynamic value) async {
    if (!settings.containsKey(key)) await settings.put(key, value);
  }

  await putIfMissing('appName', 'VIMO');
  await putIfMissing('farmName', 'My Ranch');
  await putIfMissing('ownerName', '');
  await putIfMissing('place', '');
  await putIfMissing('currency', '\u20b9');
  await putIfMissing('defaultMilkPrice', 60.0);
  await putIfMissing('languageMode', 'Tamil-English');
  await putIfMissing('ranchId', '');
  await putIfMissing('pendingRanchId', '');
  await putIfMissing('currentUser', '');
  await putIfMissing('currentRole', '');
  await putIfMissing('autoSyncEnabled', true);
  await putIfMissing('pendingSync', false);
  await putIfMissing('pendingSyncCount', 0);
  await putIfMissing('lastSyncedAt', '');
  await putIfMissing('syncStatus', 'Waiting for sync');
  await putIfMissing('lastAutoSyncReason', '');
  await putIfMissing('pendingAnimalEntryUpdates', <String, dynamic>{});
  await putIfMissing(
    'deviceId',
    'dev_${DateTime.now().millisecondsSinceEpoch}',
  );

  await normalizeFamilyUsers();

  if (vimoPreviewMode) {
    await settings.putAll({
      'currentUser': 'Appa',
      'currentRole': 'Admin',
      'languageMode': 'English',
    });
    final users = Hive.box('family_users');
    if (users.isEmpty) {
      await users.addAll([
        {'name': 'Appa', 'role': 'Admin', 'active': true},
        {'name': 'Amma', 'role': 'Editor', 'active': true},
        {'name': 'Selva', 'role': 'Data Entry', 'active': true},
      ]);
    }
    final taskBox = Hive.box('ranch_tasks');
    final messageBox = Hive.box('ranch_messages');
    if (taskBox.isEmpty && messageBox.isEmpty) {
      const taskId = 'preview_task';
      final taskKey = await taskBox.add({
        'taskId': taskId,
        'title': 'Upload milk data',
        'note': "Don't forget",
        'assignee': 'Selva',
        'assignedBy': 'Appa',
        'dueDate': todayDate(),
        'dueTime': '18:00',
        'completed': false,
        'createdAt': DateTime.now()
            .subtract(const Duration(minutes: 5))
            .toIso8601String(),
        'date': todayDate(),
        'time': currentTime(),
      });
      await messageBox.addAll([
        {
          'text': 'Morning milk entry is ready',
          'sender': 'Amma',
          'date': todayDate(),
          'time': '08:21',
          'createdAt': DateTime.now()
              .subtract(const Duration(minutes: 12))
              .toIso8601String(),
        },
        {
          'text': 'Thank you, I will check it',
          'sender': 'Appa',
          'date': todayDate(),
          'time': '08:24',
          'createdAt': DateTime.now()
              .subtract(const Duration(minutes: 8))
              .toIso8601String(),
        },
        {
          'text': 'Upload milk data',
          'sender': 'Appa',
          'taskId': taskId,
          'eventType': 'assigned',
          'date': todayDate(),
          'time': '08:27',
          'createdAt': DateTime.now()
              .subtract(const Duration(minutes: 5))
              .toIso8601String(),
          'previewTaskKey': taskKey,
        },
      ]);
    }
  }
}

String normalizeFamilyRole(String role) {
  final value = role.trim().toLowerCase();
  if (value == 'owner' || value == 'admin') return 'Admin';
  if (value == 'manager' || value == 'editor') return 'Editor';
  if (value == 'basic' ||
      value == 'basic entry' ||
      value == 'entry' ||
      value == 'data entry' ||
      value == 'viewer') {
    return 'Data Entry';
  }
  return 'Data Entry';
}

int familyUserUpdatedAt(Map<String, dynamic> user) {
  final millis = toInt(user['updatedAtMillis']);
  if (millis > 0) return millis;
  return DateTime.tryParse(txt(user, 'createdAt'))?.millisecondsSinceEpoch ?? 0;
}

List<Map<String, dynamic>> deduplicateFamilyUsers(Iterable<Map> values) {
  final byName = <String, Map<String, dynamic>>{};
  for (final raw in values) {
    final user = Map<String, dynamic>.from(raw);
    final name = txt(user, 'name').trim();
    if (name.isEmpty) continue;

    user['name'] = name;
    user['role'] = normalizeFamilyRole(txt(user, 'role', 'Data Entry'));
    final identity = name.toLowerCase();
    final current = byName[identity];
    if (current == null ||
        familyUserUpdatedAt(user) >= familyUserUpdatedAt(current)) {
      byName[identity] = user;
    }
  }
  return byName.values.toList();
}

String userKeyFor(String name, String _) =>
    cloudSafeId(name.trim().toLowerCase());

Future<void> normalizeFamilyUsers() async {
  final users = Hive.box('family_users');
  final cleaned = deduplicateFamilyUsers(users.values.whereType<Map>())
      .where((user) {
        // Older demo builds manufactured these rows on every device. They are
        // not real authenticated members and should disappear during upgrade.
        final system = txt(user, 'addedBy') == 'System';
        final noUid = txt(user, 'authUid').isEmpty;
        final legacyId = {
          'selva_owner',
          'brother_manager',
          'father_viewer',
        }.contains(txt(user, 'userId'));
        return !(system && noUid && legacyId);
      })
      .map((user) {
        final uid = txt(user, 'authUid');
        return <String, dynamic>{
          ...user,
          'userId': uid.isNotEmpty
              ? uid
              : txt(
                  user,
                  'userId',
                  userKeyFor(
                    txt(user, 'name'),
                    txt(user, 'role', 'Data Entry'),
                  ),
                ),
          'role': normalizeFamilyRole(txt(user, 'role', 'Data Entry')),
          'active': user['active'] ?? true,
        };
      })
      .toList();
  AutoSyncService.beginRemoteWrite();
  try {
    await users.clear();
  } finally {
    AutoSyncService.endRemoteWrite();
  }
  for (final user in cleaned) {
    await AutoSyncService.putRemote(users, txt(user, 'userId'), user);
  }
}

/// Before recording a voice note: checks the microphone with the shared
/// helper (asking with the pop-up when it still can), then the recorder.
/// When only Settings can allow it, the message offers to open Settings.
Future<bool> ensureRecordingMic(
  BuildContext context,
  AudioRecorder recorder,
) async {
  final access = await ensureMicPermission();
  if (access.isGranted && await recorder.hasPermission()) return true;
  if (!context.mounted) return false;
  if (access.needsSettings && !kIsWeb) {
    snack(
      context,
      ui('Microphone permission is needed'),
      actionLabel: bi('Open Settings', 'Settings திற'),
      onAction: () => unawaited(openMicSettings()),
    );
  } else {
    snack(context, ui('Microphone permission is needed'));
  }
  return false;
}

// -----------------------------------------------------------------------------
//  Cross-platform file helpers
// -----------------------------------------------------------------------------

Future<bool> downloadCsvFile(String fileName, String csvContent) async {
  final contentWithBom = '\ufeff$csvContent';
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save VIMO report',
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const ['csv'],
    bytes: Uint8List.fromList(utf8.encode(contentWithBom)),
  );
  return path != null;
}

Future<bool> downloadJsonFile(String fileName, String jsonContent) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save VIMO backup',
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const ['json'],
    bytes: Uint8List.fromList(utf8.encode(jsonContent)),
  );
  return path != null;
}

/// Saves plain text (a Markdown report) through the same save dialog.
Future<bool> downloadTextFile(
  String fileName,
  String content, {
  String extension = 'txt',
}) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save VIMO report',
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: [extension],
    bytes: Uint8List.fromList(utf8.encode(content)),
  );
  return path != null;
}

Future<bool> downloadExcelFile(String fileName, String workbookContent) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save complete VIMO Excel workbook',
    fileName: fileName,
    type: FileType.custom,
    allowedExtensions: const ['xls'],
    bytes: Uint8List.fromList(utf8.encode(workbookContent)),
  );
  return path != null;
}

String safeFileName(String text) =>
    text.toLowerCase().replaceAll(' ', '_').replaceAll('/', '_');

String cleanFoodLabel(String value) => value
    .replaceAll('\u{1F6CD}\u{FE0F}', '')
    .replaceAll('\u{1F6CD}', '')
    .replaceAll('\u{1F33E}', '')
    .replaceAll('\u{1F331}', '')
    .trim();

String buildBackupJson() {
  final backup = <String, dynamic>{
    'app': 'VIMO',
    'version': 'v20',
    'addedBy': currentUserName(),
    'createdAt': DateTime.now().toIso8601String(),
  };

  for (final boxName in backupBoxNames) {
    final box = Hive.box(boxName);
    if (boxName == 'settings') {
      backup[boxName] = box.toMap().map(
        (key, value) => MapEntry('$key', value),
      );
    } else {
      backup[boxName] = box.values
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
  }

  return const JsonEncoder.withIndent('  ').convert(backup);
}

String _xml(dynamic value) => '$value'
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _excelLabel(String key) {
  final spaced = key
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (match) => '${match.group(1)} ${match.group(2)}',
      )
      .replaceAll('_', ' ')
      .trim();
  if (spaced.isEmpty) return key;
  return spaced
      .split(RegExp(r'\s+'))
      .map(
        (word) => word.isEmpty
            ? word
            : '${word[0].toUpperCase()}${word.substring(1)}',
      )
      .join(' ');
}

String _excelValue(dynamic value) {
  if (value == null) return '';
  if (value is Uint8List || value is ByteData) return '[image stored in app]';
  if (value is Map || value is Iterable) {
    try {
      return jsonEncode(value);
    } catch (_) {
      return '$value';
    }
  }
  return '$value';
}

String _excelCell(dynamic value, {String? style}) {
  final safeStyle = style == null ? '' : ' ss:StyleID="$style"';
  if (value is num && value.isFinite) {
    return '<Cell$safeStyle><Data ss:Type="Number">$value</Data></Cell>';
  }
  return '<Cell$safeStyle><Data ss:Type="String">${_xml(_excelValue(value))}</Data></Cell>';
}

String excelWorksheetName(String name) {
  final cleaned = name
      .replaceAll(RegExp(r'[:\\/?*\[\]\x00-\x1f]'), ' ')
      .trim()
      .replaceAll(RegExp(r"^'+|'+$"), '')
      .trim();
  if (cleaned.isEmpty) return 'Sheet';
  var end = math.min(31, cleaned.length);
  // Keep a valid UTF-16 string when a long name ends inside an emoji pair.
  if (end < cleaned.length &&
      cleaned.codeUnitAt(end - 1) >= 0xD800 &&
      cleaned.codeUnitAt(end - 1) <= 0xDBFF) {
    end--;
  }
  return cleaned.substring(0, end);
}

Map<String, dynamic>? latestActivityFrom(
  Iterable<Map<String, dynamic>> records,
) {
  Map<String, dynamic>? latest;
  for (final record in records) {
    if (latest == null || activityDate(record).isAfter(activityDate(latest))) {
      latest = record;
    }
  }
  return latest;
}

String _excelWorksheet(
  String name,
  List<Map<String, dynamic>> data, {
  List<String>? preferredColumns,
}) {
  final keys = <String>[];
  for (final key in preferredColumns ?? const <String>[]) {
    if (!keys.contains(key)) keys.add(key);
  }
  for (final row in data) {
    for (final key in row.keys) {
      if (isInternalField(key)) continue;
      if (!keys.contains(key)) keys.add(key);
    }
  }
  if (keys.isEmpty) keys.add('status');

  final safeName = excelWorksheetName(name);
  final b = StringBuffer(
    '<Worksheet ss:Name="${_xml(safeName)}"><Table>'
    '<Row ss:StyleID="header">',
  );
  for (final key in keys) {
    b.write(_excelCell(_excelLabel(key), style: 'header'));
  }
  b.write('</Row>');
  if (data.isEmpty) {
    b.write('<Row>${_excelCell('No records yet')}</Row>');
  } else {
    for (final row in data) {
      b.write('<Row>');
      for (final key in keys) {
        b.write(_excelCell(row[key]));
      }
      b.write('</Row>');
    }
  }
  b.write(
    '</Table><WorksheetOptions xmlns="urn:schemas-microsoft-com:office:excel">'
    '<FreezePanes/><FrozenNoSplit/><SplitHorizontal>1</SplitHorizontal>'
    '<TopRowBottomPane>1</TopRowBottomPane><ActivePane>2</ActivePane>'
    '</WorksheetOptions></Worksheet>',
  );
  return b.toString();
}

String buildCompleteExcelWorkbook({bool includeVendor = true}) {
  List<Map<String, dynamic>> boxData(String boxName) => Hive.box(boxName).values
      .whereType<Map>()
      .map((value) => Map<String, dynamic>.from(value))
      .toList();

  final summary = <Map<String, dynamic>>[
    {'detail': 'App', 'value': appName()},
    {'detail': 'Ranch', 'value': farmName()},
    {'detail': 'Owner', 'value': ownerName()},
    {'detail': 'Place', 'value': placeName()},
    {'detail': 'Exported at', 'value': DateTime.now().toIso8601String()},
    {'detail': 'Active cows', 'value': animalsBy('cow').length},
    {'detail': 'Active calves', 'value': animalsBy('calf').length},
    {'detail': 'Total milk (L)', 'value': milkTotal('All')},
    {'detail': 'Total income', 'value': saleIncome('All')},
    {'detail': 'Total expense', 'value': totalExpense('All')},
    {'detail': 'Net result', 'value': profit('All')},
  ];

  final settings = Hive.box('settings')
      .toMap()
      .entries
      .where((entry) => !{'deviceId', 'firebaseUid'}.contains('${entry.key}'))
      .map(
        (entry) => <String, dynamic>{
          'setting': '${entry.key}',
          'value': entry.value,
        },
      )
      .toList();

  final workbook = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<?mso-application progid="Excel.Sheet"?>'
    '<Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" '
    'xmlns:o="urn:schemas-microsoft-com:office:office" '
    'xmlns:x="urn:schemas-microsoft-com:office:excel" '
    'xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">'
    '<DocumentProperties xmlns="urn:schemas-microsoft-com:office:office">'
    '<Author>VIMO</Author><Company>${_xml(farmName())}</Company>'
    '<Title>Complete Ranch Data</Title></DocumentProperties>'
    '<Styles><Style ss:ID="Default" ss:Name="Normal">'
    '<Alignment ss:Vertical="Center"/><Font ss:FontName="Courier New" ss:Size="11"/>'
    '</Style><Style ss:ID="header"><Font ss:FontName="Courier New" ss:Bold="1" ss:Color="#FFFFFF"/>'
    '<Interior ss:Color="#5B23D9" ss:Pattern="Solid"/>'
    '<Alignment ss:Vertical="Center"/></Style></Styles>',
  );
  workbook
    ..write(
      _excelWorksheet(
        'Summary',
        summary,
        preferredColumns: const ['detail', 'value'],
      ),
    )
    ..write(
      _excelWorksheet(
        'Cows and Calves',
        boxData('animals'),
        preferredColumns: const [
          'id',
          'name',
          'type',
          'breed',
          'gender',
          'dob',
          'status',
          'mother',
          'source',
          'arrivalDate',
          'purchaseAmount',
          'notes',
        ],
      ),
    )
    ..write(_excelWorksheet('Milk Records', boxData('milk_records')))
    ..write(_excelWorksheet('Legacy Feed Records', boxData('food_records')))
    ..write(_excelWorksheet('Stock Ledger', boxData('stock_records')))
    ..write(_excelWorksheet('Other Expenses', boxData('expense_records')))
    ..write(_excelWorksheet('Doctor Visits', boxData('doctor_records')))
    ..write(_excelWorksheet('Purchases', boxData('purchase_records')))
    ..write(_excelWorksheet('Sales', boxData('sale_records')))
    ..write(
      includeVendor
          ? _excelWorksheet('Vendor People', boxData('vendor_people'))
          : '',
    )
    ..write(
      includeVendor
          ? _excelWorksheet('Vendor Ledger', boxData('vendor_entries'))
          : '',
    )
    ..write(
      includeVendor
          ? _excelWorksheet('Shop Ledger', boxData('shop_entries'))
          : '',
    )
    ..write(_excelWorksheet('Deaths and Loss', boxData('death_records')))
    ..write(_excelWorksheet('Calving Records', boxData('calving_records')))
    ..write(_excelWorksheet('Family Users', boxData('family_users')))
    ..write(
      _excelWorksheet(
        'Ranch Settings',
        settings,
        preferredColumns: const ['setting', 'value'],
      ),
    )
    ..write('</Workbook>');
  return workbook.toString();
}

Future<void> restoreBackupData(BuildContext context) async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['json'],
    allowMultiple: false,
    withData: true,
  );
  final bytes = result?.files.firstOrNull?.bytes;
  if (bytes == null) return;

  if (!context.mounted) return;

  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) {
      snack(context, 'Invalid backup file');
      return;
    }

    for (final boxName in backupBoxNames) {
      final value = decoded[boxName];
      final box = Hive.box(boxName);
      if (boxName == 'settings' && value is Map) {
        await box.clear();
        for (final entry in value.entries) {
          await box.put('${entry.key}', entry.value);
        }
      } else if (value is List) {
        await box.clear();
        for (final item in value) {
          if (item is Map) await box.add(Map<String, dynamic>.from(item));
        }
      }
    }

    if (context.mounted) snack(context, 'Backup restored successfully');
  } catch (_) {
    if (context.mounted) {
      snack(context, 'Restore failed. Please choose a valid backup file');
    }
  }
}

Future<String?> pickImageDataUrl({bool social = false}) async {
  // iOS home-screen PWAs are much more reliable when the native HTML file
  // input is opened directly from the tap event. BrowserRuntime provides that
  // path on web; desktop/mobile Flutter keeps FilePicker as the fallback.
  if (kIsWeb) {
    final image = await _browserRuntime.pickImageDataUrl();
    if (image == null) return null;
    final compressed = social ? image : await compressAnimalPhotoDataUrl(image);
    if (compressed == null) throw StateError('Could not load this photo');
    return compressed;
  }

  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
    allowMultiple: false,
    withData: true,
  );
  final file = result?.files.firstOrNull;
  Uint8List? bytes = file?.bytes;
  if ((bytes == null || bytes.isEmpty) && file?.readStream != null) {
    final chunks = <int>[];
    await for (final chunk in file!.readStream!) {
      chunks.addAll(chunk);
      if (chunks.length > 8 * 1024 * 1024) return null;
    }
    bytes = Uint8List.fromList(chunks);
  }
  if (file == null || bytes == null || bytes.isEmpty) return null;

  // Keeping photos bounded prevents a single camera image from making the
  // offline Hive database and every Firebase sync unnecessarily huge.
  if (bytes.lengthInBytes > 8 * 1024 * 1024) return null;

  final source = 'data:image/jpeg;base64,${base64Encode(bytes)}';
  return social ? source : compressAnimalPhotoDataUrl(source);
}

/// Phone camera images are often several megabytes, while a Firestore document
/// has a hard 1 MiB limit. Keep the local/cloud animal record comfortably below
/// that ceiling, without changing the visible profile quality.
Future<String?> compressAnimalPhotoDataUrl(String source) async {
  final comma = source.indexOf(',');
  if (comma < 0) return null;
  try {
    final bytes = base64Decode(source.substring(comma + 1));
    final compressed = await compute(_compressAnimalPhotoBytes, bytes);
    if (compressed == null || compressed.isEmpty) return null;
    return 'data:image/jpeg;base64,${base64Encode(compressed)}';
  } catch (_) {
    return null;
  }
}

Uint8List? _compressAnimalPhotoBytes(Uint8List bytes) {
  var decoded = image_lib.decodeImage(bytes);
  if (decoded == null) return null;
  decoded = image_lib.bakeOrientation(decoded);

  const maxSide = 960;
  if (decoded.width > maxSide || decoded.height > maxSide) {
    decoded = decoded.width >= decoded.height
        ? image_lib.copyResize(decoded, width: maxSide)
        : image_lib.copyResize(decoded, height: maxSide);
  }

  var quality = 78;
  var encoded = Uint8List.fromList(
    image_lib.encodeJpg(decoded, quality: quality),
  );
  // Base64 adds ~33%; target 430 KiB leaves generous room for animal fields.
  while (encoded.lengthInBytes > 430 * 1024 && quality > 52) {
    quality -= 8;
    encoded = Uint8List.fromList(
      image_lib.encodeJpg(decoded, quality: quality),
    );
  }
  if (encoded.lengthInBytes > 430 * 1024) {
    final smaller = decoded.width >= decoded.height
        ? image_lib.copyResize(decoded, width: 720)
        : image_lib.copyResize(decoded, height: 720);
    encoded = Uint8List.fromList(image_lib.encodeJpg(smaller, quality: 58));
  }
  return encoded.lengthInBytes <= 520 * 1024 ? encoded : null;
}

// =============================================================================
//  PART 2 — DESIGN SYSTEM
//  Golden-ratio tokens, palette, squircle geometry, Liquid Glass material
// =============================================================================

/// Every dimension in this app is derived from phi (the golden ratio) or from
/// the Fibonacci sequence, which converges on phi. No magic numbers.
class Gold {
  const Gold._();

  static const double phi = 1.618033988749895;
  static const double invPhi = 0.618033988749895;
  static const double sqrtPhi = 1.272019649514069;

  /// 1 - 1/phi. The "golden minor" — used for sheen height and split points.
  static const double minor = 0.381966011250105;

  // Spacing lives in [Space] on the 4-point grid.

  // --- Corner radii (phi-stepped) -------------------------------------------
  static const double r8 = 8;
  static const double r13 = 13;
  static const double r21 = 21;
  static const double r27 = 27;
  static const double r34 = 34;
  static const double r55 = 55;

  // --- Type scale -----------------------------------------------------------
  // Base 13, stepped by sqrt(phi) and phi:
  // 13/phi = 8 · 13 = 13 · 13*sqrtPhi = 16.5 · 13*phi = 21
  // 21*sqrtPhi = 27 · 21*phi = 34 · 34*sqrtPhi = 43
  static const double t10 = 10;
  static const double t11 = 11;
  static const double t13 = 13;
  static const double t16 = 16;
  static const double t21 = 21;
  static const double t27 = 27;
  static const double t34 = 34;
  static const double t43 = 43;

  // --- Motion ---------------------------------------------------------------
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration base = Duration(milliseconds: 260);
  static const Duration slow = Duration(milliseconds: 420);
  static const Duration ambient = Duration(milliseconds: 680);
  static const Curve ease = Curves.easeOutCubic;
  static const Curve easeIn = Curves.easeInCubic;

  // --- Layout ---------------------------------------------------------------
  /// Phone-width content column. 377 is a Fibonacci number.
  static const double contentWidth = 377;

  /// Desktop-width content column for the main web workspace.
  static const double wideContentWidth = 987;

  /// Golden angle in radians (137.507°) — used to distribute sparkles so they
  /// never visually clump, the same way seeds pack in a sunflower head.
  static const double goldenAngle = 2.399963229728653;

  /// Apple's concentric-corner rule: an inner radius equals the outer radius
  /// minus the padding between them, so the two curves stay parallel.
  static double concentric(double outer, double pad) =>
      math.max(4.0, outer - pad);
}

/// Apple system colours, in light and dark appearance.
///
/// Every colour follows the iOS semantic system (label, secondary label,
/// grouped backgrounds, fills, separators and system tints) so the app reads
/// like a native iPhone app and follows the person's Light / Dark setting.
/// Values are resolved when a widget builds; [VimoApp] rebuilds the whole tree
/// when the system appearance changes.
class Ink {
  const Ink._();

  /// Set by [VimoApp] from the system appearance.
  static bool dark = false;

  static Color _c(int light, int dim) => Color(dark ? dim : light);

  // Brand: the VIMO Milk purples. Royal purple #5A2CA0 is the tint; deep
  // purple #3B1D5D carries display text and the hero wash. Dark variants are
  // lighter so tinted text keeps 4.5:1 or better on the dark canvas.
  static Color get violet => _c(0xFF6A3CC0, 0xFFA98BF0);
  static Color get violetDeep => _c(0xFF5A2CA0, 0xFFB79CF0);
  static Color get violetDark => _c(0xFF3B1D5D, 0xFFCDB8FA);

  /// Tint used as a fill behind white labels (prominent buttons, selected
  /// segments, switches, sent bubbles): royal purple, white on it 9.1:1
  /// (light) and 5.7:1 (dark). [violetDeep] is tuned for tinted text instead.
  static Color get tint => _c(0xFF5A2CA0, 0xFF7A4BC9);

  /// Deep purple, the brand's darkest tone (12.5:1 on the light canvas).
  static Color get deepPurple => _c(0xFF3B1D5D, 0xFFCDB8FA);

  /// VIMO orange. One meaning only: today and milk highlights (the today's
  /// milk figure, its session dots, live/now markers). Never body text on
  /// light surfaces (2.6:1); use [orangeText] for words.
  static Color get orange => _c(0xFFFF7A00, 0xFFFF9A3C);
  static Color get orangeText => _c(0xFFB35300, 0xFFFF9A3C);

  /// Warm cream surface for friendly notices (birthday, tips). Text on it
  /// uses [deepPurple] (12.6:1).
  static Color get cream => _c(0xFFFFF3E0, 0xFF2B2016);

  // Labels: label, label, secondary label, tertiary label.
  static Color get navy => _c(0xFF000000, 0xFFFFFFFF);
  static Color get body => _c(0xFF1C1C1E, 0xFFF2F2F7);
  static Color get muted => _c(0xFF6C6C70, 0xFF98989F);
  static Color get faint => _c(0xFF8E8E93, 0xFF7C7C82);

  // Grouped backgrounds: canvas (primary), surface (cells), surface2. The
  // canvas is a soft lavender (light) and a purple-black (dark), so white
  // cells read as frosted cards on the brand colour.
  static Color get canvasTop => _c(0xFFF5F2FA, 0xFF0D0A12);
  static Color get canvasMid => canvasTop;
  static Color get canvasLow => canvasTop;
  static Color get surface => _c(0xFFFFFFFF, 0xFF1C1824);
  static Color get surface2 => _c(0xFFF0ECF7, 0xFF2A2533);

  /// Elevated surfaces (sheets, alerts) and the cells drawn on them.
  static Color get sheet => _c(0xFFF5F2FA, 0xFF1C1824);
  static Color get sheetCell => _c(0xFFFFFFFF, 0xFF2A2533);

  /// Tertiary system fill: text fields, segmented tracks, gray buttons.
  static Color get fill => _c(0x1F767680, 0x3D767680);
  static Color get fillStrong => _c(0x33787880, 0x5C787880);
  static Color get separator => _c(0x4A3C3C43, 0xA6545458);

  /// Bars (navigation and tab bars) before the blur is applied.
  static Color get bar => _c(0xD9FAF8FD, 0xD91C1824);

  /// The regular Liquid Glass fill, laid over the blurred, saturated
  /// backdrop. Light enough for content colour to show through, dense enough
  /// to keep labels at 4.5:1.
  static Color get glass => _c(0x85FCFBFE, 0x8C2A2533);

  /// Set by [VimoApp] from the browser's Reduce Transparency preference, the
  /// in-app setting, or a low-end device. Liquid Glass becomes opaque while
  /// it is on.
  static bool reduceTransparency = false;

  /// The brand tint on a light wash, used behind selected or featured items.
  static Color get lavender => _c(0xFFEEE7F9, 0xFF2A2140);

  // System tints.
  static Color get green => _c(0xFF34C759, 0xFF30D158);
  static Color get amber => _c(0xFFFF9500, 0xFFFF9F0A);
  static Color get red => _c(0xFFFF3B30, 0xFFFF453A);
  static Color get blue => _c(0xFF007AFF, 0xFF0A84FF);
  // Accessible text tones of the tints (4.5:1 on the grouped backgrounds).
  static Color get amberText => _c(0xFFC93400, 0xFFFFB340);
  static Color get greenText => _c(0xFF248A3D, 0xFF30D158);
  static Color get redText => _c(0xFFD70015, 0xFFFF6961);

  // Brand artwork tones, identical in both appearances: washes over the
  // hero illustration and text on gold keep their contrast in Dark Mode.
  static const Color brandDeep = Color(0xFF3B1D5D);
  static const Color brandRoyal = Color(0xFF5A2CA0);

  // Rank artwork (illustration colours, identical in both appearances).
  static const Color goldLight = Color(0xFFFBE08B);
  static const Color goldBase = Color(0xFFF2C13D);
  static const Color goldDeep = Color(0xFFDC9C1E);

  static const Color rankPurpleLight = Color(0xFFC6A9F7);
  static const Color rankPurpleBase = Color(0xFFA67FE8);
  static const Color rankPurpleDeep = Color(0xFF7F51D4);

  static const Color rankGreenLight = Color(0xFFC6E3A2);
  static const Color rankGreenBase = Color(0xFFA0C878);
  static const Color rankGreenDeep = Color(0xFF74A44C);
}

// -----------------------------------------------------------------------------
//  Squircle geometry
// -----------------------------------------------------------------------------

/// Builds a superellipse ("squircle") path.
///
/// A plain rounded rectangle joins its straight edges to a circular arc, which
/// leaves a visible curvature discontinuity at the join. Apple's shapes instead
/// ease into the corner over a longer run, so curvature changes continuously.
/// Extending the corner to 1.5x the radius along each edge and pulling the
/// control points to 0.55x reproduces that continuity closely, and keeps the
/// tangent parallel to the edge at both ends of every corner.
Path squirclePath(Rect rect, double radius) {
  final maxR = math.min(rect.width, rect.height) / 2;
  final r = radius.clamp(0.0, maxR).toDouble();
  if (r <= 0.01) return Path()..addRect(rect);

  // Corner run along the edge, clamped so opposite corners never overlap.
  final k = math.min(r * 1.5, maxR);
  // Control-point pull toward the corner.
  final c = r * 0.5523;

  return Path()
    ..moveTo(rect.left, rect.top + k)
    ..cubicTo(
      rect.left,
      rect.top + c,
      rect.left + c,
      rect.top,
      rect.left + k,
      rect.top,
    )
    ..lineTo(rect.right - k, rect.top)
    ..cubicTo(
      rect.right - c,
      rect.top,
      rect.right,
      rect.top + c,
      rect.right,
      rect.top + k,
    )
    ..lineTo(rect.right, rect.bottom - k)
    ..cubicTo(
      rect.right,
      rect.bottom - c,
      rect.right - c,
      rect.bottom,
      rect.right - k,
      rect.bottom,
    )
    ..lineTo(rect.left + k, rect.bottom)
    ..cubicTo(
      rect.left + c,
      rect.bottom,
      rect.left,
      rect.bottom - c,
      rect.left,
      rect.bottom - k,
    )
    ..close();
}

/// A [ShapeBorder] wrapper so squircles work with [ShapeDecoration], [Material]
/// and anything else that accepts a shape.
class SquircleBorder extends OutlinedBorder {
  final double radius;

  const SquircleBorder({this.radius = Gold.r27, super.side = BorderSide.none});

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  ShapeBorder scale(double t) =>
      SquircleBorder(radius: radius * t, side: side.scale(t));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      squirclePath(rect, radius);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => squirclePath(
    rect.deflate(side.width),
    math.max(0.0, radius - side.width),
  );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width <= 0) return;
    canvas.drawPath(
      squirclePath(
        rect.deflate(side.width / 2),
        math.max(0.0, radius - side.width / 2),
      ),
      side.toPaint(),
    );
  }

  @override
  SquircleBorder copyWith({BorderSide? side, double? radius}) =>
      SquircleBorder(radius: radius ?? this.radius, side: side ?? this.side);

  @override
  bool operator ==(Object other) =>
      other is SquircleBorder && other.radius == radius && other.side == side;

  @override
  int get hashCode => Object.hash(radius, side);
}

class SquircleClipper extends CustomClipper<Path> {
  final double radius;
  const SquircleClipper(this.radius);

  @override
  Path getClip(Size size) => squirclePath(Offset.zero & size, radius);

  @override
  bool shouldReclip(covariant SquircleClipper oldClipper) =>
      oldClipper.radius != radius;
}

// -----------------------------------------------------------------------------
//  Liquid Glass material
// -----------------------------------------------------------------------------

/// Paints the specular rim and inner sheen that make a surface read as glass
/// rather than as flat translucent plastic.
///
/// Two things sell it: a rim that is brightest where a light source would graze
/// the top-left edge and picks up again on the opposite edge as a reflected
/// bounce, and a soft sheen filling the top [Gold.minor] (38.2%) of the surface.
class _GlassSkinPainter extends CustomPainter {
  final double radius;
  final double strength;
  final bool sheen;

  const _GlassSkinPainter({
    required this.radius,
    required this.strength,
    required this.sheen,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final path = squirclePath(rect, radius);

    if (sheen) {
      final sheenRect = Rect.fromLTWH(
        0,
        0,
        size.width,
        size.height * Gold.minor,
      );
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(
        sheenRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: 0.34 * strength),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(sheenRect),
      );
      canvas.restore();
    }

    // Specular rim. Bright at the light-facing edge, nearly gone across the
    // middle, then a weaker bounce on the far edge.
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.92 * strength),
            Colors.white.withValues(alpha: 0.28 * strength),
            Colors.white.withValues(alpha: 0.10 * strength),
            Colors.white.withValues(alpha: 0.52 * strength),
          ],
          stops: const [0.0, 0.32, 0.66, 1.0],
        ).createShader(rect),
    );
    // The inner reflected edge makes the surface read as a thin lens instead
    // of a single flat white outline, without an extra offscreen blur pass.
    final innerRect = rect.deflate(1.7);
    if (innerRect.width > 0 && innerRect.height > 0) {
      canvas.drawPath(
        squirclePath(innerRect, math.max(0, radius - 1.7)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .65
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: .55 * strength),
              Colors.white.withValues(alpha: 0),
              Ink.navy.withValues(alpha: .06),
              Colors.white.withValues(alpha: .44 * strength),
            ],
            stops: const [0, .38, .65, 1],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlassSkinPainter old) =>
      old.radius != radius || old.strength != strength || old.sheen != sheen;
}

/// The core surface of the app. A blurred, tinted squircle carrying a specular
/// rim, an inner sheen and layered depth shadows.
/// Marks content shown in a sheet or an alert. Cells inside use the elevated
/// surface colour, as iOS does, so they stay distinct in Dark Mode.
class ElevatedSurface extends InheritedWidget {
  const ElevatedSurface({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ElevatedSurface>() != null;

  @override
  bool updateShouldNotify(ElevatedSurface oldWidget) => false;
}

/// A content-layer surface: an iOS inset-grouped cell with continuous
/// corners. Following Apple's material guidance, Liquid Glass is reserved for
/// controls that float above content ([LiquidGlass]); cards and lists use
/// the solid secondary grouped background instead.
///
/// [tint] washes the cell with a colour (status rows, selections). The
/// glass-era parameters [blur], [opacity], [specular], [sheen] and
/// [elevation] are accepted for compatibility and no longer draw anything.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final double blur;
  final Color? tint;
  final double opacity;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double elevation;
  final double specular;
  final bool sheen;
  final Gradient? gradient;
  final VoidCallback? onTap;

  const Glass({
    super.key,
    required this.child,
    this.radius = Gold.r27,
    this.blur = 21,
    this.tint,
    this.opacity = 0.48,
    this.padding = const EdgeInsets.all(Space.s20),
    this.margin,
    this.elevation = 1,
    this.specular = 1,
    this.sheen = true,
    this.gradient,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cell = ElevatedSurface.of(context) ? Ink.sheetCell : Ink.surface;
    final tintColor = tint;
    final color = tintColor == null ? cell : Color.alphaBlend(tintColor, cell);
    final contrast = MediaQuery.highContrastOf(context);
    Widget surface = DecoratedBox(
      decoration: ShapeDecoration(
        shape: SquircleBorder(
          radius: radius,
          side: contrast
              ? BorderSide(color: Ink.separator, width: 1)
              : BorderSide.none,
        ),
        color: gradient == null || contrast ? color : null,
        gradient: contrast ? null : gradient,
      ),
      child: Padding(padding: padding, child: child),
    );
    if (margin != null) {
      surface = Padding(padding: margin!, child: surface);
    }
    if (onTap != null) {
      surface = Pressable(radius: radius, onTap: onTap, child: surface);
    }
    return _CardEntrance(child: surface);
  }
}

/// Every card arrives rather than pops in: when it is first built (a page
/// opening, a row scrolling into view) it fades up from 97% scale on a short
/// settle curve. It runs once per card; Reduce Motion and the fast effects
/// mode show cards in place.
class _CardEntrance extends StatefulWidget {
  final Widget child;
  const _CardEntrance({required this.child});

  @override
  State<_CardEntrance> createState() => _CardEntranceState();
}

class _CardEntranceState extends State<_CardEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  Animation<double>? _t;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null || Motion.reduced(context) || DevicePerformance.fast) {
      return;
    }
    final c = AnimationController(vsync: this, duration: Motion.medium);
    _c = c;
    _t = CurvedAnimation(parent: c, curve: Motion.settle);
    c.forward();
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The wrapper stays in the tree after the entrance so the card's own
    // state (text fields, scroll) is never rebuilt from scratch.
    final t = _t ?? kAlwaysCompleteAnimation;
    return FadeTransition(
      opacity: t,
      child: ScaleTransition(
        scale: Tween<double>(begin: .97, end: 1).animate(t),
        child: widget.child,
      ),
    );
  }
}

/// Motion for Liquid Glass: a quick, slightly underdamped spring (damping
/// ratio about 0.78), like system controls. Springs start from the current
/// position and velocity, so a new touch always interrupts cleanly.
const SpringDescription glassSpring = SpringDescription(
  mass: 1,
  stiffness: 420,
  damping: 32,
);

/// Backdrop of the regular glass variant: blurs what is behind it and lifts
/// its saturation, so colour from the content shows through as on iOS rather
/// than turning into grey fog.
final dart_ui.ImageFilter _glassBackdrop = dart_ui.ImageFilter.compose(
  outer: const ColorFilter.matrix(<double>[
    1.3937, -.3576, -.0361, 0, 0, //
    -.1063, 1.1424, -.0361, 0, 0, //
    -.1063, -.3576, 1.4639, 0, 0, //
    0, 0, 0, 1, 0,
  ]),
  inner: dart_ui.ImageFilter.blur(
    sigmaX: 14,
    sigmaY: 14,
    tileMode: TileMode.mirror,
  ),
);

/// The outline of a piece of Liquid Glass: a continuous-corner squircle, or
/// a true capsule (circle when square) once the radius reaches half the
/// shorter side, as system glass buttons and the tab bar are.
Path _glassPath(Rect rect, double radius) {
  final half = rect.shortestSide / 2;
  if (radius < half - .5) return squirclePath(rect, radius);
  return Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(half)));
}

class _GlassClipper extends CustomClipper<Path> {
  final double radius;
  const _GlassClipper(this.radius);

  @override
  Path getClip(Size size) => _glassPath(Offset.zero & size, radius);

  @override
  bool shouldReclip(covariant _GlassClipper old) => old.radius != radius;
}

/// Liquid Glass, for the functional layer only: the tab bar, the floating Add
/// button and controls over maps. Content scrolling behind it blurs and its
/// colour shows through; a specular rim gives the edge its thickness. When
/// [interactive], the glass lights up under the finger and flexes slightly,
/// as system glass does. Increase Contrast and Reduce Transparency make it
/// opaque; Reduce Motion keeps the light but removes the flex.
///
/// Flutter draws this itself (on the web and on iOS alike): it follows Apple's
/// material guidance but is not the system's native Liquid Glass.
class LiquidGlass extends StatefulWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Glass tint. Reserve it for the primary action ([Ink.tint]), as Apple
  /// recommends; leave null for the neutral material.
  final Color? tint;
  final VoidCallback? onTap;
  final bool shadow;

  /// Light and flex on touch. Defaults to on for tappable glass.
  final bool? interactive;

  /// How far the glass grows while held, as a fraction of its size. Keep it
  /// small for wide surfaces such as the tab bar.
  final double flex;

  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = Gold.r27,
    this.padding = EdgeInsets.zero,
    this.tint,
    this.onTap,
    this.shadow = true,
    this.interactive,
    this.flex = .05,
  });

  @override
  State<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends State<LiquidGlass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _touch = AnimationController.unbounded(
    vsync: this,
  );
  final ValueNotifier<Offset?> _point = ValueNotifier<Offset?>(null);

  bool get _interactive => widget.interactive ?? widget.onTap != null;

  void _press(bool down, [Offset? at]) {
    if (at != null) _point.value = at;
    final target = down ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _touch.animateTo(
        target,
        duration: Duration(milliseconds: down ? 90 : 220),
        curve: Curves.easeOut,
      );
      return;
    }
    _touch.animateWith(
      SpringSimulation(glassSpring, _touch.value, target, _touch.velocity),
    );
  }

  @override
  void dispose() {
    _touch.dispose();
    _point.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final contrast = MediaQuery.highContrastOf(context);
    final solid = contrast || Ink.reduceTransparency;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final tint = widget.tint;
    final fill = solid
        ? (tint == null
              ? (Ink.dark ? const Color(0xFF2C2C2E) : Colors.white)
              : tint.withValues(alpha: 1))
        : tint ?? Ink.glass;
    final radius = widget.radius;

    Widget glass = ClipPath(
      clipper: _GlassClipper(radius),
      child: BackdropFilter(
        enabled: !solid,
        filter: _glassBackdrop,
        child: DecoratedBox(
          decoration: BoxDecoration(color: fill),
          child: CustomPaint(
            // The touch glow lights the material beneath the symbols and
            // labels; the rim is drawn over everything at the edge.
            painter: _GlassGlowPainter(touch: _touch, point: _point),
            foregroundPainter: _GlassLightPainter(
              radius: radius,
              rim: solid ? 0 : (Ink.dark || tint != null ? .42 : .9),
              border: contrast ? Ink.separator : null,
            ),
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    );
    if (widget.shadow && !contrast) {
      // An ambient shadow for lift and a tight contact shadow for the edge.
      glass = DecoratedBox(
        decoration: ShapeDecoration(
          shape: _GlassShadowShape(radius),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: Ink.dark ? .36 : .09),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: Ink.dark ? .24 : .05),
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: glass,
      );
    }
    if (_interactive && !reduce && widget.flex > 0) {
      glass = AnimatedBuilder(
        animation: _touch,
        builder: (_, child) => Transform.scale(
          scale: 1 + widget.flex * _touch.value.clamp(-.2, 1.2),
          child: child,
        ),
        child: glass,
      );
    }
    if (_interactive) {
      glass = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => _press(true, e.localPosition),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: glass,
      );
    }
    final onTap = widget.onTap;
    if (onTap != null) {
      glass = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: glass,
        ),
      );
    }
    return glass;
  }
}

/// While a finger rests on Liquid Glass, a soft light spreads from the touch
/// point through the material ("illuminates from within").
class _GlassGlowPainter extends CustomPainter {
  final Animation<double> touch;
  final ValueListenable<Offset?> point;

  _GlassGlowPainter({required this.touch, required this.point})
    : super(repaint: Listenable.merge([touch, point]));

  @override
  void paint(Canvas canvas, Size size) {
    final glow = touch.value.clamp(0.0, 1.0);
    if (size.isEmpty || glow <= .01) return;
    final rect = Offset.zero & size;
    final at = point.value ?? rect.center;
    canvas.drawRect(
      rect,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                Colors.white.withValues(alpha: (Ink.dark ? .16 : .5) * glow),
                Colors.white.withValues(alpha: 0),
              ],
            ).createShader(
              Rect.fromCircle(center: at, radius: size.longestSide * .6),
            ),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassGlowPainter old) =>
      old.touch != touch || old.point != point;
}

/// The edge of a piece of Liquid Glass: a specular rim that is brightest
/// where light grazes the top, a faint bounce along the bottom, and an inner
/// line that gives the lens its thickness.
class _GlassLightPainter extends CustomPainter {
  final double radius;
  final double rim;
  final Color? border;

  const _GlassLightPainter({
    required this.radius,
    required this.rim,
    required this.border,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final outline = border;
    if (outline != null) {
      canvas.drawPath(
        _glassPath(rect.deflate(.5), math.max(0, radius - .5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = outline,
      );
    }
    if (rim <= 0) return;
    canvas.drawPath(
      _glassPath(rect.deflate(.5), math.max(0, radius - .5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: .95 * rim),
            Colors.white.withValues(alpha: .18 * rim),
            Colors.white.withValues(alpha: .08 * rim),
            Colors.white.withValues(alpha: .40 * rim),
          ],
          stops: const [0, .38, .7, 1],
        ).createShader(rect),
    );
    canvas.drawPath(
      _glassPath(rect.deflate(1.6), math.max(0, radius - 1.6)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: .45 * rim),
            Colors.white.withValues(alpha: 0),
            Colors.black.withValues(alpha: Ink.dark ? .12 : .045),
          ],
          stops: const [0, .45, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _GlassLightPainter old) =>
      old.radius != radius || old.rim != rim || old.border != border;
}

/// Lets [ShapeDecoration] cast the glass shadow in the glass outline.
class _GlassShadowShape extends ShapeBorder {
  final double radius;
  const _GlassShadowShape(this.radius);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _glassPath(rect, radius);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _glassPath(rect, radius);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => _GlassShadowShape(radius * t);
}

/// Press state for custom controls: a quick, slight dip and dim that tracks
/// the finger, like system buttons. Reduce Motion keeps only the dim.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final double depth;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.radius = Gold.r27,
    this.depth = 1,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  bool _down = false;

  /// Press depth from 0 (rest) to 1 (fully pressed). Driven by a spring from
  /// wherever it is, so a quick tap, a long hold and a press dragged away all
  /// move continuously and can be interrupted at any point.
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );

  void _set(bool v) {
    if (widget.onTap == null || _down == v) return;
    setState(() => _down = v);
    if (Motion.reduced(context)) {
      _press.value = 0;
      return;
    }
    // Pressing responds on touch-down with a snappy spring; release settles
    // back on the house spring, carrying the current velocity.
    _press.animateWith(
      SpringSimulation(
        v ? Motion.snappy : Motion.standard,
        _press.value,
        v ? 1 : 0,
        _press.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                UiSound.play(UiSoundKind.tap);
                widget.onTap!();
              }
            : null,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: enabled ? () => _set(false) : null,
        child: AnimatedOpacity(
          // The dim is the instant cue; it never waits for the spring.
          opacity: _down ? .72 : 1,
          duration: _down || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero : DevicePerformance.fast ? Motion.quick : Motion.short,
          child: AnimatedBuilder(
            animation: _press,
            builder: (context, child) => Transform.scale(
              scale: 1 - (0.025 * widget.depth) * _press.value.clamp(0, 1.2),
              child: child,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Background
// -----------------------------------------------------------------------------

/// The page background: the system grouped background colour.
class LiquidCanvas extends StatelessWidget {
  final Widget child;
  const LiquidCanvas({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: Ink.canvasTop, child: child);
}

/// Constrains content to the golden content column and applies safe area.
///
/// With [edgeToEdge], content runs on beneath the bottom chrome (the floating
/// tab bar, or the home indicator) so it can scroll behind Liquid Glass, as
/// on iOS. The bottom inset then stays in [MediaQuery] for the scroll view to
/// add to its own padding: a list without explicit padding does this
/// automatically; otherwise add `MediaQuery.paddingOf(context).bottom`.
class Shell extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final bool edgeToEdge;
  final bool absorbing;

  const Shell({
    super.key,
    required this.child,
    this.maxWidth = Gold.contentWidth + Space.s56,
    this.edgeToEdge = false,
    this.absorbing = false,
  });

  @override
  Widget build(BuildContext context) {
    return LiquidCanvas(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SafeArea(
            bottom: !edgeToEdge,
            child: AbsorbPointer(absorbing: absorbing, child: child),
          ),
        ),
      ),
    );
  }
}

/// Bottom padding for a list that scrolls beneath the floating tab bar: the
/// bar itself (reported through [MediaQuery] by [MainShell]) plus room for
/// the floating Add button when the tab shows one.
double floatingBarClearance(BuildContext context, {bool addButton = false}) =>
    MediaQuery.paddingOf(context).bottom + (addButton ? Space.s88 : Space.s20);

// -----------------------------------------------------------------------------
//  Motion
// -----------------------------------------------------------------------------

/// The iPhone push: the new page slides in from the trailing edge over a
/// parallax-shifted, dimmed previous page, and people can swipe from the
/// leading edge to go back interactively. Reduce Motion uses a cross-fade.
class LiquidRoute<T> extends PageRoute<T>
    with CupertinoRouteTransitionMixin<T> {
  LiquidRoute({required this.builder, super.settings});

  final WidgetBuilder builder;

  @override
  Widget buildContent(BuildContext context) => Material(
    color: Ink.canvasTop,
    textStyle: Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(decoration: TextDecoration.none),
    child: builder(context),
  );

  @override
  String? get title => null;

  @override
  Duration get transitionDuration =>
      DevicePerformance.fast ? Motion.quick : super.transitionDuration;

  @override
  bool get maintainState => true;

  @override
  bool didPop(T? result) {
    UiSound.play(UiSoundKind.whoosh);
    return super.didPop(result);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    if (DevicePerformance.fast) {
      return FadeTransition(opacity: animation, child: child);
    }
    return super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

Future<T?> push<T>(BuildContext context, Widget page) {
  VoicePlayback.stopAll();
  UiSound.play(UiSoundKind.whoosh);
  return Navigator.of(context).push<T>(LiquidRoute<T>(builder: (_) => page));
}

Future<T?> guardedPush<T>(
  BuildContext context, {
  required bool allowed,
  required String message,
  required Widget page,
}) {
  if (!allowed) {
    snack(context, message);
    return Future<T?>.value();
  }
  return push<T>(context, page);
}

/// A screen's blocks settle in one after another as it opens (a short rise
/// and fade, 40 ms apart, capped so the last block is in place within about
/// half a second). Reduce Motion and the fast effects mode skip it.
class Reveal extends StatefulWidget {
  final Widget child;
  final int index;
  final double rise;

  const Reveal({
    super.key,
    required this.child,
    this.index = 0,
    this.rise = 0.055,
  });

  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null || Motion.reduced(context) || DevicePerformance.fast) {
      return;
    }
    // The stagger is the start of an interval on one controller, so no timer
    // outlives the widget.
    final delay = 40 * math.min(widget.index, 8).toInt();
    final total = Motion.medium.inMilliseconds + delay;
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: total),
    )..forward();
    _curve = CurvedAnimation(
      parent: _c!,
      curve: Interval(delay / total, 1, curve: Motion.settle),
    );
  }

  CurvedAnimation? _curve;

  @override
  void dispose() {
    _curve?.dispose();
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = _curve;
    if (t == null) return widget.child;
    return FadeTransition(
      opacity: t,
      child: AnimatedBuilder(
        animation: t,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 16 * (1 - t.value)),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// A number that cross-fades when it changes, so a stat updating never snaps.
class FlowText extends StatelessWidget {
  final String value;
  final TextStyle? style;

  const FlowText(this.value, {super.key, this.style});

  static final RegExp _number = RegExp(r'^(\D*?)(-?[\d,]*\.?\d+)(\D*)$');

  @override
  Widget build(BuildContext context) {
    // A figure ("₹1,250", "12.5 L", "3") counts from its last value to the
    // new one; anything else cross-fades.
    final match = _number.firstMatch(value);
    if (match != null) {
      final prefix = match.group(1)!;
      final digits = match.group(2)!;
      final suffix = match.group(3)!;
      final grouped = digits.contains(',');
      final decimals = digits.contains('.') ? digits.split('.').last.length : 0;
      final number = double.tryParse(digits.replaceAll(',', ''));
      if (number != null) {
        return CountUpText(
          key: ValueKey<String>('$prefix|$suffix'),
          value: number,
          style: style,
          format: (v) {
            var text = v.toStringAsFixed(decimals);
            if (grouped) {
              final parts = text.split('.');
              final whole = parts.first.replaceAllMapped(
                RegExp(r'(\d)(?=(\d{3})+$)'),
                (m) => '${m[1]},',
              );
              text = parts.length > 1 ? '$whole.${parts[1]}' : whole;
            }
            return '$prefix$text$suffix';
          },
        );
      }
    }
    return AnimatedSwitcher(
      duration: Gold.base,
      switchInCurve: Gold.ease,
      switchOutCurve: Gold.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.28),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: AppText(
        value,
        key: ValueKey<String>(value),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

// =============================================================================
//  PART 3 — CONTROLS
// =============================================================================

/// The prominent button: a solid capsule in the app tint with a white
/// semibold label (Apple keeps one or two of these per view). [start] (or
/// [end]) recolours it for a role, such as green for Delivered or red for
/// End. Disabled buttons use the system fill and tertiary label.
class LiquidButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color? start;
  final Color? end;
  final double height;
  final double radius;
  final bool busy;

  const LiquidButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.start,
    this.end,
    this.height = 50,
    this.radius = Gold.r21,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final fill = start ?? end ?? Ink.tint;
    final foreground = busy || enabled ? Colors.white : Ink.faint;
    return Semantics(
      button: true,
      enabled: enabled,
      label: busy ? null : label,
      child: Pressable(
        radius: height / 2,
        onTap: enabled ? onPressed : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: Space.s16),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: busy || enabled ? fill : Ink.fill,
          ),
          child: Center(
            child: busy
                ? CupertinoActivityIndicator(color: foreground)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, color: foreground, size: 19),
                        const SizedBox(width: Space.s8),
                      ],
                      Flexible(
                        child: AppText(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: foreground,
                            fontWeight: FontWeight.w600,
                            fontSize: 17,
                            letterSpacing: -.2,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// The gray button: system fill with a tinted label, for secondary actions
/// beside a prominent one.
class GhostButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final Color? color;

  const GhostButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tint = onPressed == null ? Ink.faint : color ?? Ink.violetDeep;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: Pressable(
        radius: 25,
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.s16,
            vertical: Space.s8,
          ),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: Ink.fill,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 19, color: tint),
                const SizedBox(width: Space.s8),
              ],
              Flexible(
                child: AppText(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tint,
                    fontWeight: FontWeight.w600,
                    fontSize: 17,
                    letterSpacing: -.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One segment of a two-choice row, as used for Cows / Calves.
class Segment extends StatelessWidget {
  final String title;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  const Segment({
    super.key,
    required this.title,
    required this.active,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? Colors.white : Ink.navy;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!active) selectionFeedback();
            onTap();
          },
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: Space.s4),
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(
              vertical: Space.s8,
              horizontal: Space.s8,
            ),
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: active ? Ink.tint : Ink.fill,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: Space.s4),
                ],
                Flexible(
                  child: AppText(
                    title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The iOS segmented control: equal segments on a system-fill track with a
/// thumb that slides to the chosen segment. The thumb carries the app tint
/// (Apple's selected-segment tint) with a white label.
class LiquidSegmentBar extends StatelessWidget {
  final List<String> labels;
  final List<IconData?>? icons;
  final int index;
  final ValueChanged<int> onChanged;
  final double height;

  const LiquidSegmentBar({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.icons,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final selected = index.clamp(0, labels.length - 1);
    final reduce = MediaQuery.disableAnimationsOf(context);
    const inset = 3.0;

    return Container(
      height: height,
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: Ink.fill,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = (constraints.maxWidth - inset * 2) / labels.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: reduce
                    ? Duration.zero
                    : const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                left: inset + selected * cellWidth,
                width: math.max(0, cellWidth),
                top: inset,
                bottom: inset,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: Ink.tint,
                      shadows: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .12),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: inset),
                child: Row(
                  children: [
                    for (int i = 0; i < labels.length; i++)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selected == i,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (i != selected) {
                                selectionFeedback();
                              }
                              onChanged(i);
                            },
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.s4,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (icons != null &&
                                        i < icons!.length &&
                                        icons![i] != null) ...[
                                      Icon(
                                        icons![i],
                                        size: 17,
                                        color: selected == i
                                            ? Colors.white
                                            : Ink.navy,
                                      ),
                                      const SizedBox(width: Space.s4),
                                    ],
                                    Flexible(
                                      child: AnimatedDefaultTextStyle(
                                        duration: reduce
                                            ? Duration.zero
                                            : const Duration(milliseconds: 200),
                                        style: TextStyle(
                                          color: selected == i
                                              ? Colors.white
                                              : Ink.navy,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                          letterSpacing: -.1,
                                        ),
                                        child: AppText(
                                          labels[i],
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// iOS text field styling: a filled rounded field on the system fill with
/// the field's name as a small caption above the value. The focused field
/// takes a tint outline so the keyboard target is always clear.
InputDecoration fieldStyle(
  String label, {
  IconData? icon,
  Widget? prefix,
  Widget? suffix,
}) {
  InputBorder border(Color c, double w) => GlassInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: c, width: w),
  );

  return InputDecoration(
    labelText: label.isEmpty ? null : ui(label),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    floatingLabelStyle: TextStyle(
      color: Ink.muted,
      fontSize: 15,
      fontWeight: FontWeight.w500,
    ),
    labelStyle: TextStyle(
      color: Ink.muted,
      fontSize: 15,
      fontWeight: FontWeight.w500,
    ),
    prefixIcon:
        prefix ??
        (icon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(
                  left: Space.s12,
                  right: Space.s8,
                ),
                child: Icon(icon, size: 20, color: Ink.violetDeep),
              )),
    prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
    suffixIcon: suffix,
    hintStyle: TextStyle(
      color: Ink.faint,
      fontWeight: FontWeight.w400,
      fontSize: 17,
    ),
    filled: true,
    fillColor: Ink.fill,
    contentPadding: const EdgeInsets.symmetric(
      horizontal: Space.s16,
      vertical: Space.s16,
    ),
    enabledBorder: border(Colors.transparent, 0),
    focusedBorder: border(Ink.violetDeep, 1.5),
    disabledBorder: border(Colors.transparent, 0),
    errorBorder: border(Ink.red, 1),
    focusedErrorBorder: border(Ink.red, 1.5),
  );
}

/// A brief status message in a floating capsule, in the inverse of the
/// current appearance so it stands apart from content.
/// What a snack bar reports: plain information, a completed action or a
/// problem. Success and error carry a symbol (never colour alone), a haptic
/// and a sound on the same frame.
enum SnackTone { info, success, error }

void snack(
  BuildContext context,
  String message, {
  SnackTone tone = SnackTone.info,
  String? actionLabel,
  VoidCallback? onAction,
  ScaffoldMessengerState? messenger,
}) {
  // [messenger] lets a page that is closing hand the message to the screen
  // underneath (its own context is gone by the time the bar shows).
  messenger ??= ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.clearSnackBars();
  final symbol = switch (tone) {
    SnackTone.success => CupertinoIcons.checkmark_circle_fill,
    SnackTone.error => CupertinoIcons.exclamationmark_circle_fill,
    SnackTone.info => null,
  };
  final symbolColor = switch (tone) {
    SnackTone.success => Ink.dark ? const Color(0xFF248A3D) : Ink.green,
    _ => Ink.dark ? const Color(0xFFD70015) : Ink.red,
  };
  switch (tone) {
    case SnackTone.success:
      HapticFeedback.lightImpact();
      UiSound.play(UiSoundKind.success);
    case SnackTone.error:
      HapticFeedback.mediumImpact();
      UiSound.play(UiSoundKind.error);
    case SnackTone.info:
      break;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Row(
        children: [
          if (symbol != null) ...[
            Icon(symbol, size: 20, color: symbolColor),
            const SizedBox(width: Space.s8),
          ],
          Expanded(
            child: AppText(
              message,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 15,
                color: Ink.surface,
              ),
            ),
          ),
        ],
      ),
      action: actionLabel == null || onAction == null
          ? null
          : SnackBarAction(
              label: ui(actionLabel),
              textColor: Ink.dark ? Ink.brandRoyal : const Color(0xFFCDB8FA),
              onPressed: onAction,
            ),
      behavior: SnackBarBehavior.floating,
      backgroundColor: Ink.navy.withValues(alpha: 0.92),
      elevation: 0,
      margin: const EdgeInsets.all(Space.s16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      // A snack bar with an action stays long enough to reach the action.
      duration: Duration(milliseconds: onAction == null ? 3200 : 5000),
      shape: const StadiumBorder(),
    ),
  );
}

/// A sheet in the iOS 26 style: inset from the screen edges with rounder
/// corners, on a thick frosted glass panel that lets the page show faintly
/// around and through it, with a grabber and swipe down to dismiss. Cells
/// inside use the elevated colour (distinct in Dark Mode). It rises on a
/// quick ease-out that settles like the system sheet and can be dragged away
/// at any point. [backgroundColor] is accepted for call-site compatibility.
Future<T?> showAppleSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool? showDragHandle,
  Color? backgroundColor,
}) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    shape: const RoundedRectangleBorder(),
    sheetAnimationStyle: reduce
        ? const AnimationStyle(
            duration: Duration(milliseconds: 200),
            reverseDuration: Duration(milliseconds: 160),
            curve: Curves.easeOut,
          )
        : const AnimationStyle(
            duration: Duration(milliseconds: 440),
            reverseDuration: Duration(milliseconds: 260),
            curve: Cubic(.16, 1, .3, 1),
          ),
    builder: (sheetContext) => _SheetPanel(
      grabber: showDragHandle ?? true,
      child: ElevatedSurface(child: builder(sheetContext)),
    ),
  );
}

/// The glass panel behind every [showAppleSheet] sheet. Sheets hold forms and
/// lists, so the material is the thick, frosted variant: the page only tints
/// it, and text keeps full contrast. Increase Contrast and Reduce
/// Transparency make it solid.
class _SheetPanel extends StatelessWidget {
  final bool grabber;
  final Widget child;
  const _SheetPanel({required this.grabber, required this.child});

  static const double _inset = Space.s8;
  static const double _radius = Gold.r34;

  @override
  Widget build(BuildContext context) {
    final solid = MediaQuery.highContrastOf(context) || Ink.reduceTransparency;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, _inset),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: const _GlassShadowShape(_radius),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: Ink.dark ? .4 : .14),
              blurRadius: 34,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipPath(
          clipper: const _GlassClipper(_radius),
          child: BackdropFilter(
            enabled: !solid,
            filter: dart_ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: CustomPaint(
              foregroundPainter: _GlassLightPainter(
                radius: _radius,
                rim: solid ? 0 : (Ink.dark ? .3 : .7),
                border: MediaQuery.highContrastOf(context)
                    ? Ink.separator
                    : null,
              ),
              child: ColoredBox(
                color: Ink.sheet.withValues(alpha: solid ? 1 : .9),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (grabber)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 27),
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 5,
                            decoration: ShapeDecoration(
                              shape: const StadiumBorder(),
                              color: Ink.faint.withValues(alpha: .55),
                            ),
                          ),
                        ),
                      ),
                    Flexible(child: child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The iOS alert: a centred title and message on an elevated rounded panel,
/// with full-width buttons separated by hairlines (side by side for two,
/// stacked otherwise). Buttons keep their callbacks; a filled button becomes
/// the bold default action and a red one the destructive action.
/// [shape] and [backgroundColor] are accepted for call-site compatibility.
class AppleAlert extends StatelessWidget {
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final ShapeBorder? shape;
  final Color? backgroundColor;

  const AppleAlert({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.shape,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final a in actions ?? const <Widget>[]) _alertAction(a),
    ];
    final side = buttons.length == 2;
    return Dialog(
      backgroundColor: Ink.sheetCell,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 34, vertical: 24),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(30)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ElevatedSurface(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title != null)
                        DefaultTextStyle.merge(
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: Ink.navy,
                            height: 1.3,
                          ),
                          child: title!,
                        ),
                      if (title != null && content != null)
                        const SizedBox(height: 6),
                      if (content != null)
                        DefaultTextStyle.merge(
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            color: Ink.body,
                            height: 1.35,
                          ),
                          child: content!,
                        ),
                    ],
                  ),
                ),
              ),
              if (buttons.isNotEmpty) ...[
                Divider(height: .5, thickness: .5, color: Ink.separator),
                if (side)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: buttons[0]),
                        VerticalDivider(
                          width: .5,
                          thickness: .5,
                          color: Ink.separator,
                        ),
                        Expanded(child: buttons[1]),
                      ],
                    ),
                  )
                else
                  for (final (i, b) in buttons.indexed) ...[
                    if (i > 0)
                      Divider(height: .5, thickness: .5, color: Ink.separator),
                    b,
                  ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  static Widget _alertAction(Widget action) {
    if (action is! ButtonStyleButton) return action;
    final style = action.style;
    final tones = {
      style?.backgroundColor?.resolve(const <WidgetState>{}),
      style?.foregroundColor?.resolve(const <WidgetState>{}),
    };
    final destructive = tones.any(
      (c) =>
          c != null &&
          (c == Ink.red ||
              c == Ink.redText ||
              (c.r > .7 && c.g < .45 && c.b < .45)),
    );
    final primary = action is FilledButton || action is ElevatedButton;
    return _AlertButton(
      onPressed: action.onPressed,
      destructive: destructive,
      primary: primary && !destructive,
      child: action.child ?? const SizedBox.shrink(),
    );
  }
}

class _AlertButton extends StatefulWidget {
  final VoidCallback? onPressed;
  final bool destructive, primary;
  final Widget child;
  const _AlertButton({
    required this.onPressed,
    required this.destructive,
    required this.primary,
    required this.child,
  });
  @override
  State<_AlertButton> createState() => _AlertButtonState();
}

class _AlertButtonState extends State<_AlertButton> {
  bool _down = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final color = !enabled
        ? Ink.faint
        : widget.destructive
        ? Ink.red
        : Ink.violetDeep;
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        child: ColoredBox(
          color: _down ? Ink.fill : Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: color, size: 20),
                  child: DefaultTextStyle.merge(
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      color: color,
                      fontWeight: widget.primary
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =============================================================================
//  ICON SYSTEM
// =============================================================================

/// Domain icons are drawn as live paths rather than shipped as bitmaps, so they
/// stay crisp at any size and can be recoloured freely. Geometry is expressed
/// in fractions of the icon box, keeping every proportion resolution-free.
class RanchIcon extends StatelessWidget {
  final String type;
  final double size;
  final Color? _color;
  Color get color => _color ?? Ink.violet;
  final double weight;

  const RanchIcon({
    super.key,
    required this.type,
    this.size = Space.s20,
    this._color,
    this.weight = 2.0,
  });

  @override
  Widget build(BuildContext context) {
    if (type == 'cow' || type == 'calf') {
      return CowMark(size: size, color: color);
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RanchIconPainter(type: type, color: color, weight: weight),
      ),
    );
  }
}

class _RanchIconPainter extends CustomPainter {
  final String type;
  final Color color;
  final double weight;

  /// Some icon parts use system tints, which differ in Dark Mode.
  final bool dark;

  _RanchIconPainter({
    required this.type,
    required this.color,
    required this.weight,
  }) : dark = Ink.dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final s = size.shortestSide;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = weight * (s / 24)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (type) {
      case 'milk':
        _milkCan(canvas, s, stroke);
        break;
      case 'bottle':
        _bottle(canvas, s, stroke);
        break;
      case 'bag':
        _sack(canvas, s, stroke);
        break;
      case 'dryGrass':
        _hay(canvas, s, stroke);
        break;
      case 'freshGrass':
        _fodder(canvas, s, stroke);
        break;
      case 'doctor':
        _stethoscope(canvas, s, stroke);
        break;
      case 'hoof':
        _hoof(canvas, s);
        break;
      default:
        _milkCan(canvas, s, stroke);
    }
  }

  // A traditional milk churn: tapered shoulder, banded body, lidded neck.
  void _milkCan(Canvas canvas, double s, Paint p) {
    final neck = Rect.fromLTWH(s * 0.38, s * 0.10, s * 0.24, s * 0.11);
    canvas.drawPath(squirclePath(neck, s * 0.035), p);

    final body = Path()
      ..moveTo(s * 0.38, s * 0.21)
      ..cubicTo(s * 0.36, s * 0.30, s * 0.24, s * 0.32, s * 0.24, s * 0.46)
      ..lineTo(s * 0.24, s * 0.80)
      ..cubicTo(s * 0.24, s * 0.88, s * 0.30, s * 0.90, s * 0.38, s * 0.90)
      ..lineTo(s * 0.62, s * 0.90)
      ..cubicTo(s * 0.70, s * 0.90, s * 0.76, s * 0.88, s * 0.76, s * 0.80)
      ..lineTo(s * 0.76, s * 0.46)
      ..cubicTo(s * 0.76, s * 0.32, s * 0.64, s * 0.30, s * 0.62, s * 0.21)
      ..close();
    canvas.drawPath(body, p);

    // Two hoops, placed at the golden split of the body height.
    final top = s * 0.32;
    final bottom = s * 0.90;
    final span = bottom - top;
    canvas.drawLine(
      Offset(s * 0.245, top + span * Gold.minor),
      Offset(s * 0.755, top + span * Gold.minor),
      p,
    );
    canvas.drawLine(
      Offset(s * 0.245, top + span * Gold.invPhi),
      Offset(s * 0.755, top + span * Gold.invPhi),
      p,
    );
  }

  void _bottle(Canvas canvas, double s, Paint p) {
    canvas.drawPath(
      squirclePath(
        Rect.fromLTWH(s * 0.40, s * 0.08, s * 0.20, s * 0.10),
        s * 0.03,
      ),
      p,
    );
    final body = Path()
      ..moveTo(s * 0.40, s * 0.18)
      ..cubicTo(s * 0.40, s * 0.28, s * 0.29, s * 0.30, s * 0.29, s * 0.42)
      ..lineTo(s * 0.29, s * 0.84)
      ..cubicTo(s * 0.29, s * 0.90, s * 0.33, s * 0.92, s * 0.39, s * 0.92)
      ..lineTo(s * 0.61, s * 0.92)
      ..cubicTo(s * 0.67, s * 0.92, s * 0.71, s * 0.90, s * 0.71, s * 0.84)
      ..lineTo(s * 0.71, s * 0.42)
      ..cubicTo(s * 0.71, s * 0.30, s * 0.60, s * 0.28, s * 0.60, s * 0.18)
      ..close();
    canvas.drawPath(body, p);
    // Fill line at the golden split.
    canvas.drawLine(
      Offset(s * 0.295, s * 0.42 + (s * 0.50) * Gold.minor),
      Offset(s * 0.705, s * 0.42 + (s * 0.50) * Gold.minor),
      p,
    );
  }

  // Grain sack with a rolled-open collar.
  void _sack(Canvas canvas, double s, Paint p) {
    final body = Path()
      ..moveTo(s * 0.28, s * 0.34)
      ..cubicTo(s * 0.22, s * 0.56, s * 0.20, s * 0.74, s * 0.24, s * 0.86)
      ..cubicTo(s * 0.26, s * 0.92, s * 0.74, s * 0.92, s * 0.76, s * 0.86)
      ..cubicTo(s * 0.80, s * 0.74, s * 0.78, s * 0.56, s * 0.72, s * 0.34)
      ..close();
    canvas.drawPath(body, p);

    final collar = Path()
      ..moveTo(s * 0.28, s * 0.34)
      ..cubicTo(s * 0.30, s * 0.22, s * 0.70, s * 0.22, s * 0.72, s * 0.34)
      ..cubicTo(s * 0.66, s * 0.40, s * 0.34, s * 0.40, s * 0.28, s * 0.34)
      ..close();
    canvas.drawPath(collar, p);

    // Grain specks, spaced by the golden angle so they never grid up.
    final dot = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (int i = 0; i < 3; i++) {
      final a = i * Gold.goldenAngle;
      canvas.drawCircle(
        Offset(
          s * 0.50 + math.cos(a) * s * 0.10,
          s * 0.29 + math.sin(a) * s * 0.03,
        ),
        s * 0.018,
        dot,
      );
    }
  }

  // Bundled straw, fanned from a single tie point.
  void _hay(Canvas canvas, double s, Paint p) {
    const stalks = 5;
    for (int i = 0; i < stalks; i++) {
      final f = (i / (stalks - 1)) - 0.5;
      final topX = s * (0.50 + f * 0.62);
      final topY = s * (0.16 + f.abs() * 0.10);
      canvas.drawLine(Offset(s * 0.50, s * 0.86), Offset(topX, topY), p);
      // Seed head.
      canvas.drawLine(
        Offset(topX, topY),
        Offset(topX + (f >= 0 ? s * 0.05 : -s * 0.05), topY + s * 0.09),
        p,
      );
    }
    // Tie band.
    canvas.drawLine(Offset(s * 0.36, s * 0.70), Offset(s * 0.64, s * 0.70), p);
    canvas.drawLine(Offset(s * 0.37, s * 0.77), Offset(s * 0.63, s * 0.77), p);
  }

  // Fresh fodder: a central stem with leaves alternating at golden spacing.
  void _fodder(Canvas canvas, double s, Paint p) {
    canvas.drawLine(Offset(s * 0.50, s * 0.90), Offset(s * 0.50, s * 0.18), p);
    void leaf(double baseY, double dir, double reach) {
      canvas.drawPath(
        Path()
          ..moveTo(s * 0.50, s * baseY)
          ..quadraticBezierTo(
            s * (0.50 + dir * reach * 0.62),
            s * (baseY - reach * 0.50),
            s * (0.50 + dir * reach),
            s * (baseY - reach * 0.86),
          ),
        p,
      );
    }

    leaf(0.42, -1, 0.30);
    leaf(0.50, 1, 0.32);
    leaf(0.64, -1, 0.26);
    leaf(0.72, 1, 0.28);
  }

  void _stethoscope(Canvas canvas, double s, Paint p) {
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.26, s * 0.14)
        ..lineTo(s * 0.26, s * 0.42)
        ..cubicTo(s * 0.26, s * 0.62, s * 0.56, s * 0.62, s * 0.56, s * 0.42)
        ..lineTo(s * 0.56, s * 0.14),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.41, s * 0.60)
        ..lineTo(s * 0.41, s * 0.70)
        ..cubicTo(s * 0.41, s * 0.82, s * 0.74, s * 0.82, s * 0.74, s * 0.70),
      p,
    );
    canvas.drawCircle(Offset(s * 0.74, s * 0.60), s * 0.10, p);
  }

  // A cloven bovine hoof print: two broad, inward-curving halves based on a
  // real cow hoof rather than the generic cat/dog paw used by icon fonts.
  void _hoof(Canvas canvas, double s) {
    final bounds = Rect.fromLTWH(0, 0, s, s);
    final fill = Paint()
      ..style = PaintingStyle.fill
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color.withValues(alpha: 0.82), color],
      ).createShader(bounds);

    Path half() {
      return Path()
        ..moveTo(s * 0.44, s * 0.10)
        ..cubicTo(s * 0.25, s * 0.08, s * 0.10, s * 0.27, s * 0.11, s * 0.55)
        ..cubicTo(s * 0.12, s * 0.79, s * 0.27, s * 0.92, s * 0.41, s * 0.86)
        ..cubicTo(s * 0.50, s * 0.82, s * 0.49, s * 0.68, s * 0.43, s * 0.57)
        ..cubicTo(s * 0.35, s * 0.43, s * 0.35, s * 0.26, s * 0.44, s * 0.10)
        ..close();
    }

    final left = half();
    canvas.drawPath(left, fill);
    canvas.save();
    canvas.translate(s, 0);
    canvas.scale(-1, 1);
    canvas.drawPath(left, fill);
    canvas.restore();

    final gleam = Paint()
      ..color = Colors.white.withValues(alpha: 0.42)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.035
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.22, s * 0.29)
        ..quadraticBezierTo(s * 0.27, s * 0.18, s * 0.36, s * 0.16),
      gleam,
    );
  }

  @override
  bool shouldRepaint(covariant _RanchIconPainter old) =>
      old.dark != dark ||
      old.type != type ||
      old.color != color ||
      old.weight != weight;
}

// =============================================================================
//  PART 4 — DATA + BUSINESS LOGIC
// =============================================================================

const List<String> breeds = [
  'HF Cross',
  'Jersey Cross',
  'Kangeyam',
  'Gir',
  'Sahiwal',
  'Red Sindhi',
  'Pulikulam',
  'Umbalachery',
  'Bargur',
  'Alambadi',
  'Malai Maadu',
  'Native Cow',
  'Other',
];

const List<String> semenTypes = [
  'HF Semen',
  'Jersey Semen',
  'Gir Semen',
  'Sahiwal Semen',
  'Native Breed Semen',
  'Other',
];

const List<String> deathReasons = [
  'Old Age',
  'Disease',
  'Accident',
  'Delivery Problem',
  'Unknown',
  'Other',
];

const List<String> periods = ['Today', 'This Week', 'This Month', 'This Year'];

const List<String> familyRoles = ['Admin', 'Editor', 'Data Entry'];

// --- primitives --------------------------------------------------------------

String two(int n) => n.toString().padLeft(2, '0');

String todayDate() {
  final n = DateTime.now();
  return '${n.year}-${two(n.month)}-${two(n.day)}';
}

String currentTime() {
  final n = DateTime.now();
  return '${two(n.hour)}:${two(n.minute)}';
}

String thisMonth() {
  final n = DateTime.now();
  return '${n.year}-${two(n.month)}';
}

String thisYear() => DateTime.now().year.toString();

double toDouble(String s) {
  final value = double.tryParse(s.trim());
  return value != null && value.isFinite ? value : 0.0;
}

int toInt(dynamic v) => v is int
    ? v
    : (v is num && v.isFinite ? v.toInt() : int.tryParse('$v') ?? 0);

Map<String, dynamic> asMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

Map<String, dynamic> withKey(dynamic key, dynamic value) => {
  ...asMap(value),
  'key': key,
};

String txt(Map<String, dynamic> m, String k, [String d = '']) {
  final v = m[k];
  if (v == null) return d;
  final s = '$v';
  return s.trim().isEmpty || s == 'null' ? d : s;
}

double numv(Map<String, dynamic> m, String k, [double fallback = 0]) {
  final v = m[k];
  if (v == null) return fallback;
  if (v is num) return v.isFinite ? v.toDouble() : 0.0;
  return toDouble('$v');
}

String csv(dynamic v) => '"${'$v'.replaceAll('"', '""')}"';

// --- settings ----------------------------------------------------------------

dynamic settingValue(String key, dynamic fallback) {
  if (!Hive.isBoxOpen('settings')) return fallback;
  return Hive.box('settings').get(key, defaultValue: fallback);
}

String settingText(String key, String fallback) =>
    '${settingValue(key, fallback)}';

Future<void> setSetting(String key, dynamic value) async {
  if (Hive.isBoxOpen('settings')) await Hive.box('settings').put(key, value);
}

String appName() => settingText('appName', 'VIMO');
String farmName() => settingText('farmName', 'My Ranch');
String ownerName() => settingText('ownerName', '');
String placeName() => settingText('place', '');
String ranchDetails() => [
  ownerName().trim(),
  placeName().trim(),
].where((value) => value.isNotEmpty).join(' • ');
// VIMO serves India: amounts are always in rupees.
String currencySymbol() => '\u20b9';
String currentUserName() {
  final stored = settingText('currentUser', '').trim();
  if (stored.isNotEmpty) return stored;
  final email = firebaseReady
      ? FirebaseAuth.instance.currentUser?.email ?? ''
      : '';
  return email.contains('@') ? email.split('@').first : 'Ranch Member';
}

String currentUserRole() =>
    normalizeFamilyRole(settingText('currentRole', 'Data Entry'));

bool get canManageRanch => currentUserRole() == 'Admin';
bool get canEditAnimals =>
    const {'Admin', 'Editor'}.contains(currentUserRole());
bool get canRecordEntries =>
    const {'Admin', 'Editor', 'Data Entry'}.contains(currentUserRole());
bool get isDataEntryUser => currentUserRole() == 'Data Entry';

String rolePermissionSummary(String role) => switch (normalizeFamilyRole(
  role,
)) {
  'Admin' => 'Full access, including members and ranch settings',
  'Editor' => 'Can view, add and edit all ranch data; cannot manage members',
  _ =>
    'Tamil entry view: cows, calves, milk, stock, milk sales, doctor and pregnancy only',
};
bool get canViewRanch => ranchId().isNotEmpty;

bool autoSyncEnabled() => true;
bool pendingSync() => settingValue('pendingSync', false) == true;
int pendingSyncCount() => toInt(settingValue('pendingSyncCount', 0));

String ranchId() =>
    settingText('ranchId', '').replaceAll(' ', '_').toLowerCase();

String pendingRanchId() =>
    settingText('pendingRanchId', '').replaceAll(' ', '_').toLowerCase();

String normalizeRanchId(String value) => value
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9_]'), '_')
    .replaceAll(RegExp(r'_+'), '_')
    .replaceAll(RegExp(r'^_+|_+$'), '');

String? ranchIdValidationError(String value) {
  final id = normalizeRanchId(value);
  if (id.length < 4) return 'Use at least 4 characters';
  if (id.length > 24) return 'Use no more than 24 characters';
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) {
    return 'Start with a letter; use letters, numbers and underscore only';
  }
  if (const {
    'admin',
    'support',
    'vimo',
    'system',
    'settings',
    'new_ranch',
  }.contains(id)) {
    return 'That Ranch ID is reserved';
  }
  return null;
}

double defaultMilkPrice() {
  final value = settingValue('defaultMilkPrice', 60.0);
  if (value is num) return value.toDouble();
  return double.tryParse('$value') ?? 60.0;
}

String money(num amount) => '${currencySymbol()}${amount.toStringAsFixed(0)}';

String deviceId() {
  if (!Hive.isBoxOpen('settings')) return 'device';
  final box = Hive.box('settings');
  final current = '${box.get('deviceId', defaultValue: '')}';
  if (current.trim().isNotEmpty) return current;
  final id = 'dev_${DateTime.now().microsecondsSinceEpoch}';
  box.put('deviceId', id);
  return id;
}

String compactDateTime(String iso) {
  if (iso.trim().isEmpty) return 'Never';
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) {
    return '${bi('Today', 'இன்று')} ${two(d.hour)}:${two(d.minute)}';
  }
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String lastSyncedText() => compactDateTime(settingText('lastSyncedAt', ''));

String cloudSafeId(String input) {
  final cleaned = input
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return cleaned.isEmpty ? 'item' : cleaned;
}

String makeRecordId(
  String boxName,
  String localKey,
  Map<String, dynamic> data,
) {
  final existing = txt(data, 'cloudId');
  if (existing.isNotEmpty) return existing;
  if (boxName == 'animals' && txt(data, 'id').isNotEmpty) {
    return 'animal_${cloudSafeId(txt(data, 'id'))}';
  }
  final created = txt(data, 'createdAt', DateTime.now().toIso8601String());
  final seed =
      '${boxName}_${deviceId()}_${created}_${localKey}_${DateTime.now().microsecondsSinceEpoch}';
  return cloudSafeId(seed);
}

/// Only the original assignment event should render as an interactive task
/// card in chat. Completion history still carries the task id, but rendering
/// every task-related event as a card makes one task appear multiple times.
bool taskMessageShowsCard(
  Map<String, dynamic> message,
  Map<String, dynamic>? task,
) {
  if (task == null) return false;
  final eventType = txt(message, 'eventType');
  if (eventType.isNotEmpty) return eventType == 'assigned';
  // Compatibility with assignment messages created before eventType existed.
  return txt(message, 'text') == txt(task, 'title');
}

Color chatParticipantColor(String name) {
  var hash = 2166136261;
  for (final unit in name.trim().toLowerCase().codeUnits) {
    hash ^= unit;
    hash = (hash * 16777619) & 0xffffffff;
  }
  return HSLColor.fromAHSL(1, (hash % 360).toDouble(), .68, .40).toColor();
}

String voiceDurationLabel(int totalSeconds) {
  final safe = math.max(0, totalSeconds);
  return '${two(safe ~/ 60)}:${two(safe % 60)}';
}

String chatDateLabel(String value, {DateTime? now}) {
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return value;
  final current = now ?? DateTime.now();
  final date = DateTime(parsed.year, parsed.month, parsed.day);
  final today = DateTime(current.year, current.month, current.day);
  if (date == today) return 'Today';
  if (date == today.subtract(const Duration(days: 1))) return 'Yesterday';
  return value;
}

/// What a recorder really captured. Browsers (and some phones) ignore the
/// requested 8 kHz mono and record at the microphone's own rate, often
/// 48 kHz and sometimes in stereo; wrapping that as 8 kHz made notes six
/// times too long, too big to send, and slow when played.
class VoiceFormat {
  int rate;
  int channels;
  VoiceFormat(this.rate, [this.channels = 1]);
}

/// Call before startStream: follows any change the platform makes.
Future<VoiceFormat> watchVoiceFormat(AudioRecorder recorder, int rate) async {
  final format = VoiceFormat(rate);
  try {
    await recorder.setOnConfigChanged((config) {
      format
        ..rate = config.sampleRate
        ..channels = math.max(1, config.numChannels);
    });
  } catch (_) {}
  return format;
}

/// 16-bit samples in [from] to mono at [rate], averaging each span of
/// input samples (a box filter keeps speech clear without aliasing hiss).
Uint8List pcm16ToVoiceRate(Uint8List pcm, VoiceFormat from, int rate) {
  final channels = math.max(1, from.channels);
  final frames = pcm.length ~/ (2 * channels);
  if (from.rate == rate && channels == 1) {
    return Uint8List.sublistView(pcm, 0, frames * 2);
  }
  final input = ByteData.sublistView(pcm);
  final outFrames = (frames * rate / from.rate).floor();
  final out = Uint8List(outFrames * 2);
  final output = ByteData.sublistView(out);
  final step = from.rate / rate;
  for (var i = 0; i < outFrames; i++) {
    final start = (i * step).floor();
    final end = math.max(start + 1, math.min(frames, ((i + 1) * step).floor()));
    var sum = 0;
    for (var f = start; f < end; f++) {
      for (var c = 0; c < channels; c++) {
        sum += input.getInt16((f * channels + c) * 2, Endian.little);
      }
    }
    final value = (sum / ((end - start) * channels)).round();
    output.setInt16(i * 2, value.clamp(-32768, 32767), Endian.little);
  }
  return out;
}

/// Only one voice note plays at a time, and none keeps playing once its
/// screen is left: starting one pauses the other, and leaving a screen or
/// switching tabs stops whatever plays.
class VoicePlayback {
  const VoicePlayback._();
  static AudioPlayer? _current;
  static AppLifecycleListener? _lifecycle;

  static Future<void> starting(AudioPlayer player) async {
    // Going to the background or locking the phone stops it too.
    _lifecycle ??= AppLifecycleListener(onHide: stopAll, onPause: stopAll);
    final before = _current;
    _current = player;
    if (before != null && !identical(before, player)) {
      try {
        await before.pause();
      } catch (_) {}
    }
  }

  static void ended(AudioPlayer player) {
    if (identical(_current, player)) _current = null;
  }

  static void stopAll() {
    final player = _current;
    _current = null;
    if (player != null) unawaited(player.stop().catchError((Object _) {}));
  }
}

Uint8List pcm16ToWave(Uint8List pcm, {int sampleRate = 16000}) {
  final output = Uint8List(44 + pcm.length);
  final header = ByteData.sublistView(output);

  void ascii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      output[offset + i] = value.codeUnitAt(i);
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  output.setRange(44, output.length, pcm);
  return output;
}

final BrowserRuntime _browserRuntime = BrowserRuntime();

bool isOnlineNow() => _browserRuntime.online;

// --- collections -------------------------------------------------------------

List<Map<String, dynamic>> boxRows(String boxName) => Hive.box(
  boxName,
).toMap().entries.map((e) => withKey(e.key, e.value)).toList();

List<Map<String, dynamic>> rows(String boxName) =>
    Hive.box(boxName).values.map(asMap).toList().reversed.toList();

int animalFreshness(Map<String, dynamic> animal) {
  final millis = toInt(animal['updatedAtMillis']);
  if (millis > 0) return millis;
  final text = txt(animal, 'updatedAtText', txt(animal, 'createdAt'));
  return DateTime.tryParse(text)?.millisecondsSinceEpoch ?? 0;
}

List<Map<String, dynamic>> deduplicateAnimals(
  Iterable<Map<String, dynamic>> source,
) {
  // Older cloud builds could download the same animal under both a legacy
  // numeric document id and its newer stable cloud id. Keep the newest copy in
  // the UI without deleting either local record, so no user data is lost.
  final unique = <String, Map<String, dynamic>>{};
  for (final animal in source) {
    final type = txt(animal, 'type').toLowerCase();
    final id = txt(animal, 'id').trim().toLowerCase();
    final name = txt(animal, 'name').trim().toLowerCase();
    final identity = '$type|${id.isNotEmpty ? id : name}';
    final existing = unique[identity];
    if (existing == null ||
        animalFreshness(animal) >= animalFreshness(existing)) {
      unique[identity] = animal;
    }
  }
  return unique.values.toList();
}

List<Map<String, dynamic>> animals({bool all = false}) {
  final list = deduplicateAnimals(boxRows('animals'));
  if (all) return list;
  return list.where((a) => txt(a, 'status', 'Active') == 'Active').toList();
}

List<Map<String, dynamic>> animalsBy(String type, {bool all = false}) =>
    animals(all: all).where((a) => txt(a, 'type') == type).toList();

bool isActiveAnimal(Map<String, dynamic> animal) =>
    txt(animal, 'status', 'Active') == 'Active';

List<String> cowNames() {
  final seen = <String>{};
  final result = <String>[];
  // Milk, mothers and pregnancy only ever involve female cows.
  for (final animal in animalsBy('cow')) {
    if (txt(animal, 'gender', 'Female') == 'Male') continue;
    final name = txt(animal, 'name').trim();
    if (name.isNotEmpty && seen.add(name.toLowerCase())) result.add(name);
  }
  return result;
}

List<String> motherNames() => ['Unknown Mother', ...cowNames()];

List<Map<String, dynamic>> milkRows() => rows('milk_records');
List<Map<String, dynamic>> foodRows() => rows('food_records');
List<Map<String, dynamic>> stockRows() => rows('stock_records');
List<Map<String, dynamic>> expenseRows() => rows('expense_records');
List<Map<String, dynamic>> doctorRows() => rows('doctor_records');
List<Map<String, dynamic>> purchaseRows() => rows('purchase_records');
List<Map<String, dynamic>> saleRows() => rows('sale_records');
List<Map<String, dynamic>> deathRows() => rows('death_records');
List<Map<String, dynamic>> calvingRows() => rows('calving_records');

String nextId(String type) {
  final prefix = type == 'cow' ? 'C' : 'K';
  int max = 0;
  for (final a in animalsBy(type, all: true)) {
    final id = txt(a, 'id');
    if (id.startsWith(prefix)) {
      final n = int.tryParse(id.substring(1)) ?? 0;
      if (n > max) max = n;
    }
  }
  return '$prefix${(max + 1).toString().padLeft(3, '0')}';
}

void updateAnimal(Map<String, dynamic> animal, Map<String, dynamic> updates) {
  final key = animal['key'];
  if (key == null) return;
  final box = Hive.box('animals');
  final raw = box.get(key);
  if (raw == null) return;
  final data = asMap(raw);
  data.addAll(updates);
  box.put(key, data);
}

// --- dates and age -----------------------------------------------------------

/// Complete calendar months use a clamped anniversary (Jan 31 -> Feb 28).
/// UTC date-only arithmetic keeps remaining days independent of DST changes.
({int years, int months, int days}) calendarSpan(DateTime from, DateTime to) {
  final start = DateTime.utc(from.year, from.month, from.day);
  final end = DateTime.utc(to.year, to.month, to.day);
  if (end.isBefore(start)) return (years: 0, months: 0, days: 0);
  var months = (end.year - start.year) * 12 + end.month - start.month;
  DateTime anniversary(int count) {
    final month = DateTime.utc(start.year, start.month + count);
    final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
    return DateTime.utc(month.year, month.month, math.min(start.day, lastDay));
  }

  if (anniversary(months).isAfter(end)) months--;
  return (
    years: months ~/ 12,
    months: months % 12,
    days: end.difference(anniversary(months)).inDays,
  );
}

String ageFromDob(String dob) {
  if (dob.isEmpty) return '';
  final b = DateTime.tryParse(dob);
  if (b == null) return '';
  final span = calendarSpan(b, DateTime.now());
  final y = span.years, m = span.months, d = span.days;
  if (y > 0) return '$y Years $m Months';
  if (m > 0) return '$m Months $d Days';
  return '$d Days';
}

/// Age for on-screen display, following the interface language.
String ageTextLocal(Map<String, dynamic> a) {
  final dob = DateTime.tryParse(txt(a, 'dob'));
  int y, m, d;
  if (dob != null) {
    final span = calendarSpan(dob, DateTime.now());
    y = span.years;
    m = span.months;
    d = span.days;
    if (y > 0) d = 0;
    if (y <= 0 && m <= 0 && d <= 0) return bi('0 Days', '0 நாள்');
  } else {
    y = toInt(a['ageYears']);
    m = toInt(a['ageMonths']);
    d = toInt(a['ageDays']);
  }
  final parts = <String>[
    if (y > 0) bi('$y Years', '$y ஆண்டு'),
    if (m > 0) bi('$m Months', '$m மாதம்'),
    if (d > 0) bi('$d Days', '$d நாள்'),
  ];
  return parts.isEmpty ? bi('Unknown', 'தெரியாது') : parts.join(' ');
}

String ageText(Map<String, dynamic> a) {
  final fromDob = ageFromDob(txt(a, 'dob'));
  if (fromDob.isNotEmpty) return fromDob;

  final y = toInt(a['ageYears']);
  final m = toInt(a['ageMonths']);
  final d = toInt(a['ageDays']);
  final parts = <String>[];
  if (y > 0) parts.add('$y Years');
  if (m > 0) parts.add('$m Months');
  if (d > 0) parts.add('$d Days');
  return parts.isEmpty ? 'Not set' : parts.join(' ');
}

/// Compact age for the ranking cards, e.g. "4.2 Y".
String ageShort(Map<String, dynamic> a) {
  final dob = DateTime.tryParse(txt(a, 'dob'));
  if (dob != null) {
    final days = DateTime.now().difference(dob).inDays;
    if (days < 0) return '0 Y';
    if (days < 62) return '$days D';
    if (days < 365) return '${(days / 30.44).toStringAsFixed(0)} M';
    return '${(days / 365.25).toStringAsFixed(1)} Y';
  }
  final y = toInt(a['ageYears']);
  final m = toInt(a['ageMonths']);
  final d = toInt(a['ageDays']);
  if (y > 0) return m > 0 ? '${(y + m / 12).toStringAsFixed(1)} Y' : '$y Y';
  if (m > 0) return '$m M';
  if (d > 0) return '$d D';
  return '--';
}

int daysSince(String date) {
  final d = DateTime.tryParse(date);
  if (d == null) return 0;
  return DateTime.now().difference(d).inDays;
}

String durationText(String date) {
  if (date.isEmpty) return bi('Not set', 'அமைக்கவில்லை');
  final start = DateTime.tryParse(date);
  if (start == null) return bi('Not set', 'அமைக்கவில்லை');
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final from = DateTime(start.year, start.month, start.day);
  if (!from.isBefore(today)) return bi('Today', 'இன்று');
  final span = calendarSpan(from, today);
  if (span.years > 0) {
    return bi(
      '${span.years} years ${span.months} months',
      '${span.years} ஆண்டு ${span.months} மாதம்',
    );
  }
  if (span.months > 0) {
    return bi(
      '${span.months} months ${span.days} days',
      '${span.months} மாதம் ${span.days} நாள்',
    );
  }
  return bi('${span.days} days', '${span.days} நாள்');
}

bool matchPeriod(String date, String period) {
  if (period == 'Today') return date == todayDate();
  if (period == 'This Month') return date.startsWith(thisMonth());
  if (period == 'This Year') return date.startsWith(thisYear());
  if (period == 'This Week') {
    final d = DateTime.tryParse(date);
    if (d == null) return false;
    final diff = DateTime.now().difference(d).inDays;
    return diff >= 0 && diff <= 6;
  }
  return true;
}

DateTime activityDate(Map<String, dynamic> r) {
  final created = DateTime.tryParse(txt(r, 'createdAt'));
  if (created != null) return created;
  final withTime = DateTime.tryParse(
    '${txt(r, 'date')} ${txt(r, 'time', '00:00')}',
  );
  if (withTime != null) return withTime;
  return DateTime.tryParse(txt(r, 'date')) ?? DateTime(2000);
}

// --- totals ------------------------------------------------------------------

double sumPeriod(List<Map<String, dynamic>> list, String key, String period) {
  double total = 0;
  for (final r in list) {
    if (matchPeriod(txt(r, 'date'), period)) total += numv(r, key);
  }
  return total;
}

double milkTotal(String period) => sumPeriod(milkRows(), 'quantity', period);
double foodExpense(String period) => sumPeriod(foodRows(), 'price', period);
double stockPurchaseExpense(String period) {
  double total = 0;
  for (final record in stockRows()) {
    if (txt(record, 'movement') == 'Purchase' &&
        matchPeriod(txt(record, 'date'), period)) {
      total += numv(record, 'amount');
    }
  }
  return total;
}

double otherExpense(String period) =>
    sumPeriod(expenseRows(), 'amount', period);
double doctorExpense(String period) => sumPeriod(doctorRows(), 'cost', period);
double purchaseExpense(String period) =>
    sumPeriod(purchaseRows(), 'amount', period);
double deathExpense(String period) => sumPeriod(deathRows(), 'cost', period);
double saleIncome(String period) => sumPeriod(saleRows(), 'amount', period);

double totalExpense(String period) =>
    foodExpense(period) +
    stockPurchaseExpense(period) +
    otherExpense(period) +
    doctorExpense(period) +
    purchaseExpense(period) +
    deathExpense(period);

double profit(String period) => saleIncome(period) - totalExpense(period);

double stockBalanceFrom(Iterable<Map<String, dynamic>> records, String item) {
  double total = 0;
  for (final record in records) {
    if (txt(record, 'item') != item) continue;
    final quantity = numv(record, 'quantityKg');
    total += txt(record, 'movement') == 'Usage' ? -quantity : quantity;
  }
  return math.max(0, total);
}

double stockBalance(String item) => stockBalanceFrom(stockRows(), item);

String stockUnit(String item) =>
    item == 'Vaikol' ? bi('bundles', 'கட்டு') : bi('kg', 'கிலோ');

/// Suggestions are ranked by how often they were used, then by most recent
/// use. This makes the everyday petrol/customer names rise to the top while
/// still keeping older choices available.
List<String> frequentNameSuggestions(
  Iterable<Map<String, dynamic>> records,
  String key, {
  bool Function(Map<String, dynamic>)? where,
}) {
  final counts = <String, int>{};
  final labels = <String, String>{};
  final latest = <String, DateTime>{};
  for (final record in records) {
    if (where != null && !where(record)) continue;
    final label = txt(record, key).trim();
    if (label.isEmpty) continue;
    final normalized = label.toLowerCase();
    counts[normalized] = (counts[normalized] ?? 0) + 1;
    labels[normalized] = label;
    final stamp = activityDate(record);
    if (latest[normalized] == null || stamp.isAfter(latest[normalized]!)) {
      latest[normalized] = stamp;
    }
  }
  final names = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      if (byCount != 0) return byCount;
      final byRecent = latest[b]!.compareTo(latest[a]!);
      if (byRecent != 0) return byRecent;
      return labels[a]!.toLowerCase().compareTo(labels[b]!.toLowerCase());
    });
  return names.map((key) => labels[key]!).toList();
}

double? lastMilkQuantityForCustomerFrom(
  Iterable<Map<String, dynamic>> records,
  String customer,
) {
  final wanted = customer.trim().toLowerCase();
  if (wanted.isEmpty) return null;
  final matches = records.where(
    (record) =>
        txt(record, 'type') == 'Milk' &&
        txt(record, 'customerName').trim().toLowerCase() == wanted,
  );
  if (matches.isEmpty) return null;
  final sorted = matches.toList()
    ..sort((a, b) => activityDate(b).compareTo(activityDate(a)));
  final quantity = numv(sorted.first, 'quantity');
  return quantity > 0 ? quantity : null;
}

double? lastMilkQuantityForCustomer(String customer) =>
    lastMilkQuantityForCustomerFrom(saleRows(), customer);

const ownUseCustomerName = 'சொந்த பயன்பாடு';

bool isOwnUseCustomer(String name) =>
    {ownUseCustomerName, 'Own use'}.contains(name.trim());
String get ownUseDisplayName => bi('Own use', ownUseCustomerName);

/// The buyer of a sale as shown on screen; own use follows the app language.
String saleBuyerLabel(Map<String, dynamic> record) {
  final buyer = txt(record, 'customerName', txt(record, 'animal'));
  return isOwnUseCustomer(buyer) ? ownUseDisplayName : buyer;
}

bool isOwnUseMilk(Map<String, dynamic> record) =>
    txt(record, 'type') == 'Milk' &&
    isOwnUseCustomer(txt(record, 'customerName'));

/// Apply this when saving or correcting milk entries, so home use can never
/// accidentally create revenue, even if an old unit price is still present.
void applyMilkSaleUsage(Map<String, dynamic> record) {
  if (txt(record, 'type') != 'Milk') return;
  final ownUse = isOwnUseMilk(record);
  record['ownUse'] = ownUse;
  record['category'] = ownUse ? 'Milk Own Use' : 'Milk Sale';
  if (ownUse) record['pricePerUnit'] = 0.0;
  record['amount'] = numv(record, 'quantity') * numv(record, 'pricePerUnit');
}

double milkOwnUse(String period) => saleRows()
    .where((r) => isOwnUseMilk(r) && matchPeriod(txt(r, 'date'), period))
    .fold(0.0, (total, r) => total + numv(r, 'quantity'));

double milkSold(String period) {
  double total = 0;
  for (final r in saleRows()) {
    final saleType = txt(r, 'type');
    final category = txt(r, 'category');
    if (!isOwnUseMilk(r) &&
        matchPeriod(txt(r, 'date'), period) &&
        (saleType == 'Milk' || category == 'Milk Sale')) {
      total += numv(r, 'quantity');
    }
  }
  return total;
}

double availableMilk(String period) {
  return math.max(
    0,
    milkTotal(period) -
        milkSold(period) -
        milkOwnUse(period) -
        legacyVendorRanchUse(period),
  );
}

int pregnantCowCount() => animals()
    .where(
      (a) =>
          txt(a, 'gender', 'Female') == 'Female' &&
          txt(a, 'pregnancyStartDate').isNotEmpty,
    )
    .length;

Map<String, dynamic> motherAfterCalving(
  Map<String, dynamic> mother, {
  required String cowId,
  required String calfName,
  required String calfId,
  required String birthDate,
  required String birthTime,
}) {
  final wasCalf = txt(mother, 'type') == 'calf';
  return {
    ...mother,
    'type': 'cow',
    'id': cowId,
    'previousCalfId': wasCalf
        ? txt(mother, 'id')
        : txt(mother, 'previousCalfId'),
    'promotedFromCalf': wasCalf,
    'promotionDate': wasCalf ? birthDate : txt(mother, 'promotionDate'),
    'pregnancyStartDate': '',
    'pregnancyInjection': '',
    'milkingStopDate': '',
    'milkingStartDate': birthDate,
    'lactationStatus': 'Milking',
    'status': 'Active',
    'lastCalvingDate': birthDate,
    'lastCalvingTime': birthTime,
    'lastCalfName': calfName,
    'lastCalfId': calfId,
  };
}

double cowMilkToday(String name) {
  double total = 0;
  for (final r in milkRows()) {
    if (txt(r, 'cow') == name && txt(r, 'date') == todayDate()) {
      total += numv(r, 'quantity');
    }
  }
  return total;
}

double cowMilkForPeriod(String cowName, String period) {
  double total = 0;
  for (final r in milkRows()) {
    if (txt(r, 'cow') == cowName && matchPeriod(txt(r, 'date'), period)) {
      total += numv(r, 'quantity');
    }
  }
  return total;
}

String lastDoctor(String name) {
  final latest = latestActivityFrom(
    doctorRows().where((r) => txt(r, 'cow') == name),
  );
  return latest == null ? 'No visit' : txt(latest, 'date');
}

List<Map<String, dynamic>> calvesOf(String mother) =>
    animalsBy('calf').where((a) => txt(a, 'mother') == mother).toList();

/// Number of recorded calvings — shown as "Lactation" on the ranking cards.
int lactationCount(String cowName) =>
    calvingRows().where((r) => txt(r, 'mother') == cowName).length;

/// A display status derived from the breeding fields, so the profile can show
/// Pregnant or Dry without those being stored as a separate state to keep in
/// sync with the underlying dates.
String displayStatus(Map<String, dynamic> a) {
  final status = txt(a, 'status', 'Active');
  if (status != 'Active') return status;
  if (txt(a, 'milkingStopDate').isNotEmpty) return 'Dry';
  if (txt(a, 'pregnancyStartDate').isNotEmpty) return 'Pregnant';
  return 'Active';
}

Color statusColor(String status) {
  switch (status) {
    case 'Sold':
      return Ink.amber;
    case 'Died':
      return Ink.red;
    case 'Pregnant':
      return Ink.violet;
    case 'Dry':
      return Ink.blue;
    default:
      return Ink.green;
  }
}

// --- ranking -----------------------------------------------------------------

/// Top cows by milk for the period. Only active cows compete, and the window
/// resets naturally each month because the period filter is date-based.
List<Map<String, dynamic>> topCowRankings({
  int limit = 3,
  String period = 'This Month',
}) {
  final list = <Map<String, dynamic>>[];
  for (final cow in animalsBy('cow')) {
    if (txt(cow, 'gender', 'Female') == 'Male') continue;
    list.add({...cow, 'rankMilk': cowMilkForPeriod(txt(cow, 'name'), period)});
  }
  list.sort((a, b) {
    final byMilk = numv(b, 'rankMilk').compareTo(numv(a, 'rankMilk'));
    if (byMilk != 0) return byMilk;
    return txt(a, 'name').compareTo(txt(b, 'name'));
  });
  // A cow with no milk this month has not earned a place on the podium.
  return list.where((c) => numv(c, 'rankMilk') > 0).take(limit).toList();
}

int cowRank(String cowName, {String period = 'This Month'}) {
  final ranks = topCowRankings(limit: 3, period: period);
  for (var i = 0; i < ranks.length; i++) {
    if (txt(ranks[i], 'name') == cowName) return i + 1;
  }
  return 0;
}

List<Color> rankPalette(int rank) {
  if (rank == 1) return const [Ink.goldLight, Ink.goldBase, Ink.goldDeep];
  if (rank == 2) {
    return const [Ink.rankPurpleLight, Ink.rankPurpleBase, Ink.rankPurpleDeep];
  }
  if (rank == 3) {
    return const [Ink.rankGreenLight, Ink.rankGreenBase, Ink.rankGreenDeep];
  }
  return const [Colors.white, Colors.white, Colors.white];
}

bool rankUsesParticles(int rank) => rank == 1;

Color rankColor(int rank) => rankPalette(rank)[1];

String rankLabel(int rank) {
  if (rank == 1) return 'Gold Champion';
  if (rank == 2) return 'Purple Star';
  if (rank == 3) return 'Green Star';
  return '';
}

// --- birthdays ---------------------------------------------------------------

/// Sold and died animals never celebrate a birthday.
bool isBirthdayToday(Map<String, dynamic> animal) {
  if (!isActiveAnimal(animal)) return false;
  final dob = DateTime.tryParse(txt(animal, 'dob'));
  if (dob == null) return false;
  final now = DateTime.now();
  return dob.month == now.month && dob.day == now.day;
}

List<Map<String, dynamic>> birthdayAnimalsToday() {
  final result = animals(all: true).where(isBirthdayToday).toList();
  result.sort((a, b) => txt(a, 'name').compareTo(txt(b, 'name')));
  return result;
}

/// The animal the dashboard hero should celebrate today, if any.
Map<String, dynamic>? birthdayHeroAnimal() {
  final list = birthdayAnimalsToday();
  return list.isEmpty ? null : list.first;
}

int birthdayAgeYears(Map<String, dynamic> a) {
  final dob = DateTime.tryParse(txt(a, 'dob'));
  if (dob == null) return 0;
  final now = DateTime.now();
  var years = now.year - dob.year;
  if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) {
    years--;
  }
  return years < 0 ? 0 : years;
}

/// Decodes whichever image an animal carries — an uploaded data URL or a remote
/// URL — into something [Image] can display. Returns null when there is none.
ImageProvider? animalImage(Map<String, dynamic> animal) {
  final data = txt(animal, 'imageData');
  if (data.startsWith('data:image')) {
    try {
      return MemoryImage(base64Decode(data.split(',').last));
    } catch (_) {
      return null;
    }
  }
  final url = txt(animal, 'imageUrl');
  if (url.startsWith('http://') || url.startsWith('https://')) {
    return NetworkImage(url);
  }
  return null;
}

class _AnimalPortrait extends StatefulWidget {
  final Map<String, dynamic> animal;
  final double size;
  final bool rectangular;

  const _AnimalPortrait({
    required this.animal,
    required this.size,
    this.rectangular = false,
  });

  @override
  State<_AnimalPortrait> createState() => _AnimalPortraitState();
}

class _AnimalPortraitState extends State<_AnimalPortrait> {
  ImageProvider? provider;

  @override
  void initState() {
    super.initState();
    provider = animalImage(widget.animal);
  }

  @override
  void didUpdateWidget(covariant _AnimalPortrait oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animal['imageData'] != widget.animal['imageData'] ||
        oldWidget.animal['imageUrl'] != widget.animal['imageUrl']) {
      provider = animalImage(widget.animal);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final fallback = Center(child: CowMark(size: size * 0.62));

    final portrait = Container(
      width: widget.rectangular ? double.infinity : size,
      height: size,
      decoration: BoxDecoration(
        shape: widget.rectangular ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: widget.rectangular ? BorderRadius.circular(24) : null,
        color: Ink.lavender,
      ),
      clipBehavior: Clip.antiAlias,
      child: provider == null
          ? fallback
          : Image(
              image: provider!,
              width: widget.rectangular ? double.infinity : size,
              height: size,
              fit: widget.rectangular ? BoxFit.contain : BoxFit.cover,
              filterQuality: FilterQuality.high,
              frameBuilder: (_, child, frame, synchronous) =>
                  synchronous || frame != null ? child : fallback,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
    if (!widget.rectangular || provider == null) return portrait;
    return Semantics(
      button: true,
      label: tamilUi ? 'முழுப் புகைப்படத்தைத் திறக்க' : 'Open full photo',
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AnimalPhotoViewer(
              image: provider!,
              name: txt(widget.animal, 'name'),
            ),
          ),
        ),
        child: portrait,
      ),
    );
  }
}

class AnimalPhotoViewer extends StatelessWidget {
  final ImageProvider image;
  final String name;

  const AnimalPhotoViewer({super.key, required this.image, required this.name});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: AppText(name),
    ),
    body: SafeArea(
      child: InteractiveViewer(
        minScale: 1,
        maxScale: 5,
        child: SizedBox.expand(
          child: Image(
            image: image,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => Center(
              child: AppText(
                tamilUi
                    ? 'புகைப்படத்தைத் திறக்க முடியவில்லை'
                    : 'Could not open the photo',
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// --- recent activity ---------------------------------------------------------

List<Map<String, dynamic>> recentActivities({int limit = 6}) {
  final list = <Map<String, dynamic>>[];

  for (final r in boxRows('milk_records')) {
    list.add({
      'title': bi(
        'Milk recorded for ${localizedAnimalLabel(txt(r, 'cow'))}',
        '${localizedAnimalLabel(txt(r, 'cow'))} பால் பதிவு',
      ),
      'sub': '${txt(r, 'date')} \u2022 ${txt(r, 'time')}',
      'value': '${numv(r, 'quantity').toStringAsFixed(1)} L',
      'icon': CupertinoIcons.drop_fill,
      'color': Ink.violet,
      'sort': activityDate(r),
      '_box': 'milk_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('food_records')) {
    list.add({
      'title': 'Feed added',
      'sub':
          '${cleanFoodLabel(txt(r, 'foodLabel', txt(r, 'foodType')))} \u2022 ${txt(r, 'date')}',
      'value': money(numv(r, 'price')),
      'icon': Icons.grass_rounded,
      'color': Ink.green,
      'sort': activityDate(r),
      '_box': 'food_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('stock_records')) {
    list.add({
      'title': '${txt(r, 'item')} ${txt(r, 'movement').toLowerCase()}',
      'sub': '${txt(r, 'date')} \u2022 ${txt(r, 'target', 'Stock')}',
      'value':
          '${numv(r, 'quantityKg').toStringAsFixed(1)} ${stockUnit(txt(r, 'item'))}',
      'icon': CupertinoIcons.cube_box_fill,
      'color': txt(r, 'movement') == 'Usage' ? Ink.amber : Ink.green,
      'sort': activityDate(r),
      '_box': 'stock_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('expense_records')) {
    list.add({
      'title': '${txt(r, 'name')} expense',
      'sub': '${txt(r, 'date')} \u2022 Others',
      'value': money(numv(r, 'amount')),
      'icon': CupertinoIcons.doc_text_fill,
      'color': Ink.red,
      'sort': activityDate(r),
      '_box': 'expense_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('doctor_records')) {
    list.add({
      'title': bi(
        'Health record for ${localizedAnimalLabel(txt(r, 'cow'))}',
        '${localizedAnimalLabel(txt(r, 'cow'))} மருத்துவப் பதிவு',
      ),
      'sub': '${txt(r, 'type')} \u2022 ${txt(r, 'date')}',
      'value': money(numv(r, 'cost')),
      'icon': CupertinoIcons.bandage_fill,
      'color': Ink.blue,
      'sort': activityDate(r),
      '_box': 'doctor_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('sale_records')) {
    list.add({
      'title': '${txt(r, 'category', 'Sale')} saved',
      // A milk or manure sale names its buyer; the title already says
      // what was sold.
      'sub':
          '${const {'Milk', 'Manure'}.contains(txt(r, 'type')) ? saleBuyerLabel(r) : txt(r, 'animal')} \u2022 ${txt(r, 'date')}',
      'value': money(numv(r, 'amount')),
      'icon': CupertinoIcons.tag_fill,
      'color': Ink.green,
      'sort': activityDate(r),
      '_box': 'sale_records',
      '_key': r['key'],
    });
  }
  for (final r in boxRows('calving_records')) {
    list.add({
      'title': 'New calf born',
      'sub': '${txt(r, 'calfName')} \u2022 Mother ${txt(r, 'mother')}',
      'value': txt(r, 'date'),
      'icon': Icons.child_care_rounded,
      'color': Ink.amber,
      'sort': activityDate(r),
      '_box': 'calving_records',
      '_key': r['key'],
    });
  }

  list.sort((a, b) => (b['sort'] as DateTime).compareTo(a['sort'] as DateTime));
  return list.take(limit).toList();
}

Future<String?> chooseDate(BuildContext context, String current) async {
  final parsed = DateTime.tryParse(current) ?? DateTime.now();
  final first = DateTime(1990);
  final last = DateTime(2100);
  final initial = parsed.isBefore(first)
      ? first
      : (parsed.isAfter(last) ? last : parsed);
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(1990),
    lastDate: DateTime(2100),
    builder: (context, child) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: ColorScheme.light(
          primary: Ink.violet,
          onPrimary: Colors.white,
          onSurface: Ink.navy,
        ),
      ),
      child: child ?? const SizedBox.shrink(),
    ),
  );
  if (picked == null) return null;
  return '${picked.year}-${two(picked.month)}-${two(picked.day)}';
}

// =============================================================================
//  PART 5 — CLOUD SYNC
// =============================================================================

enum RanchGateMode { active, onboarding, waiting, personal }

class RanchGateState {
  final RanchGateMode mode;
  final String ranchId;
  final String role;

  const RanchGateState(this.mode, {this.ranchId = '', this.role = ''});
}

class RanchAccessService {
  const RanchAccessService._();

  static FirebaseFirestore get db => FirebaseFirestore.instance;
  static User? get user => FirebaseAuth.instance.currentUser;
  static String get uid => user?.uid ?? '';

  static DocumentReference<Map<String, dynamic>> ranchRef(String id) =>
      db.collection('ranches').doc(normalizeRanchId(id));

  static DocumentReference<Map<String, dynamic>> memberRef(
    String id,
    String memberUid,
  ) => ranchRef(id).collection('members').doc(memberUid);

  static DocumentReference<Map<String, dynamic>> requestRef(
    String id,
    String memberUid,
  ) => ranchRef(id).collection('join_requests').doc(memberUid);

  static DocumentReference<Map<String, dynamic>> get userRef =>
      db.collection('users').doc(uid);

  static String displayNameFor(User value) {
    final display = value.displayName?.trim() ?? '';
    if (display.isNotEmpty) return display;
    final email = value.email ?? '';
    if (email.contains('@')) return email.split('@').first;
    return 'Ranch Member';
  }

  static Future<void> clearLocalRanchData({bool keepRecords = false}) async {
    await CollaborationRealtimeSyncService.stop();
    await DeviceWorkspaces.preserve();
    // Personal (no-ranch) records move into the ranch the user creates/joins.
    if (keepRecords) return;
    AutoSyncService.beginRemoteWrite();
    try {
      for (final boxName in backupBoxNames) {
        if (boxName == 'settings' || !Hive.isBoxOpen(boxName)) continue;
        await Hive.box(boxName).clear();
      }
      await setSetting('pendingSettingKeys', <String, dynamic>{});
      await setSetting('settingsQueueInitialized', false);
    } finally {
      AutoSyncService.endRemoteWrite();
    }
  }

  static Future<void> _prepareUserSession() async {
    final current = user;
    if (current == null || !Hive.isBoxOpen('settings')) return;
    final storedUid = settingText('firebaseUid', '').trim();

    if (storedUid.isNotEmpty && storedUid != current.uid) {
      await clearLocalRanchData();
      await setSetting('ranchId', '');
      await setSetting('pendingRanchId', '');
      await setSetting('currentRole', '');
      await setSetting('farmName', 'My Ranch');
      await setSetting('ownerName', '');
      await setSetting('place', '');
    }

    await setSetting('firebaseUid', current.uid);
    if (settingText('currentUser', '').trim().isEmpty ||
        storedUid != current.uid) {
      await setSetting('currentUser', displayNameFor(current));
    }
  }

  static bool _activeMember(Map<String, dynamic>? data) =>
      data != null &&
      data['active'] != false &&
      txt(data, 'status', 'active') == 'active';

  static Future<Map<String, dynamic>?> _membership(String id) async {
    if (uid.isEmpty || id.isEmpty) return null;
    final snap = await memberRef(id, uid).get();
    if (!snap.exists || !_activeMember(snap.data())) return null;
    return Map<String, dynamic>.from(snap.data()!);
  }

  static Future<Map<String, dynamic>?> _claimLegacyRanch(String id) async {
    final current = user;
    if (current == null || id.isEmpty) return null;
    final normalized = normalizeRanchId(id);
    final ranch = ranchRef(normalized);
    final registry = db.collection('ranch_ids').doc(normalized);
    final member = memberRef(normalized, current.uid);

    return db.runTransaction<Map<String, dynamic>?>((transaction) async {
      final ranchSnap = await transaction.get(ranch);
      final registrySnap = await transaction.get(registry);
      if (ranchSnap.exists) {
        final data = ranchSnap.data() ?? <String, dynamic>{};
        final owner = txt(data, 'ownerUid', txt(data, 'authUid'));
        if (owner.isNotEmpty && owner != current.uid) return null;
      }
      if (registrySnap.exists &&
          txt(registrySnap.data() ?? <String, dynamic>{}, 'ownerUid') !=
              current.uid) {
        return null;
      }

      final now = FieldValue.serverTimestamp();
      if (!ranchSnap.exists) {
        transaction.set(ranch, {
          'ranchId': normalized,
          'farmName': farmName(),
          'farmNameFold': farmName().toLowerCase(),
          'ownerName': ownerName().isEmpty
              ? displayNameFor(current)
              : ownerName(),
          'place': placeName(),
          'ownerUid': current.uid,
          'createdAt': now,
          'updatedAt': now,
        });
      } else {
        transaction.set(ranch, {
          'ownerUid': current.uid,
          'updatedAt': now,
        }, SetOptions(merge: true));
      }
      transaction.set(registry, {
        'ranchId': normalized,
        'farmName': farmName(),
        'farmNameFold': farmName().toLowerCase(),
        'ownerUid': current.uid,
        'createdAt': now,
      }, SetOptions(merge: true));
      final memberData = <String, dynamic>{
        'uid': current.uid,
        'name': displayNameFor(current),
        'email': current.email ?? '',
        'role': 'Admin',
        'status': 'active',
        'active': true,
        'joinedAt': now,
      };
      transaction.set(member, memberData, SetOptions(merge: true));
      transaction.set(userRef, {
        'uid': current.uid,
        'email': current.email ?? '',
        'displayName': displayNameFor(current),
        'currentRanchId': normalized,
        'pendingRanchId': '',
        'updatedAt': now,
      }, SetOptions(merge: true));
      return memberData;
    });
  }

  static Future<void> activate(
    String id,
    Map<String, dynamic> member, {
    bool download = true,
  }) async {
    final normalized = normalizeRanchId(id);
    final old = ranchId();
    if (old.isNotEmpty && old != normalized) {
      await clearLocalRanchData();
    }
    await setSetting('ranchId', normalized);
    await DeviceWorkspaces.restore();
    await setSetting('pendingRanchId', '');
    await setSetting(
      'currentRole',
      normalizeFamilyRole(txt(member, 'role', 'Data Entry')),
    );
    await setSetting(
      'currentUser',
      txt(
        member,
        'name',
        user == null ? 'Ranch Member' : displayNameFor(user!),
      ),
    );
    AutoSyncService.scheduleSync(reason: 'ranch activated');
    await setSetting('syncStatus', 'Waiting to sync');
    // Membership has already been verified. Optional profile I/O must not
    // keep an authorized user behind the access-loading screen.
    unawaited(_refreshActivatedProfile(normalized, member));
    if (download && CloudSyncService.ready) {
      unawaited(_hydrateActivatedRanch());
    }
    unawaited(CollaborationRealtimeSyncService.ensureStarted());
  }

  static Future<void> _refreshActivatedProfile(
    String normalized,
    Map<String, dynamic> member,
  ) async {
    final current = user;
    if (current == null) return;
    bool sameSession() => user?.uid == current.uid && ranchId() == normalized;
    try {
      final write = db
          .collection('users')
          .doc(current.uid)
          .set({
            'uid': current.uid,
            'email': current.email ?? '',
            'displayName': txt(member, 'name', displayNameFor(current)),
            'currentRanchId': normalized,
            'pendingRanchId': '',
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 10));
      // Start both operations together: an offline write waits for the server.
      await Future.wait([
        () async {
          final profile = await db.collection('users').doc(current.uid).get();
          if (sameSession()) {
            await setSetting('usernameProfiles', {
              ...asMap(settingValue('usernameProfiles', {})),
              current.uid: txt(profile.data() ?? {}, 'username'),
            });
          }
        }(),
        write,
        () async {
          final snap = await ranchRef(
            normalized,
          ).get().timeout(const Duration(seconds: 10));
          final ranch = snap.data();
          if (ranch == null || !sameSession()) return;
          // These come from the cloud: store them without queueing an upload,
          // or every launch would show them as pending changes.
          for (final (key, value) in [
            ('farmName', txt(ranch, 'farmName', 'My Ranch')),
            ('ownerName', txt(ranch, 'ownerName')),
            ('place', txt(ranch, 'place')),
          ]) {
            if (!sameSession()) return;
            if (settingValue(key, null) == value) continue;
            await AutoSyncService.putRemote(Hive.box('settings'), key, value);
          }
        }(),
      ]);
    } catch (error) {
      if (sameSession()) {
        await setSetting('lastSyncError', 'Ranch profile: $error');
        AutoSyncService.scheduleSync(reason: 'profile retry');
      }
    }
  }

  static Future<void> _hydrateActivatedRanch() async {
    try {
      await setSetting('syncStatus', 'Downloading ranch data...');
      await CloudSyncService.downloadAll().timeout(const Duration(seconds: 30));
      await AutoSyncService.refreshPendingCount();
      await setSetting(
        'syncStatus',
        AutoSyncService.countPending() > 0 ? 'Waiting to sync' : 'Synced',
      );
      AutoSyncService.scheduleSync(reason: 'ranch opened');
    } catch (error) {
      await setSetting('syncStatus', 'Will retry automatically');
      await setSetting('lastSyncError', '$error');
      AutoSyncService.scheduleSync(reason: 'ranch hydration retry');
    }
  }

  /// The destination this phone used last time, when it can be trusted
  /// without asking the server: the same signed-in account, with a ranch and
  /// role (or a personal Vendor / Market workspace) saved on the device.
  /// Returns null when launch has to wait for [resolve].
  static RanchGateState? savedSession() {
    final current = user;
    if (current == null || settingText('firebaseUid', '') != current.uid) {
      return null;
    }
    final id = ranchId();
    if (id.isNotEmpty) {
      if (settingText('currentRole', '').trim().isEmpty) return null;
      return RanchGateState(
        RanchGateMode.active,
        ranchId: id,
        role: currentUserRole(),
      );
    }
    if (pendingRanchId().isEmpty && purposeChosen && appPurpose != 'Ranch') {
      return const RanchGateState(RanchGateMode.personal);
    }
    return null;
  }

  /// Reopens [saved] from the phone alone (no network), so Home shows at
  /// once. [resolve] then runs in the background to confirm it.
  static Future<RanchGateState> resumeSaved(RanchGateState saved) async {
    await _prepareUserSession();
    if (saved.mode == RanchGateMode.active) {
      await activate(saved.ranchId, {
        'role': saved.role,
        'name': currentUserName(),
      }, download: false);
    } else {
      await DeviceWorkspaces.restore();
      await setSetting('currentRole', 'Admin');
    }
    return saved;
  }

  /// Signs out only when the account itself is no longer valid (disabled,
  /// deleted or its session revoked). No signal, a timeout or any other
  /// error keeps the person signed in: ranch areas often have weak signal.
  static Future<void> verifySession() async {
    final current = user;
    if (current == null) return;
    try {
      await current.reload().timeout(const Duration(seconds: 20));
    } on FirebaseAuthException catch (error) {
      const fatal = {
        'user-disabled',
        'user-not-found',
        'user-token-expired',
        'invalid-user-token',
      };
      if (fatal.contains(error.code)) await FirebaseAuth.instance.signOut();
    } catch (_) {
      // Offline or slow: keep the session.
    }
  }

  static Future<RanchGateState> resolve() async {
    final current = user;
    if (current == null) {
      return const RanchGateState(RanchGateMode.onboarding);
    }
    await _prepareUserSession();
    // The purpose picked before sign-up becomes this account's preference.
    final intro = settingText('introPurpose', '');
    if (!purposeChosen && workspaceKinds.contains(intro)) {
      await savePurpose(intro, defaultNavigation(intro));
    }

    final localId = ranchId();
    if (localId.isNotEmpty) {
      var member = await _membership(localId);
      member ??= await _claimLegacyRanch(localId);
      if (member != null) {
        await activate(localId, member, download: false);
        return RanchGateState(
          RanchGateMode.active,
          ranchId: localId,
          role: normalizeFamilyRole(txt(member, 'role', 'Data Entry')),
        );
      }
      await setSetting('ranchId', '');
      await setSetting('currentRole', '');
    }

    final profile = (await userRef.get()).data();
    final profileRanch = normalizeRanchId(
      txt(profile ?? <String, dynamic>{}, 'currentRanchId'),
    );
    if (profileRanch.isNotEmpty) {
      final member = await _membership(profileRanch);
      if (member != null) {
        await activate(profileRanch, member);
        return RanchGateState(
          RanchGateMode.active,
          ranchId: profileRanch,
          role: normalizeFamilyRole(txt(member, 'role', 'Data Entry')),
        );
      }
    }

    final pending = normalizeRanchId(
      pendingRanchId().isNotEmpty
          ? pendingRanchId()
          : txt(profile ?? <String, dynamic>{}, 'pendingRanchId'),
    );
    final ranchFirst = purposeChosen
        ? appPurpose == 'Ranch'
        : settingText('introPurpose', 'Ranch') == 'Ranch';
    if (pending.isNotEmpty) {
      await setSetting('pendingRanchId', pending);
      if (ranchFirst) {
        return RanchGateState(RanchGateMode.waiting, ranchId: pending);
      }
    }
    if (ranchFirst) return const RanchGateState(RanchGateMode.onboarding);
    // A personal workspace: this account's own records on this device.
    await DeviceWorkspaces.restore();
    await setSetting('currentRole', 'Admin');
    return const RanchGateState(RanchGateMode.personal);
  }

  static Future<void> createRanch({
    required String requestedId,
    required String farm,
    required String owner,
    required String place,
    String phone = '',
  }) async {
    final current = user;
    if (current == null) throw StateError('Please sign in again');
    final id = normalizeRanchId(requestedId);
    final validation = ranchIdValidationError(id);
    if (validation != null) throw StateError(validation);
    final registry = db.collection('ranch_ids').doc(id);
    final ranch = ranchRef(id);
    final member = memberRef(id, current.uid);

    await db.runTransaction((transaction) async {
      final existing = await transaction.get(registry);
      // One VIMO ID is a ranch or a person, never both.
      final person = await transaction.get(db.collection('usernames').doc(id));
      if (existing.exists || person.exists) {
        throw StateError(
          bi(
            'Ranch ID "$id" is already taken',
            '"$id" என்ற Ranch ID ஏற்கெனவே எடுக்கப்பட்டுள்ளது',
          ),
        );
      }
      final now = FieldValue.serverTimestamp();
      transaction.set(registry, {
        'ranchId': id,
        'farmName': farm,
        'farmNameFold': farm.toLowerCase(),
        'ownerUid': current.uid,
        'createdAt': now,
      });
      transaction.set(ranch, {
        'ranchId': id,
        'farmName': farm,
        'farmNameFold': farm.toLowerCase(),
        'ownerName': owner,
        'place': place,
        'phone': phone,
        'ownerUid': current.uid,
        'createdAt': now,
        'updatedAt': now,
      });
      transaction.set(member, {
        'uid': current.uid,
        'name': owner,
        'email': current.email ?? '',
        'role': 'Admin',
        'status': 'active',
        'active': true,
        'joinedAt': now,
      });
      transaction.set(userRef, {
        'uid': current.uid,
        'email': current.email ?? '',
        'displayName': owner,
        'currentRanchId': id,
        'pendingRanchId': '',
        'updatedAt': now,
      }, SetOptions(merge: true));
    });

    await clearLocalRanchData(keepRecords: ranchId().isEmpty);
    await setSetting('farmName', farm);
    await setSetting('ownerName', owner);
    await setSetting('place', place);
    await setSetting('ranchPhone', phone);
    await activate(id, {
      'name': owner,
      'role': 'Admin',
      'status': 'active',
      'active': true,
    }, download: false);
  }

  static Future<String> requestToJoin({
    required String requestedId,
    required String name,
  }) async {
    final current = user;
    if (current == null) throw StateError('Please sign in again');
    final id = normalizeRanchId(requestedId);
    final validation = ranchIdValidationError(id);
    if (validation != null) throw StateError(validation);
    final registry = await db.collection('ranch_ids').doc(id).get();
    if (!registry.exists) {
      throw StateError(
        bi(
          'No ranch exists with ID "$id"',
          '"$id" என்ற Ranch ID-ல் தொழுவம் இல்லை',
        ),
      );
    }

    await clearLocalRanchData(keepRecords: ranchId().isEmpty);
    final batch = db.batch();
    batch.set(requestRef(id, current.uid), {
      'uid': current.uid,
      'name': name,
      'email': current.email ?? '',
      'status': 'pending',
      'requestedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    batch.set(userRef, {
      'uid': current.uid,
      'email': current.email ?? '',
      'displayName': name,
      'currentRanchId': '',
      'pendingRanchId': id,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await batch.commit();
    final delivered = await requestRef(id, current.uid).get();
    if (!delivered.exists ||
        txt(delivered.data() ?? {}, 'status') != 'pending') {
      throw StateError('Join request could not be delivered. Please try again');
    }
    await setSetting('ranchId', '');
    await setSetting('pendingRanchId', id);
    await setSetting('currentUser', name);
    await setSetting('currentRole', '');
    return txt(registry.data() ?? <String, dynamic>{}, 'farmName', id);
  }

  static Future<void> cancelJoinRequest(String id) async {
    if (uid.isEmpty) return;
    final batch = db.batch();
    batch.delete(requestRef(id, uid));
    batch.set(userRef, {
      'pendingRanchId': '',
      'currentRanchId': '',
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await batch.commit();
    await setSetting('pendingRanchId', '');
    await setSetting('ranchId', '');
    await setSetting('currentRole', '');
  }

  static Future<void> approveRequest(
    String id,
    Map<String, dynamic> request, {
    String role = 'Data Entry',
  }) async {
    if (!canManageRanch) throw StateError('Admin permission required');
    final memberUid = txt(request, 'uid');
    if (memberUid.isEmpty) throw StateError('Invalid join request');
    final normalizedRole = normalizeFamilyRole(role);
    final batch = db.batch();
    batch.set(memberRef(id, memberUid), {
      'uid': memberUid,
      'name': txt(request, 'name', 'Ranch Member'),
      'email': txt(request, 'email'),
      'role': normalizedRole,
      'status': 'active',
      'active': true,
      'joinedAt': FieldValue.serverTimestamp(),
      'approvedBy': uid,
    });
    batch.set(requestRef(id, memberUid), {
      ...request,
      'status': 'approved',
      'role': normalizedRole,
      'reviewedAt': FieldValue.serverTimestamp(),
      'reviewedBy': uid,
    }, SetOptions(merge: true));
    await batch.commit();
  }

  static Future<void> rejectRequest(
    String id,
    Map<String, dynamic> request,
  ) async {
    if (!canManageRanch) throw StateError('Admin permission required');
    final memberUid = txt(request, 'uid');
    if (memberUid.isEmpty) return;
    final batch = db.batch();
    batch.set(requestRef(id, memberUid), {
      ...request,
      'status': 'rejected',
      'reviewedAt': FieldValue.serverTimestamp(),
      'reviewedBy': uid,
    }, SetOptions(merge: true));
    await batch.commit();
  }

  static Future<void> updateMemberRole(
    String id,
    String memberUid,
    String role,
  ) async {
    if (!canManageRanch) throw StateError('Admin permission required');
    if (memberUid == uid) {
      throw StateError('You cannot change your own admin role');
    }
    await memberRef(id, memberUid).update({
      'role': normalizeFamilyRole(role),
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': uid,
    });
  }

  static Future<void> removeMember(String id, String memberUid) async {
    if (!canManageRanch) throw StateError('Admin permission required');
    if (memberUid == uid) throw StateError('You cannot remove yourself');
    await memberRef(id, memberUid).delete();
  }
}

dynamic localCloudValue(dynamic value) {
  if (value is Timestamp) return value.toDate().toIso8601String();
  if (value is Map) {
    return {
      for (final e in value.entries) '${e.key}': localCloudValue(e.value),
    };
  }
  if (value is List) return value.map(localCloudValue).toList();
  return value;
}

Map<String, dynamic> localCloudData(Map<String, dynamic> value) =>
    Map<String, dynamic>.from(localCloudValue(value) as Map)
      ..remove('updatedAt')
      ..remove('settingKey');

/// A setting that belongs to one signed-in account on this phone: never
/// shared with the ranch, and separate when someone else signs in here.
String accountSetting(String name, [String? uid]) =>
    'acct_${uid ?? signedInUid}_$name';

class CloudSyncService {
  const CloudSyncService._();

  static const Set<String> localOnlySettings = {
    'appearance',
    'performanceMode',
    'lowEndDevice',
    'vimoLiveTicketBudget',
    'ranchId',
    'pendingRanchId',
    'firebaseUid',
    'currentUser',
    'currentRole',
    'deviceId',
    'pendingSync',
    'pendingSyncCount',
    'syncStatus',
    'lastSyncError',
    'lastSyncedAt',
    'lastAutoSyncReason',
    'pendingAnimalEntryUpdates',
    'languageMode',
    'marketPoint',
    'marketSeen',
    'marketHere',
    'locationOk',
    'liveSyncError',
    'purposeProfiles',
    'usernameProfiles',
    'pendingSettingKeys',
    'settingsQueueInitialized',
    'autoSyncEnabled',
    'socialDrafts',
    'followNotices',
    'workspaceSyncEnabled',
    'activeDeviceWorkspace',
    _voiceDraftKey,
    _voiceLocaleKey,
    _cloudLessonsKey,
  };

  static FirebaseFirestore get db => FirebaseFirestore.instance;

  static DocumentReference<Map<String, dynamic>> get ranch =>
      db.collection('ranches').doc(ranchId());

  static bool get ready =>
      firebaseReady &&
      FirebaseAuth.instance.currentUser != null &&
      ranchId().isNotEmpty;

  static bool isLocalSetting(String key) =>
      key.startsWith('acct_') ||
      key.startsWith('locationAsked_') ||
      key.startsWith('vendorRide_') ||
      key.startsWith('localImport_') ||
      localOnlySettings.contains(key);

  static bool get sharedDataEnabled =>
      settingValue('workspaceSyncEnabled', false) == true;
  static bool sharesBox(String name) =>
      sharedDataEnabled ||
      const {
        'family_users',
        'ranch_messages',
        'ranch_tasks',
        'notifications',
      }.contains(name);

  static const networkTimeout = Duration(seconds: 12);

  static bool mayUpload(String boxName, Map<String, dynamic> data) {
    if (data['localOnly'] == true) return false;
    if (boxName == 'settings' || boxName == 'family_users') {
      return canManageRanch;
    }
    if (const {
      'animals',
      'purchase_records',
      'death_records',
      'calving_records',
    }.contains(boxName)) {
      return canEditAnimals;
    }
    if (boxName == 'sale_records' && !canEditAnimals) {
      return canRecordEntries &&
          const {'Milk', 'Manure'}.contains(txt(data, 'type'));
    }
    if (boxName == 'ranch_messages' &&
        !canManageRanch &&
        txt(data, 'cloudId').isNotEmpty &&
        data['pendingUpload'] == true) {
      final creator = txt(data, 'createdByUid');
      final uid = firebaseReady
          ? FirebaseAuth.instance.currentUser?.uid ?? ''
          : '';
      if (creator.isNotEmpty && creator != uid) return false;
    }
    return canRecordEntries;
  }

  static Future<void> uploadAll() async {
    if (!ready) return;
    // Milk can reference a newly registered cow. Keep the attempts independent
    // so an unrelated animal or settings error still lets milk sync.
    await runSyncSteps({
      for (final name in [
        'animals',
        'milk_records',
        'food_records',
        'stock_records',
        'expense_records',
        'doctor_records',
        'sale_records',
        'purchase_records',
        'death_records',
        'calving_records',
        'family_users',
        'ranch_messages',
        'ranch_tasks',
        'notifications',
        'ranch_customers',
        'vendor_people',
        'vendor_entries',
        'shop_entries',
        'settings',
      ])
        name: () => uploadBox(name),
      if (canManageRanch && sharedDataEnabled)
        'ranch settings': () => ranch
            .set({
              'appName': appName(),
              'farmName': farmName(),
              'farmNameFold': farmName().toLowerCase(),
              'ownerName': ownerName(),
              'place': placeName(),
              'autoSyncEnabled': autoSyncEnabled(),
              'lastLocalSyncAttempt': DateTime.now().toIso8601String(),
              'updatedAt': FieldValue.serverTimestamp(),
              'updatedBy': currentUserName(),
            }, SetOptions(merge: true))
            .timeout(networkTimeout),
    });
  }

  static Future<void> uploadBox(String boxName) async {
    if (!ready || !Hive.isBoxOpen(boxName) || !sharesBox(boxName)) return;
    final box = Hive.box(boxName);
    final targetRanch = ranchId();
    final col = ranch.collection(boxName);
    if (boxName == 'settings') {
      if (!canManageRanch) return;
      final pending = asMap(settingValue('pendingSettingKeys', {}));
      await runSyncSteps({
        for (final entry in pending.entries)
          if (!isLocalSetting(entry.key))
            entry.key: () async {
              final value = box.get(entry.key);
              await col
                  .doc(entry.key)
                  .set({
                    'settingKey': entry.key,
                    'value': value,
                    'updatedBy': currentUserName(),
                    'updatedAtText': DateTime.now().toIso8601String(),
                  })
                  .timeout(networkTimeout);
              final current = asMap(settingValue('pendingSettingKeys', {}));
              if (current[entry.key] == entry.value &&
                  sameSyncValue(box.get(entry.key), value)) {
                current.remove(entry.key);
                await box.put('pendingSettingKeys', current);
              }
            },
      });
      return;
    }

    await runSyncSteps({
      for (final key in box.keys.toList())
        '${key.runtimeType}:$key': () async {
          if (!ready || ranchId() != targetRanch) return;
          final raw = box.get(key);
          if (raw is! Map) return;
          var local = Map<String, dynamic>.from(raw);
          if (!mayUpload(boxName, local)) return;
          // Acknowledged rows do not need to be rewritten by every device.
          // Legacy rows without an explicit acknowledgement still get retried.
          if (local['pendingUpload'] == false &&
              txt(local, 'cloudId').isNotEmpty) {
            return;
          }

          final docId = makeRecordId(boxName, '$key', local);
          final now = DateTime.now();
          local = {
            ...local,
            'cloudId': docId,
            'createdAt': txt(local, 'createdAt', now.toIso8601String()),
            'updatedAtMillis': toInt(local['updatedAtMillis']) > 0
                ? toInt(local['updatedAtMillis'])
                : now.millisecondsSinceEpoch,
            'updatedAtText': txt(local, 'updatedAtText', now.toIso8601String()),
            'pendingUpload': true,
          };
          // Persist the identity BEFORE a network call, including legacy rows.
          // Retries after an interrupted request must address the same document.
          await AutoSyncService.putRemote(box, key, local);
          final sent = Map<String, dynamic>.from(local)
            ..remove('key')
            ..remove('pendingUpload');
          sent['updatedBy'] = currentUserName();
          final serverStamped =
              boxName == 'vendor_entries' || boxName == 'shop_entries';
          if (serverStamped) sent.remove('serverCreatedAt');
          if (boxName == 'vendor_entries' &&
              txt(sent, 'createdByUid').isEmpty) {
            sent['createdByUid'] = FirebaseAuth.instance.currentUser!.uid;
          }
          if (boxName == 'sale_records' && isOwnUseMilk(sent)) {
            applyMilkSaleUsage(sent);
          }
          if (boxName == 'animals' && txt(sent, 'imageData').length > 700000) {
            final compressed = await compressAnimalPhotoDataUrl(
              txt(sent, 'imageData'),
            );
            if (compressed == null) {
              throw StateError('Photo could not be uploaded');
            }
            sent['imageData'] = compressed;
          }

          // Each record is an independent transaction: no multi-photo 10 MiB
          // batch failure, no batch-wide permission failure, no stale overwrite.
          final confirmed = await db.runTransaction<Map<String, dynamic>>(
            (transaction) async {
              final ref = col.doc(docId);
              final remoteSnap = await transaction.get(ref);
              final remote = remoteSnap.data();
              if (remote != null &&
                  toInt(remote['updatedAtMillis']) >=
                      toInt(sent['updatedAtMillis'])) {
                return localCloudData(remote)..['cloudId'] = docId;
              }
              transaction.set(ref, {
                ...sent,
                if (serverStamped && remote == null)
                  'serverCreatedAt': FieldValue.serverTimestamp(),
              }, SetOptions(merge: true));
              return sent;
            },
            timeout: networkTimeout,
            maxAttempts: 3,
          );
          if (ranchId() != targetRanch) return;
          await acknowledge(box, key, local, confirmed);
        },
    });
  }

  /// Called only after the server confirms the exact transaction. Preserve an
  /// edit made while the request was running, even with an identical timestamp.
  static Future<void> acknowledge(
    Box box,
    dynamic key,
    Map<String, dynamic> sent,
    Map<String, dynamic> confirmed,
  ) async {
    if (!sameSyncValue(box.get(key), sent)) return;
    await AutoSyncService.putRemote(box, key, {
      ...confirmed,
      'pendingUpload': false,
    });
  }

  static Future<void> downloadAll() async {
    if (!ready) return;
    await runSyncSteps({
      for (final name in backupBoxNames) name: () => downloadBox(name),
    });
    await normalizeFamilyUsers();
  }

  /// Keep device keys and unsent local edits. Server-only reads are essential:
  /// a cached Firestore write is not proof that another phone can see it.
  static Future<void> downloadBox(String boxName) async {
    if (!ready || !Hive.isBoxOpen(boxName)) return;
    final targetRanch = ranchId();
    final importKey = 'localImport_${_profileKey}_${targetRanch}_$boxName';
    if (!sharesBox(boxName) && settingValue(importKey, false) == true) return;
    final snap = await ranch
        .collection(boxName)
        .get(const GetOptions(source: Source.server))
        .timeout(networkTimeout);
    if (targetRanch != ranchId()) return;
    final box = Hive.box(boxName);
    if (boxName == 'settings') {
      for (final doc in snap.docs) {
        if (isLocalSetting(doc.id)) continue;
        final data = localCloudData(doc.data());
        if (asMap(settingValue('pendingSettingKeys', {})).containsKey(doc.id)) {
          continue;
        }
        if (data.containsKey('value')) {
          await AutoSyncService.putRemote(box, doc.id, data['value']);
        }
      }
      await Hive.box('settings').put(importKey, true);
      return;
    }
    final keyByCloudId = <String, dynamic>{
      for (final entry in box.toMap().entries)
        if (entry.value is Map && txt(asMap(entry.value), 'cloudId').isNotEmpty)
          txt(asMap(entry.value), 'cloudId'): entry.key,
    };
    for (final doc in snap.docs) {
      if (doc.metadata.hasPendingWrites) continue;
      final data = localCloudData(doc.data())
        ..['cloudId'] = doc.id
        ..['pendingUpload'] = false;
      final key = keyByCloudId[doc.id] ?? doc.id;
      final raw = box.get(key);
      if (raw is Map) {
        final localMillis = toInt(raw['updatedAtMillis']);
        final remoteMillis = toInt(data['updatedAtMillis']);
        final sameContent = sameSyncValue(
          syncBusinessFields(asMap(raw)),
          syncBusinessFields(data),
        );
        // Old clients sometimes marked a downloaded, unchanged row dirty.
        // Equality with a server-confirmed copy safely repairs that queue.
        if (!sameContent &&
            (localMillis > remoteMillis ||
                (raw['pendingUpload'] == true &&
                    localMillis == remoteMillis))) {
          continue;
        }
      }
      await AutoSyncService.putRemote(box, key, data);
    }
    await Hive.box('settings').put(importKey, true);
  }

  static Future<Map<String, int>> cloudCounts() async {
    final result = <String, int>{};
    if (!ready) return result;
    for (final boxName in backupBoxNames) {
      result[boxName] = (await ranch.collection(boxName).get()).size;
    }
    return result;
  }
}

/// Registers this signed-in phone with the ranch so server-side Firestore
/// notifications can be delivered through Firebase Cloud Messaging.
class PushNotificationService {
  const PushNotificationService._();

  static StreamSubscription<String>? _tokenRefresh;
  static String _registeredFor = '';

  static bool get _supportedNativePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> start() async {
    if (!_supportedNativePlatform || !CloudSyncService.ready) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final registrationKey = '${ranchId()}:${user.uid}:${deviceId()}';
    if (_registeredFor == registrationKey) return;

    try {
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied) return;
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );

      if (defaultTargetPlatform == TargetPlatform.iOS) {
        String? apnsToken;
        for (var attempt = 0; attempt < 10 && apnsToken == null; attempt++) {
          apnsToken = await messaging.getAPNSToken();
          if (apnsToken == null) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
          }
        }
        if (apnsToken == null) return;
      }

      final token = await messaging.getToken();
      if (token == null || token.isEmpty) return;
      await _saveToken(token);
      _registeredFor = registrationKey;

      await _tokenRefresh?.cancel();
      _tokenRefresh = messaging.onTokenRefresh.listen(
        (token) => _saveToken(token),
        onError: (_) {},
      );
    } catch (_) {
      // Notification setup must never prevent offline ranch work. It is retried
      // the next time the authenticated member shell is created.
    }
  }

  static Future<void> _saveToken(String token) async {
    if (!CloudSyncService.ready || token.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final tokenId = '${user.uid}_${cloudSafeId(deviceId())}';
    await CloudSyncService.ranch.collection('push_tokens').doc(tokenId).set({
      'uid': user.uid,
      'userName': currentUserName(),
      'token': token,
      'platform': defaultTargetPlatform.name,
      'deviceId': deviceId(),
      'active': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }
}

/// Zero-cost browser notification fallback. Firestore remains connected while
/// the web app or installed PWA is open (including a background tab), so new
/// ranch notifications can be surfaced without a paid server function.
class BrowserNotificationService {
  const BrowserNotificationService._();

  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _updates;
  static String _activeRanch = '';
  static bool _primed = false;

  static Future<void> start() async {
    if (!kIsWeb || !CloudSyncService.ready) return;
    final id = ranchId();
    if (_activeRanch == id && _updates != null) return;
    await stop();
    _activeRanch = id;
    _primed = false;
    _updates = CloudSyncService.ranch
        .collection('notifications')
        .snapshots()
        .listen((snapshot) {
          if (!_primed) {
            _primed = true;
            return;
          }

          for (final change in snapshot.docChanges) {
            if (change.type != DocumentChangeType.added) continue;
            final notification = change.doc.data();
            if (notification == null) continue;
            final target = txt(notification, 'targetUser').toLowerCase();
            final me = currentUserName().toLowerCase();
            final senderUid = txt(notification, 'createdByUid');
            final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
            if ((target.isNotEmpty && target != me) ||
                (senderUid.isNotEmpty && senderUid == myUid) ||
                (target.isEmpty &&
                    txt(notification, 'addedBy').toLowerCase() == me)) {
              continue;
            }
            final title = notificationText(notification, 'title');
            final message = notificationText(notification, 'message');
            _browserRuntime.showNotification(
              title: title.isEmpty ? 'VIMO' : title,
              body: message.isEmpty
                  ? bi('Open VIMO to view the update', 'VIMO-வில் பார்க்கவும்')
                  : message,
              tag: change.doc.id,
            );
            rootMessengerKey.currentState
              ?..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  backgroundColor: Ink.tint,
                  content: Row(
                    children: [
                      const Icon(CupertinoIcons.bell_fill, color: Colors.white),
                      const SizedBox(width: Space.s12),
                      Expanded(
                        child: AppText(
                          '$title\n$message',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
          }
          unawaited(CloudSyncService.downloadBox('notifications'));
        }, onError: (_) {});
  }

  static Future<void> stop() async {
    await _updates?.cancel();
    _updates = null;
    _activeRanch = '';
    _primed = false;
  }
}

/// Saves the small set of animal health fields that a Data Entry member is
/// allowed to record. The direct merge keeps pregnancy and milking state in
/// sync without granting that role permission to edit the full animal profile.
Future<void> updateAnimalEntryFields(
  dynamic animalKey,
  Map<String, dynamic> updates,
) async {
  final box = Hive.box('animals');
  final raw = box.get(animalKey);
  if (raw == null) throw StateError('Animal not found');
  final data = asMap(raw)..addAll(updates);
  final now = DateTime.now();
  data['updatedAtMillis'] = now.millisecondsSinceEpoch;
  data['updatedAtText'] = now.toIso8601String();
  data['updatedBy'] = currentUserName();
  AutoSyncService.beginRemoteWrite();
  try {
    await AutoSyncService.putRemote(box, animalKey, data);
  } finally {
    AutoSyncService.endRemoteWrite();
  }

  final documentId = makeRecordId('animals', '$animalKey', data);
  final payload = <String, dynamic>{
    ...updates,
    'cloudId': documentId,
    'deviceKey': '$animalKey',
    'updatedAtMillis': data['updatedAtMillis'],
    'updatedAtText': data['updatedAtText'],
    'updatedBy': data['updatedBy'],
  };

  final settings = Hive.box('settings');
  final pending = Map<String, dynamic>.from(
    asMap(settings.get('pendingAnimalEntryUpdates') ?? <String, dynamic>{}),
  );
  pending[documentId] = {
    ...asMap(pending[documentId] ?? <String, dynamic>{}),
    ...payload,
  };
  await settings.put('pendingAnimalEntryUpdates', pending);
  AutoSyncService.markDirty(reason: 'animal health entry', quiet: true);

  if (!CloudSyncService.ready || !isOnlineNow()) return;
  try {
    await flushPendingAnimalEntryUpdates();
  } catch (_) {
    AutoSyncService.scheduleSync(reason: 'retry animal health entry');
  }
}

/// Retries the restricted animal updates independently from full animal sync.
/// This keeps a Data Entry member's pregnancy and milking changes safe while
/// offline, without granting permission to edit names or other profile fields.
Future<void> flushPendingAnimalEntryUpdates() async {
  if (!CloudSyncService.ready || !Hive.isBoxOpen('settings')) return;
  final settings = Hive.box('settings');
  final targetRanch = ranchId();
  final pending = asMap(
    settings.get('pendingAnimalEntryUpdates') ?? <String, dynamic>{},
  );
  await runSyncSteps({
    for (final entry in pending.entries)
      entry.key: () async {
        if (targetRanch != ranchId()) return;
        final payload = asMap(entry.value);
        final ref = CloudSyncService.ranch.collection('animals').doc(entry.key);
        final confirmed = await CloudSyncService.db
            .runTransaction<Map<String, dynamic>>(
              (transaction) async {
                final snapshot = await transaction.get(ref);
                final remote = snapshot.data();
                if (remote == null) {
                  throw StateError(
                    'The animal must be synced by an admin first',
                  );
                }
                if (toInt(remote['updatedAtMillis']) >
                    toInt(payload['updatedAtMillis'])) {
                  return localCloudData(remote);
                }
                transaction.update(ref, payload);
                return localCloudData({...remote, ...payload});
              },
              timeout: CloudSyncService.networkTimeout,
              maxAttempts: 3,
            );
        if (targetRanch != ranchId()) return;
        final latest = asMap(
          settings.get('pendingAnimalEntryUpdates') ?? <String, dynamic>{},
        );
        if (sameSyncValue(latest[entry.key], payload)) {
          latest.remove(entry.key);
          await settings.put('pendingAnimalEntryUpdates', latest);
        }
        final box = Hive.box('animals');
        for (final animal in box.toMap().entries) {
          if (animal.value is! Map) continue;
          final local = asMap(animal.value);
          if (makeRecordId('animals', '${animal.key}', local) != entry.key) {
            continue;
          }
          if (toInt(local['updatedAtMillis']) >
              toInt(confirmed['updatedAtMillis'])) {
            break;
          }
          // Clear legacy health-only pending flags only when every business
          // field is confirmed. Unrelated unsent profile edits stay on device.
          final comparableLocal = syncBusinessFields(local);
          final comparableRemote = syncBusinessFields(confirmed);
          if (sameSyncValue(comparableLocal, comparableRemote)) {
            await CloudSyncService.acknowledge(box, animal.key, local, {
              ...confirmed,
              'cloudId': entry.key,
            });
          }
          break;
        }
      },
  });
}

Map<String, dynamic> syncBusinessFields(Map<String, dynamic> data) => {
  for (final entry in data.entries)
    if (!const {
      'key',
      'cloudId',
      'deviceKey',
      'pendingUpload',
      'updatedBy',
      'updatedAt',
      'updatedAtMillis',
      'updatedAtText',
      'entryDeviceId',
      'createdByUid',
    }.contains(entry.key))
      entry.key: entry.value,
};

String syncFailureHint(String error) {
  if (AutoSyncService.countPending() == 0) {
    return bi(
      'No local records are waiting. The cloud connection or access check needs attention.',
      'அனுப்பப்படாத உள்ளூர் பதிவுகள் இல்லை. கிளவுட் இணைப்பு அல்லது அனுமதிச் சரிபார்ப்பில் பிரச்சினை உள்ளது.',
    );
  }
  if (error.contains('permission') ||
      error.contains('approval') ||
      error.contains('PERMISSION_DENIED')) {
    return tamilUi
        ? 'சில பதிவுகளுக்கு நிர்வாகியின் அனுமதி தேவை. பதிவுகள் இந்தக் கருவியில் பாதுகாப்பாக உள்ளன.'
        : 'The cloud rejected access to some entries. Check ranch membership and the deployed cloud rules. Local entries are kept.';
  }
  if (error.contains('Photo')) {
    return tamilUi
        ? 'ஒரு புகைப்படத்தை அனுப்ப முடியவில்லை. மற்ற பதிவுகள் தொடர்ந்து ஒத்திசையும்.'
        : 'One photo could not upload. Other entries can still sync.';
  }
  return tamilUi
      ? 'சில பதிவுகள் இன்னும் அனுப்பப்படவில்லை. இணையம் கிடைத்ததும் மீண்டும் முயற்சிக்கப்படும்.'
      : 'Some entries have not reached the cloud. They will retry when connected.';
}

/// Keeps collaboration data live across every signed-in ranch device.
///
/// The general backup sync remains intentionally conservative, but chat and
/// tasks need Firestore snapshot listeners so a message, task state change, or
/// admin deletion appears without waiting for a manual refresh/app focus.
class CollaborationRealtimeSyncService {
  const CollaborationRealtimeSyncService._();

  static String _listeningRanch = '';
  static String _listeningUid = '';
  static Future<void>? _starting;
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _messageSubscription;
  static StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _taskSubscription;
  static Future<void> _applyQueue = Future<void>.value();
  static final List<StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
  _vendorSubscriptions = [];

  static Future<void> ensureStarted() =>
      _starting ??= _ensureStarted().whenComplete(() => _starting = null);
  static Future<void> _ensureStarted() async {
    if (!CloudSyncService.ready) {
      await stop();
      return;
    }
    final desiredRanch = ranchId();
    if (_listeningRanch == desiredRanch &&
        _listeningUid == RanchAccessService.uid &&
        _messageSubscription != null &&
        _taskSubscription != null) {
      return;
    }

    await stop();
    if (!CloudSyncService.ready || desiredRanch.isEmpty) return;
    _listeningRanch = desiredRanch;
    _listeningUid = RanchAccessService.uid;
    final desiredUid = _listeningUid;
    for (final box in backupBoxNames.where(
      (name) =>
          name != 'ranch_messages' &&
          name != 'ranch_tasks' &&
          CloudSyncService.sharesBox(name),
    )) {
      _vendorSubscriptions.add(
        CloudSyncService.ranch
            .collection(box)
            .snapshots(includeMetadataChanges: true)
            .listen(
              (snapshot) => _enqueue(box, snapshot, desiredRanch, desiredUid),
              onError: _handleError,
            ),
      );
    }

    _messageSubscription = CloudSyncService.ranch
        .collection('ranch_messages')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) =>
              _enqueue('ranch_messages', snapshot, desiredRanch, desiredUid),
          onError: _handleError,
        );
    _taskSubscription = CloudSyncService.ranch
        .collection('ranch_tasks')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) =>
              _enqueue('ranch_tasks', snapshot, desiredRanch, desiredUid),
          onError: _handleError,
        );
  }

  static void _enqueue(
    String boxName,
    QuerySnapshot<Map<String, dynamic>> snapshot,
    String sourceRanch,
    String sourceUid,
  ) {
    _applyQueue = _applyQueue
        .then<void>((_) async {
          if (sourceRanch != ranchId() || sourceUid != RanchAccessService.uid) {
            return;
          }
          await _applySnapshot(boxName, snapshot);
        })
        .catchError(_handleError);
  }

  static void _handleError(Object error, [StackTrace? _]) {
    if (!Hive.isBoxOpen('settings')) return;
    Hive.box('settings').put('liveSyncError', '$error');
  }

  static Future<void> _applySnapshot(
    String boxName,
    QuerySnapshot<Map<String, dynamic>> snapshot,
  ) async {
    if (!Hive.isBoxOpen(boxName) ||
        _listeningRanch != ranchId() ||
        snapshot.metadata.isFromCache ||
        snapshot.metadata.hasPendingWrites) {
      return;
    }
    final box = Hive.box(boxName);
    final localKeyByCloudId = <String, dynamic>{};
    for (final entry in box.toMap().entries) {
      if (entry.value is! Map) continue;
      final cloudId = txt(asMap(entry.value), 'cloudId');
      if (cloudId.isNotEmpty) localKeyByCloudId[cloudId] = entry.key;
    }

    AutoSyncService.beginRemoteWrite();
    try {
      for (final change in snapshot.docChanges) {
        final cloudId = change.doc.id;
        if (boxName == 'settings') {
          if (CloudSyncService.isLocalSetting(cloudId) ||
              asMap(
                settingValue('pendingSettingKeys', {}),
              ).containsKey(cloudId)) {
            continue;
          }
          if (change.type != DocumentChangeType.removed &&
              change.doc.data()?.containsKey('value') == true) {
            await AutoSyncService.putRemote(
              box,
              cloudId,
              localCloudData(change.doc.data()!)['value'],
            );
          }
          continue;
        }
        final localKey = localKeyByCloudId[cloudId];
        if (change.type == DocumentChangeType.removed) {
          if (localKey != null &&
              asMap(box.get(localKey))['pendingUpload'] != true) {
            await box.delete(localKey);
          }
          continue;
        }

        final remote = localCloudData(change.doc.data() ?? {});
        remote['cloudId'] = cloudId;
        remote['pendingUpload'] = false;
        if (localKey == null) {
          await AutoSyncService.putRemote(box, cloudId, remote);
          localKeyByCloudId[cloudId] = cloudId;
          continue;
        }

        final local = asMap(box.get(localKey));
        if (!sameSyncValue(
              syncBusinessFields(local),
              syncBusinessFields(remote),
            ) &&
            (toInt(local['updatedAtMillis']) >
                    toInt(remote['updatedAtMillis']) ||
                (local['pendingUpload'] == true &&
                    toInt(local['updatedAtMillis']) ==
                        toInt(remote['updatedAtMillis'])))) {
          continue;
        }
        await AutoSyncService.putRemote(box, localKey, remote);
      }
      if (Hive.isBoxOpen('settings')) {
        await AutoSyncService.refreshPendingCount();
      }
    } finally {
      AutoSyncService.endRemoteWrite();
    }
  }

  static Future<void> stop() async {
    final messages = _messageSubscription;
    final tasks = _taskSubscription;
    _messageSubscription = null;
    _taskSubscription = null;
    _listeningRanch = '';
    _listeningUid = '';
    for (final subscription in _vendorSubscriptions) {
      await subscription.cancel();
    }
    _vendorSubscriptions.clear();
    if (messages != null) await messages.cancel();
    if (tasks != null) await tasks.cancel();
  }
}

class AutoSyncService {
  const AutoSyncService._();

  static Timer? _periodic;
  static Timer? _debounce;
  static bool _started = false;
  static final _coordinator = SyncCoordinator();
  static int _changes = 0;
  static int _retryAttempts = 0;
  static final Map<(String, dynamic), List<dynamic>> _remoteEchoes = {};

  static Future<void> putRemote(Box box, dynamic key, dynamic value) async {
    final identity = (box.name, key);
    final echoes = _remoteEchoes.putIfAbsent(identity, () => []);
    echoes.add(value);
    try {
      await box.put(key, value);
    } finally {
      echoes.remove(value);
      if (echoes.isEmpty) _remoteEchoes.remove(identity);
    }
  }

  static bool _consumeRemoteEcho(String boxName, dynamic key, dynamic value) {
    final identity = (boxName, key);
    final echoes = _remoteEchoes[identity];
    if (echoes == null) return false;
    final index = echoes.indexWhere((entry) => sameSyncValue(entry, value));
    if (index < 0) return false;
    echoes.removeAt(index);
    if (echoes.isEmpty) _remoteEchoes.remove(identity);
    return true;
  }

  static int countPending() {
    var total = Hive.isBoxOpen('community_outbox')
        ? Hive.box('community_outbox').values
              .whereType<Map>()
              .where((m) => m['senderUid'] == signedInUid)
              .length
        : 0;
    final pendingAnimals = <String>{};
    for (final name in backupBoxNames) {
      if (name == 'settings' ||
          !Hive.isBoxOpen(name) ||
          !CloudSyncService.sharesBox(name)) {
        continue;
      }
      for (final value in Hive.box(name).values) {
        if (value is! Map || value['pendingUpload'] != true) continue;
        total++;
        if (name == 'animals') pendingAnimals.add(txt(asMap(value), 'cloudId'));
      }
    }
    final health = asMap(
      settingValue('pendingAnimalEntryUpdates', <String, dynamic>{}),
    );
    return total +
        (CloudSyncService.sharedDataEnabled
            ? asMap(settingValue('pendingSettingKeys', {})).length
            : 0) +
        (CloudSyncService.sharedDataEnabled
            ? health.keys.where((id) => !pendingAnimals.contains(id)).length
            : 0);
  }

  static Future<void> refreshPendingCount() async {
    if (!Hive.isBoxOpen('settings')) return;
    final total = countPending();
    await Hive.box(
      'settings',
    ).putAll({'pendingSync': total > 0, 'pendingSyncCount': total});
  }

  /// Suppress explicit remote deletions and local ranch resets. Record writes
  /// use per-key echoes so they cannot hide unrelated local edits.
  static int _remoteDepth = 0;

  static final List<StreamSubscription<dynamic>> _subscriptions = [];

  static void beginRemoteWrite() => _remoteDepth++;
  static void endRemoteWrite() {
    if (_remoteDepth > 0) _remoteDepth--;
  }

  static bool get _applyingRemote => _remoteDepth > 0;

  static void start() {
    if (_started) return;
    _started = true;

    for (final boxName in backupBoxNames) {
      if (!Hive.isBoxOpen(boxName)) continue;
      _subscriptions.add(
        Hive.box(boxName).watch().listen((event) {
          if (boxName == 'settings') {
            if (_consumeRemoteEcho(boxName, event.key, event.value)) return;
            if (!canManageRanch) return;
            if (CloudSyncService.isLocalSetting('${event.key}')) {
              return;
            }
            final keys = asMap(settingValue('pendingSettingKeys', {}));
            keys['${event.key}'] = DateTime.now().microsecondsSinceEpoch;
            unawaited(Hive.box('settings').put('pendingSettingKeys', keys));
            markDirty(reason: 'settings change', quiet: true);
            return;
          }
          // Only writes we are ourselves making from the cloud are ignored.
          // Edits made at any other moment, including while an upload is in
          // flight, still mark the store dirty so they cannot be lost.
          if (_consumeRemoteEcho(boxName, event.key, event.value)) return;
          if (event.deleted && _applyingRemote) return;

          if (event.value is Map) {
            final data = Map<String, dynamic>.from(event.value as Map);
            final now = DateTime.now();
            if (txt(data, 'cloudId').isEmpty) {
              data['cloudId'] = makeRecordId(boxName, '${event.key}', data);
              data['createdAt'] = txt(data, 'createdAt', now.toIso8601String());
              data['entryDeviceId'] = settingText('deviceId', '');
              data['createdByUid'] = firebaseReady
                  ? FirebaseAuth.instance.currentUser?.uid ?? ''
                  : '';
            }
            data['updatedAtMillis'] = math.max(
              now.millisecondsSinceEpoch,
              toInt(data['updatedAtMillis']) + 1,
            );
            data['updatedAtText'] = now.toIso8601String();
            data['pendingUpload'] = true;
            unawaited(putRemote(Hive.box(boxName), event.key, data));
          }

          markDirty(reason: 'local change', quiet: true);
        }),
      );
    }

    if (firebaseReady) {
      _subscriptions.add(
        FirebaseAuth.instance.authStateChanges().listen((user) {
          if (user != null) {
            unawaited(CollaborationRealtimeSyncService.ensureStarted());
            scheduleSync(reason: 'login');
          } else {
            unawaited(CollaborationRealtimeSyncService.stop());
          }
        }),
      );
    }

    _browserRuntime.start(
      onOnline: () {
        scheduleSync(reason: 'network back');
        _queueDriveSync();
      },
      onFocus: () => scheduleSync(reason: 'app focus'),
    );

    _periodic = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(CollaborationRealtimeSyncService.ensureStarted());
      if (countPending() > 0 || settingText('lastSyncError', '').isNotEmpty) {
        scheduleSync(reason: 'retry pending changes');
      }
    });
    unawaited(refreshPendingCount());
    _debounce = Timer(
      const Duration(seconds: 4),
      () => scheduleSync(reason: 'app open'),
    );
  }

  static void stop() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _periodic?.cancel();
    _debounce?.cancel();
    _browserRuntime.stop();
    unawaited(CollaborationRealtimeSyncService.stop());
    _started = false;
  }

  static void markDirty({String reason = 'local change', bool quiet = false}) {
    if (!Hive.isBoxOpen('settings')) return;
    final box = Hive.box('settings');
    box.put('pendingSync', true);
    _changes++;
    box.put('pendingSyncCount', countPending());
    box.put('syncStatus', 'Waiting to sync');
    box.put('lastAutoSyncReason', reason);

    if (!quiet) {
      scheduleSync(reason: reason);
    } else if (isOnlineNow()) {
      // A continuous stream of inputs must not postpone the first upload.
      if (_debounce?.isActive != true) {
        _debounce = Timer(
          const Duration(milliseconds: 600),
          () => run(reason: reason),
        );
      }
    }
  }

  static void scheduleSync({String reason = 'auto'}) {
    unawaited(CollaborationRealtimeSyncService.ensureStarted());
    if (_debounce?.isActive != true) {
      _debounce = Timer(
        const Duration(milliseconds: 600),
        () => run(reason: reason),
      );
    }
  }

  static Future<void> run({String reason = 'auto'}) async {
    const collaborationReasons = {
      'chat message',
      'voice message',
      'new task',
      'task status',
    };
    if (!autoSyncEnabled() &&
        reason != 'manual' &&
        !collaborationReasons.contains(reason)) {
      return;
    }
    if (!Hive.isBoxOpen('settings')) return;
    final settings = Hive.box('settings');
    if (!isOnlineNow()) {
      await settings.put('syncStatus', 'Offline - waiting for network');
      if (reason == 'manual') {
        throw StateError(
          bi(
            'Entries will sync when connected',
            'இணையம் வந்ததும் பதிவுகள் அனுப்பப்படும்',
          ),
        );
      }
      return;
    }
    if (signedInUid.isNotEmpty && !CloudSyncService.ready) {
      try {
        await DirectChatService.flush();
      } catch (error) {
        await settings.put('lastSyncError', 'Messages: $error');
        await refreshPendingCount();
      }
    }
    if (!CloudSyncService.ready) {
      if (reason == 'manual') {
        throw StateError('Sign in and open your ranch to sync');
      }
      return;
    }
    await settings.put('lastAutoSyncReason', reason);
    try {
      await _coordinator.run(
        _performSync,
        rerun: reason == 'manual' || countPending() > 0,
      );
    } catch (_) {
      if (reason == 'manual') rethrow;
    }
  }

  static Future<void> _performSync() async {
    final settings = Hive.box('settings');
    final startedAtRevision = _changes;
    final sessionUid = RanchAccessService.uid;
    final sessionRanch = ranchId();
    Object? failure;
    try {
      await settings.put('syncStatus', 'Syncing...');
      // Firestore reconnects automatically. Do not reset its network/backoff
      // state on every save while listeners and transient reads are active.
      final member =
          await RanchAccessService.memberRef(ranchId(), RanchAccessService.uid)
              .get(const GetOptions(source: Source.server))
              .timeout(CloudSyncService.networkTimeout);
      final access = member.data();
      if (sessionUid != RanchAccessService.uid || sessionRanch != ranchId()) {
        return;
      }
      if (access == null ||
          access['active'] == false ||
          txt(access, 'status', 'active') != 'active') {
        throw StateError(
          'Ranch access needs admin approval. Local entries are still saved.',
        );
      }
      await settings.put(
        'currentRole',
        normalizeFamilyRole(txt(access, 'role')),
      );
      if (canManageRanch &&
          settingValue('settingsQueueInitialized', false) != true) {
        final pending = asMap(settingValue('pendingSettingKeys', {}));
        for (final key in settings.keys) {
          if (!CloudSyncService.isLocalSetting('$key')) {
            pending.putIfAbsent(
              '$key',
              () => DateTime.now().microsecondsSinceEpoch,
            );
          }
        }
        await settings.put('pendingSettingKeys', pending);
        await settings.put('settingsQueueInitialized', true);
      }
      await runSyncSteps({
        'private messages': DirectChatService.flush,
        'records': CloudSyncService.uploadAll,
        if (CloudSyncService.sharedDataEnabled)
          'animal health': flushPendingAnimalEntryUpdates,
        'download': CloudSyncService.downloadAll,
        'public ranch': PublicRanchService.refresh,
      });
      final blocked = <String>{};
      for (final name in backupBoxNames) {
        if (name == 'settings' ||
            !Hive.isBoxOpen(name) ||
            !CloudSyncService.sharesBox(name)) {
          continue;
        }
        for (final raw in Hive.box(name).values.whereType<Map>()) {
          if (raw['pendingUpload'] == true &&
              !CloudSyncService.mayUpload(name, asMap(raw))) {
            blocked.add(name.replaceAll('_', ' '));
          }
        }
      }
      if (blocked.isNotEmpty) {
        throw StateError(
          'Admin permission needed for ${blocked.join(', ')}. Local entries are still saved.',
        );
      }
      await settings.put('lastSyncedAt', DateTime.now().toIso8601String());
      await settings.put('lastSyncError', '');
      _retryAttempts = 0;
    } catch (error) {
      failure = error;
      await settings.put('lastSyncError', '$error');
    } finally {
      // Recount even after a partial failure: successfully delivered entries
      // must not remain in the phone's pending badge.
      await refreshPendingCount();
      final remaining = countPending();
      await settings.put(
        'syncStatus',
        failure != null
            ? 'Sync needs attention'
            : (remaining > 0 ? 'Waiting to sync' : 'Synced'),
      );
      if ((failure != null || remaining > 0 || _changes != startedAtRevision) &&
          autoSyncEnabled()) {
        _retryAttempts = math.min(_retryAttempts + 1, 5);
        _debounce?.cancel();
        _debounce = Timer(
          Duration(seconds: failure == null ? 1 : 5 * (1 << _retryAttempts)),
          () => run(reason: 'retry pending entries'),
        );
      }
    }
    if (failure != null) throw failure;
  }
}

// =============================================================================
//  PART 6 — SHARED COMPONENTS
// =============================================================================

/// The ranch scene, artwork only. Carries no lettering, so any wording placed
/// over it is drawn as real text and stays sharp at every size.
const AssetImage heroArtImage = AssetImage(
  'assets/images/vimo_hero_perfect.jpg',
);

/// The VIMO app mark.
const AssetImage vimoIconImage = AssetImage('assets/images/vimo_logo_v4.png');

/// The house cow mark, used wherever a cow or calf needs representing.
class CowMark extends StatelessWidget {
  final double size;
  final Color? _color;
  Color get color => _color ?? Ink.violetDeep;
  const CowMark({super.key, this.size = Space.s20, this._color});

  @override
  Widget build(BuildContext context) {
    final art = Image.asset(
      'assets/images/cow_mark.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      color: color,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
    );
    // Small marks (tabs, list rows, labels) draw the artwork once so the fine
    // calf lines stay crisp. Only large artwork gets the thicker stroke made
    // from slightly offset copies.
    if (size < 48) return SizedBox.square(dimension: size, child: art);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          for (final offset in const [
            Offset(-.55, 0),
            Offset(.55, 0),
            Offset(0, -.55),
            Offset(0, .55),
            Offset.zero,
          ])
            Transform.translate(offset: offset, child: art),
        ],
      ),
    );
  }
}

/// Reusable cloven cow-hoof mark without its own background. The surrounding
/// control already provides the Liquid Glass surface.
class CowHoofIcon extends StatelessWidget {
  final double size;
  final Color? _color;
  Color get color => _color ?? Ink.violetDeep;

  const CowHoofIcon({super.key, this.size = Space.s32, this._color});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Center(
      child: RanchIcon(type: 'hoof', color: color, size: size * 0.74),
    ),
  );
}

// -----------------------------------------------------------------------------
//  Rosette
// -----------------------------------------------------------------------------

/// The place medal on a ranking card: a ribboned disc carrying the rank number.
class Rosette extends StatelessWidget {
  final int rank;
  final double size;

  const Rosette({super.key, required this.rank, this.size = Space.s32});

  @override
  Widget build(BuildContext context) {
    final palette = rankPalette(rank);
    return SizedBox(
      width: size,
      height: size * Gold.sqrtPhi,
      child: CustomPaint(
        painter: _RosettePainter(palette: palette),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            height: size,
            child: Center(
              child: AppText(
                '$rank',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: size * 0.46,
                  height: 1,
                  shadows: [
                    Shadow(
                      color: palette[2].withValues(alpha: 0.62),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RosettePainter extends CustomPainter {
  final List<Color> palette;
  const _RosettePainter({required this.palette});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final d = size.width;
    final r = d / 2;
    final center = Offset(r, r);

    // Ribbon tails first, so the disc overlaps them.
    final ribbon = Paint()..color = const Color(0xFFE8743C);
    final ribbonDark = Paint()..color = const Color(0xFFC85A28);

    canvas.drawPath(
      Path()
        ..moveTo(r * 0.55, d * 0.72)
        ..lineTo(r * 0.20, size.height)
        ..lineTo(r * 0.86, size.height * 0.90)
        ..close(),
      ribbonDark,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r * 1.45, d * 0.72)
        ..lineTo(r * 1.80, size.height)
        ..lineTo(r * 1.14, size.height * 0.90)
        ..close(),
      ribbon,
    );

    // Scalloped outer edge — twelve lobes, the classic award silhouette.
    final scallop = Paint()..color = palette[0];
    const lobes = 12;
    for (int i = 0; i < lobes; i++) {
      final a = (i / lobes) * math.pi * 2;
      canvas.drawCircle(
        Offset(
          center.dx + math.cos(a) * r * 0.80,
          center.dy + math.sin(a) * r * 0.80,
        ),
        r * 0.26,
        scallop,
      );
    }

    // Disc.
    canvas.drawCircle(
      center,
      r * 0.84,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[0], palette[1], palette[2]],
          stops: const [0.0, Gold.invPhi, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: r * 0.84)),
    );

    // Inner bevel ring.
    canvas.drawCircle(
      center,
      r * 0.64,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.09
        ..color = Colors.white.withValues(alpha: 0.42),
    );

    // Specular pip at the light-facing shoulder.
    canvas.drawCircle(
      Offset(center.dx - r * 0.30, center.dy - r * 0.34),
      r * 0.16,
      Paint()..color = Colors.white.withValues(alpha: 0.55),
    );
  }

  @override
  bool shouldRepaint(covariant _RosettePainter old) => old.palette != palette;
}

// -----------------------------------------------------------------------------
//  Rank texture
// -----------------------------------------------------------------------------

/// Fully code-painted premium rank surface. Gold has a cinematic particle field;
/// purple and green use layered liquid waves. No bitmap is used by these cards.
class RankTexturePainter extends CustomPainter {
  final int rank;
  final Animation<double> animation;

  RankTexturePainter({required this.rank, required this.animation})
    : super(repaint: animation);

  double get progress => animation.value;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final palette = rankPalette(rank);

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[0], palette[1], palette[2]],
          stops: const [0, Gold.invPhi, 1],
        ).createShader(rect),
    );

    if (rankUsesParticles(rank)) {
      _paintGoldParticles(canvas, size, palette);
    } else {
      _paintLiquid(canvas, size, palette);
    }

    // One light sweep in the first 40% of the loop, then a calm pause. The
    // sweep starts and ends fully outside the card, so the loop has no seam.
    final sweep = Curves.easeInOutCubic.transform(
      (progress / .4).clamp(0.0, 1.0),
    );
    if (sweep > 0 && sweep < 1) {
      final sheenX = -size.width * .6 + sweep * size.width * 1.7;
      final sheen = Rect.fromLTWH(sheenX, 0, size.width * .5, size.height);
      canvas.save();
      canvas.translate(sheen.center.dx, sheen.center.dy);
      canvas.skew(-.35, 0);
      canvas.translate(-sheen.center.dx, -sheen.center.dy);
      canvas.drawRect(
        sheen.inflate(size.height * .2),
        Paint()
          ..shader = const LinearGradient(
            colors: [Colors.transparent, Color(0x4DFFFFFF), Colors.transparent],
          ).createShader(sheen),
      );
      canvas.restore();
    }

    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.72, -.82),
          radius: 1.25,
          colors: [
            Colors.white.withValues(alpha: .34),
            Colors.transparent,
            Colors.black.withValues(alpha: .16),
          ],
          stops: const [0, .52, 1],
        ).createShader(rect),
    );
  }

  void _paintGoldParticles(Canvas canvas, Size size, List<Color> palette) {
    final bloom = Paint()
      ..shader =
          RadialGradient(
            colors: [Colors.white.withValues(alpha: .42), Colors.transparent],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * .72, size.height * .28),
              radius: size.width * .46,
            ),
          );
    canvas.drawRect(Offset.zero & size, bloom);

    // Sparks rise slowly and fade in and out at the edges, so wrapping from
    // top back to bottom is invisible. Every term is periodic in [progress].
    final glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    final dot = Paint();
    for (int i = 0; i < 30; i++) {
      final seed = i * Gold.goldenAngle;
      final rise = (progress * (1 + i % 2) + ((i * 19) % 31) / 31) % 1;
      final fade = math.sin(rise * math.pi);
      final x =
          (math.cos(seed) + 1) * .5 * size.width +
          math.sin(rise * math.pi * 2 + seed) * 6;
      final y = size.height * (1.04 - rise * 1.08);
      final radius = i % 7 == 0 ? 2.4 : (i % 3 == 0 ? 1.5 : .9);
      final alpha =
          fade *
          (.35 + .5 * ((math.sin(seed + progress * math.pi * 4) + 1) / 2));
      final at = Offset(x, y);
      if (radius > 1.4) {
        canvas.drawCircle(
          at,
          radius * 2.2,
          glow..color = palette[0].withValues(alpha: alpha * .4),
        );
      }
      canvas.drawCircle(
        at,
        radius,
        dot..color = Colors.white.withValues(alpha: alpha),
      );
    }
  }

  void _paintLiquid(Canvas canvas, Size size, List<Color> palette) {
    for (int layer = 0; layer < 3; layer++) {
      final phase = progress * math.pi * 2 * (layer.isEven ? 1 : -1) + layer;
      final baseY = size.height * (.42 + layer * .16);
      final amplitude = size.height * (.07 + layer * .018);
      final path = Path()..moveTo(0, size.height);
      path.lineTo(0, baseY);
      const segments = 36;
      for (int i = 0; i <= segments; i++) {
        final x = size.width * i / segments;
        final y =
            baseY +
            math.sin(i / segments * math.pi * 3 + phase) * amplitude +
            math.sin(i / segments * math.pi * 5 - phase) * amplitude * .35;
        path.lineTo(x, y);
      }
      path
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color =
              (layer == 0
                      ? palette[0]
                      : layer == 1
                      ? palette[1]
                      : palette[2])
                  .withValues(alpha: .28 + layer * .13),
      );
    }

    for (int i = 0; i < 9; i++) {
      final phase = progress * math.pi * 2 + i * Gold.goldenAngle;
      final center = Offset(
        size.width * (.08 + ((i * 17) % 83) / 100),
        size.height * (.18 + math.sin(phase) * .08 + (i % 3) * .17),
      );
      canvas.drawCircle(
        center,
        12 + (i % 4) * 7,
        Paint()
          ..color = Colors.white.withValues(alpha: .055)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant RankTexturePainter old) =>
      old.animation != animation || old.rank != rank;
}

/// A rotating aura for a ranked avatar.
class RankAuraPainter extends CustomPainter {
  final int rank;
  final Animation<double> animation;

  RankAuraPainter({required this.rank, required this.animation})
    : super(repaint: animation);

  double get progress => animation.value;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 3;
    if (radius <= 0) return;
    final palette = rankPalette(rank);
    final pulse = 0.62 + math.sin(progress * math.pi * 2) * 0.18;

    // Soft atmospheric bloom, inspired by the user's circular aura reference.
    canvas.drawCircle(
      center,
      radius - 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = palette[1].withValues(alpha: pulse * 0.50)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
    );

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4
        ..shader = SweepGradient(
          colors: [
            palette[0].withValues(alpha: 0.20),
            palette[1],
            Colors.white.withValues(alpha: 0.92),
            palette[2],
            palette[0].withValues(alpha: 0.20),
          ],
          transform: GradientRotation(progress * math.pi * 2),
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    canvas.drawCircle(
      center,
      radius - 5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.52),
    );

    if (rankUsesParticles(rank)) {
      for (int i = 0; i < 14; i++) {
        final a = progress * math.pi * 2 + i * math.pi * 2 / 14;
        final orbit = radius + (i % 3 - 1) * 2.2;
        canvas.drawCircle(
          Offset(
            center.dx + math.cos(a) * orbit,
            center.dy + math.sin(a) * orbit,
          ),
          i % 5 == 0 ? 2.1 : (i.isEven ? 1.3 : .8),
          Paint()
            ..color = (i % 3 == 0 ? Colors.white : palette[0]).withValues(
              alpha: .72 + (i % 4) * .07,
            ),
        );
      }
    } else {
      for (int i = 0; i < 3; i++) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius - i * 2.2),
          progress * math.pi * 2 + i * 1.7,
          math.pi * (.56 + i * .12),
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.4 - i * .45
            ..color = (i == 1 ? Colors.white : palette[i]).withValues(
              alpha: .82 - i * .18,
            ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant RankAuraPainter old) =>
      old.animation != animation || old.rank != rank;
}

/// The gilt wreath drawn around an animal celebrating a birthday.
class BirthdayWreathPainter extends CustomPainter {
  final Animation<double> animation;
  final bool dark;
  BirthdayWreathPainter({required this.animation})
    : dark = Ink.dark,
      super(repaint: animation);

  double get progress => animation.value;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 5;
    if (radius <= 0) return;

    canvas.drawCircle(
      center,
      radius - 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = Ink.violet.withValues(alpha: 0.20)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    final gilt = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..shader = SweepGradient(
        colors: const [
          Ink.goldLight,
          Ink.goldBase,
          Colors.white,
          Ink.goldDeep,
          Ink.goldLight,
        ],
        transform: GradientRotation(progress * math.pi * 2),
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawCircle(center, radius, gilt);
    canvas.drawCircle(center, radius - 4, gilt..strokeWidth = 1.1);

    final leaf = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = Ink.goldLight;

    for (int i = 0; i < 16; i++) {
      final a = i * math.pi * 2 / 16 + math.sin(progress * math.pi * 2) * .09;
      canvas.drawPath(
        Path()
          ..moveTo(
            center.dx + math.cos(a) * (radius + 1),
            center.dy + math.sin(a) * (radius + 1),
          )
          ..quadraticBezierTo(
            center.dx + math.cos(a + 0.05) * (radius + 10),
            center.dy + math.sin(a + 0.05) * (radius + 10),
            center.dx + math.cos(a + 0.10) * (radius + 7),
            center.dy + math.sin(a + 0.10) * (radius + 7),
          ),
        leaf,
      );
    }
  }

  @override
  bool shouldRepaint(covariant BirthdayWreathPainter old) =>
      old.dark != dark || old.animation != animation;
}

// -----------------------------------------------------------------------------
//  Avatar
// -----------------------------------------------------------------------------

/// An animal portrait. Gains a rotating aura when the cow is ranked and a gilt
/// wreath on its birthday. Both animate only when actually shown, so an
/// ordinary list of animals costs nothing extra to render.
class AnimalAvatar extends StatefulWidget {
  final Map<String, dynamic> animal;
  final double radius;
  final bool decorate;

  const AnimalAvatar({
    super.key,
    required this.animal,
    this.radius = Space.s32,
    this.decorate = true,
  });

  @override
  State<AnimalAvatar> createState() => _AnimalAvatarState();
}

// TickerProviderStateMixin, not the Single variant: this state disposes and
// recreates its controller as a cow moves on and off the podium, and the Single
// mixin keeps its internal ticker reference after disposal, so the second
// creation would trip its "multiple tickers were created" assertion.
class _AnimalAvatarState extends State<AnimalAvatar>
    with TickerProviderStateMixin {
  AnimationController? _c;

  void _ensureController(bool needed, bool reduceMotion) {
    if (needed && _c == null) {
      _c = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 6),
      )..value = .2;
    } else if (!needed && _c != null) {
      _c!.dispose();
      _c = null;
    }
    final c = _c;
    if (c == null) return;
    if (reduceMotion) {
      if (c.isAnimating) c.stop();
    } else if (!c.isAnimating) {
      c.repeat();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animal = widget.animal;
    final radius = widget.radius;
    final type = txt(animal, 'type');
    final isCow = type == 'cow';

    final rank = widget.decorate && isCow ? cowRank(txt(animal, 'name')) : 0;
    final birthday = widget.decorate && isBirthdayToday(animal);
    final ranked = rank > 0;

    _ensureController(
      ranked || birthday,
      MediaQuery.maybeDisableAnimationsOf(context) ?? false,
    );

    final portrait = _AnimalPortrait(animal: animal, size: radius * 2);

    if (!ranked && !birthday) return portrait;

    final pad = (birthday ? 11.0 : 10.0) * (radius / 42).clamp(0.62, 1.30);
    final total = radius * 2 + pad * 2;
    final controller = _c;
    if (controller == null) return portrait;

    // Only the painters repaint each frame; the portrait and its frame stay
    // static layers.
    return SizedBox(
      width: total,
      height: total,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (ranked)
            RepaintBoundary(
              child: CustomPaint(
                size: Size(total, total),
                painter: RankAuraPainter(rank: rank, animation: controller),
              ),
            ),
          if (birthday)
            RepaintBoundary(
              child: CustomPaint(
                size: Size(total, total),
                painter: BirthdayWreathPainter(animation: controller),
              ),
            ),
          Container(
            padding: EdgeInsets.all(pad * Gold.minor),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Ink.surface.withValues(alpha: 0.50),
              border: Border.all(
                color: birthday
                    ? Ink.goldLight
                    : rankColor(rank).withValues(alpha: 0.85),
                width: birthday ? 2 : 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: (birthday ? Ink.violet : rankColor(rank)).withValues(
                    alpha: 0.38,
                  ),
                  blurRadius: Space.s20,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: portrait,
          ),
          if (birthday)
            Positioned(
              top: -2,
              left: -2,
              child: Container(
                width: radius > 34 ? Space.s20 : Space.s12,
                height: radius > 34 ? Space.s20 : Space.s12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Ink.goldLight, Ink.goldBase],
                  ),
                  border: Border.all(color: Ink.surface, width: 1),
                ),
                child: Icon(
                  Icons.cake_rounded,
                  color: Ink.violetDeep,
                  size: radius > 34 ? 12 : 8,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Small reusable pieces
// -----------------------------------------------------------------------------

class SectionTitle extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;

  const SectionTitle({
    super.key,
    required this.title,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12, left: Space.s4),
      child: Row(
        children: [
          Expanded(
            child: AppText(
              title,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Ink.navy,
                letterSpacing: -0.3,
              ),
            ),
          ),
          if (action != null)
            GestureDetector(
              onTap: onAction,
              child: AppText(
                action!,
                style: TextStyle(
                  color: Ink.violetDeep,
                  fontWeight: FontWeight.w600,
                  fontSize: Gold.t13,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Widget panel(String title, String emptyMessage, List<Widget> children) {
  return Glass(
    radius: Gold.r27,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppText(
          title,
          style: TextStyle(
            fontSize: Gold.t16,
            fontWeight: FontWeight.w700,
            color: Ink.navy,
          ),
        ),
        const SizedBox(height: Space.s8),
        if (children.isEmpty)
          AppText(
            emptyMessage,
            style: TextStyle(color: Ink.muted, fontSize: Gold.t13),
          )
        else
          ...children,
      ],
    ),
  );
}

class InfoRow extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const InfoRow({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r21,
      padding: const EdgeInsets.all(Space.s12),
      elevation: 0.62,
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r21, Space.s12),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: AppText(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Ink.body,
                fontSize: Gold.t13,
              ),
            ),
          ),
          AppText(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: Ink.navy,
              fontSize: Gold.t16,
            ),
          ),
        ],
      ),
    );
  }
}

class DataCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final List<String> details;

  const DataCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.details,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.75,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r27, Space.s16),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t16,
                  ),
                ),
                AppText(
                  subtitle,
                  style: TextStyle(color: Ink.muted, fontSize: Gold.t11),
                ),
                const SizedBox(height: Space.s8),
                Wrap(
                  spacing: Space.s8,
                  runSpacing: Space.s4,
                  children: [
                    for (final d in details)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.s8,
                          vertical: Space.s4,
                        ),
                        decoration: ShapeDecoration(
                          shape: const SquircleBorder(radius: Gold.r8),
                          color: color.withValues(alpha: 0.09),
                        ),
                        child: AppText(
                          d,
                          style: TextStyle(
                            fontSize: Gold.t11,
                            fontWeight: FontWeight.w700,
                            color: Ink.body,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Live sync indicator. Rebuilds off the settings box so it always reflects the
/// real state rather than a snapshot from when the screen was built.
class SyncChip extends StatelessWidget {
  final bool light;
  const SyncChip({super.key, this.light = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('settings').listenable(
        keys: const ['syncStatus', 'pendingSyncCount', 'autoSyncEnabled'],
      ),
      builder: (_, _, _) {
        final enabled = autoSyncEnabled();
        final pending = pendingSyncCount();
        final status = settingText('syncStatus', 'Waiting');
        final label = enabled
            ? (pending > 0 ? '$pending pending' : status)
            : 'Auto Sync OFF';

        final fg = light ? Colors.white : Ink.violetDeep;

        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.s12,
            vertical: Space.s8,
          ),
          decoration: ShapeDecoration(
            shape: SquircleBorder(
              radius: Gold.r21,
              side: BorderSide(
                color: Colors.white.withValues(alpha: light ? 0.34 : 0.62),
              ),
            ),
            color: light
                ? Colors.white.withValues(alpha: 0.18)
                : Ink.surface.withValues(alpha: 0.66),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                enabled
                    ? CupertinoIcons.checkmark_seal
                    : CupertinoIcons.wifi_slash,
                size: Gold.t13,
                color: fg,
              ),
              const SizedBox(width: Space.s4),
              Flexible(
                child: AppText(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    fontSize: Gold.t11,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Empty-state placeholder, so a screen with no data still feels designed.
class EmptyNote extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  /// Optional next step, shown as a tinted button under the message.
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyNote({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r27,
      padding: const EdgeInsets.symmetric(
        horizontal: Space.s20,
        vertical: Space.s32,
      ),
      child: Column(
        children: [
          Container(
            width: Space.s56,
            height: Space.s56,
            decoration: ShapeDecoration(
              shape: const SquircleBorder(radius: Gold.r21),
              color: Ink.violet.withValues(alpha: 0.10),
            ),
            child: Icon(icon, color: Ink.violet, size: Gold.t27),
          ),
          const SizedBox(height: Space.s12),
          AppText(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: Ink.navy,
              fontSize: 17,
            ),
          ),
          if (message.isNotEmpty) ...[
            const SizedBox(height: Space.s4),
            AppText(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Ink.muted, fontSize: 15, height: 1.4),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: Space.s16),
            TextButton.icon(
              style: liquidActionStyle(),
              onPressed: onAction,
              icon: const Icon(CupertinoIcons.arrow_right, size: 17),
              label: AppText(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

// =============================================================================
//  PART 7 — APP ROOT, AUTH, SHELL
// =============================================================================

/// Apple's text styles (Large Title … Caption 2) on the iOS type scale. Apple
/// platforms use the system font (San Francisco); elsewhere Inter, whose
/// letterforms and metrics are closest to it, with matching optical tracking.
ThemeData appleTheme() {
  final dark = Ink.dark;
  final apple =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);
  final family = apple ? null : 'Inter';
  final typography = Typography.material2021(platform: TargetPlatform.iOS);
  TextStyle style(double size, FontWeight weight, double tracking) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    letterSpacing: apple ? null : tracking,
    fontFamily: family,
    fontFamilyFallback: const ['NotoSansTamil'],
  );
  final text = (dark ? typography.white : typography.black)
      .merge(
        TextTheme(
          displayLarge: style(34, FontWeight.w700, -.7),
          displayMedium: style(28, FontWeight.w700, -.5),
          displaySmall: style(22, FontWeight.w700, -.35),
          headlineLarge: style(34, FontWeight.w700, -.7),
          headlineMedium: style(28, FontWeight.w700, -.5),
          headlineSmall: style(22, FontWeight.w700, -.35),
          titleLarge: style(20, FontWeight.w600, -.3),
          titleMedium: style(17, FontWeight.w600, -.25),
          titleSmall: style(15, FontWeight.w600, -.15),
          bodyLarge: style(17, FontWeight.w400, -.25),
          bodyMedium: style(15, FontWeight.w400, -.15),
          bodySmall: style(13, FontWeight.w400, -.05),
          labelLarge: style(17, FontWeight.w600, -.25),
          labelMedium: style(13, FontWeight.w500, -.05),
          labelSmall: style(11, FontWeight.w500, .05),
        ),
      )
      .apply(bodyColor: Ink.body, displayColor: Ink.navy, fontFamily: family);
  final scheme = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: Ink.violetDeep,
    onPrimary: Colors.white,
    primaryContainer: Ink.lavender,
    onPrimaryContainer: Ink.violetDeep,
    secondary: Ink.violet,
    onSecondary: Colors.white,
    tertiary: Ink.blue,
    onTertiary: Colors.white,
    error: Ink.red,
    onError: Colors.white,
    surface: Ink.surface,
    onSurface: Ink.navy,
    onSurfaceVariant: Ink.muted,
    surfaceContainerLowest: Ink.surface,
    surfaceContainerLow: Ink.surface,
    surfaceContainer: Ink.surface,
    surfaceContainerHigh: Ink.surface2,
    surfaceContainerHighest: Ink.surface2,
    outline: Ink.separator,
    outlineVariant: Ink.separator,
    inverseSurface: Ink.navy,
    onInverseSurface: Ink.surface,
    inversePrimary: Ink.violet,
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );
  const cupertinoMotion = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
      TargetPlatform.fuchsia: CupertinoPageTransitionsBuilder(),
    },
  );
  final barScrolled = Color.alphaBlend(Ink.bar, Ink.canvasTop);
  return ThemeData(
    useMaterial3: true,
    // iOS behaviour everywhere: back swipe, bouncing lists, adaptive
    // switches, centred bar titles and iOS text selection.
    platform: TargetPlatform.iOS,
    brightness: dark ? Brightness.dark : Brightness.light,
    fontFamily: family,
    fontFamilyFallback: const ['NotoSansTamil'],
    colorScheme: scheme,
    scaffoldBackgroundColor: Ink.canvasTop,
    canvasColor: Ink.canvasTop,
    cardColor: Ink.surface,
    dividerColor: Ink.separator,
    textTheme: text,
    primaryTextTheme: text,
    pageTransitionsTheme: cupertinoMotion,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Ink.fill,
    iconTheme: IconThemeData(size: 22, color: Ink.violetDeep),
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      primaryColor: Ink.violetDeep,
      scaffoldBackgroundColor: Ink.canvasTop,
      barBackgroundColor: Ink.bar,
      textTheme: CupertinoTextThemeData(
        primaryColor: Ink.violetDeep,
        textStyle: TextStyle(
          fontFamily: family,
          fontSize: 17,
          letterSpacing: apple ? null : -.25,
          color: Ink.navy,
        ),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: Ink.violetDeep,
      selectionColor: Ink.violetDeep.withValues(alpha: .28),
      selectionHandleColor: Ink.violetDeep,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: liquidActionStyle(primary: true),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: liquidActionStyle(primary: true),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: liquidActionStyle()),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Ink.faint
              : Ink.violetDeep,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.pressed)
              ? Ink.fill
              : Colors.transparent,
        ),
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        splashFactory: NoSplash.splashFactory,
        textStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w500,
            letterSpacing: apple ? null : -.25,
          ),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: plainIconStyle()),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: Ink.tint,
      foregroundColor: Colors.white,
      elevation: 0,
      shape: const CircleBorder(),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Ink.fill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: const GlassInputBorder(),
      enabledBorder: const GlassInputBorder(),
      disabledBorder: const GlassInputBorder(),
      focusedBorder: GlassInputBorder(
        borderSide: BorderSide(color: Ink.violetDeep, width: 1.5),
      ),
      errorBorder: GlassInputBorder(borderSide: BorderSide(color: Ink.red)),
      focusedErrorBorder: GlassInputBorder(
        borderSide: BorderSide(color: Ink.red, width: 1.5),
      ),
      labelStyle: TextStyle(color: Ink.muted, fontSize: 15),
      floatingLabelStyle: TextStyle(color: Ink.muted, fontSize: 15),
      hintStyle: TextStyle(color: Ink.faint, fontSize: 17),
      prefixIconColor: Ink.muted,
      suffixIconColor: Ink.muted,
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      checkmarkColor: Colors.white,
      backgroundColor: Ink.fill,
      selectedColor: Ink.tint,
      disabledColor: Ink.fill,
      secondarySelectedColor: Ink.violetDeep,
      labelStyle: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        color: WidgetStateColor.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : Ink.navy,
        ),
      ),
      secondaryLabelStyle: const TextStyle(
        fontSize: 15,
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide.none,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      iconTheme: IconThemeData(color: Ink.violetDeep, size: 18),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Ink.tint : Ink.fill,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : Ink.navy,
        ),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(44, 40)),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Ink.tint : Ink.fillStrong,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Ink.tint
            : Colors.transparent,
      ),
      checkColor: const WidgetStatePropertyAll(Colors.white),
      side: BorderSide(color: Ink.faint, width: 1.5),
      shape: const CircleBorder(),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? Ink.violetDeep : Ink.faint,
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: Ink.tint,
      inactiveTrackColor: Ink.fillStrong,
      thumbColor: Colors.white,
      overlayColor: Colors.transparent,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: Ink.violetDeep,
      linearTrackColor: Ink.fill,
      circularTrackColor: Colors.transparent,
      linearMinHeight: 4,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: Ink.violetDeep,
      textColor: Ink.navy,
      titleTextStyle: TextStyle(
        fontFamily: family,
        fontSize: 17,
        fontWeight: FontWeight.w400,
        letterSpacing: apple ? null : -.25,
        color: Ink.navy,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: family,
        fontSize: 15,
        letterSpacing: apple ? null : -.15,
        color: Ink.muted,
      ),
      minTileHeight: 44,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Ink.sheet,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(30)),
      ),
      titleTextStyle: TextStyle(
        fontFamily: family,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: Ink.navy,
      ),
      contentTextStyle: TextStyle(
        fontFamily: family,
        fontSize: 15,
        color: Ink.body,
      ),
      barrierColor: Colors.black.withValues(alpha: .35),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Ink.sheet,
      modalBackgroundColor: Ink.sheet,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: true,
      dragHandleColor: Ink.faint.withValues(alpha: .55),
      dragHandleSize: const Size(36, 5),
      modalBarrierColor: Colors.black.withValues(alpha: .35),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(34)),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Ink.sheetCell,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: .25),
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
      ),
      textStyle: TextStyle(fontFamily: family, fontSize: 17, color: Ink.navy),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Ink.navy.withValues(alpha: .92),
      contentTextStyle: TextStyle(
        fontFamily: family,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: Ink.surface,
      ),
      shape: const StadiumBorder(),
      elevation: 0,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: Ink.navy.withValues(alpha: .9),
      ),
      textStyle: TextStyle(
        fontFamily: family,
        fontSize: 13,
        color: Ink.surface,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.scrolledUnder)
            ? barScrolled
            : Ink.canvasTop,
      ),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: .5,
      shadowColor: Colors.black.withValues(alpha: dark ? .9 : .35),
      centerTitle: true,
      foregroundColor: Ink.navy,
      iconTheme: IconThemeData(color: Ink.violetDeep, size: 24),
      actionsIconTheme: IconThemeData(color: Ink.violetDeep, size: 24),
      titleTextStyle: TextStyle(
        fontFamily: family,
        color: Ink.navy,
        fontWeight: FontWeight.w600,
        fontSize: 17,
        letterSpacing: apple ? null : -.25,
      ),
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) =>
          const Icon(CupertinoIcons.chevron_back, size: 28),
      closeButtonIconBuilder: (_) => const Icon(CupertinoIcons.xmark, size: 22),
    ),
    dividerTheme: DividerThemeData(
      space: 0,
      thickness: 0,
      color: Ink.separator,
    ),
  );
}

/// Light or dark always follows the phone's own setting; there is no
/// separate choice in VIMO.
String appearanceMode() => 'system';

class VimoApp extends StatefulWidget {
  const VimoApp({super.key});

  @override
  State<VimoApp> createState() => _VimoAppState();
}

class _VimoAppState extends State<VimoApp> with WidgetsBindingObserver {
  static bool get _systemDark =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
      Brightness.dark;

  /// Light or Dark as chosen in Settings, or the phone's setting when it is
  /// left on Automatic.
  static bool get _wantsDark => switch (appearanceMode()) {
    'light' => false,
    'dark' => true,
    _ => _systemDark,
  };

  late final ValueListenable<Box<dynamic>> _appearance = Hive.box(
    'settings',
  ).listenable(keys: const ['appearance']);

  late final ValueListenable<Box<dynamic>> _language = Hive.box(
    'settings',
  ).listenable(keys: const ['languageMode']);
  late final ValueListenable<Box<dynamic>> _performance = Hive.box(
    'settings',
  ).listenable(keys: const ['performanceMode', 'lowEndDevice']);
  bool _systemReducedTransparency = false;

  /// Solid surfaces when the phone asks for less transparency, or when VIMO
  /// runs in its fast style. Returns whether anything changed.
  bool _applyTransparency() {
    final solid = _systemReducedTransparency || DevicePerformance.fast;
    if (solid == Ink.reduceTransparency) return false;
    Ink.reduceTransparency = solid;
    return true;
  }

  void _applyPerformance() {
    _applyTransparency();
    _rebuildAll();
  }

  void _applyAppearance() {
    final dark = _wantsDark;
    if (dark == Ink.dark) return;
    Ink.dark = dark;
    _rebuildAll();
  }

  @override
  void initState() {
    super.initState();
    Ink.dark = _wantsDark;
    _appearance.addListener(_applyAppearance);
    _systemReducedTransparency = _browserRuntime.reducedTransparency;
    _applyTransparency();
    _browserRuntime.watchReducedTransparency((reduced) {
      _systemReducedTransparency = reduced;
      if (_applyTransparency()) _rebuildAll();
    });
    _performance.addListener(_applyPerformance);
    DevicePerformance.measure();
    // Messages are read when widgets build, so a new language redraws every
    // element once, as switching Light / Dark does.
    _language.addListener(_rebuildAll);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _appearance.removeListener(_applyAppearance);
    DevicePerformance.stopMeasuring();
    _performance.removeListener(_applyPerformance);
    _language.removeListener(_rebuildAll);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Follows the system Light / Dark setting while the app is open (when
  /// Appearance is Automatic). Colours are read when widgets build, so every
  /// element rebuilds once.
  @override
  void didChangePlatformBrightness() => _applyAppearance();

  void _rebuildAll() {
    if (!mounted) return;
    setState(() {});
    void mark(Element element) {
      element.markNeedsBuild();
      element.visitChildren(mark);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box(
        'settings',
      ).listenable(keys: const ['languageMode']),
      builder: (_, _, _) => MaterialApp(
        scaffoldMessengerKey: rootMessengerKey,
        navigatorKey: rootNavigatorKey,
        navigatorObservers: [appRouteObserver],
        locale: Locale(appLanguage.code),
        supportedLocales: [for (final l in appLanguages) Locale(l.code)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        title: 'VIMO',
        debugShowCheckedModeBanner: false,
        builder: (context, child) => _GlobalSwipeBack(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Ink.dark
                  ? Brightness.light
                  : Brightness.dark,
              statusBarBrightness: Ink.dark
                  ? Brightness.dark
                  : Brightness.light,
              systemNavigationBarColor: Ink.canvasTop,
              systemNavigationBarIconBrightness: Ink.dark
                  ? Brightness.light
                  : Brightness.dark,
              systemNavigationBarDividerColor: Colors.transparent,
            ),
            child: ColoredBox(
              color: Ink.canvasTop,
              // Keep the user's accessibility setting distinct from the
              // lightweight rendering path: simple fades still work there.
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
        scrollBehavior: const _SmoothScroll(),
        theme: appleTheme(),
        home: const AuthGate(),
      ),
    );
  }
}

/// Keeps momentum scrolling consistent and lets a mouse drag the list on web.
class _SmoothScroll extends MaterialScrollBehavior {
  const _SmoothScroll();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    if (vimoPreviewMode) return const MainShell();

    // Without Firebase the app still runs fully offline against local storage.
    if (!firebaseReady) return const MainShell();

    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      initialData: FirebaseAuth.instance.currentUser,
      builder: (context, snapshot) {
        if (snapshot.data == null) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _browserRuntime.dismissBootSplash(),
          );
          // First launch walks through Welcome, Language and Purpose before
          // the sign-in screen appears.
          return ValueListenableBuilder<Box<dynamic>>(
            valueListenable: Hive.box(
              'settings',
            ).listenable(keys: const ['introCompleted']),
            builder: (_, _, _) =>
                introCompleted ? const LoginScreen() : const IntroFlow(),
          );
        }
        return const RanchAccessGate();
      },
    );
  }
}

class RanchAccessGate extends StatefulWidget {
  const RanchAccessGate({super.key});

  @override
  State<RanchAccessGate> createState() => _RanchAccessGateState();
}

class _RanchAccessGateState extends State<RanchAccessGate> {
  late Future<RanchGateState> _state;

  /// Bumped on every reload, so a slow background check never replaces a
  /// newer destination.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final saved = RanchAccessService.savedSession();
    if (saved == null) {
      _reload();
    } else {
      // Optimistic launch: open where this phone was last time straight from
      // local data, then confirm with the server in the background.
      final generation = _generation;
      _state = RanchAccessService.resumeSaved(saved);
      unawaited(_confirm(saved, generation));
    }
    ranchGateRevision.addListener(_refresh);
  }

  @override
  void dispose() {
    ranchGateRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _confirm(RanchGateState shown, int generation) async {
    unawaited(RanchAccessService.verifySession());
    try {
      final fresh = await _state.then(
        (_) =>
            RanchAccessService.resolve().timeout(const Duration(seconds: 30)),
      );
      if (!mounted || generation != _generation) return;
      if (fresh.mode != shown.mode || fresh.ranchId != shown.ranchId) {
        setState(() {
          _generation++;
          _state = Future.value(fresh);
        });
      }
    } catch (_) {
      // Offline or slow: keep the saved destination. The member listener in
      // MemberAwareShell still reacts if access is removed.
    }
  }

  void _reload() {
    _generation++;
    _state = RanchAccessService.resolve().timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw TimeoutException(
        'Ranch access is taking too long. Check your connection and try again.',
      ),
    );
  }

  void _refresh() {
    if (mounted) setState(_reload);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<RanchGateState>(
      future: _state,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _AccessLoadingScreen();
        }
        // On web the animated HTML splash stays above this access check. Remove
        // it only after the real destination is ready, avoiding a second
        // full-screen "Checking ranch access" loader between the two screens.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _browserRuntime.dismissBootSplash(),
        );
        if (snapshot.hasError) {
          return _AccessErrorScreen(
            message: '${snapshot.error}'.replaceFirst('Bad state: ', ''),
            onRetry: _refresh,
          );
        }
        final state =
            snapshot.data ?? const RanchGateState(RanchGateMode.onboarding);
        return switch (state.mode) {
          RanchGateMode.active => MemberAwareShell(
            ranch: state.ranchId,
            onAccessChanged: _refresh,
          ),
          RanchGateMode.waiting => WaitingApprovalScreen(
            ranch: state.ranchId,
            onChanged: _refresh,
          ),
          RanchGateMode.onboarding => RanchOnboardingScreen(
            onComplete: _refresh,
          ),
          // Vendor and Market accounts work without a ranch.
          RanchGateMode.personal => const MainShell(),
        };
      },
    );
  }
}

class _AccessLoadingScreen extends StatelessWidget {
  const _AccessLoadingScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.canvasTop,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMark(size: Space.s88),
            SizedBox(height: Space.s20),
            CupertinoActivityIndicator(),
            SizedBox(height: Space.s12),
            AppText(
              'Checking ranch access...',
              style: TextStyle(color: Ink.muted, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccessErrorScreen extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _AccessErrorScreen({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.canvasTop,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Gold.contentWidth),
            child: Padding(
              padding: const EdgeInsets.all(Space.s20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmptyNote(
                    icon: CupertinoIcons.wifi_slash,
                    title: 'Could not verify ranch access',
                    message: message,
                  ),
                  const SizedBox(height: Space.s20),
                  LiquidButton(
                    label: 'Try Again',
                    icon: CupertinoIcons.arrow_clockwise,
                    onPressed: onRetry,
                  ),
                  const SizedBox(height: Space.s12),
                  GhostButton(
                    label: 'Sign Out',
                    icon: CupertinoIcons.square_arrow_right,
                    onPressed: () => FirebaseAuth.instance.signOut(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MemberAwareShell extends StatefulWidget {
  final String ranch;
  final VoidCallback onAccessChanged;

  const MemberAwareShell({
    super.key,
    required this.ranch,
    required this.onAccessChanged,
  });

  @override
  State<MemberAwareShell> createState() => _MemberAwareShellState();
}

class _MemberAwareShellState extends State<MemberAwareShell> {
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subscription;

  @override
  void initState() {
    super.initState();
    unawaited(PushNotificationService.start());
    unawaited(BrowserNotificationService.start());
    _subscription =
        RanchAccessService.memberRef(
          widget.ranch,
          RanchAccessService.uid,
        ).snapshots().listen((snapshot) async {
          final member = snapshot.data();
          // A missing document read from the offline cache proves nothing;
          // only the server can say that access was removed.
          if (!snapshot.exists && snapshot.metadata.isFromCache) return;
          if (!snapshot.exists || member == null || member['active'] == false) {
            await RanchAccessService.clearLocalRanchData();
            if (RanchAccessService.user != null) {
              await RanchAccessService.userRef.set({
                'currentRanchId': '',
                'pendingRanchId': '',
                'updatedAt': FieldValue.serverTimestamp(),
              }, SetOptions(merge: true));
            }
            if (mounted) widget.onAccessChanged();
            return;
          }
          await setSetting(
            'currentRole',
            normalizeFamilyRole(txt(member, 'role', 'Data Entry')),
          );
          await setSetting(
            'currentUser',
            txt(member, 'name', currentUserName()),
          );
          if (mounted) setState(() {});
        });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    unawaited(BrowserNotificationService.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MainShell(key: ValueKey<String>(currentUserRole()));
}

class RanchOnboardingScreen extends StatefulWidget {
  final VoidCallback? onComplete;

  /// Opened from inside the app (Preferences or the Ranch tab) rather than as
  /// the first screen after sign-up.
  final bool pageMode;
  final int initialMode;
  const RanchOnboardingScreen({
    super.key,
    this.onComplete,
    this.pageMode = false,
    this.initialMode = 0,
  });

  @override
  State<RanchOnboardingScreen> createState() => _RanchOnboardingScreenState();
}

class _RanchOnboardingScreenState extends State<RanchOnboardingScreen> {
  final _farm = TextEditingController();
  final _owner = TextEditingController();
  final _place = TextEditingController();
  final _createId = TextEditingController();
  final _joinName = TextEditingController();
  final _joinId = TextEditingController();
  final _ranchPhone = TextEditingController();
  bool _sameNumber = true;
  Timer? _availabilityTimer;
  late int _mode = widget.initialMode.clamp(0, 1);
  bool _busy = false;
  bool? _available;
  String _availabilityText = '';

  @override
  void initState() {
    super.initState();
    final current = FirebaseAuth.instance.currentUser;
    final suggested = accountFullName.isNotEmpty
        ? accountFullName
        : current == null
        ? ''
        : RanchAccessService.displayNameFor(current);
    _joinName.text = suggested;
    _owner.text = suggested;
    _place.text = accountPlace;
    _sameNumber = accountPhone.isNotEmpty;
  }

  void _done() {
    widget.onComplete?.call();
    refreshRanchGate();
    if (widget.pageMode && mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _availabilityTimer?.cancel();
    _farm.dispose();
    _owner.dispose();
    _place.dispose();
    _createId.dispose();
    _joinName.dispose();
    _joinId.dispose();
    _ranchPhone.dispose();
    super.dispose();
  }

  void _checkAvailability(String raw) {
    _availabilityTimer?.cancel();
    final id = normalizeRanchId(raw);
    _createId.value = _createId.value.copyWith(
      text: id,
      selection: TextSelection.collapsed(offset: id.length),
      composing: TextRange.empty,
    );
    final error = ranchIdValidationError(id);
    if (error != null) {
      setState(() {
        _available = false;
        _availabilityText = error;
      });
      return;
    }
    setState(() {
      _available = null;
      _availabilityText = 'Checking availability...';
    });
    _availabilityTimer = Timer(const Duration(milliseconds: 500), () async {
      final db = FirebaseFirestore.instance;
      // A person's username uses the same namespace as Ranch IDs.
      final found = await Future.wait([
        db.collection('ranch_ids').doc(id).get(),
        db.collection('usernames').doc(id).get(),
      ]);
      if (!mounted || id != _createId.text) return;
      final taken = found.any((snap) => snap.exists);
      setState(() {
        _available = !taken;
        _availabilityText = taken
            ? 'This Ranch ID is already taken'
            : 'Ranch ID is available';
      });
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_mode == 0) {
      final farm = _farm.text.trim();
      final owner = _owner.text.trim();
      if (farm.isEmpty || owner.isEmpty) {
        snack(context, 'Enter the ranch name and admin name');
        return;
      }
      final error = ranchIdValidationError(_createId.text);
      if (error != null) {
        snack(context, error);
        return;
      }
      if (_available != true) {
        snack(context, 'Choose an available Ranch ID');
        return;
      }
      final phone = _sameNumber && accountPhone.isNotEmpty
          ? accountPhone
          : normalizePhone(_ranchPhone.text);
      if (!validPhone(phone)) {
        snack(
          context,
          bi('Enter the ranch mobile number', 'தொழுவ மொபைல் எண்ணை எழுதவும்'),
        );
        return;
      }
      setState(() => _busy = true);
      try {
        if (accountUsername.isEmpty) {
          await push(context, const UsernameScreen());
          if (!mounted || accountUsername.isEmpty) return;
        }
        await RanchAccessService.createRanch(
          requestedId: _createId.text,
          farm: farm,
          owner: owner,
          place: _place.text.trim(),
          phone: phone,
        );
        if (!purposeChosen) {
          await savePurpose('Ranch', defaultNavigation('Ranch'));
        }
        _done();
      } catch (error) {
        if (mounted) {
          snack(context, '$error'.replaceFirst('Bad state: ', ''));
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    final name = _joinName.text.trim();
    final id = normalizeRanchId(_joinId.text);
    if (name.isEmpty || id.isEmpty) {
      snack(context, 'Enter your name and the Ranch ID');
      return;
    }
    setState(() => _busy = true);
    try {
      await RanchAccessService.requestToJoin(requestedId: id, name: name);
      _done();
    } catch (error) {
      if (mounted) snack(context, '$error'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.canvasTop,
      appBar: widget.pageMode ? AppBar(leading: const _BackButton()) : null,
      body: Shell(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Gold.contentWidth),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  Space.s20,
                  Space.s32,
                  Space.s20,
                  Space.s56,
                ),
                children: [
                  const Center(child: BrandMark(size: Space.s88)),
                  const SizedBox(height: Space.s12),
                  AppText(
                    bi('Set up your ranch', 'உங்கள் தொழுவத்தை அமைக்கவும்'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Ink.navy,
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: Space.s4),
                  AppText(
                    'Create a private ranch or request access to an existing one.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Ink.muted, height: 1.45),
                  ),
                  const SizedBox(height: Space.s20),
                  Glass(
                    radius: Gold.r21,
                    padding: const EdgeInsets.all(Space.s4),
                    child: LiquidSegmentBar(
                      labels: const ['Create New', 'Join Existing'],
                      index: _mode,
                      onChanged: (value) => setState(() => _mode = value),
                    ),
                  ),
                  const SizedBox(height: Space.s20),
                  if (_mode == 0) ...[
                    TextField(
                      controller: _farm,
                      textCapitalization: TextCapitalization.words,
                      decoration: fieldStyle(
                        bi('Ranch / business name', 'தொழுவம் / வணிகப் பெயர்'),
                        icon: CupertinoIcons.house,
                      ),
                    ),
                    const SizedBox(height: Space.s12),
                    TextField(
                      controller: _owner,
                      textCapitalization: TextCapitalization.words,
                      decoration: fieldStyle(
                        'Admin Name',
                        icon: CupertinoIcons.shield,
                      ),
                    ),
                    const SizedBox(height: Space.s12),
                    TextField(
                      controller: _place,
                      textCapitalization: TextCapitalization.words,
                      decoration: fieldStyle(
                        'Place (optional)',
                        icon: CupertinoIcons.location,
                      ),
                    ),
                    const SizedBox(height: Space.s12),
                    Glass(
                      radius: Gold.r21,
                      padding: const EdgeInsets.fromLTRB(
                        Space.s16,
                        Space.s4,
                        Space.s8,
                        Space.s4,
                      ),
                      elevation: 0.5,
                      child: Row(
                        children: [
                          Icon(
                            CupertinoIcons.device_phone_portrait,
                            color: Ink.violet,
                            size: Gold.t21,
                          ),
                          const SizedBox(width: Space.s12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  bi(
                                    'Use my mobile number for the ranch',
                                    'தொழுவத்திற்கும் என் மொபைல் எண்',
                                  ),
                                  style: TextStyle(
                                    color: Ink.navy,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (accountPhone.isNotEmpty)
                                  Text(
                                    accountPhone,
                                    style: TextStyle(
                                      color: Ink.muted,
                                      fontSize: Gold.t13,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          SoundSwitch(
                            value: _sameNumber && accountPhone.isNotEmpty,
                            activeTrackColor: Ink.tint,
                            onChanged: accountPhone.isEmpty
                                ? null
                                : (v) => setState(() => _sameNumber = v),
                          ),
                        ],
                      ),
                    ),
                    AnimatedSize(
                      duration: Gold.base,
                      curve: Gold.ease,
                      child: _sameNumber && accountPhone.isNotEmpty
                          ? const SizedBox(width: double.infinity)
                          : Padding(
                              padding: const EdgeInsets.only(top: Space.s12),
                              child: TextField(
                                controller: _ranchPhone,
                                keyboardType: TextInputType.phone,
                                decoration: fieldStyle(
                                  bi('Ranch mobile number', 'தொழுவ மொபைல் எண்'),
                                  icon: CupertinoIcons.phone_fill,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: Space.s12),
                    TextField(
                      controller: _createId,
                      autocorrect: false,
                      textCapitalization: TextCapitalization.none,
                      decoration: fieldStyle(
                        'Create Ranch ID',
                        icon: CupertinoIcons.at,
                      ),
                      onChanged: _checkAvailability,
                    ),
                    if (_availabilityText.isNotEmpty) ...[
                      const SizedBox(height: Space.s8),
                      AppText(
                        _availabilityText,
                        style: TextStyle(
                          color: _available == true ? Ink.green : Ink.red,
                          fontSize: Gold.t11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ] else ...[
                    TextField(
                      controller: _joinName,
                      textCapitalization: TextCapitalization.words,
                      decoration: fieldStyle(
                        'Your Name',
                        icon: CupertinoIcons.person,
                      ),
                    ),
                    const SizedBox(height: Space.s12),
                    TextField(
                      controller: _joinId,
                      autocorrect: false,
                      textCapitalization: TextCapitalization.none,
                      decoration: fieldStyle(
                        'Enter Ranch ID',
                        icon: Icons.key_rounded,
                      ),
                      onChanged: (value) {
                        final id = normalizeRanchId(value);
                        if (id != value) {
                          _joinId.value = _joinId.value.copyWith(
                            text: id,
                            selection: TextSelection.collapsed(
                              offset: id.length,
                            ),
                            composing: TextRange.empty,
                          );
                        }
                      },
                    ),
                    const SizedBox(height: Space.s12),
                    const EmptyNote(
                      icon: CupertinoIcons.checkmark_seal,
                      title: 'Admin approval required',
                      message:
                          'The ranch admin will receive your request. Ranch data stays private until they approve it.',
                    ),
                  ],
                  const SizedBox(height: Space.s20),
                  LiquidButton(
                    label: _mode == 0 ? 'Create Ranch' : 'Request to Join',
                    icon: _mode == 0
                        ? CupertinoIcons.house_alt
                        : CupertinoIcons.paperplane_fill,
                    busy: _busy,
                    onPressed: _submit,
                  ),
                  if (!widget.pageMode) ...[
                    const SizedBox(height: Space.s12),
                    GhostButton(
                      label: 'Sign Out',
                      icon: CupertinoIcons.square_arrow_right,
                      onPressed: () => FirebaseAuth.instance.signOut(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WaitingApprovalScreen extends StatefulWidget {
  final String ranch;
  final VoidCallback onChanged;

  const WaitingApprovalScreen({
    super.key,
    required this.ranch,
    required this.onChanged,
  });

  @override
  State<WaitingApprovalScreen> createState() => _WaitingApprovalScreenState();
}

class _WaitingApprovalScreenState extends State<WaitingApprovalScreen> {
  bool _activating = false;
  bool _activationAttempted = false;
  String _activationError = '';

  Future<void> _activate(Map<String, dynamic> request) async {
    if (_activating) return;
    setState(() {
      _activating = true;
      _activationAttempted = true;
      _activationError = '';
    });
    try {
      final member = await RanchAccessService.memberRef(
        widget.ranch,
        RanchAccessService.uid,
      ).get();
      if (member.exists && member.data() != null) {
        await RanchAccessService.activate(widget.ranch, member.data()!);
        widget.onChanged();
      } else {
        throw StateError(
          'Approval is incomplete. Ask the admin to approve again',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _activationError = '$error'.replaceFirst('Bad state: ', '');
        });
      }
    } finally {
      if (mounted) setState(() => _activating = false);
    }
  }

  Future<void> _cancel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppleAlert(
        shape: const SquircleBorder(radius: Gold.r27),
        title: const AppText(
          'Cancel join request?',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        content: const AppText(
          'You will return to the create or join ranch screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const AppText('Keep Waiting'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: AppText(
              'Cancel Request',
              style: TextStyle(color: Ink.red, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await RanchAccessService.cancelJoinRequest(widget.ranch);
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: RanchAccessService.requestRef(
        widget.ranch,
        RanchAccessService.uid,
      ).snapshots(),
      builder: (context, snapshot) {
        final request = snapshot.data?.data() ?? <String, dynamic>{};
        final status = txt(request, 'status', 'pending');
        if (status == 'approved' && !_activationAttempted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _activate(request);
          });
        }
        if (status == 'rejected') {
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            await RanchAccessService.cancelJoinRequest(widget.ranch);
            if (mounted) widget.onChanged();
          });
        }
        return Scaffold(
          backgroundColor: Ink.canvasTop,
          body: Shell(
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: Gold.contentWidth,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(Space.s20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const BrandMark(size: Space.s88),
                        const SizedBox(height: Space.s20),
                        Glass(
                          radius: Gold.r34,
                          padding: const EdgeInsets.all(Space.s32),
                          child: Column(
                            children: [
                              Icon(
                                CupertinoIcons.hourglass,
                                color: Ink.violet,
                                size: Gold.t34,
                              ),
                              const SizedBox(height: Space.s12),
                              AppText(
                                'Waiting for admin approval',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Ink.navy,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: Space.s8),
                              AppText(
                                'Ranch ID  ${widget.ranch}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Ink.violetDeep,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: Space.s8),
                              AppText(
                                'You will automatically enter the ranch after an admin accepts your request.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Ink.muted,
                                  height: 1.45,
                                ),
                              ),
                              if (_activating) ...[
                                const SizedBox(height: Space.s20),
                                CupertinoActivityIndicator(),
                              ],
                              if (_activationError.isNotEmpty) ...[
                                const SizedBox(height: Space.s12),
                                AppText(
                                  _activationError,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Ink.red,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: Space.s12),
                                GhostButton(
                                  label: 'Try Again',
                                  icon: CupertinoIcons.arrow_clockwise,
                                  onPressed: () {
                                    setState(
                                      () => _activationAttempted = false,
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: Space.s20),
                        GhostButton(
                          label: 'Cancel Request',
                          icon: CupertinoIcons.xmark,
                          color: Ink.red,
                          onPressed: _cancel,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The VIMO app mark.
///
/// The icon asset has a transparent outer edge, so it can be displayed directly
/// without adding another pale board, crop, or frame around the artwork.
class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = Space.s56});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Image(
        image: vimoIconImage,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        gaplessPlayback: true,
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Login
// -----------------------------------------------------------------------------

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _googleBusy = false;

  /// Sign in with Google. A first-time Google account continues to the
  /// sign-up form (Google mode) for its VIMO details.
  Future<void> _google() async {
    if (_busy || _googleBusy) return;
    setState(() => _googleBusy = true);
    try {
      final credential = await GoogleAccount.signIn();
      unawaited(completeGoogleProfile(credential));
    } catch (error) {
      if (mounted) {
        snack(
          context,
          GoogleAccount.friendlyError(error),
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  bool _obscure = true;
  bool _remember = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _friendlyError(FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-email':
        return 'That email address does not look right';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Email or password is incorrect';
      case 'email-already-in-use':
        return 'That email already has an account. Try signing in';
      case 'weak-password':
        return 'Please choose a stronger password';
      case 'network-request-failed':
        return 'No network. Check your connection and try again';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment';
      default:
        return e.message ?? 'Sign in failed';
    }
  }

  Future<void> _signIn() async {
    final email = _email.text.trim();
    final password = _password.text;

    if (email.isEmpty || !email.contains('@')) {
      snack(context, 'Please enter a valid email');
      return;
    }
    if (password.length < 6) {
      snack(context, 'Password needs at least 6 characters');
      return;
    }

    setState(() => _busy = true);
    try {
      // "Remember me" chooses whether the session survives a browser restart.
      if (kIsWeb) {
        await FirebaseAuth.instance.setPersistence(
          _remember ? Persistence.LOCAL : Persistence.SESSION,
        );
      }

      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      if (mounted) snack(context, 'Welcome back');
    } on FirebaseAuthException catch (e) {
      if (mounted) snack(context, _friendlyError(e));
    } catch (_) {
      if (mounted) snack(context, 'Sign in failed. Please try again');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      snack(context, 'Enter your email first, then tap Forgot password');
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        snack(
          context,
          bi(
            'Reset link sent to $email',
            '$email-க்கு பாஸ்வேர்டு மாற்றும் இணைப்பு அனுப்பப்பட்டது',
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) snack(context, _friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          // Backdrop: a soft landscape wash rather than a full-strength photo.
          // The artwork carries no lettering, so nothing competes with the
          // brand lockup, and the veil keeps the sign-in card legible.
          Positioned.fill(child: ColoredBox(color: Ink.canvasTop)),
          Positioned.fill(
            child: Opacity(
              opacity: 0.42,
              child: Image(
                image: heroArtImage,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                filterQuality: FilterQuality.high,
                gaplessPlayback: true,
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Ink.canvasTop.withValues(alpha: 0.24),
                    Ink.canvasTop.withValues(alpha: 0.78),
                    Ink.canvasTop,
                  ],
                  stops: const [0.0, Gold.minor, Gold.invPhi],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: Gold.contentWidth),
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.s20,
                    vertical: Space.s32,
                  ),
                  children: [
                    const Reveal(
                      index: 0,
                      child: Center(child: BrandMark(size: Space.s88)),
                    ),
                    const SizedBox(height: Space.s20),
                    Reveal(
                      index: 1,
                      child: Column(
                        children: [
                          AppText(
                            appName(),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: Gold.t34,
                              fontWeight: FontWeight.w700,
                              color: Ink.navy,
                              letterSpacing: 3,
                              height: 1.1,
                            ),
                          ),
                          AppText(
                            farmName(),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: Gold.t16,
                              fontWeight: FontWeight.w600,
                              color: Ink.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: Space.s32),
                    Reveal(
                      index: 2,
                      child: Glass(
                        radius: Gold.r34,
                        padding: const EdgeInsets.all(Space.s20),
                        elevation: 1.3,
                        child: Column(
                          children: [
                            AppText(
                              'Welcome Back!',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: Ink.navy,
                              ),
                            ),
                            const SizedBox(height: Space.s4),
                            AppText(
                              'Sign in to continue',
                              style: TextStyle(
                                color: Ink.muted,
                                fontSize: Gold.t13,
                              ),
                            ),
                            const SizedBox(height: Space.s20),
                            TextField(
                              controller: _email,
                              keyboardType: TextInputType.emailAddress,
                              autofillHints: const [AutofillHints.email],
                              textInputAction: TextInputAction.next,
                              decoration: fieldStyle(
                                'Email',
                                icon: CupertinoIcons.mail,
                              ),
                            ),
                            const SizedBox(height: Space.s12),
                            TextField(
                              controller: _password,
                              obscureText: _obscure,
                              autofillHints: const [AutofillHints.password],
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _signIn(),
                              decoration: fieldStyle(
                                'Password',
                                icon: CupertinoIcons.lock,
                                suffix: IconButton(
                                  splashRadius: Space.s20,
                                  icon: Icon(
                                    _obscure
                                        ? CupertinoIcons.eye
                                        : CupertinoIcons.eye_slash,
                                    color: Ink.muted,
                                    size: Gold.t21,
                                  ),
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                            ),
                            const SizedBox(height: Space.s4),
                            Row(
                              children: [
                                ChoiceChip(
                                  showCheckmark: false,
                                  label: AppText(
                                    'Remember me',
                                    style: TextStyle(
                                      color: _remember
                                          ? Colors.white
                                          : Ink.body,
                                      fontSize: Gold.t11,
                                    ),
                                  ),
                                  selected: _remember,
                                  selectedColor: Ink.tint,
                                  onSelected: (v) =>
                                      setState(() => _remember = v),
                                ),
                                const Spacer(),
                                GestureDetector(
                                  onTap: _resetPassword,
                                  child: AppText(
                                    'Forgot password?',
                                    style: TextStyle(
                                      fontSize: Gold.t11,
                                      color: Ink.violetDeep,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: Space.s20),
                            LiquidButton(
                              label: 'Sign In',
                              busy: _busy,
                              onPressed: _signIn,
                            ),
                            const OrDivider(),
                            GoogleSignInButton(
                              label: bi(
                                'Continue with Google',
                                'Google மூலம் தொடரவும்',
                              ),
                              busy: _googleBusy,
                              onPressed: _google,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.s20),
                    Reveal(
                      index: 3,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AppText(
                            'New here? ',
                            style: TextStyle(
                              color: Ink.muted,
                              fontSize: Gold.t13,
                            ),
                          ),
                          GestureDetector(
                            onTap: _busy
                                ? null
                                : () => push(context, const SignupScreen()),
                            child: AppText(
                              'Create Account',
                              style: TextStyle(
                                color: Ink.violetDeep,
                                fontWeight: FontWeight.w700,
                                fontSize: Gold.t13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Main shell
// -----------------------------------------------------------------------------

// =============================================================================
//  RANCH COLLABORATION, TASKS & NOTIFICATIONS
// =============================================================================

/// Notifications are shared with family members who may use another
/// language, so the text is saved in English with its Tamil wording beside
/// it, and each phone shows it in its own language.
Future<void> addRanchNotification({
  required String title,
  required String message,
  String titleTa = '',
  String messageTa = '',
  String type = 'info',
  String targetUser = '',
  String sourceId = '',
  bool localOnly = false,
  Map<String, dynamic> extra = const {},
}) async {
  final box = Hive.box('notifications');
  if (sourceId.isNotEmpty &&
      box.values.whereType<Map>().any(
        (row) => txt(asMap(row), 'sourceId') == sourceId,
      )) {
    return;
  }
  await box.add({
    'title': title,
    'message': message,
    if (titleTa.isNotEmpty) 'titleTa': titleTa,
    if (messageTa.isNotEmpty) 'messageTa': messageTa,
    'type': type,
    'targetUser': targetUser,
    'sourceId': sourceId,
    'readBy': <String>[],
    'date': todayDate(),
    'time': currentTime(),
    'createdAt': DateTime.now().toIso8601String(),
    'addedBy': currentUserName(),
    'createdByUid': firebaseReady
        ? FirebaseAuth.instance.currentUser?.uid ?? ''
        : '',
    // Personal social activity (a new follower) stays on this device and is
    // never shared with the ranch.
    if (localOnly) ...{'localOnly': true, 'pendingUpload': false},
    ...extra,
  });
}

/// A notification's title or message in the current app language.
String notificationText(Map<String, dynamic> row, String field) {
  final tamil = txt(row, '${field}Ta');
  return ui(tamilUi && tamil.isNotEmpty ? tamil : txt(row, field));
}

class RanchNotificationService {
  const RanchNotificationService._();
  static Timer? _timer;
  static StreamSubscription<BoxEvent>? _arrivals;

  static void start() {
    _timer?.cancel();
    _tick();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    _arrivals?.cancel();
    _arrivals = Hive.box('notifications').watch().listen(_chimeIfNew);
  }

  /// A soft chime when a notification meant for this person arrives: one
  /// from a family member (via sync), a join request or the daily reminder.
  /// Notes this person creates by their own action stay silent; the action
  /// already confirmed itself.
  static void _chimeIfNew(BoxEvent event) {
    if (event.deleted || event.value is! Map) return;
    final row = asMap(event.value);
    final created = DateTime.tryParse(txt(row, 'createdAt'));
    if (created == null ||
        DateTime.now().difference(created) > const Duration(minutes: 2)) {
      return;
    }
    final me = currentUserName();
    final fromSomeoneElse = txt(row, 'addedBy') != me;
    final prompt = const {
      'join',
      'reminder',
      'follow',
      'unfollow',
      'message',
    }.contains(txt(row, 'type'));
    if ((fromSomeoneElse || prompt) &&
        notificationForMe(row, me) &&
        !notificationRead(row)) {
      UiSound.play(UiSoundKind.notification);
    }
  }

  static Future<void> _tick() async {
    await _checkDailyReminder();
    if (!CloudSyncService.ready || !canManageRanch) return;
    try {
      final pending = await RanchAccessService.ranchRef(
        ranchId(),
      ).collection('join_requests').where('status', isEqualTo: 'pending').get();
      for (final request in pending.docs) {
        final data = request.data();
        final name = txt(data, 'name', 'A member');
        await addRanchNotification(
          title: 'New ranch join request',
          titleTa: 'புதிய தொழுவச் சேர்க்கைக் கோரிக்கை',
          message: '$name wants to join ${farmName()}.',
          messageTa: '$name ${farmName()}-இல் சேர விரும்புகிறார்.',
          type: 'join',
          targetUser: currentUserName(),
          sourceId: 'join-${request.id}',
        );
      }
    } catch (_) {}
  }

  static Future<void> _checkDailyReminder() async {
    if (!Hive.isBoxOpen('notifications') || currentUserName().isEmpty) return;
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    final date =
        '${yesterday.year}-${two(yesterday.month)}-${two(yesterday.day)}';
    final mine = <Map<String, dynamic>>[
      for (final name in const [
        'milk_records',
        'food_records',
        'stock_records',
        'expense_records',
        'doctor_records',
      ])
        for (final row in Hive.box(name).values.whereType<Map>())
          if (txt(asMap(row), 'date') == date &&
              txt(asMap(row), 'addedBy') == currentUserName())
            Map<String, dynamic>.from(row),
    ];
    if (mine.isEmpty) return;
    mine.sort((a, b) => txt(a, 'time').compareTo(txt(b, 'time')));
    final reminderTime = txt(mine.first, 'time');
    final parts = reminderTime.split(':');
    if (parts.length < 2) return;
    final dueMinutes =
        (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
    final nowMinutes = now.hour * 60 + now.minute;
    if (nowMinutes < dueMinutes || nowMinutes > dueMinutes + 4) return;
    await addRanchNotification(
      title: 'Daily data entry reminder',
      titleTa: 'தினசரி பதிவுக்கான நினைவூட்டல்',
      message:
          'Yesterday you entered ranch data at $reminderTime. Today’s entry is due now.',
      messageTa:
          'நேற்று $reminderTime-க்குப் பதிவு செய்தீர்கள். இன்றைய பதிவு இப்போது செய்ய வேண்டும்.',
      type: 'reminder',
      targetUser: currentUserName(),
      sourceId: 'daily-${todayDate()}-${currentUserName()}',
    );
  }
}

List<Map<String, dynamic>> visibleNotifications() {
  final me = currentUserName();
  final rows = Hive.box('notifications').values
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => notificationForMe(e, me))
      .toList();
  rows.sort((a, b) => txt(b, 'createdAt').compareTo(txt(a, 'createdAt')));
  return rows;
}

/// Ranch-wide notifications are for the other members: the author of a chat
/// message or task update must not be alerted about their own action. Rows
/// addressed to this member explicitly (reminders, join requests) still show.
bool notificationForMe(Map<String, dynamic> row, String me) {
  if (row['localOnly'] == true) return true;
  final target = txt(row, 'targetUser');
  if (target.isNotEmpty) return target == me;
  final uid = firebaseReady ? FirebaseAuth.instance.currentUser?.uid ?? '' : '';
  final byUid = txt(row, 'createdByUid');
  if (uid.isNotEmpty && byUid.isNotEmpty) return byUid != uid;
  return txt(row, 'addedBy') != me;
}

bool notificationRead(Map<String, dynamic> row) =>
    (row['readBy'] is List ? List.from(row['readBy']) : const []).contains(
      currentUserName(),
    );

class RanchNotificationButton extends StatelessWidget {
  const RanchNotificationButton({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Box<dynamic>>(
    valueListenable: Hive.box('notifications').listenable(),
    builder: (_, _, _) {
      final count = visibleNotifications()
          .where((n) => !notificationRead(n))
          .length;
      return IconButton(
        tooltip: 'Notifications',
        onPressed: () async {
          await _browserRuntime.requestNotificationPermission();
          if (context.mounted) {
            await push(context, const NotificationHistoryScreen());
          }
        },
        icon: Badge(
          isLabelVisible: count > 0,
          label: AppText('$count'),
          child: const Icon(CupertinoIcons.bell, size: 26),
        ),
      );
    },
  );
}

class RanchChatScreen extends StatefulWidget {
  const RanchChatScreen({super.key});
  @override
  State<RanchChatScreen> createState() => _RanchChatScreenState();
}

class _RanchChatScreenState extends State<RanchChatScreen> {
  final _message = TextEditingController();
  bool _sending = false;
  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final value = _message.text.trim();
    // A quick second tap on send must not duplicate the message.
    if (value.isEmpty || _sending) return;
    _sending = true;
    try {
      await _sendValue(value);
    } finally {
      _sending = false;
    }
  }

  Future<void> _sendValue(String value) async {
    final messageId = 'message_${DateTime.now().microsecondsSinceEpoch}';
    await Hive.box('ranch_messages').add({
      'messageId': messageId,
      'text': value,
      'mentions': mentionSelections[_message] ?? const [],
      'sender': currentUserName(),
      'date': todayDate(),
      'time': currentTime(),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
    AutoSyncService.scheduleSync(reason: 'chat message');
    await addRanchNotification(
      title: '${currentUserName()} sent a message',
      titleTa: '${currentUserName()} செய்தி அனுப்பினார்',
      message: value,
      type: 'chat',
      sourceId: messageId,
    );
    if (_message.text.trim() == value) _message.clear();
    mentionSelections[_message] = const [];
  }

  Future<void> _deleteMessage(dynamic key, Map<String, dynamic> message) async {
    if (!canManageRanch) throw StateError('Admin permission required');
    final cloudId = txt(message, 'cloudId');
    if (CloudSyncService.ready && cloudId.isNotEmpty) {
      await CloudSyncService.ranch
          .collection('ranch_messages')
          .doc(cloudId)
          .delete();
    }
    AutoSyncService.beginRemoteWrite();
    try {
      await Hive.box('ranch_messages').delete(key);
    } finally {
      AutoSyncService.endRemoteWrite();
    }
  }

  Future<void> _sendVoice(Uint8List waveBytes, int durationSeconds) async {
    if (!CloudSyncService.ready) {
      throw StateError('Voice messages need an internet connection');
    }
    // Firestore documents are limited to 1 MiB. Keeping the WAV below 700 KB
    // leaves safe room for base64 expansion and the rest of the message data.
    if (waveBytes.lengthInBytes > 700000) {
      throw StateError('Voice message is too long');
    }
    final messageId = 'message_${DateTime.now().microsecondsSinceEpoch}';
    await Hive.box('ranch_messages').add({
      'messageId': messageId,
      'messageType': 'voice',
      'text': 'Voice message',
      'audioData': base64Encode(waveBytes),
      'audioByteLength': waveBytes.lengthInBytes,
      'audioDuration': durationSeconds,
      'sender': currentUserName(),
      'date': todayDate(),
      'time': currentTime(),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    });
    AutoSyncService.scheduleSync(reason: 'voice message');
    await addRanchNotification(
      title: '${currentUserName()} sent a voice message',
      titleTa: '${currentUserName()} குரல் செய்தி அனுப்பினார்',
      message: voiceDurationLabel(durationSeconds),
      type: 'chat',
      sourceId: messageId,
    );
  }

  Future<void> _toggleTask(dynamic key, Map<String, dynamic> task) async {
    if (txt(task, 'assignee') != currentUserName() && !canManageRanch) return;
    task = Map<String, dynamic>.from(task)..remove('_key');
    final completed = task['completed'] != true;
    task['completed'] = completed;
    task['completedAt'] = completed ? DateTime.now().toIso8601String() : '';
    task['completedBy'] = completed ? currentUserName() : '';
    await Hive.box('ranch_tasks').put(key, task);
    AutoSyncService.scheduleSync(reason: 'task status');
    if (completed) {
      await Hive.box('ranch_messages').add({
        'messageId': 'message_${DateTime.now().microsecondsSinceEpoch}',
        'text': '✅ Task completed: ${txt(task, 'title')}',
        'sender': currentUserName(),
        'taskId': txt(task, 'taskId'),
        'eventType': 'completed',
        'date': todayDate(),
        'time': currentTime(),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      });
      await addRanchNotification(
        title: 'Task completed',
        titleTa: 'வேலை முடிந்தது',
        message: '${txt(task, 'title')} • ${currentUserName()}',
        type: 'task',
        targetUser: txt(task, 'assignedBy'),
        sourceId: '${txt(task, 'taskId')}-done',
      );
    }
  }

  @override
  Widget build(BuildContext context) => _ConversationView(
    message: _message,
    onSend: _send,
    onToggle: _toggleTask,
    onDelete: _deleteMessage,
    onSendVoice: _sendVoice,
  );
}

class NotificationHistoryScreen extends StatelessWidget {
  const NotificationHistoryScreen({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Box<dynamic>>(
    valueListenable: Hive.box('notifications').listenable(),
    builder: (_, box, _) {
      final entries =
          box.toMap().entries.where((e) {
            final r = asMap(e.value);
            return notificationForMe(r, currentUserName());
          }).toList()..sort(
            (a, b) => txt(
              asMap(b.value),
              'createdAt',
            ).compareTo(txt(asMap(a.value), 'createdAt')),
          );
      return Scaffold(
        appBar: AppBar(
          title: const AppText('Notifications'),
          leading: const _BackButton(),
          actions: [
            TextButton(
              onPressed: () async {
                for (final e in entries) {
                  final r = asMap(e.value);
                  final read = List<String>.from(
                    r['readBy'] is List ? r['readBy'] : [],
                  );
                  if (!read.contains(currentUserName())) {
                    read.add(currentUserName());
                    r['readBy'] = read;
                    await box.put(e.key, r);
                  }
                }
              },
              child: const AppText('Mark all read'),
            ),
          ],
        ),
        body: Shell(
          maxWidth: Gold.wideContentWidth,
          child: entries.isEmpty
              ? const Center(
                  child: EmptyNote(
                    icon: CupertinoIcons.bell,
                    title: 'No notifications',
                    message: '',
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(Space.s20),
                  children: [
                    for (final e in entries)
                      Builder(
                        builder: (_) {
                          final n = asMap(e.value);
                          return Glass(
                            radius: Gold.r21,
                            margin: const EdgeInsets.only(bottom: Space.s12),
                            padding: const EdgeInsets.all(Space.s12),
                            onTap: () async {
                              final read = List<String>.from(
                                n['readBy'] is List ? n['readBy'] : [],
                              );
                              if (!read.contains(currentUserName())) {
                                read.add(currentUserName());
                              }
                              n['readBy'] = read;
                              await box.put(e.key, n);
                              final order = txt(n, 'orderId');
                              if (order.isNotEmpty && context.mounted) {
                                await push(context, OrderScreen(id: order));
                                return;
                              }
                              final peer = txt(n, 'chatPeer');
                              if (peer.isNotEmpty && context.mounted) {
                                await push(
                                  context,
                                  DirectChatScreen(
                                    chatId: DirectChatService.idFor(
                                      signedInUid,
                                      peer,
                                    ),
                                    peer: peer,
                                  ),
                                );
                                return;
                              }
                              if (n['fridge'] == true && context.mounted) {
                                await push(context, const FridgeScreen());
                                return;
                              }
                              final product = txt(n, 'productId');
                              if (product.isNotEmpty && context.mounted) {
                                await push(context, ProductScreen(id: product));
                                return;
                              }
                              final report = txt(n, 'reportId');
                              if (report.isNotEmpty && context.mounted) {
                                await push(
                                  context,
                                  ReportCaseScreen(id: report),
                                );
                                return;
                              }
                              if (n['vimoSupport'] == true && context.mounted) {
                                await push(context, const VimoHelpScreen());
                                return;
                              }
                              final profile = txt(n, 'profileUid');
                              if (profile.isNotEmpty && context.mounted) {
                                await push(
                                  context,
                                  SocialProfileScreen(uid: profile),
                                );
                              }
                            },
                            child: Row(
                              children: [
                                Icon(
                                  notificationRead(n)
                                      ? CupertinoIcons.bell
                                      : CupertinoIcons.bell_fill,
                                  color: notificationRead(n)
                                      ? Ink.faint
                                      : Ink.violetDeep,
                                ),
                                const SizedBox(width: Space.s12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      AppText(
                                        notificationText(n, 'title'),
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: Ink.navy,
                                        ),
                                      ),
                                      AppText(
                                        notificationText(n, 'message'),
                                        style: TextStyle(color: Ink.body),
                                      ),
                                      AppText(
                                        '${txt(n, 'date')} • ${txt(n, 'time')}',
                                        style: TextStyle(
                                          color: Ink.faint,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
        ),
      );
    },
  );
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

bool withinEntryEditWindow(Map<String, dynamic> record, DateTime now) {
  final created = DateTime.tryParse(txt(record, 'createdAt'));
  if (created == null) return false;
  final elapsed = now.difference(created);
  return !elapsed.isNegative && elapsed < const Duration(minutes: 5);
}

const correctableEntryBoxes = {
  'milk_records',
  'stock_records',
  'expense_records',
  'sale_records',
  'doctor_records',
};

bool canCorrectEntry(Map<String, dynamic> record) {
  final uid = firebaseReady ? FirebaseAuth.instance.currentUser?.uid ?? '' : '';
  final device = settingText('deviceId', '');
  final own =
      (uid.isNotEmpty && txt(record, 'createdByUid') == uid) ||
      (device.isNotEmpty && txt(record, 'entryDeviceId') == device) ||
      txt(record, 'addedBy') == currentUserName();
  return canRecordEntries &&
      own &&
      withinEntryEditWindow(record, DateTime.now());
}

bool canAddEntryNote(Map<String, dynamic> record) {
  final uid = firebaseReady ? FirebaseAuth.instance.currentUser?.uid ?? '' : '';
  final device = settingText('deviceId', '');
  return canRecordEntries &&
      (canManageRanch ||
          txt(record, 'addedBy') == currentUserName() ||
          (uid.isNotEmpty && txt(record, 'createdByUid') == uid) ||
          (device.isNotEmpty && txt(record, 'entryDeviceId') == device));
}

Map<String, String> editableEntryFields(
  String boxName,
  Map<String, dynamic> record,
) => <String, String>{
  if (boxName == 'milk_records' ||
      (boxName == 'sale_records' &&
          !{'Cow', 'Calf'}.contains(txt(record, 'type'))))
    'quantity': bi('Quantity', 'அளவு'),
  if (boxName == 'stock_records')
    'quantityKg':
        '${bi('Quantity', 'அளவு')} (${stockUnit(txt(record, 'item'))})',
  if (boxName == 'sale_records')
    'pricePerUnit': bi('Unit price', 'ஒரு அலகின் விலை'),
  if (boxName == 'expense_records' ||
      (boxName == 'stock_records' && txt(record, 'movement') == 'Purchase'))
    'amount': bi('Amount', 'தொகை'),
  if (boxName == 'expense_records') 'name': bi('Name', 'பெயர்'),
  if (boxName == 'sale_records' && txt(record, 'type') == 'Milk')
    'customerName': bi('Customer', 'வாங்குபவர்'),
  if (boxName == 'doctor_records') 'cost': bi('Cost', 'செலவு'),
  if (boxName == 'doctor_records' && txt(record, 'type') != 'Pregnancy')
    'problem': bi('Problem', 'பிரச்சனை'),
  'notes': bi('Notes', 'குறிப்பு'),
};

Future<void> editRecentEntry(
  BuildContext context,
  String boxName,
  dynamic key,
) async {
  final box = Hive.box(boxName);
  final record = asMap(box.get(key));
  if (!canCorrectEntry(record)) {
    snack(
      context,
      tamilUi
          ? 'Edit பண்ணும் 5 நிமிஷம் முடிஞ்சிடுச்சு'
          : 'The five-minute edit time has expired',
    );
    return;
  }
  final labels = editableEntryFields(boxName, record);
  const numeric = {'quantity', 'quantityKg', 'pricePerUnit', 'amount', 'cost'};
  final controllers = {
    for (final field in labels.keys)
      field: TextEditingController(text: '${record[field] ?? ''}'),
  };
  String? error;
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, updateDialog) => AppleAlert(
        shape: const SquircleBorder(radius: Gold.r27),
        backgroundColor: const Color(0xF2FFFFFF),
        title: AppText(tamilUi ? 'பதிவை மாற்று' : 'Edit entry'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in labels.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: controllers[field.key],
                      keyboardType: numeric.contains(field.key)
                          ? const TextInputType.numberWithOptions(decimal: true)
                          : TextInputType.text,
                      decoration: InputDecoration(labelText: field.value),
                    ),
                  ),
                if (error != null)
                  AppText(error!, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const AppText('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final current = asMap(box.get(key));
              if (!canCorrectEntry(current)) {
                updateDialog(
                  () => error = tamilUi
                      ? 'Edit பண்ணும் 5 நிமிஷம் முடிஞ்சிடுச்சு'
                      : 'Edit time expired',
                );
                return;
              }
              for (final field in labels.keys.where(numeric.contains)) {
                if (field == 'pricePerUnit' &&
                    boxName == 'sale_records' &&
                    txt(current, 'type') == 'Milk' &&
                    isOwnUseCustomer(controllers['customerName']?.text ?? '')) {
                  continue;
                }
                final value = double.tryParse(controllers[field]!.text.trim());
                if (value == null ||
                    !value.isFinite ||
                    value < 0 ||
                    (boxName == 'milk_records' &&
                        field == 'quantity' &&
                        !validMilkQuantity(value)) ||
                    ({
                          'quantity',
                          'quantityKg',
                          'pricePerUnit',
                        }.contains(field) &&
                        value == 0)) {
                  updateDialog(
                    () => error = tamilUi
                        ? 'சரியான எண்ணை போடுங்க'
                        : 'Enter a valid value',
                  );
                  return;
                }
              }
              if (boxName == 'stock_records') {
                final quantity = toDouble(controllers['quantityKg']!.text);
                final old = numv(current, 'quantityKg');
                final balance = stockBalance(txt(current, 'item'));
                final newBalance = txt(current, 'movement') == 'Usage'
                    ? balance + old - quantity
                    : balance - old + quantity;
                if (newBalance < 0) {
                  updateDialog(
                    () =>
                        error = tamilUi ? 'Stock போதாது' : 'Insufficient stock',
                  );
                  return;
                }
              }
              if (boxName == 'sale_records' &&
                  txt(current, 'type') == 'Milk' &&
                  toDouble(controllers['quantity']!.text) >
                      availableMilk('Today') + numv(current, 'quantity')) {
                updateDialog(
                  () => error = tamilUi ? 'பால் போதாது' : 'Insufficient milk',
                );
                return;
              }
              Navigator.pop(dialogContext, true);
            },
            child: const AppText('Save'),
          ),
        ],
      ),
    ),
  );
  if (saved == true) {
    final current = asMap(box.get(key));
    if (canCorrectEntry(current)) {
      for (final field in labels.keys) {
        current[field] = numeric.contains(field)
            ? toDouble(controllers[field]!.text)
            : controllers[field]!.text.trim();
      }
      if (boxName == 'sale_records') {
        current['amount'] =
            numv(current, 'quantity') * numv(current, 'pricePerUnit');
        applyMilkSaleUsage(current);
      }
      current['updatedAtMillis'] = DateTime.now().millisecondsSinceEpoch;
      current['pendingUpload'] = true;
      await box.put(key, current);
      AutoSyncService.markDirty(reason: 'entry correction');
    }
  }
  for (final controller in controllers.values) {
    controller.dispose();
  }
}

Future<void> addRecentEntryNote(
  BuildContext context,
  String boxName,
  dynamic key,
) async {
  final box = Hive.box(boxName);
  final record = asMap(box.get(key));
  if (!canAddEntryNote(record)) return;
  final controller = TextEditingController(text: txt(record, 'notes'));
  final note = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AppleAlert(
      shape: const SquircleBorder(radius: Gold.r27),
      backgroundColor: const Color(0xF2FFFFFF),
      title: AppText(tamilUi ? 'Note சேர்க்க' : 'Add note'),
      content: TextField(
        controller: controller,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        maxLength: 1000,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: ui('Note')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const AppText('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
          child: const AppText('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (note == null) return;
  final latest = asMap(box.get(key));
  if (!canAddEntryNote(latest)) return;
  latest['notes'] = note;
  latest['updatedAtMillis'] = DateTime.now().millisecondsSinceEpoch;
  latest['pendingUpload'] = true;
  await box.put(key, latest);
  AutoSyncService.markDirty(reason: 'entry note');
}

class RecentEntryCorrections extends StatefulWidget {
  const RecentEntryCorrections({super.key});

  @override
  State<RecentEntryCorrections> createState() => _RecentEntryCorrectionsState();
}

class _RecentEntryCorrectionsState extends State<RecentEntryCorrections> {
  Timer? timer;
  static const boxes = [
    'milk_records',
    'stock_records',
    'expense_records',
    'sale_records',
    'doctor_records',
  ];

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> editEntry(String boxName, dynamic key) async {
    final box = Hive.box(boxName);
    final record = asMap(box.get(key));
    if (!canCorrectEntry(record)) return;
    final labels = editableEntryFields(boxName, record);
    const numeric = {
      'quantity',
      'quantityKg',
      'pricePerUnit',
      'amount',
      'cost',
    };
    final controllers = {
      for (final field in labels.keys)
        field: TextEditingController(text: '${record[field] ?? ''}'),
    };
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AppleAlert(
          title: const AppText('Edit entry'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final field in labels.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: controllers[field.key],
                        keyboardType: numeric.contains(field.key)
                            ? const TextInputType.numberWithOptions(
                                decimal: true,
                              )
                            : TextInputType.text,
                        decoration: InputDecoration(labelText: field.value),
                      ),
                    ),
                  if (error != null)
                    AppText(error!, style: const TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const AppText('Cancel'),
            ),
            TextButton(
              onPressed: () {
                final current = asMap(box.get(key));
                if (!canCorrectEntry(current)) {
                  updateDialog(
                    () => error = bi(
                      'Edit time expired',
                      '5 நிமிடங்கள் முடிந்தது',
                    ),
                  );
                  return;
                }
                for (final field in labels.keys.where(numeric.contains)) {
                  if (field == 'pricePerUnit' &&
                      boxName == 'sale_records' &&
                      txt(current, 'type') == 'Milk' &&
                      isOwnUseCustomer(
                        controllers['customerName']?.text ?? '',
                      )) {
                    continue;
                  }
                  final value = double.tryParse(
                    controllers[field]!.text.trim(),
                  );
                  if (value == null ||
                      !value.isFinite ||
                      value < 0 ||
                      ({
                            'quantity',
                            'quantityKg',
                            'pricePerUnit',
                          }.contains(field) &&
                          value == 0)) {
                    updateDialog(
                      () => error = bi(
                        'Enter a valid value',
                        'சரியான அளவை உள்ளிடவும்',
                      ),
                    );
                    return;
                  }
                }
                if (boxName == 'stock_records') {
                  final quantity = toDouble(controllers['quantityKg']!.text);
                  final old = numv(current, 'quantityKg');
                  final balance = stockBalance(txt(current, 'item'));
                  final newBalance = txt(current, 'movement') == 'Usage'
                      ? balance + old - quantity
                      : balance - old + quantity;
                  if (newBalance < 0) {
                    updateDialog(
                      () =>
                          error = bi('Insufficient stock', 'இருப்பு போதவில்லை'),
                    );
                    return;
                  }
                }
                if (boxName == 'sale_records' &&
                    txt(current, 'type') == 'Milk' &&
                    toDouble(controllers['quantity']!.text) >
                        availableMilk('Today') + numv(current, 'quantity')) {
                  updateDialog(
                    () => error = bi(
                      'Insufficient milk',
                      'பால் இருப்பு போதவில்லை',
                    ),
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const AppText('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final current = asMap(box.get(key));
      if (canCorrectEntry(current)) {
        for (final field in labels.keys) {
          current[field] = numeric.contains(field)
              ? toDouble(controllers[field]!.text)
              : controllers[field]!.text.trim();
        }
        if (boxName == 'sale_records') {
          current['amount'] =
              numv(current, 'quantity') * numv(current, 'pricePerUnit');
          applyMilkSaleUsage(current);
        }
        current['updatedAtMillis'] = DateTime.now().millisecondsSinceEpoch;
        current['pendingUpload'] = true;
        await box.put(key, current);
        AutoSyncService.markDirty(reason: 'entry correction');
      }
    }
    for (final controller in controllers.values) {
      controller.dispose();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final entries =
        <Map<String, dynamic>>[
          for (final boxName in boxes)
            for (final entry in Hive.box(boxName).toMap().entries)
              if (entry.value is Map && canCorrectEntry(asMap(entry.value)))
                {...asMap(entry.value), '_box': boxName, '_key': entry.key},
        ]..sort(
          (left, right) =>
              txt(right, 'createdAt').compareTo(txt(left, 'createdAt')),
        );
    return FormPage(
      title: tamilUi ? 'சமீபத்திய பதிவுகள்' : 'Recent entries',
      children: [
        if (entries.isEmpty)
          AppText(bi('No editable entries', 'திருத்தக்கூடிய பதிவுகள் இல்லை')),
        for (final record in entries)
          Card(
            child: ListTile(
              title: AppText(
                txt(
                  record,
                  'cow',
                  txt(
                    record,
                    'item',
                    txt(
                      record,
                      'customerName',
                      txt(record, 'name', txt(record, 'animal', 'Entry')),
                    ),
                  ),
                ),
              ),
              subtitle: AppText(
                '${txt(record, 'date')} ${txt(record, 'time')}',
              ),
              trailing: const Icon(CupertinoIcons.pencil),
              onTap: () => editEntry(txt(record, '_box'), record['_key']),
            ),
          ),
      ],
    );
  }
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;
  final List<int> _tabHistory = [];

  /// Tabs whose list is scrolled away from the top, and whether the visible
  /// one is, which shows the scroll edge effect under the title bar.
  final Set<int> _scrolledTabs = {};
  final ValueNotifier<bool> _topEdge = ValueNotifier<bool>(false);
  StreamSubscription<BoxEvent>? _languageChanges;
  StreamSubscription<User?>? _accounts;
  @override
  void initState() {
    super.initState();
    vendorRouteRequest.addListener(_showVendorForRoute);
    SocialActivityService.start();
    unawaited(remindFridgeMilk());
    // Once an account exists on this phone, ask for location (Market).
    if (firebaseReady) {
      _accounts = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user == null || !mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            unawaited(MarketLocation.askAfterSignUp(context, user));
          }
        });
      });
    }
    _languageChanges = Hive.box('settings').watch().listen((event) {
      // Sync writes status and queue metadata frequently. Rebuilding the whole
      // shell for those writes tears down/recreates Firestore UI listeners and
      // can overwhelm the watch stream while a record is being acknowledged.
      if (mounted &&
          const {
            'languageMode',
            'purposeProfiles',
            'usernameProfiles',
            'currentUser',
            'currentRole',
            'farmName',
            'appName',
            'ranchId',
          }.contains(event.key)) {
        setState(() {
          if (event.key == 'purposeProfiles') {
            _tab = 0;
            _tabHistory.clear();
          }
        });
      }
    });
  }

  /// "Start route" on a route map opens the Vendor ride.
  void _showVendorForRoute() {
    if (vendorRouteRequest.value == null || !mounted) return;
    final index = navigationOrder().indexOf('Vendor');
    if (index < 0 || index == _tab) return;
    setState(() {
      _tabHistory.add(_tab);
      VoicePlayback.stopAll();
      _tab = index;
    });
    vendorWorkspaceRevision.value++;
  }

  @override
  void dispose() {
    vendorRouteRequest.removeListener(_showVendorForRoute);
    _languageChanges?.cancel();
    _accounts?.cancel();
    _topEdge.dispose();
    super.dispose();
  }

  void _openCard(String type) {
    switch (type) {
      case 'cows':
        push(context, const AnimalsScreen(initialTab: 0, standalone: true));
        break;
      case 'calves':
        push(context, const AnimalsScreen(initialTab: 1, standalone: true));
        break;
      case 'milk':
        push(
          context,
          const RecordListScreen(title: 'Milk Details', recordType: 'milk'),
        );
        break;
      case 'sell':
        push(context, const SellScreen());
        break;
      case 'stock':
        push(context, const SellScreen(initialSection: 1));
        break;
      case 'reports':
        push(context, const SellScreen(initialSection: 2));
        break;
      case 'pregnant':
        push(context, const PregnantCowsScreen());
        break;
      default:
        push(
          context,
          const RecordListScreen(
            title: 'Expense Details',
            recordType: 'expense',
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!purposeChosen) return const PreferencesScreen(onboarding: true);
    final order = navigationOrder();
    // Until the account belongs to a ranch, the Ranch tab offers to create
    // one or join with an existing Ranch ID.
    final needsRanch = firebaseReady && !vimoPreviewMode && ranchId().isEmpty;
    final pageMap = <String, Widget>{
      'Ranch': needsRanch
          ? const RanchSetupPrompt()
          : RanchWorkspace(onOpenCard: _openCard),
      'Vendor': const VendorWorkspace(),
      'Social': const SocialScreen(),
      'Chat': const CommunityChatsScreen(),
      'Reports': const VendorOnlyReports(),
      'Profile': const SocialProfileScreen(),
      'Nearby': const MarketLocationGate(child: NearbyScreen()),
    };
    final items = <String, _NavItem>{
      for (final id in businessTabs)
        id: _NavItem(id, navLabel(id), navIcon(id), switch (id) {
          'Ranch' => CupertinoIcons.house,
          'Vendor' =>
            milkShopMode ? Icons.storefront_outlined : CupertinoIcons.drop,
          'Nearby' => CupertinoIcons.bag,
          'Reports' => CupertinoIcons.chart_bar,
          'Social' => CupertinoIcons.globe,
          'Chat' => CupertinoIcons.chat_bubble_2,
          _ => CupertinoIcons.person,
        }),
    };
    final pages = order.map((id) => pageMap[id]!).toList();
    final navItems = order.map((id) => items[id]!).toList();
    final tab = _tab.clamp(0, pages.length - 1);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _tabHistory.isNotEmpty) {
          VoicePlayback.stopAll();
          setState(() => _tab = _tabHistory.removeLast());
          vendorWorkspaceRevision.value++;
        }
      },
      child: Scaffold(
        // Content runs on beneath the floating tab bar so the bar's Liquid
        // Glass has something to refract; tab pages pad their lists by the
        // bar height that the Scaffold reports through MediaQuery.
        extendBody: true,
        backgroundColor: Ink.canvasTop,
        floatingActionButtonAnimator: const _GlassFabAnimator(),
        floatingActionButtonLocation: const _ColumnFabLocation(),
        appBar: AppBar(
          toolbarHeight: 60,
          leadingWidth: 64,
          // iOS 26 bars draw no background or hairline of their own; the
          // scroll edge effect below separates the title from content.
          backgroundColor: Ink.canvasTop,
          scrolledUnderElevation: 0,
          // On the Profile tab the page itself is the profile.
          automaticallyImplyLeading: false,
          leading: order[tab] == 'Profile'
              ? null
              : Semantics(
                  button: true,
                  label: bi('Profile', 'ப்ரொஃபைல்'),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => push(context, const SocialProfileScreen()),
                    child: const Padding(
                      padding: EdgeInsets.only(left: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: CurrentProfileAvatar(radius: 23),
                      ),
                    ),
                  ),
                ),
          title: Text(
            order[tab] == 'Social'
                ? bi('VIMO People', 'VIMO மக்கள்')
                : order[tab] == 'Ranch' || order[tab] == 'Profile'
                ? '${appName()} ${navLabel(order[tab])}'
                : navLabel(order[tab]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: Ink.navy,
            ),
          ),
          actions: [
            if (order[tab] == 'Ranch' && ranchId().isNotEmpty)
              IconButton(
                tooltip: bi('Ranch Settings', 'தொழுவ அமைப்புகள்'),
                icon: const Icon(CupertinoIcons.house),
                onPressed: () => push(context, const RanchSettingsScreen()),
              ),
            // Chat is offered here only when it is not already a tab.
            if (order[tab] == 'Social' && !order.contains('Chat'))
              IconButton(
                tooltip: ui('Chat'),
                icon: const Icon(CupertinoIcons.chat_bubble_2),
                onPressed: () => push(context, const CommunityChatsScreen()),
              ),
            if (order[tab] == 'Social' || order[tab] == 'Chat')
              IconButton(
                tooltip: ui('Search'),
                icon: const Icon(CupertinoIcons.search, size: 26),
                onPressed: () => push(context, const CommunitySearchScreen()),
              ),
            // Settings sits beside the bell on every tab, one tap away.
            IconButton(
              tooltip: ui('Settings'),
              icon: const Icon(CupertinoIcons.gear),
              onPressed: () => push(context, const SettingsScreen()),
            ),
            const RanchNotificationButton(),
          ],
        ),
        // Hidden tabs keep their state but stop their animations, so looping
        // cards on one tab never tick (or warm the phone) behind another.
        body: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0 && n.metrics.axis == Axis.vertical) {
              final scrolled =
                  n.metrics.pixels > n.metrics.minScrollExtent + .5;
              if (scrolled) {
                _scrolledTabs.add(tab);
              } else {
                _scrolledTabs.remove(tab);
              }
              _topEdge.value = scrolled;
            }
            return false;
          },
          child: Stack(
            children: [
              IndexedStack(
                index: tab,
                children: [
                  for (var i = 0; i < pages.length; i++)
                    TickerMode(
                      enabled: i == tab,
                      child: _TabEntrance(active: i == tab, child: pages[i]),
                    ),
                ],
              ),
              _ScrollEdgeEffect(visible: _topEdge),
              // "Someone added you as their milk customer" and nearby milk
              // requests — answer here.
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [LinkRequestBanner(), MarketRequestBanner()],
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : order[tab] == 'Chat' ||
                  order[tab] == 'Vendor' ||
                  order[tab] == 'Reports' ||
                  order[tab] == 'Profile' ||
                  (order[tab] != 'Social' && !canRecordEntries)
            ? null
            : _GlassAddButton(
                onPressed: () => showWorkspaceAdd(context, order[tab]),
              ),
        // Like the iOS 26 tab bar: it floats just above the home indicator,
        // not a whole safe area plus a margin above it.
        bottomNavigationBar: Padding(
          padding: EdgeInsets.fromLTRB(
            Space.s20,
            0,
            Space.s20,
            floatingBarBottomGap(MediaQuery.viewPaddingOf(context).bottom),
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Gold.contentWidth + Space.s88,
              ),
              child: _NavBar(
                index: tab,
                items: navItems,
                onChanged: (i) => setState(() {
                  if (i != _tab) {
                    _tabHistory.add(_tab);
                    VoicePlayback.stopAll();
                    _tab = i;
                    _topEdge.value = _scrolledTabs.contains(i);
                    vendorWorkspaceRevision.value++;
                  }
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tab page settles in when it is chosen: a quick fade with a short rise,
/// so switching tabs reads as moving to a place rather than a cut. The page
/// keeps its state and scroll position. Reduce Motion switches instantly.
class _TabEntrance extends StatefulWidget {
  final bool active;
  final Widget child;
  const _TabEntrance({required this.active, required this.child});

  @override
  State<_TabEntrance> createState() => _TabEntranceState();
}

class _TabEntranceState extends State<_TabEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Motion.settle,
  );

  @override
  void didUpdateWidget(_TabEntrance old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active && !Motion.reduced(context)) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _t,
    child: AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 10 * (1 - _t.value)),
        child: child,
      ),
      child: widget.child,
    ),
  );
}

/// The scroll edge effect under the title bar: once content scrolls, it
/// dissolves into the background over a short band instead of being cut off
/// by a hard line, which keeps the title legible without a divider.
class _ScrollEdgeEffect extends StatelessWidget {
  final ValueListenable<bool> visible;
  const _ScrollEdgeEffect({required this.visible});

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 0,
    right: 0,
    height: Space.s20,
    child: IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (context, shown, child) => AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: child,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Ink.canvasTop,
                Ink.canvasTop.withValues(alpha: .72),
                Ink.canvasTop.withValues(alpha: 0),
              ],
              stops: const [0, .4, 1],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The floating Add button. It is the main action on the tab, so it is the
/// one piece of glass that carries the app tint (Apple's prominent glass);
/// everything else in the functional layer stays neutral.
class _GlassAddButton extends StatelessWidget {
  final VoidCallback onPressed;
  const _GlassAddButton({required this.onPressed});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: ui('Add'),
    onTap: onPressed,
    excludeSemantics: true,
    child: SizedBox.square(
      dimension: 56,
      child: LiquidGlass(
        radius: 28,
        tint: Ink.tint.withValues(alpha: .88),
        flex: .08,
        onTap: onPressed,
        child: const Center(
          child: Icon(CupertinoIcons.plus, color: Colors.white, size: 26),
        ),
      ),
    ),
  );
}

/// Space under a floating bottom bar. With a home indicator (bottom inset)
/// the bar sits a little inside the inset, as iOS 26 tab bars do; without
/// one it keeps a 12 pt margin.
double floatingBarBottomGap(double bottomInset) =>
    bottomInset > 0 ? math.max(Space.s12, bottomInset - Space.s12) : Space.s12;

/// The Add button belongs to the content it adds to. On a phone it sits at
/// the trailing edge as usual; on a wide window, where content is a centred
/// column, it moves in beside that column instead of the far window edge.
class _ColumnFabLocation extends FloatingActionButtonLocation {
  const _ColumnFabLocation();

  /// Half the widest tab column ([Shell] default) plus the gap beside it.
  static const double _columnHalf = (Gold.contentWidth + Space.s56) / 2;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) {
    final standard = FloatingActionButtonLocation.endFloat.getOffset(geometry);
    final width = geometry.scaffoldSize.width;
    final beside = width / 2 + _columnHalf + Space.s16;
    if (width < 720 || beside > standard.dx) return standard;
    return Offset(beside, standard.dy);
  }
}

/// Shows and hides the Add button between tabs with a scale and fade only;
/// Material's default animator also spins it, which iOS never does.
class _GlassFabAnimator extends FloatingActionButtonAnimator {
  const _GlassFabAnimator();

  @override
  Offset getOffset({
    required Offset begin,
    required Offset end,
    required double progress,
  }) => FloatingActionButtonAnimator.scaling.getOffset(
    begin: begin,
    end: end,
    progress: progress,
  );

  @override
  Animation<double> getScaleAnimation({required Animation<double> parent}) =>
      FloatingActionButtonAnimator.scaling.getScaleAnimation(parent: parent);

  @override
  Animation<double> getRotationAnimation({required Animation<double> parent}) =>
      const AlwaysStoppedAnimation<double>(1);

  @override
  double getAnimationRestart(double previousValue) =>
      FloatingActionButtonAnimator.scaling.getAnimationRestart(previousValue);
}

/// The iOS tab bar: a floating Liquid Glass capsule. Symbols and single-word
/// labels are monochrome; the selected tab takes the app tint over a lens
/// that glides between tabs on a spring, stretching slightly while it moves.
/// As on iOS 26, a finger can also slide along the bar to scrub the lens to
/// another tab. Reduce Motion moves the lens without the spring or stretch.
class _NavBar extends StatefulWidget {
  final int index;
  final List<_NavItem> items;
  final ValueChanged<int> onChanged;

  const _NavBar({
    required this.index,
    required this.items,
    required this.onChanged,
  });

  @override
  State<_NavBar> createState() => _NavBarState();
}

class _NavBarState extends State<_NavBar> with SingleTickerProviderStateMixin {
  late final AnimationController _lens = AnimationController.unbounded(
    vsync: this,
    value: _selected.toDouble(),
  );
  double _cell = 0;
  int? _scrub;
  bool _held = false;

  int get _selected => widget.index.clamp(0, widget.items.length - 1);

  @override
  void didUpdateWidget(covariant _NavBar old) {
    super.didUpdateWidget(old);
    if (_scrub == null) _glide(_selected);
  }

  void _glide(int target) {
    if (_lens.value == target && !_lens.isAnimating) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _lens.value = target.toDouble();
      return;
    }
    _lens.animateWith(
      SpringSimulation(
        glassSpring,
        _lens.value,
        target.toDouble(),
        _lens.velocity,
      ),
    );
  }

  void _select(int i) {
    if (i != _selected) selectionFeedback();
    widget.onChanged(i);
    _glide(i);
  }

  double _positionAt(double dx) => _cell <= 0
      ? _lens.value
      : (dx / _cell - .5).clamp(0.0, widget.items.length - 1.0);

  void _scrubTo(double dx) {
    _lens.stop();
    _lens.value = _positionAt(dx);
    final over = _lens.value.round();
    if (over != _scrub) {
      if (_scrub != null) selectionFeedback();
      setState(() => _scrub = over);
    }
  }

  void _endScrub() {
    final target = _scrub;
    setState(() {
      _scrub = null;
      _held = false;
    });
    if (target == null) return;
    if (target != widget.index) widget.onChanged(target);
    _glide(target);
  }

  @override
  void dispose() {
    _lens.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final shown = _scrub ?? _selected;
    return LiquidGlass(
      radius: 34,
      padding: const EdgeInsets.all(5),
      interactive: true,
      flex: .012,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _cell = constraints.maxWidth / widget.items.length;
          return Listener(
            onPointerDown: (_) => setState(() => _held = true),
            onPointerUp: (_) {
              if (_scrub == null) setState(() => _held = false);
            },
            onPointerCancel: (_) {
              if (_scrub == null) setState(() => _held = false);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx),
              onHorizontalDragEnd: (_) => _endScrub(),
              onHorizontalDragCancel: _endScrub,
              child: SizedBox(
                height: 58,
                child: Stack(
                  children: [
                    AnimatedBuilder(
                      animation: _lens,
                      builder: (context, _) {
                        // The lens stretches along its travel with speed, like
                        // a drop of liquid, and settles back to the cell size.
                        final stretch = reduce
                            ? 0.0
                            : (_lens.velocity.abs() * .03).clamp(0.0, .2);
                        final width = _cell * (1 + stretch);
                        return Positioned(
                          left: _lens.value * _cell - (width - _cell) / 2,
                          width: width,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: AnimatedScale(
                              scale: _held && !reduce ? 1.04 : 1,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutBack,
                              child: _NavLens(lifted: _held),
                            ),
                          ),
                        );
                      },
                    ),
                    Row(
                      children: [
                        for (int i = 0; i < widget.items.length; i++)
                          Expanded(
                            child: _NavCell(
                              item: widget.items[i],
                              active: shown == i,
                              onTap: () => _select(i),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The selection lens: a soft capsule at rest that brightens into clear glass
/// with a specular edge while a finger holds or drags it.
class _NavLens extends StatelessWidget {
  final bool lifted;
  const _NavLens({required this.lifted});

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
    decoration: ShapeDecoration(
      shape: StadiumBorder(
        side: BorderSide(
          color: lifted
              ? Colors.white.withValues(alpha: Ink.dark ? .28 : .9)
              : Colors.transparent,
          width: .8,
        ),
      ),
      color: lifted
          ? (Ink.dark
                ? Colors.white.withValues(alpha: .18)
                : Colors.white.withValues(alpha: .62))
          : (Ink.dark
                ? Colors.white.withValues(alpha: .12)
                : Colors.black.withValues(alpha: .06)),
      shadows: lifted
          ? [
              BoxShadow(
                color: Colors.black.withValues(alpha: Ink.dark ? .3 : .10),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ]
          : const [],
    ),
  );
}

class _NavItem {
  final String id;
  final String label;
  final IconData? active;
  final IconData? idle;
  const _NavItem(this.id, this.label, this.active, this.idle);
}

/// The chosen tab's symbol gives a small spring pop, like a pressed key
/// returning. Reduce Motion keeps it still.
class _SelectPop extends StatefulWidget {
  final bool active;
  final Widget child;
  const _SelectPop({required this.active, required this.child});

  @override
  State<_SelectPop> createState() => _SelectPopState();
}

class _SelectPopState extends State<_SelectPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  @override
  void didUpdateWidget(_SelectPop old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active && !Motion.reduced(context)) {
      _scale.value = .82;
      _scale.animateWith(SpringSimulation(Motion.momentum, .82, 1, 0));
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _scale,
    builder: (context, child) =>
        Transform.scale(scale: _scale.value, child: child),
    child: widget.child,
  );
}

class _NavCell extends StatelessWidget {
  final _NavItem item;
  final bool active;
  final VoidCallback onTap;

  const _NavCell({
    required this.item,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? Ink.violetDeep : Ink.navy;
    return Semantics(
      button: true,
      selected: active,
      label: item.label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 28,
              child: _SelectPop(
                active: active,
                child: item.id == 'Vendor' && !milkShopMode
                    ? MilkVendorIcon(size: 30, color: color)
                    : item.active == null
                    ? CowHoofIcon(size: 26, color: color)
                    : Icon(
                        active ? item.active : item.idle,
                        size: 24,
                        color: color,
                      ),
              ),
            ),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: .05,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
//  PART 8 — DASHBOARD
// =============================================================================

class DashboardScreen extends StatelessWidget {
  final void Function(String type) onOpenCard;
  const DashboardScreen({super.key, required this.onOpenCard});

  @override
  Widget build(BuildContext context) {
    // One listenable per box the dashboard actually reads, so unrelated writes
    // never trigger a rebuild of the whole screen.
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('animals').listenable(),
      builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
        valueListenable: Hive.box('milk_records').listenable(),
        builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
          valueListenable: Hive.box('sale_records').listenable(),
          builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
            valueListenable: Hive.box('food_records').listenable(),
            builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
              valueListenable: Hive.box('stock_records').listenable(),
              builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
                valueListenable: Hive.box('expense_records').listenable(),
                builder: (_, _, _) => _build(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _build(BuildContext context) {
    final birthday = birthdayHeroAnimal();

    final tiles = <Widget>[
      _StatTile(
        type: 'cows',
        label: 'Cows',
        number: animalsBy('cow').length.toDouble(),
        icon: const CowMark(size: 29),
        ghost: const CowMark(size: Space.s88),
        accent: Ink.violet,
        onTap: onOpenCard,
      ),
      _StatTile(
        type: 'sell',
        label: 'Sell',
        number: saleRows().length.toDouble(),
        icon: Icon(CupertinoIcons.creditcard_fill, size: 29, color: Ink.green),
        ghost: Icon(
          CupertinoIcons.creditcard_fill,
          size: Space.s88,
          color: Ink.green,
        ),
        accent: Ink.green,
        onTap: onOpenCard,
      ),
      _StatTile(
        type: 'calves',
        label: 'Calves',
        number: animalsBy('calf').length.toDouble(),
        icon: CowMark(size: 29, color: Ink.amber),
        ghost: CowMark(size: Space.s88, color: Ink.amber),
        accent: Ink.amber,
        onTap: onOpenCard,
      ),
      _StatTile(
        type: 'stock',
        label: 'Stock',
        number: stockRows().length.toDouble(),
        icon: Icon(CupertinoIcons.cube_box_fill, size: 29, color: Ink.blue),
        ghost: Icon(
          CupertinoIcons.cube_box_fill,
          size: Space.s88,
          color: Ink.blue,
        ),
        accent: Ink.blue,
        onTap: onOpenCard,
      ),
      _StatTile(
        type: 'pregnant',
        label: 'Pregnant Cows',
        number: pregnantCowCount().toDouble(),
        icon: Icon(CupertinoIcons.heart, size: 29, color: Ink.violetDeep),
        ghost: Icon(
          CupertinoIcons.heart,
          size: Space.s88,
          color: Ink.violetDeep,
        ),
        accent: Ink.violetDeep,
        onTap: onOpenCard,
      ),
      _StatTile(
        type: 'reports',
        label: 'Reports',
        // This month's result, not a count that repeats the Sell tile.
        format: money,
        number:
            (reportDetailRows(
              'income',
              'This Month',
            ).fold(0.0, (t, r) => t + numv(r, '_value')) -
            reportDetailRows(
              'expense',
              'This Month',
            ).fold(0.0, (t, r) => t + numv(r, '_value'))),
        icon: Icon(
          CupertinoIcons.chart_bar_alt_fill,
          size: 29,
          color: Ink.amber,
        ),
        ghost: Icon(
          CupertinoIcons.chart_bar_alt_fill,
          size: Space.s88,
          color: Ink.amber,
        ),
        accent: Ink.amber,
        onTap: onOpenCard,
      ),
    ];

    final activity = recentActivities(limit: 4);

    return Shell(
      edgeToEdge: true,
      child: RefreshIndicator.adaptive(
        color: Ink.violetDeep,
        onRefresh: () => _pullToSync(context),
        child: _dashboardList(context, birthday, tiles, activity),
      ),
    );
  }

  /// Pull to refresh asks for a sync now and says how it went.
  static Future<void> _pullToSync(BuildContext context) async {
    try {
      await AutoSyncService.run(reason: 'manual');
      if (context.mounted) {
        snack(
          context,
          bi('Up to date', 'புதுப்பிக்கப்பட்டது'),
          tone: SnackTone.success,
        );
      }
    } catch (error) {
      if (context.mounted) {
        final text = '$error'.replaceFirst('Bad state: ', '');
        snack(context, text, tone: SnackTone.error);
      }
    }
  }

  Widget _dashboardList(
    BuildContext context,
    Map<String, dynamic>? birthday,
    List<Widget> tiles,
    List<Map<String, dynamic>> activity,
  ) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        Space.s20,
        Space.s20,
        Space.s20,
        floatingBarClearance(context, addButton: true),
      ),
      children: [
        if (canManageRanch) ...[
          const PendingJoinRequestsBanner(),
          const SizedBox(height: Space.s12),
        ],
        Reveal(
          index: 0,
          child: birthday == null
              ? const _RanchHero()
              : _BirthdayHero(animal: birthday),
        ),
        const SizedBox(height: Space.s16),
        TodayMilkCard(
          onOpen: () => onOpenCard('milk'),
          onAdd: () => push(context, const AddEntryScreen()),
          onVoice: () => push(context, const VoiceMilkScreen()),
        ),
        const SizedBox(height: Space.s12),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 800 ? 3 : 2;
            return GridView.builder(
              itemCount: tiles.length,
              shrinkWrap: true,
              // Nested: the outer list already clears the tab bar.
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: Space.s12,
                crossAxisSpacing: Space.s12,
                // Fixed chrome plus the label and value lines, which grow
                // with the person's text size.
                mainAxisExtent:
                    72 + 50 * MediaQuery.textScalerOf(context).scale(1),
              ),
              itemBuilder: (_, i) => Reveal(index: 1 + i, child: tiles[i]),
            );
          },
        ),
        if (activity.isNotEmpty) ...[
          const SizedBox(height: Space.s32),
          Reveal(index: 7, child: const SectionTitle(title: 'Recent Activity')),
          Reveal(
            index: 8,
            child: Glass(
              radius: Gold.r27,
              padding: const EdgeInsets.symmetric(
                horizontal: Space.s16,
                vertical: Space.s8,
              ),
              child: Column(
                children: [
                  for (int i = 0; i < activity.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: Space.s16,
                        thickness: 1,
                        color: Ink.violet.withValues(alpha: 0.08),
                      ),
                    _ActivityRow(entry: activity[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class PendingJoinRequestsBanner extends StatelessWidget {
  const PendingJoinRequestsBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final id = ranchId();
    if (!canManageRanch || id.isEmpty) return const SizedBox.shrink();
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: RanchAccessService.ranchRef(
        id,
      ).collection('join_requests').snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Glass(
            radius: Gold.r21,
            padding: const EdgeInsets.all(Space.s12),
            onTap: () => push(context, const FamilyUsersScreen()),
            child: Row(
              children: [
                Icon(CupertinoIcons.exclamationmark_circle, color: Ink.amber),
                SizedBox(width: Space.s12),
                Expanded(
                  child: AppText(
                    'Could not check join requests — tap to retry',
                    style: TextStyle(
                      color: Ink.navy,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        final count =
            snapshot.data?.docs
                .where((doc) => txt(doc.data(), 'status') == 'pending')
                .length ??
            0;
        if (count == 0) return const SizedBox.shrink();
        return Glass(
          radius: Gold.r21,
          padding: const EdgeInsets.all(Space.s12),
          gradient: LinearGradient(
            colors: [
              Ink.violet.withValues(alpha: 0.18),
              Ink.surface.withValues(alpha: 0.80),
            ],
          ),
          onTap: () => push(context, const FamilyUsersScreen()),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.person_badge_plus_fill,
                color: Ink.violetDeep,
              ),
              const SizedBox(width: Space.s12),
              Expanded(
                child: AppText(
                  // Whole sentences, so every language can phrase them.
                  count == 1
                      ? bi(
                          '1 person wants to join your ranch',
                          'ஒருவர் உங்கள் தொழுவத்தில் சேர விரும்புகிறார்',
                        )
                      : bi(
                          '$count people want to join your ranch',
                          '$count பேர் உங்கள் தொழுவத்தில் சேர விரும்புகிறார்கள்',
                        ),
                  style: TextStyle(
                    color: Ink.navy,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              AppText(
                'Review',
                style: TextStyle(
                  color: Ink.violetDeep,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ActivityRow extends StatelessWidget {
  final Map<String, dynamic> entry;
  const _ActivityRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final color = entry['color'] as Color? ?? Ink.violet;
    final boxName = txt(entry, '_box');
    final key = entry['_key'];
    final raw = boxName.isNotEmpty && Hive.isBoxOpen(boxName)
        ? Hive.box(boxName).get(key)
        : null;
    final record = raw is Map ? asMap(raw) : <String, dynamic>{};
    final editable =
        correctableEntryBoxes.contains(boxName) &&
        record.isNotEmpty &&
        canCorrectEntry(record);
    final canNote = record.isNotEmpty && canAddEntryNote(record);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s4),
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: const SquircleBorder(radius: Gold.r13),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(
              entry['icon'] as IconData? ?? CupertinoIcons.circle_fill,
              size: Gold.t21,
              color: color,
            ),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: AppText(
                        '${entry['title']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: Gold.t13,
                          color: Ink.navy,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.s8),
                    AppText(
                      '${entry['value']}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: Gold.t13,
                        color: Ink.navy,
                      ),
                    ),
                  ],
                ),
                AppText(
                  '${entry['sub']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Ink.muted, fontSize: 11),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: tamilUi ? 'பதிவு options' : 'Entry options',
            enabled: canNote,
            padding: EdgeInsets.zero,
            splashRadius: 20,
            elevation: 6,
            color: Ink.sheetCell,
            shape: const SquircleBorder(radius: Gold.r21),
            icon: Icon(
              CupertinoIcons.ellipsis,
              size: 26,
              color: canNote ? Ink.navy : Ink.faint,
            ),
            onSelected: (value) async {
              if (value == 'edit') {
                await editRecentEntry(context, boxName, key);
              } else if (value == 'note') {
                await addRecentEntryNote(context, boxName, key);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'edit',
                enabled: editable,
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.pencil, size: 22),
                    const SizedBox(width: Space.s12),
                    Expanded(
                      child: AppText(
                        editable
                            ? (tamilUi ? 'Edit பண்ணு' : 'Edit entry')
                            : (tamilUi
                                  ? '5 நிமிஷ edit time முடிஞ்சிடுச்சு'
                                  : 'Five-minute edit expired'),
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'note',
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.doc_text, size: 22),
                    const SizedBox(width: Space.s12),
                    AppText(tamilUi ? 'Note சேர்க்க' : 'Add note'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The standard hero: ranch art with the brand lockup and a live sync pill.
class _RanchHero extends StatelessWidget {
  const _RanchHero();

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: Gold.phi,
      child: Container(
        decoration: ShapeDecoration(
          shape: const SquircleBorder(radius: Gold.r34),
          shadows: [
            BoxShadow(
              color: Ink.dark
                  ? Colors.black.withValues(alpha: .5)
                  : Ink.brandRoyal.withValues(alpha: 0.22),
              blurRadius: Space.s32,
              offset: const Offset(0, Space.s16),
            ),
          ],
        ),
        child: ClipPath(
          clipper: const SquircleClipper(Gold.r34),
          child: CustomPaint(
            foregroundPainter: const _GlassSkinPainter(
              radius: Gold.r34,
              strength: 0.85,
              sheen: false,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image(
                  image: heroArtImage,
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  filterQuality: FilterQuality.high,
                  gaplessPlayback: true,
                ),
                // Dark Mode: dim the light line art so the hero never glares.
                if (Ink.dark) const ColoredBox(color: Color(0x52000000)),
                // Legibility wash: opaque on the text side, clear on the art.
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Ink.brandDeep.withValues(alpha: 0.94),
                        Ink.brandRoyal.withValues(alpha: 0.60),
                        Ink.brandRoyal.withValues(alpha: Ink.dark ? .34 : .06),
                      ],
                      stops: const [0.0, Gold.minor, Gold.invPhi],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(Space.s20),
                  // With very large text (or long Tamil lines) on a small
                  // phone the words shrink to fit the card instead of being
                  // cut off.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AppText(
                          farmName(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: Space.s4),
                        const AppText(
                          'Manage. Care. Grow.',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: Gold.t13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: Space.s12),
                        const SyncChip(light: true),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Birthday takeover. Only active animals reach this, so a sold or died animal
/// can never appear here.
class _BirthdayHero extends StatefulWidget {
  final Map<String, dynamic> animal;
  const _BirthdayHero({required this.animal});

  @override
  State<_BirthdayHero> createState() => _BirthdayHeroState();
}

class _BirthdayHeroState extends State<_BirthdayHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 7))
      ..value = .18;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animal = widget.animal;
    final name = txt(animal, 'name');
    final years = birthdayAgeYears(animal);
    final others = birthdayAnimalsToday().length - 1;
    final portrait = animalImage(animal);

    return Pressable(
      radius: Gold.r34,
      onTap: () => push(context, AnimalProfileScreen(animalKey: animal['key'])),
      child: AspectRatio(
        aspectRatio: Gold.phi,
        child: Container(
          decoration: ShapeDecoration(
            shape: const SquircleBorder(radius: Gold.r34),
            shadows: [
              BoxShadow(
                color: Ink.dark
                    ? Colors.black.withValues(alpha: .5)
                    : Ink.brandRoyal.withValues(alpha: 0.26),
                blurRadius: Space.s32,
                offset: const Offset(0, Space.s16),
              ),
            ],
          ),
          child: ClipPath(
            clipper: const SquircleClipper(Gold.r34),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (portrait != null)
                  Image(
                    image: portrait,
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    filterQuality: FilterQuality.high,
                    gaplessPlayback: true,
                  )
                else
                  Image(
                    image: heroArtImage,
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    gaplessPlayback: true,
                  ),
                if (Ink.dark) const ColoredBox(color: Color(0x52000000)),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Ink.brandDeep.withValues(alpha: 0.95),
                        Ink.brandRoyal.withValues(alpha: 0.50),
                        Ink.brandRoyal.withValues(alpha: Ink.dark ? .30 : 0),
                      ],
                      stops: const [0.0, 0.52, 1.0],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _c,
                        builder: (_, _) =>
                            CustomPaint(painter: _ConfettiPainter(_c.value)),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(Space.s20),
                  // With very large text (or long Tamil lines) on a small
                  // phone the words shrink to fit the card instead of being
                  // cut off.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.s12,
                            vertical: Space.s4,
                          ),
                          decoration: ShapeDecoration(
                            shape: const SquircleBorder(radius: Gold.r13),
                            gradient: const LinearGradient(
                              colors: [Ink.goldLight, Ink.goldBase],
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.cake_rounded,
                                size: Gold.t13,
                                color: Ink.brandDeep,
                              ),
                              const SizedBox(width: Space.s4),
                              const AppText(
                                'Happy Birthday!',
                                style: TextStyle(
                                  color: Ink.brandDeep,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: Space.s8),
                        AppText(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                            letterSpacing: -0.5,
                          ),
                        ),
                        AppText(
                          years > 0
                              ? bi(
                                  'Turns $years today',
                                  'இன்று $years வயது ஆகிறது',
                                )
                              : bi(
                                  'Born today \u2022 welcome',
                                  'இன்று பிறந்தது \u2022 வரவேற்கிறோம்',
                                ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: Gold.t13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (others > 0) ...[
                          const SizedBox(height: Space.s8),
                          AppText(
                            others == 1
                                ? '+1 more birthday today'
                                : '+$others more birthdays today',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.86),
                              fontSize: Gold.t11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  final double t;
  const _ConfettiPainter(this.t);

  static const List<Color> _colors = [
    Ink.goldLight,
    Colors.white,
    Ink.rankPurpleLight,
    Ink.rankGreenLight,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint();

    for (int i = 0; i < 21; i++) {
      // Golden-angle placement keeps the drift from forming visible columns.
      final a = i * Gold.goldenAngle;
      final x = ((math.cos(a) * 0.5 + 0.5) * size.width);
      final fall = ((t + i / 21) % 1.0);
      final y = fall * size.height;
      final sway = math.sin((t * 2 + i) * math.pi) * 5;

      paint.color = _colors[i % _colors.length].withValues(
        alpha: 0.62 * (1 - fall).clamp(0.0, 1.0),
      );

      canvas.save();
      canvas.translate(x + sway, y);
      canvas.rotate(a + t * math.pi * 2);
      canvas.drawRect(
        Rect.fromCenter(center: Offset.zero, width: 4, height: 6),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter old) => old.t != t;
}

class _StatTile extends StatelessWidget {
  final String type;
  final String label;
  final double number;
  final String Function(double) format;
  final Widget icon;
  final Widget ghost;
  final Color accent;
  final void Function(String) onTap;

  const _StatTile({
    required this.type,
    required this.label,
    required this.number,
    this.format = _wholeNumber,
    required this.icon,
    required this.ghost,
    required this.accent,
    required this.onTap,
  });

  static String _wholeNumber(double v) => v.round().toString();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${ui(label)} ${format(number)}',
      onTap: type.isEmpty ? null : () => onTap(type),
      excludeSemantics: true,
      child: Glass(
        radius: Gold.r27,
        padding: EdgeInsets.zero,
        onTap: type.isEmpty ? null : () => onTap(type),
        child: Stack(
          children: [
            // Watermark illustration, clipped and anchored to the low corner.
            Positioned(
              right: -Space.s12,
              bottom: -Space.s12,
              child: Opacity(opacity: 0.05, child: ghost),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.s16,
                Space.s16,
                Space.s12,
                Space.s12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: FittedBox(child: icon),
                  ),
                  const Spacer(),
                  AppText(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Gold.t13,
                      color: Ink.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: Space.s2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: CountUpText(
                      value: number,
                      format: format,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                        color: Ink.navy,
                        height: 1.1,
                        letterSpacing: -0.8,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
//  PART 9 — ANIMALS AND RANKING
// =============================================================================

class AnimalsScreen extends StatefulWidget {
  final int initialTab;
  final bool standalone;

  const AnimalsScreen({
    super.key,
    this.initialTab = 0,
    this.standalone = false,
  });

  @override
  State<AnimalsScreen> createState() => _AnimalsScreenState();
}

class _AnimalsScreenState extends State<AnimalsScreen> {
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 1);
  }

  @override
  Widget build(BuildContext context) {
    final body = ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('animals').listenable(),
      builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
        valueListenable: Hive.box('milk_records').listenable(),
        builder: (_, _, _) => _content(context),
      ),
    );

    if (!widget.standalone) return body;

    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        centerTitle: true,
        title: AppText(tamilUi ? 'மாடுகள் மற்றும் கன்றுகள்' : 'Cows & Calves'),
        leading: const _BackButton(),
        actions: [
          if (canEditAnimals)
            IconButton(
              tooltip: ui('Add'),
              icon: Icon(CupertinoIcons.plus, color: Ink.violetDeep),
              onPressed: () => guardedPush(
                context,
                allowed: canEditAnimals,
                message: 'Only admins and editors can add cows or calves',
                page: AddAnimalScreen(type: _tab == 0 ? 'cow' : 'calf'),
              ),
            ),
        ],
      ),
      body: body,
    );
  }

  Widget _content(BuildContext context) {
    final type = _tab == 0 ? 'cow' : 'calf';
    final list = animalsBy(type);
    final isCow = type == 'cow';

    // Rank is only meaningful for cows, and only for the current month.
    final ranked = isCow ? topCowRankings() : const <Map<String, dynamic>>[];
    final rankByName = <String, int>{};
    for (int i = 0; i < ranked.length; i++) {
      rankByName[txt(ranked[i], 'name')] = i + 1;
    }

    final podium = <Map<String, dynamic>>[];
    final rest = <Map<String, dynamic>>[];
    for (final a in list) {
      if (rankByName.containsKey(txt(a, 'name'))) {
        podium.add(a);
      } else {
        rest.add(a);
      }
    }
    podium.sort(
      (a, b) =>
          rankByName[txt(a, 'name')]!.compareTo(rankByName[txt(b, 'name')]!),
    );

    int reveal = 0;

    return Shell(
      edgeToEdge: true,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          Space.s20,
          widget.standalone ? Space.s56 : Space.s20,
          Space.s20,
          floatingBarClearance(context, addButton: true),
        ),
        children: [
          if (!widget.standalone)
            Reveal(
              index: reveal++,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(
                          tamilUi
                              ? 'மாடுகள் மற்றும் கன்றுகள்'
                              : 'Cows & Calves',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            color: Ink.navy,
                            height: 1.1,
                            letterSpacing: -0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.s12),
                  if (canEditAnimals)
                    Glass(
                      radius: Gold.r21,
                      blur: Space.s12,
                      padding: const EdgeInsets.all(Space.s12),
                      elevation: 0.8,
                      onTap: () => guardedPush(
                        context,
                        allowed: canEditAnimals,
                        message:
                            'Only admins and editors can add cows or calves',
                        page: AddAnimalScreen(type: type),
                      ),
                      child: Icon(
                        CupertinoIcons.add,
                        color: Ink.violetDeep,
                        size: Gold.t21,
                      ),
                    ),
                ],
              ),
            ),
          if (!widget.standalone) const SizedBox(height: Space.s20),
          Reveal(
            index: reveal++,
            child: Glass(
              radius: Gold.r27,
              blur: Space.s12,
              padding: const EdgeInsets.all(Space.s4),
              elevation: 0.62,
              child: LiquidSegmentBar(
                labels: tamilUi
                    ? const ['மாடுகள்', 'கன்றுகள்']
                    : const ['Cows', 'Calves'],
                index: _tab,
                onChanged: (value) => setState(() => _tab = value),
              ),
            ),
          ),
          const SizedBox(height: Space.s20),
          if (list.isEmpty)
            Reveal(
              index: reveal++,
              child: EmptyNote(
                icon: CupertinoIcons.add_circled,
                title: tamilUi
                    ? (isCow ? 'மாடுகள் இல்லை' : 'கன்றுகள் இல்லை')
                    : (isCow ? 'No cows yet' : 'No calves yet'),
                message: isCow
                    ? (tamilUi
                          ? 'நிர்வாகி மாட்டை சேர்த்த பிறகு இங்கே காட்டப்படும்.'
                          : 'Add your first cow to start tracking milk, health and ranking.')
                    : (tamilUi
                          ? 'புதிய கன்றுகள் இங்கே காட்டப்படும்.'
                          : 'Calves appear here once you add one or record a birth.'),
              ),
            ),
          for (final a in podium)
            Reveal(
              index: reveal++,
              child: RankedCowCard(
                animal: a,
                rank: rankByName[txt(a, 'name')]!,
              ),
            ),
          if (podium.isNotEmpty && rest.isNotEmpty) ...[
            const SizedBox(height: Space.s8),
            Reveal(
              index: reveal++,
              child: SectionTitle(title: tamilUi ? 'அனைத்தும்' : 'All Animals'),
            ),
          ],
          for (final a in rest)
            Reveal(
              index: reveal++,
              child: PlainAnimalCard(animal: a),
            ),
        ],
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: Space.s8),
      child: SizedBox.square(
        dimension: 44,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Ink.surface.withValues(alpha: 0.74),
            border: Border.all(
              color: Ink.surface.withValues(alpha: 0.84),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Ink.violetDeep.withValues(alpha: 0.13),
                blurRadius: Space.s12,
                offset: const Offset(0, Space.s4),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.of(context).maybePop(),
              child: Icon(
                CupertinoIcons.chevron_back,
                size: Gold.t21,
                color: Ink.violetDeep,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Ranked card
// -----------------------------------------------------------------------------

/// The podium card: metallic wash, ribboned rosette, portrait, and a stat strip
/// splitting milk, lactation and age into equal thirds.
class RankedCowCard extends StatefulWidget {
  final Map<String, dynamic> animal;
  final int rank;

  const RankedCowCard({super.key, required this.animal, required this.rank});

  @override
  State<RankedCowCard> createState() => _RankedCowCardState();
}

class _RankedCowCardState extends State<RankedCowCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 7));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A short loop that repeats forever; paused when the system asks for
    // reduced motion.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c
        ..stop()
        ..value = .55;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.animal;
    final rank = widget.rank;
    final name = txt(a, 'name');
    final palette = rankPalette(rank);
    final birthday = isBirthdayToday(a);

    const photo = Space.s88;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s12),
      child: Pressable(
        radius: Gold.r27,
        onTap: () => push(context, AnimalProfileScreen(animalKey: a['key'])),
        child: Container(
          decoration: ShapeDecoration(
            shape: const SquircleBorder(radius: Gold.r27),
            color: palette[1],
            shadows: [
              BoxShadow(
                color: palette[2].withValues(alpha: 0.34),
                blurRadius: Space.s20,
                offset: const Offset(0, Space.s8),
              ),
            ],
          ),
          child: ClipPath(
            clipper: const SquircleClipper(Gold.r27),
            child: CustomPaint(
              foregroundPainter: const _GlassSkinPainter(
                radius: Gold.r27,
                strength: 0.72,
                sheen: false,
              ),
              child: CustomPaint(
                painter: RankTexturePainter(rank: rank, animation: _c),
                // The card's content is its own layer, so each animation frame
                // repaints only the texture beneath it.
                child: RepaintBoundary(
                  child: Padding(
                    padding: const EdgeInsets.all(Space.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: photo,
                              height: photo,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Ink.surface.withValues(
                                        alpha: 0.62,
                                      ),
                                      border: Border.all(
                                        color: Ink.surface.withValues(
                                          alpha: 0.86,
                                        ),
                                        width: 1,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: palette[2].withValues(
                                            alpha: 0.30,
                                          ),
                                          blurRadius: Space.s12,
                                          offset: const Offset(0, Space.s4),
                                        ),
                                      ],
                                    ),
                                    child: _AnimalPortrait(
                                      animal: a,
                                      size: photo - 8,
                                    ),
                                  ),
                                  Positioned(
                                    left: -Space.s8,
                                    top: -Space.s4,
                                    child: Rosette(rank: rank, size: Space.s32),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: Space.s16),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.s12,
                                  vertical: Space.s8,
                                ),
                                decoration: ShapeDecoration(
                                  shape: SquircleBorder(
                                    radius: Gold.r13,
                                    side: BorderSide(
                                      color: Ink.surface.withValues(
                                        alpha: 0.74,
                                      ),
                                    ),
                                  ),
                                  color: Ink.surface.withValues(alpha: 0.84),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        color: Ink.navy,
                                        height: 1.15,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                    AppText(
                                      '#${txt(a, 'id')}',
                                      style: TextStyle(
                                        fontSize: Gold.t13,
                                        fontWeight: FontWeight.w600,
                                        color: Ink.navy,
                                      ),
                                    ),
                                    if (birthday) ...[
                                      const SizedBox(height: Space.s4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: Space.s8,
                                          vertical: Space.s2,
                                        ),
                                        decoration: ShapeDecoration(
                                          shape: const SquircleBorder(
                                            radius: Gold.r8,
                                          ),
                                          color: Ink.lavender,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.cake_rounded,
                                              size: 11,
                                              color: Ink.violetDeep,
                                            ),
                                            SizedBox(width: Space.s4),
                                            AppText(
                                              'Birthday today',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Ink.violetDeep,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: Space.s12),
                        _StatStrip(
                          entries: [
                            _StatEntry(
                              'Milk',
                              '${cowMilkForPeriod(name, 'This Month').toStringAsFixed(1)} L',
                            ),
                            _StatEntry('Lactation', '${lactationCount(name)}'),
                            _StatEntry('Age', ageShort(a)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatEntry {
  final String label;
  final String value;
  const _StatEntry(this.label, this.value);
}

class _StatStrip extends StatelessWidget {
  final List<_StatEntry> entries;
  const _StatStrip({required this.entries});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.s8),
      decoration: ShapeDecoration(
        shape: SquircleBorder(
          radius: Gold.r13,
          side: BorderSide(color: Ink.surface.withValues(alpha: 0.55)),
        ),
        color: Ink.surface.withValues(alpha: 0.84),
      ),
      child: Row(
        children: [
          for (int i = 0; i < entries.length; i++) ...[
            if (i > 0)
              Container(width: 1, height: Space.s20, color: Ink.separator),
            Expanded(
              child: Column(
                children: [
                  AppText(
                    entries[i].label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Ink.navy.withValues(alpha: 0.78),
                    ),
                  ),
                  const SizedBox(height: Space.s2),
                  AppText(
                    entries[i].value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: Gold.t13,
                      fontWeight: FontWeight.w700,
                      color: Ink.navy,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The unranked list row.
class PlainAnimalCard extends StatelessWidget {
  final Map<String, dynamic> animal;
  const PlainAnimalCard({super.key, required this.animal});

  @override
  Widget build(BuildContext context) {
    final a = animal;
    final isCow = txt(a, 'type') == 'cow';
    final status = displayStatus(a);

    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: () => push(context, AnimalProfileScreen(animalKey: a['key'])),
      child: Row(
        children: [
          AnimalAvatar(animal: a, radius: Space.s28),
          const SizedBox(width: Space.s16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: AppText(
                        txt(a, 'name'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: Gold.t16,
                          fontWeight: FontWeight.w700,
                          color: Ink.navy,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.s4),
                    AppText(
                      '#${txt(a, 'id')}',
                      style: TextStyle(
                        fontSize: Gold.t11,
                        fontWeight: FontWeight.w700,
                        color: Ink.faint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s2),
                Text(
                  [
                    ui(txt(a, 'breed', 'Unknown breed')),
                    if (isMaleAnimal(a))
                      maleUseOf(a).isEmpty
                          ? bi('Male', 'ஆண்')
                          : maleUseLabel(maleUseOf(a)),
                  ].join(' \u2022 '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Ink.muted,
                    fontSize: Gold.t11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: Space.s2),
                Text(
                  isCow || isMaleAnimal(a)
                      ? '${bi('Age', 'வயது')} ${ageShort(a) == '--' ? bi('unknown', 'தெரியாது') : ageShort(a)} \u2022 ${bi('In farm', 'தொழுவத்தில்')} ${txt(a, 'arrivalDate').isEmpty ? bi('unknown', 'தெரியாது') : durationText(txt(a, 'arrivalDate'))}'
                      : '${bi('Age', 'வயது')} ${ageShort(a) == '--' ? bi('unknown', 'தெரியாது') : ageShort(a)} \u2022 ${bi('Mother', 'தாய்')} ${ui(txt(a, 'mother', 'Unknown Mother'))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Ink.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.s8,
                  vertical: Space.s4,
                ),
                decoration: ShapeDecoration(
                  shape: const SquircleBorder(radius: Gold.r8),
                  color: statusColor(status).withValues(alpha: 0.14),
                ),
                child: AppText(
                  tamilUi && status == 'Active' ? 'பண்ணையில்' : status,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: statusColor(status),
                  ),
                ),
              ),
              const SizedBox(height: Space.s4),
              Icon(
                CupertinoIcons.chevron_right,
                color: Ink.faint,
                size: Gold.t21,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =============================================================================
//  PART 10 — ANIMAL PROFILE
// =============================================================================

List<Map<String, dynamic>> cowTimeline(Map<String, dynamic> animal) {
  final name = txt(animal, 'name');
  final events = <Map<String, dynamic>>[];
  void add(
    String date,
    String title,
    String detail,
    IconData icon,
    Color color, {
    String time = '',
    String trailing = '',
    String displayDate = '',
  }) {
    if (date.isEmpty) return;
    final parsed =
        DateTime.tryParse('$date${time.isEmpty ? '' : 'T$time'}') ??
        DateTime.tryParse(date) ??
        DateTime(1900);
    events.add({
      'date': date,
      'time': time,
      'title': title,
      'detail': detail,
      'icon': icon,
      'color': color,
      'trailing': trailing,
      'displayDate': displayDate,
      '_sort': parsed,
    });
  }

  add(
    txt(animal, 'dob'),
    'Born',
    bi('Birthday of $name', '$name பிறந்தநாள்'),
    Icons.cake_rounded,
    Ink.violet,
  );
  add(
    txt(animal, 'arrivalDate'),
    'Joined the ranch',
    txt(animal, 'source', 'Animal added'),
    CupertinoIcons.house_fill,
    Ink.blue,
  );
  add(
    txt(animal, 'pregnancyStartDate'),
    'Pregnancy started',
    txt(animal, 'pregnancyInjection', 'Pregnancy recorded'),
    CupertinoIcons.heart_fill,
    Ink.amber,
  );
  add(
    txt(animal, 'milkingStopDate'),
    'Milking stopped',
    'Dry period started',
    CupertinoIcons.pause_circle_fill,
    Ink.red,
  );
  add(
    txt(animal, 'milkingStartDate'),
    'Milking started',
    'Lactation period started',
    CupertinoIcons.drop_fill,
    Ink.violet,
  );
  for (final r in doctorRows().where((r) => txt(r, 'cow') == name)) {
    add(
      txt(r, 'date'),
      txt(r, 'type', 'Treatment'),
      '${txt(r, 'problem', 'Health entry')}${numv(r, 'cost') > 0 ? ' • ${money(numv(r, 'cost'))}' : ''}',
      CupertinoIcons.bandage_fill,
      Ink.blue,
      time: txt(r, 'time'),
    );
  }
  for (final e in workLogOf(animal)) {
    add(
      txt(e, 'date'),
      workEntryTitle(e),
      workEntryDetail(e),
      workEntryIcon(e),
      workEntryColor(e),
    );
  }
  for (final r in calvingRows().where(
    (r) => txt(r, 'mother') == name || txt(r, 'calfName') == name,
  )) {
    add(
      txt(r, 'date'),
      txt(r, 'mother') == name ? 'Calf born' : 'Birth registered',
      '${txt(r, 'calfName')} • ${txt(r, 'gender')}',
      Icons.child_care_rounded,
      Ink.amber,
      time: txt(r, 'time'),
    );
  }
  for (final month in monthlyCowMilk(milkRows(), name)) {
    add(
      txt(month, 'date'),
      ui('Milk'),
      bi('Monthly milk total', 'மாத பால் மொத்தம்'),
      CupertinoIcons.drop_fill,
      Ink.violet,
      trailing: '${numv(month, 'quantity').toStringAsFixed(1)} L',
      displayDate: monthLabel(txt(month, 'date')),
    );
  }
  final streak = cowRankStreak(name);
  if ((streak['rank'] ?? 0) > 0) {
    final rank = streak['rank']!;
    final months = streak['months']!;
    final now = DateTime.now();
    add(
      '${now.year}-${now.month.toString().padLeft(2, '0')}-01',
      '${bi('Rank', 'தரம்')} #$rank · ${ui(rankLabel(rank))}',
      months == 1
          ? bi('Maintained for 1 month', '1 மாதம் தொடர்ந்தது')
          : bi('Maintained for $months months', '$months மாதங்கள் தொடர்ந்தது'),
      CupertinoIcons.rosette,
      rankColor(rank),
      displayDate: monthLabel(
        '${now.year}-${now.month.toString().padLeft(2, '0')}-01',
      ),
    );
  }
  for (final r in expenseRows().where(
    (r) => [txt(r, 'cow'), txt(r, 'animal')].contains(name),
  )) {
    add(
      txt(r, 'date'),
      'Expense',
      '${txt(r, 'name')} • ${money(numv(r, 'amount'))}',
      CupertinoIcons.doc_text_fill,
      Ink.red,
      time: txt(r, 'time'),
    );
  }
  for (final r in purchaseRows().where(
    (r) => [txt(r, 'cow'), txt(r, 'animal'), txt(r, 'name')].contains(name),
  )) {
    add(
      txt(r, 'date'),
      'Purchase expense',
      money(numv(r, 'amount')),
      CupertinoIcons.cart_fill,
      Ink.red,
      time: txt(r, 'time'),
    );
  }
  for (final r in saleRows().where((r) => txt(r, 'animal') == name)) {
    add(
      txt(r, 'date'),
      'Income / Sale',
      '${txt(r, 'category', 'Sale')} • ${money(numv(r, 'amount'))}',
      Icons.currency_rupee_rounded,
      Ink.green,
      time: txt(r, 'time'),
    );
  }
  for (final r in deathRows().where((r) => txt(r, 'animal') == name)) {
    add(
      txt(r, 'date'),
      'Loss recorded',
      '${txt(r, 'reason')} • ${money(numv(r, 'cost'))}',
      CupertinoIcons.exclamationmark_triangle_fill,
      Ink.red,
      time: txt(r, 'time'),
    );
  }
  events.sort(
    (a, b) => (b['_sort'] as DateTime).compareTo(a['_sort'] as DateTime),
  );
  return events;
}

class _TimelineEvent extends StatelessWidget {
  final Map<String, dynamic> event;
  final bool first;
  final bool last;
  const _TimelineEvent({
    required this.event,
    required this.first,
    required this.last,
  });
  @override
  Widget build(BuildContext context) {
    final color = event['color'] as Color;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: Space.s32,
            child: Column(
              children: [
                if (!first)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: color.withValues(alpha: .25),
                    ),
                  )
                else
                  const Spacer(),
                Container(
                  width: Space.s28,
                  height: Space.s28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: .15),
                    border: Border.all(color: color, width: 2),
                  ),
                  child: Icon(
                    event['icon'] as IconData,
                    size: Gold.t13,
                    color: color,
                  ),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      color: color.withValues(alpha: .25),
                    ),
                  )
                else
                  const Spacer(),
              ],
            ),
          ),
          const SizedBox(width: Space.s8),
          Expanded(
            child: Glass(
              radius: Gold.r21,
              margin: const EdgeInsets.only(bottom: Space.s12),
              padding: const EdgeInsets.all(Space.s12),
              elevation: .5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: AppText(
                          txt(event, 'title'),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: txt(event, 'title').startsWith('Rank #')
                                ? color
                                : Ink.navy,
                          ),
                        ),
                      ),
                      if (txt(event, 'trailing').isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: .13),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: AppText(
                            txt(event, 'trailing'),
                            style: TextStyle(
                              color: color,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.s4),
                  AppText(
                    txt(event, 'detail'),
                    style: TextStyle(color: Ink.body),
                  ),
                  const SizedBox(height: Space.s4),
                  AppText(
                    '${txt(event, 'displayDate', txt(event, 'date'))}${txt(event, 'time').isEmpty ? '' : ' • ${txt(event, 'time')}'}',
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AnimalProfileScreen extends StatefulWidget {
  final dynamic animalKey;
  const AnimalProfileScreen({super.key, required this.animalKey});

  @override
  State<AnimalProfileScreen> createState() => _AnimalProfileScreenState();
}

class _AnimalProfileScreenState extends State<AnimalProfileScreen> {
  int _tab = 0;

  /// Tab identities for this animal. A male never has a Milk tab; its role
  /// (breeding, jallikattu or cart work) takes that place instead.
  List<String> _tabIds(Map<String, dynamic> a) => isMaleAnimal(a)
      ? ['overview', 'health', if (maleUseOf(a).isNotEmpty) 'role', 'timeline']
      : const ['overview', 'health', 'milk', 'timeline'];

  String _tabLabel(String id, Map<String, dynamic> a) => switch (id) {
    'overview' => bi('Overview', 'விவரம்'),
    'health' => bi('Health', 'மருத்துவம்'),
    'milk' => bi('Milk', 'பால்'),
    'role' => switch (maleUseOf(a)) {
      'Breeding' => bi('Breeding', 'இனப்பெருக்கம்'),
      'Jallikattu' => bi('Jallikattu', 'ஜல்லிக்கட்டு'),
      _ => bi('Work', 'வேலை'),
    },
    _ => bi('Timeline', 'காலவரிசை'),
  };

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('animals').listenable(),
      builder: (_, _, _) {
        final raw = Hive.box('animals').get(widget.animalKey);
        if (raw == null) {
          return Scaffold(
            appBar: AppBar(leading: const _BackButton()),
            body: const Shell(
              child: Center(
                child: EmptyNote(
                  icon: CupertinoIcons.search,
                  title: 'Animal not found',
                  message: 'This record may have been removed or synced away.',
                ),
              ),
            ),
          );
        }

        final a = withKey(widget.animalKey, raw);
        final isCow = txt(a, 'type') == 'cow';
        final name = txt(a, 'name');
        final pregnantDate = txt(a, 'pregnancyStartDate');
        final stopDate = txt(a, 'milkingStopDate');

        return ValueListenableBuilder<Box<dynamic>>(
          valueListenable: Hive.box('milk_records').listenable(),
          builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
            valueListenable: Hive.box('doctor_records').listenable(),
            builder: (_, _, _) {
              final tabIds = _tabIds(a);
              final tabId = tabIds[_tab.clamp(0, tabIds.length - 1)];
              final male = isMaleAnimal(a);
              Widget content;
              if (tabId == 'overview') {
                content = _overview(
                  context,
                  a,
                  isCow,
                  name,
                  pregnantDate,
                  stopDate,
                );
              } else if (tabId == 'health') {
                content = _health(
                  name,
                  male ? '' : pregnantDate,
                  male ? '' : stopDate,
                  txt(a, 'pregnancyInjection'),
                );
              } else if (tabId == 'milk') {
                content = _milk(name);
              } else if (tabId == 'role') {
                content = MaleRolePanel(animalKey: widget.animalKey, animal: a);
              } else {
                content = _timeline(a);
              }

              return Scaffold(
                backgroundColor: Ink.canvasTop,
                extendBodyBehindAppBar: false,
                appBar: AppBar(
                  title: AppText(
                    male
                        ? (isCow
                              ? bi('Bull Profile', 'காளை விவரம்')
                              : bi('Bull Calf Profile', 'காளைக் கன்று விவரம்'))
                        : tamilUi
                        ? (isCow ? 'மாடு விவரம்' : 'கன்று விவரம்')
                        : (isCow ? 'Cow Profile' : 'Calf Profile'),
                  ),
                  leading: const _BackButton(),
                  actions: [
                    if (firebaseReady && signedInUid.isNotEmpty)
                      IconButton(
                        tooltip: bi('Share', 'பகிர்'),
                        icon: const Icon(CupertinoIcons.share),
                        onPressed: () =>
                            showShareSheet(context, () => buildAnimalShare(a)),
                      ),
                    if (canEditAnimals) ...[
                      _ProfileMenu(
                        animalKey: widget.animalKey,
                        type: txt(a, 'type'),
                      ),
                      const SizedBox(width: Space.s8),
                    ],
                  ],
                ),
                body: Shell(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      Space.s20,
                      Space.s8,
                      Space.s20,
                      Space.s56,
                    ),
                    children: [
                      _AnimalPortrait(
                        animal: a,
                        size: (MediaQuery.sizeOf(context).height * 0.25).clamp(
                          180.0,
                          300.0,
                        ),
                        rectangular: true,
                      ),
                      const SizedBox(height: Space.s8),
                      Reveal(index: 0, child: _header(context, a, isCow, name)),
                      const SizedBox(height: Space.s16),
                      Reveal(
                        index: 1,
                        child: _tabBar([
                          for (final id in tabIds) _tabLabel(id, a),
                        ]),
                      ),
                      const SizedBox(height: Space.s16),
                      Reveal(index: 2, child: content),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _header(
    BuildContext context,
    Map<String, dynamic> a,
    bool isCow,
    String name,
  ) {
    final rank = isCow ? cowRank(name) : 0;
    final status = displayStatus(a);

    return Glass(
      radius: Gold.r34,
      padding: const EdgeInsets.all(Space.s20),
      elevation: 1.1,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: AppText(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: Ink.navy,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Space.s8,
                        vertical: Space.s4,
                      ),
                      decoration: ShapeDecoration(
                        shape: const SquircleBorder(radius: Gold.r8),
                        color: Ink.violet.withValues(alpha: 0.13),
                      ),
                      child: AppText(
                        '#${txt(a, 'id')}',
                        style: TextStyle(
                          color: Ink.violetDeep,
                          fontWeight: FontWeight.w700,
                          fontSize: Gold.t13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s4),
                AppText(
                  [
                    ui(txt(a, 'breed', 'Unknown breed')),
                    isMaleAnimal(a)
                        ? (isCow
                              ? bi('Bull', 'காளை')
                              : bi('Bull calf', 'காளைக் கன்று'))
                        : (isCow ? bi('Cow', 'பசு') : bi('Heifer', 'கிடேரி')),
                  ].join(' \u2022 '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Ink.muted,
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                  ),
                ),
                AppText(
                  '${bi('Age', 'வயது')} ${ageTextLocal(a)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: Ink.body,
                  ),
                ),
                const SizedBox(height: Space.s4),
                Wrap(
                  spacing: Space.s4,
                  runSpacing: Space.s4,
                  children: [
                    // A bull's use is its own tab right below; no chip.
                    _Chip(label: status, color: statusColor(status)),
                    if (rank > 0)
                      _Chip(
                        label:
                            '${bi('Rank', 'தரம்')} #$rank \u2022 ${ui(rankLabel(rank))}',
                        color: rankColor(rank),
                      ),
                    if (isBirthdayToday(a))
                      _Chip(label: 'Birthday today', color: Ink.violet),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabBar(List<String> labels) {
    return Glass(
      radius: Gold.r21,
      blur: Space.s12,
      padding: const EdgeInsets.all(Space.s4),
      elevation: 0.62,
      child: LiquidSegmentBar(
        labels: labels,
        index: _tab.clamp(0, labels.length - 1),
        onChanged: (value) => setState(() => _tab = value),
      ),
    );
  }

  Widget _metric(String title, String value, IconData icon, Color color) {
    return Glass(
      radius: Gold.r21,
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.62,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r21, Space.s12),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const Spacer(),
          AppText(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Ink.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.s2),
          AppText(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Ink.navy,
            ),
          ),
        ],
      ),
    );
  }

  Widget _overview(
    BuildContext context,
    Map<String, dynamic> a,
    bool isCow,
    String name,
    String pregnantDate,
    String stopDate,
  ) {
    final milkForCow = milkRows().where((r) => txt(r, 'cow') == name).toList();
    final latestMilk = latestActivityFrom(milkForCow);
    final lastMilk = latestMilk == null ? 0.0 : numv(latestMilk, 'quantity');

    final male = isMaleAnimal(a);
    final metrics = male ? maleMetrics(a) : const <MaleMetric>[];
    return Column(
      children: [
        if (male && metrics.isNotEmpty) ...[
          GridView.count(
            shrinkWrap: true,
            // Nested: the outer list already clears the tab bar.
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            crossAxisSpacing: Space.s12,
            mainAxisSpacing: Space.s12,
            childAspectRatio: Gold.phi,
            children: [
              for (final m in metrics) _metric(m.$1, m.$2, m.$3, m.$4),
            ],
          ),
          const SizedBox(height: Space.s16),
        ],
        if (male && maleUseOf(a).isEmpty) ...[
          Glass(
            radius: Gold.r21,
            padding: const EdgeInsets.all(Space.s16),
            elevation: 0.62,
            onTap: canEditAnimals
                ? () => push(
                    context,
                    AddAnimalScreen(
                      type: txt(a, 'type'),
                      animalKey: widget.animalKey,
                    ),
                  )
                : null,
            child: Row(
              children: [
                Icon(CupertinoIcons.question_circle, color: Ink.violet),
                const SizedBox(width: Space.s12),
                Expanded(
                  child: Text(
                    bi(
                      'Choose what this bull calf is raised for to track its training and work.',
                      'பயிற்சி, வேலைகளைக் கண்காணிக்க இந்தக் காளைக் கன்றின் பயன்பாட்டைத் தேர்வு செய்யவும்.',
                    ),
                    style: TextStyle(
                      color: Ink.body,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s16),
        ],
        if (male && maleReadiness(a) != null) ...[
          InfoRow(
            title: bi('Growth', 'வளர்ச்சி'),
            value: maleReadiness(a)!,
            icon: CupertinoIcons.arrow_up_right,
            color: Ink.green,
          ),
          const SizedBox(height: Space.s12),
        ],
        if (isCow && !male) ...[
          GridView.count(
            shrinkWrap: true,
            // Nested: the outer list already clears the tab bar.
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            crossAxisSpacing: Space.s12,
            mainAxisSpacing: Space.s12,
            childAspectRatio: Gold.phi,
            children: [
              _metric(
                'Today Milk',
                '${cowMilkToday(name).toStringAsFixed(1)} L',
                CupertinoIcons.drop_fill,
                Ink.violet,
              ),
              _metric(
                'Last Entry',
                milkForCow.isEmpty
                    ? 'No record'
                    : '${lastMilk.toStringAsFixed(1)} L',
                CupertinoIcons.clock,
                Ink.amber,
              ),
              _metric(
                'This Month',
                '${cowMilkForPeriod(name, 'This Month').toStringAsFixed(1)} L',
                CupertinoIcons.calendar,
                Ink.green,
              ),
              _metric(
                'Lactation',
                '${lactationCount(name)}',
                Icons.child_care_rounded,
                Ink.violetDeep,
              ),
            ],
          ),
          const SizedBox(height: Space.s16),
        ],
        InfoRow(
          title: 'Last Doctor Visit',
          value: lastDoctor(name),
          icon: CupertinoIcons.bandage_fill,
          color: Ink.blue,
        ),
        if (!male && pregnantDate.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          InfoRow(
            title: 'Pregnancy Duration',
            value: bi(
              '${daysSince(pregnantDate)} days',
              '${daysSince(pregnantDate)} நாள்',
            ),
            icon: CupertinoIcons.heart_fill,
            color: Ink.amber,
          ),
        ],
        if (!male && stopDate.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          InfoRow(
            title: 'Milking Stopped',
            value: '${daysSince(stopDate)} days ago',
            icon: CupertinoIcons.pause_circle_fill,
            color: Ink.red,
          ),
        ],
        if (txt(a, 'notes').isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          Glass(
            radius: Gold.r21,
            padding: const EdgeInsets.all(Space.s16),
            elevation: 0.62,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  'Notes',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t13,
                  ),
                ),
                const SizedBox(height: Space.s4),
                AppText(
                  txt(a, 'notes'),
                  style: TextStyle(
                    color: Ink.body,
                    fontSize: Gold.t13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: Space.s20),
        if (male && maleUseOf(a).isNotEmpty && canRecordEntries) ...[
          LiquidButton(
            label: switch (maleUseOf(a)) {
              'Breeding' => bi('Record service', 'கருவூட்டலைப் பதிவு செய்'),
              'Jallikattu' => bi(
                'Record training or event',
                'பயிற்சி / போட்டியைப் பதிவு செய்',
              ),
              _ => bi('Record work', 'வேலையைப் பதிவு செய்'),
            },
            icon: maleUseIcon(maleUseOf(a)),
            onPressed: () => push(
              context,
              MaleWorkEntryScreen(
                animalKey: widget.animalKey,
                use: maleUseOf(a),
              ),
            ),
          ),
          const SizedBox(height: Space.s12),
        ],
        if (isCow && !male) ...[
          LiquidButton(
            label: tamilUi ? 'பால் பதிவு செய்' : 'Add Milk Record',
            icon: CupertinoIcons.add,
            onPressed: () => guardedPush(
              context,
              allowed: canRecordEntries,
              message: 'Your ranch role does not allow adding milk records',
              page: AddEntryScreen(initialCow: name),
            ),
          ),
          const SizedBox(height: Space.s12),
        ],
        LiquidButton(
          label: tamilUi ? 'மருத்துவர் பதிவு' : 'Add Doctor Visit',
          icon: CupertinoIcons.bandage_fill,
          start: Ink.blue,
          end: Ink.violetDeep,
          onPressed: () => guardedPush(
            context,
            allowed: canRecordEntries,
            message: 'Your ranch role does not allow adding doctor visits',
            page: DoctorScreen(animalKey: widget.animalKey),
          ),
        ),
        if (!male && isCow && pregnantDate.isNotEmpty && stopDate.isEmpty) ...[
          const SizedBox(height: Space.s12),
          LiquidButton(
            label: tamilUi ? 'பால் கறப்பதை நிறுத்து' : 'Stop Milking',
            icon: CupertinoIcons.pause_fill,
            start: Ink.red,
            end: const Color(0xFFA82638),
            onPressed: () async {
              if (!canRecordEntries) {
                snack(
                  context,
                  'Your ranch role does not allow pregnancy updates',
                );
                return;
              }
              await updateAnimalEntryFields(widget.animalKey, {
                'milkingStopDate': todayDate(),
              });
              if (!context.mounted) return;
              snack(
                context,
                bi(
                  'Milking stopped for $name',
                  '${localizedAnimalLabel(name)} கறவை நிறுத்தப்பட்டது',
                ),
              );
            },
          ),
        ],
        if (txt(a, 'gender', 'Female') == 'Female' &&
            pregnantDate.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          LiquidButton(
            label: tamilUi ? 'கன்று பிறந்தது' : 'Calf Born',
            icon: Icons.child_care_rounded,
            start: Ink.green,
            end: const Color(0xFF1B7A4A),
            onPressed: () => guardedPush(
              context,
              allowed: canEditAnimals,
              message: 'Only admins and editors can register a newborn calf',
              page: CalfBornScreen(motherKey: widget.animalKey),
            ),
          ),
        ],
      ],
    );
  }

  Widget _health(
    String name,
    String pregnantDate,
    String stopDate,
    String injection,
  ) {
    final doctors = doctorRows()
        .where((r) => txt(r, 'cow') == name)
        .take(20)
        .toList();

    return Column(
      children: [
        if (pregnantDate.isNotEmpty) ...[
          InfoRow(
            title: 'Pregnancy Injection',
            value: injection.isEmpty ? 'Not recorded' : injection,
            icon: Icons.vaccines_rounded,
            color: Ink.amber,
          ),
          const SizedBox(height: Space.s12),
          InfoRow(
            title: 'Pregnancy Duration',
            value: '${daysSince(pregnantDate)} days',
            icon: CupertinoIcons.heart_fill,
            color: Ink.violet,
          ),
        ],
        if (stopDate.isNotEmpty) ...[
          const SizedBox(height: Space.s12),
          InfoRow(
            title: 'Milking Stop Duration',
            value: '${daysSince(stopDate)} days',
            icon: CupertinoIcons.pause_circle_fill,
            color: Ink.red,
          ),
        ],
        const SizedBox(height: Space.s16),
        panel('Health Records', 'No doctor records yet.', [
          for (final r in doctors)
            _RecordLine(
              icon: CupertinoIcons.bandage_fill,
              color: Ink.blue,
              title: '${txt(r, 'type')} \u2022 ${money(numv(r, 'cost'))}',
              subtitle:
                  '${txt(r, 'problem')}${txt(r, 'injection').isEmpty ? '' : ' \u2022 ${txt(r, 'injection')}'}\n${txt(r, 'date')} \u2022 ${txt(r, 'time')}',
            ),
        ]),
      ],
    );
  }

  Widget _milk(String name) {
    final unique = <String, Map<String, dynamic>>{};
    for (final row in milkRows().where((r) => txt(r, 'cow') == name)) {
      final signature = [
        txt(row, 'date'),
        txt(row, 'time'),
        txt(row, 'session'),
        numv(row, 'quantity').toStringAsFixed(3),
        txt(row, 'addedBy'),
      ].join('|');
      unique.putIfAbsent(signature, () => row);
    }
    final milk = unique.values.take(30).toList();

    return Column(
      children: [
        panel('Milk History', 'No milk records yet.', [
          for (final r in milk)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Glass(
                radius: Gold.r21,
                padding: const EdgeInsets.all(16),
                onTap: () => push(
                  context,
                  RecordFullDetailsScreen(
                    record: r,
                    title: 'Milk entry details',
                  ),
                ),
                child: Row(
                  children: [
                    Icon(CupertinoIcons.drop_fill, color: Ink.violet, size: 28),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(
                            txt(r, 'session', 'Milk entry'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          AppText(
                            '${txt(r, 'date')} \u2022 ${txt(r, 'time')} \u2022 ${txt(r, 'addedBy')}',
                            style: TextStyle(color: Ink.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    AppText(
                      '${numv(r, 'quantity').toStringAsFixed(1)} L',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Ink.violetDeep,
                      ),
                    ),
                    Icon(CupertinoIcons.chevron_right, color: Ink.faint),
                  ],
                ),
              ),
            ),
        ]),
      ],
    );
  }

  Widget _timeline(Map<String, dynamic> animal) {
    final events = cowTimeline(animal);
    if (events.isEmpty) {
      return const EmptyNote(
        icon: Icons.timeline_rounded,
        title: 'Timeline is empty',
        message:
            'Birth, pregnancy, treatments, calves, milk and money records will appear here.',
      );
    }
    return Column(
      children: [
        for (int i = 0; i < events.length; i++)
          _TimelineEvent(
            event: events[i],
            first: i == 0,
            last: i == events.length - 1,
          ),
      ],
    );
  }
}

class _ProfileMenu extends StatelessWidget {
  final dynamic animalKey;
  final String type;

  const _ProfileMenu({required this.animalKey, required this.type});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      icon: Icon(CupertinoIcons.ellipsis, color: Ink.violetDeep),
      shape: const SquircleBorder(radius: Gold.r21),
      color: Colors.white,
      onSelected: (value) {
        switch (value) {
          case 'edit':
            guardedPush(
              context,
              allowed: canEditAnimals,
              message: 'Only admins and editors can edit animals',
              page: AddAnimalScreen(type: type, animalKey: animalKey),
            );
            break;
          case 'sell':
            guardedPush(
              context,
              allowed: canEditAnimals,
              message: 'Only admins and editors can sell animals',
              page: SellAnimalScreen(animalKey: animalKey),
            );
            break;
          case 'died':
            guardedPush(
              context,
              allowed: canEditAnimals,
              message: 'Only admins and editors can update animal status',
              page: DeathScreen(animalKey: animalKey),
            );
            break;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'edit',
          child: Row(
            children: [
              Icon(
                CupertinoIcons.pencil,
                size: Gold.t21,
                color: Ink.violetDeep,
              ),
              SizedBox(width: Space.s8),
              AppText('Edit details'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'sell',
          child: Row(
            children: [
              Icon(CupertinoIcons.tag_fill, size: Gold.t21, color: Ink.green),
              SizedBox(width: Space.s8),
              AppText('Record sale'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'died',
          child: Row(
            children: [
              Icon(
                CupertinoIcons.exclamationmark_triangle_fill,
                size: Gold.t21,
                color: Ink.red,
              ),
              SizedBox(width: Space.s8),
              AppText('Record death'),
            ],
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final Color color;

  const _Chip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.s8,
        vertical: Space.s4,
      ),
      decoration: ShapeDecoration(
        shape: const SquircleBorder(radius: Gold.r8),
        color: color.withValues(alpha: 0.14),
      ),
      child: AppText(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _RecordLine extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  const _RecordLine({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: Space.s28,
            height: Space.s28,
            decoration: ShapeDecoration(
              shape: const SquircleBorder(radius: Gold.r8),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, size: Gold.t13, color: color),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: Gold.t13,
                    color: Ink.navy,
                  ),
                ),
                const SizedBox(height: Space.s2),
                AppText(
                  subtitle,
                  style: TextStyle(color: Ink.muted, fontSize: 11, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
//  PART 11 — FORMS
// =============================================================================

/// Shared chrome for every data-entry screen.
class FormPage extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const FormPage({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: AppText(title), leading: const _BackButton()),
      body: Shell(
        child: ListView(
          // Scrolling the form puts the keyboard away, as in system forms.
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s56,
            Space.s20,
            Space.s56,
          ),
          children: [
            for (int i = 0; i < children.length; i++)
              Reveal(index: i, child: children[i]),
          ],
        ),
      ),
    );
  }
}

/// A read-only date field that opens the picker on tap.
class SuggestionField extends StatefulWidget {
  final TextEditingController controller;
  final List<String> suggestions;
  final String label;
  final IconData icon;
  final ValueChanged<String>? onSelected;
  final VoidCallback? onTap;

  const SuggestionField({
    super.key,
    required this.controller,
    required this.suggestions,
    required this.label,
    required this.icon,
    this.onSelected,
    this.onTap,
  });

  @override
  State<SuggestionField> createState() => _SuggestionFieldState();
}

class _SuggestionFieldState extends State<SuggestionField> {
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      displayStringForOption: (option) => option,
      optionsBuilder: (value) {
        final query = value.text.trim().toLowerCase();
        return widget.suggestions.where(
          (option) => query.isEmpty || option.toLowerCase().contains(query),
        );
      },
      onSelected: (value) {
        widget.controller.text = value;
        widget.controller.selection = TextSelection.collapsed(
          offset: value.length,
        );
        widget.onSelected?.call(value);
      },
      fieldViewBuilder: (_, controller, focusNode, onSubmitted) => TextField(
        controller: controller,
        focusNode: focusNode,
        onTap: widget.onTap,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => onSubmitted(),
        decoration: fieldStyle(widget.label, icon: widget.icon),
      ),
      optionsViewBuilder: (_, onSelected, options) {
        final choices = options.take(6).toList();
        if (choices.isEmpty) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 260),
              child: Glass(
                radius: Gold.r21,
                blur: Space.s20,
                opacity: 0.92,
                padding: const EdgeInsets.symmetric(vertical: Space.s4),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: choices.length,
                  itemBuilder: (_, index) => ListTile(
                    dense: true,
                    leading: Icon(
                      widget.icon,
                      color: Ink.violet,
                      size: Gold.t21,
                    ),
                    title: AppText(
                      choices[index],
                      style: TextStyle(
                        color: Ink.navy,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    onTap: () => onSelected(choices[index]),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class DateField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final bool clearable;
  final VoidCallback onChanged;

  const DateField({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    this.clearable = false,
  });

  @override
  Widget build(BuildContext context) {
    Future<void> pick() async {
      final picked = await chooseDate(context, controller.text);
      if (picked != null) {
        controller.text = picked;
        onChanged();
      }
    }

    return TextField(
      controller: controller,
      readOnly: true,
      onTap: pick,
      decoration: fieldStyle(
        label,
        icon: CupertinoIcons.calendar,
        suffix: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (clearable && controller.text.isNotEmpty)
              IconButton(
                splashRadius: Space.s20,
                icon: Icon(
                  CupertinoIcons.xmark,
                  size: Gold.t21,
                  color: Ink.muted,
                ),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
              ),
            IconButton(
              splashRadius: Space.s20,
              icon: Icon(
                CupertinoIcons.calendar,
                size: Gold.t21,
                color: Ink.violet,
              ),
              onPressed: pick,
            ),
          ],
        ),
      ),
    );
  }
}

/// Age entry for animals with no known date of birth.
class AgeSelector extends StatelessWidget {
  final bool enabled;
  final int years;
  final int months;
  final int days;
  final void Function(int y, int m, int d) onChanged;

  /// Field heading; empty when a surrounding row already names the field.
  final String? label;

  const AgeSelector({
    super.key,
    this.label,
    required this.enabled,
    required this.years,
    required this.months,
    required this.days,
    required this.onChanged,
  });

  String get _current {
    if (years > 0) return '$years Years';
    if (months > 0) return '$months Months';
    if (days > 0) return '$days Days';
    return 'Not set';
  }

  List<String> get _options {
    final list = <String>[
      'Not set',
      'New born',
      ...List<String>.generate(24, (i) => '${i + 1} Months'),
      ...List<String>.generate(30, (i) => '${i + 1} Years'),
    ];
    if (!list.contains(_current)) list.add(_current);
    return list;
  }

  void _apply(String value) {
    if (value == 'Not set') return onChanged(0, 0, 0);
    if (value == 'New born') return onChanged(0, 0, 1);
    final n = int.tryParse(value.split(' ').first) ?? 0;
    if (value.contains('Year')) return onChanged(n, 0, 0);
    if (value.contains('Month')) return onChanged(0, n, 0);
    onChanged(0, 0, n);
  }

  @override
  Widget build(BuildContext context) {
    final values = _options;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: IgnorePointer(
        ignoring: !enabled,
        child: PickerField<String>(
          initialValue: values.contains(_current) ? _current : 'Not set',
          isExpanded: true,
          borderRadius: BorderRadius.circular(Gold.r21),
          decoration: fieldStyle(
            label ?? (enabled ? 'Age' : 'Age calculated from date of birth'),
            icon: Icons.cake_outlined,
          ),
          items: [
            for (final v in values)
              DropdownMenuItem<String>(value: v, child: AppText(v)),
          ],
          onChanged: (v) {
            if (v != null) _apply(v);
          },
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Add / edit animal
// -----------------------------------------------------------------------------

class AddAnimalScreen extends StatefulWidget {
  final String type;
  final dynamic animalKey;

  const AddAnimalScreen({super.key, required this.type, this.animalKey});

  @override
  State<AddAnimalScreen> createState() => _AddAnimalScreenState();
}

class _AddAnimalScreenState extends State<AddAnimalScreen> {
  final _name = TextEditingController();
  final _dob = TextEditingController();
  final _purchase = TextEditingController();
  final _arrival = TextEditingController(text: todayDate());
  final _notes = TextEditingController();
  final _serviceFee = TextEditingController();
  final _trainer = TextEditingController();
  final _fitness = TextEditingController();
  final _dailyRate = TextEditingController();

  String _imageData = '';
  String _imageUrl = '';
  String _breed = breeds.first;
  String _mother = 'Unknown Mother';
  String _source = 'Existing';
  String _gender = 'Female';
  String _maleUse = '';
  String _pair = '';
  bool _outsideService = false;
  bool _dobUnknown = false;
  bool _ageUnknown = false;
  bool _arrivalUnknown = false;
  int _y = 0, _m = 0, _d = 0;
  bool _saving = false;
  bool _pickingPhoto = false;

  bool get _edit => widget.animalKey != null;
  bool get _isCow => widget.type == 'cow';
  bool get _male => _gender == 'Male';

  @override
  void initState() {
    super.initState();

    if (!_isCow) {
      _source = 'Born';
      _dob.text = todayDate();
      _arrival.text = todayDate();
    }

    if (_edit) {
      final raw = Hive.box('animals').get(widget.animalKey);
      if (raw != null) {
        final a = asMap(raw);
        // The field shows the spelling for the current language. The stored
        // `name` stays the record identity, so milk and health history remain
        // linked even when the display spelling is corrected.
        final explicit = txt(a, tamilUi ? 'nameTamil' : 'nameEnglish');
        _name.text = explicit.isNotEmpty
            ? explicit
            : nameInLanguage(txt(a, 'name'), tamilUi);
        _breed = breeds.contains(txt(a, 'breed'))
            ? txt(a, 'breed')
            : breeds.first;
        _dob.text = txt(a, 'dob');
        _y = toInt(a['ageYears']);
        _m = toInt(a['ageMonths']);
        _d = toInt(a['ageDays']);
        _dobUnknown = a['dobUnknown'] == true;
        _ageUnknown = a['ageUnknown'] == true;
        _arrivalUnknown = a['arrivalUnknown'] == true;
        _mother = motherNames().contains(txt(a, 'mother'))
            ? txt(a, 'mother')
            : 'Unknown Mother';
        _source = txt(a, 'source', _isCow ? 'Existing' : 'Born');
        final storedGender = txt(a, 'gender', 'Female');
        _gender = const ['Female', 'Male'].contains(storedGender)
            ? storedGender
            : 'Female';
        _maleUse = maleUseOf(a);
        _arrival.text = _arrivalUnknown
            ? ''
            : txt(a, 'arrivalDate', todayDate());
        _purchase.text = numv(a, 'purchaseAmount') > 0
            ? numv(a, 'purchaseAmount').toStringAsFixed(0)
            : '';
        _notes.text = txt(a, 'notes');
        _imageUrl = txt(a, 'imageUrl');
        _imageData = txt(a, 'imageData');
        if (numv(a, 'serviceFee') > 0) {
          _serviceFee.text = numv(a, 'serviceFee').toStringAsFixed(0);
        }
        _outsideService = a['outsideService'] == true;
        _trainer.text = txt(a, 'trainerName');
        _fitness.text = txt(a, 'fitnessValidTill');
        _pair = txt(a, 'pairPartner');
        if (numv(a, 'dailyRate') > 0) {
          _dailyRate.text = numv(a, 'dailyRate').toStringAsFixed(0);
        }
      }
    }
    if (_isCow && _male && _maleUse.isEmpty) _maleUse = maleUses.first;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _dob,
      _purchase,
      _arrival,
      _notes,
      _serviceFee,
      _trainer,
      _fitness,
      _dailyRate,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _isDuplicate(String candidate, String identity) {
    final wanted = candidate.toLowerCase();
    for (final a in animals(all: true)) {
      if (_edit && a['key'] == widget.animalKey) continue;
      if (txt(a, 'name') == identity && _edit) continue;
      for (final field in const ['name', 'nameTamil', 'nameEnglish']) {
        if (txt(a, field).trim().toLowerCase() == wanted) return true;
      }
    }
    return false;
  }

  /// Other active bulls that can pull a cart together with this one.
  List<String> _pairOptions(String self) => [
    for (final a in animals())
      if (isMaleAnimal(a) &&
          maleUseOf(a) == 'Cart' &&
          txt(a, 'name') != self &&
          txt(a, 'name').isNotEmpty)
        txt(a, 'name'),
  ];

  Future<void> _save() async {
    if (_saving) return;
    if (!canEditAnimals) {
      snack(
        context,
        'Only admins and editors can save animal details',
        tone: SnackTone.error,
      );
      return;
    }
    final typed = _name.text.trim();
    if (typed.isEmpty) {
      snack(
        context,
        bi('Please enter a name', 'பெயரை எழுதவும்'),
        tone: SnackTone.error,
      );
      return;
    }
    if (_isCow && _male && _maleUse.isEmpty) {
      snack(
        context,
        bi(
          'Choose what this bull is used for',
          'காளையின் பயன்பாட்டைத் தேர்வு செய்யவும்',
        ),
        tone: SnackTone.error,
      );
      return;
    }
    final raw = _edit
        ? asMap(Hive.box('animals').get(widget.animalKey))
        : <String, dynamic>{};
    final identity = _edit && txt(raw, 'name').isNotEmpty
        ? txt(raw, 'name')
        : typed;
    if (_isDuplicate(typed, identity)) {
      snack(
        context,
        bi(
          'An animal named "$typed" already exists',
          '"$typed" என்ற பெயரில் ஏற்கெனவே ஒரு கால்நடை உள்ளது',
        ),
        tone: SnackTone.error,
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final amount = toDouble(_purchase.text);
      final arrival = _arrivalUnknown ? '' : _arrival.text.trim();
      final dob = _dobUnknown ? '' : _dob.text.trim();
      final hasDob = dob.isNotEmpty;
      final ageUnknown = !hasDob && _ageUnknown;
      final languageKey = tamilUi ? 'nameTamil' : 'nameEnglish';
      final otherKey = tamilUi ? 'nameEnglish' : 'nameTamil';
      final male = _male;
      final use = male ? _maleUse : '';

      final data = <String, dynamic>{
        'type': widget.type,
        'name': identity,
        languageKey: typed,
        otherKey: _edit ? txt(raw, otherKey) : '',
        'id': _edit ? txt(raw, 'id') : nextId(widget.type),
        'breed': _breed,
        'dob': dob,
        'dobUnknown': _dobUnknown,
        'ageYears': hasDob || ageUnknown ? 0 : _y,
        'ageMonths': hasDob || ageUnknown ? 0 : _m,
        'ageDays': hasDob || ageUnknown ? 0 : _d,
        'ageUnknown': ageUnknown,
        'status': _edit ? txt(raw, 'status', 'Active') : 'Active',
        'mother': _isCow ? txt(raw, 'mother') : _mother,
        'arrivalDate': arrival,
        'arrivalUnknown': _arrivalUnknown,
        'source': _source,
        'purchaseAmount': amount,
        'gender': _gender,
        'maleUse': use,
        // A male never carries pregnancy or lactation state.
        'pregnancyStartDate': male ? '' : txt(raw, 'pregnancyStartDate'),
        'pregnancyInjection': male ? '' : txt(raw, 'pregnancyInjection'),
        'milkingStopDate': male ? '' : txt(raw, 'milkingStopDate'),
        'serviceFee': use == 'Breeding' ? toDouble(_serviceFee.text) : 0.0,
        'outsideService': use == 'Breeding' && _outsideService,
        'trainerName': use == 'Jallikattu' ? _trainer.text.trim() : '',
        'fitnessValidTill': use == 'Jallikattu' ? _fitness.text.trim() : '',
        'pairPartner': use == 'Cart' ? _pair : '',
        'dailyRate': use == 'Cart' ? toDouble(_dailyRate.text) : 0.0,
        'notes': _notes.text.trim(),
        'imageUrl': _imageData.isNotEmpty ? '' : _imageUrl,
        'imageData': _imageData,
        // Keep the original author on an edit rather than reassigning the record.
        'addedBy': _edit
            ? txt(raw, 'addedBy', currentUserName())
            : currentUserName(),
      };

      if (_edit) {
        // Merge, so sync bookkeeping this form knows nothing about survives.
        await Hive.box('animals').put(widget.animalKey, {...raw, ...data});
      } else {
        await Hive.box('animals').add(data);
        if (_source == 'Purchased' && amount > 0) {
          await Hive.box('purchase_records').add({
            'animal': identity,
            'type': _isCow ? 'Cow Purchase' : 'Calf Purchase',
            'amount': amount,
            'date': arrival.isEmpty ? todayDate() : arrival,
            'notes': _notes.text.trim(),
            'addedBy': currentUserName(),
            'createdAt': DateTime.now().toIso8601String(),
          });
        }
      }

      AutoSyncService.scheduleSync(reason: 'animal saved');
      if (mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop();
        snack(
          context,
          _edit
              ? bi(
                  'Changes saved · $identity',
                  'மாற்றங்கள் சேமிக்கப்பட்டன · $identity',
                )
              : bi('$identity added', '$identity சேர்க்கப்பட்டது'),
          tone: SnackTone.success,
          messenger: messenger,
        );
      }
    } catch (error) {
      if (mounted) {
        snack(
          context,
          'Could not save animal. Please try again',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickPhoto() async {
    if (_pickingPhoto) return;
    setState(() => _pickingPhoto = true);
    try {
      final picked = await pickImageDataUrl();
      if (!mounted) return;
      if (picked == null) {
        snack(
          context,
          'No photo selected. Please allow Photos access and try again',
          tone: SnackTone.error,
        );
        return;
      }
      setState(() {
        _imageData = picked;
        _imageUrl = '';
      });
    } catch (_) {
      if (mounted) {
        snack(
          context,
          'Could not open Photos. Please try again',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Widget _photoHero(String currentId) {
    const size = Space.s88 + Space.s32 + Space.s20;
    Widget image = const CowMark(size: size * .58);
    if (_imageData.startsWith('data:image')) {
      image = Image.memory(
        base64Decode(_imageData.split(',').last),
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, _, _) => const CowMark(size: size * .58),
      );
    } else if (_imageUrl.startsWith('http://') ||
        _imageUrl.startsWith('https://')) {
      image = Image.network(
        _imageUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const CowMark(size: size * .58),
      );
    }
    final hasPhoto = _imageData.isNotEmpty || _imageUrl.isNotEmpty;
    return Column(
      children: [
        Semantics(
          button: true,
          label: bi('Choose photo', 'புகைப்படம் தேர்வு செய்'),
          child: Pressable(
            radius: Gold.r55,
            onTap: _pickPhoto,
            child: SizedBox(
              width: size + Space.s8,
              height: size + Space.s8,
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      width: size,
                      height: size,
                      decoration: ShapeDecoration(
                        shape: SquircleBorder(
                          radius: Gold.r55,
                          side: BorderSide(color: Ink.surface, width: 3),
                        ),
                        color: Ink.lavender,
                        shadows: [
                          BoxShadow(
                            color: Ink.violetDeep.withValues(alpha: .16),
                            blurRadius: Space.s32,
                            offset: const Offset(0, Space.s12),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Center(child: image),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: Space.s32 + Space.s8,
                      height: Space.s32 + Space.s8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Ink.violetDeep,
                        border: Border.all(color: Ink.surface, width: 3),
                      ),
                      child: _pickingPhoto
                          ? const Padding(
                              padding: EdgeInsets.all(Space.s8),
                              child: CupertinoActivityIndicator(
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              CupertinoIcons.camera_fill,
                              color: Colors.white,
                              size: Gold.t16 + 2,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: Space.s8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.s12,
                vertical: Space.s4,
              ),
              decoration: ShapeDecoration(
                shape: const SquircleBorder(radius: Gold.r13),
                color: Ink.violet.withValues(alpha: .12),
              ),
              child: AppText(
                '#$currentId',
                style: TextStyle(
                  color: Ink.violetDeep,
                  fontWeight: FontWeight.w700,
                  fontSize: Gold.t13,
                ),
              ),
            ),
            if (hasPhoto) ...[
              const SizedBox(width: Space.s12),
              GestureDetector(
                onTap: () => setState(() {
                  _imageData = '';
                  _imageUrl = '';
                }),
                child: Text(
                  bi('Remove photo', 'புகைப்படத்தை நீக்கு'),
                  style: TextStyle(
                    color: Ink.red,
                    fontWeight: FontWeight.w700,
                    fontSize: Gold.t13,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  List<Widget> _roleFields(String self) {
    switch (_maleUse) {
      case 'Breeding':
        return [
          TextField(
            controller: _serviceFee,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: fieldStyle(
              bi('Service fee (optional)', 'கருவூட்டல் கட்டணம் (விருப்பம்)'),
              icon: CupertinoIcons.tag,
            ),
          ),
          const SizedBox(height: Space.s12),
          Glass(
            radius: Gold.r21,
            padding: const EdgeInsets.fromLTRB(
              Space.s16,
              Space.s4,
              Space.s8,
              Space.s4,
            ),
            elevation: 0.5,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bi(
                      'Available for outside cows',
                      'வெளி மாடுகளுக்கும் கருவூட்டல் செய்யலாம்',
                    ),
                    style: TextStyle(
                      color: Ink.navy,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SoundSwitch(
                  value: _outsideService,
                  activeTrackColor: Ink.tint,
                  onChanged: (v) => setState(() => _outsideService = v),
                ),
              ],
            ),
          ),
        ];
      case 'Jallikattu':
        return [
          TextField(
            controller: _trainer,
            textCapitalization: TextCapitalization.words,
            decoration: fieldStyle(
              bi('Trainer name (optional)', 'பயிற்சியாளர் பெயர் (விருப்பம்)'),
              icon: Icons.sports_rounded,
            ),
          ),
          const SizedBox(height: Space.s12),
          DateField(
            controller: _fitness,
            label: bi(
              'Fitness certificate valid till',
              'உடல் தகுதிச் சான்று செல்லுபடி தேதி',
            ),
            clearable: true,
            onChanged: () => setState(() {}),
          ),
        ];
      case 'Cart':
        final pairs = _pairOptions(self);
        return [
          if (pairs.isNotEmpty) ...[
            PickerField<String>(
              initialValue: pairs.contains(_pair) ? _pair : '',
              isExpanded: true,
              borderRadius: BorderRadius.circular(Gold.r21),
              decoration: fieldStyle(
                bi('Pair partner (optional)', 'ஜோடி மாடு (விருப்பம்)'),
                icon: CupertinoIcons.link,
              ),
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text(bi('No pair', 'ஜோடி இல்லை')),
                ),
                for (final n in pairs)
                  DropdownMenuItem(value: n, child: AppText(n)),
              ],
              onChanged: (v) => setState(() => _pair = v ?? ''),
            ),
            const SizedBox(height: Space.s12),
          ],
          TextField(
            controller: _dailyRate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: fieldStyle(
              bi('Usual rate per day (optional)', 'ஒரு நாள் கூலி (விருப்பம்)'),
              icon: CupertinoIcons.tag,
            ),
          ),
        ];
    }
    return const [];
  }

  @override
  Widget build(BuildContext context) {
    final isCow = _isCow;
    final sources = isCow
        ? const ['Existing', 'Purchased']
        : const ['Born', 'Purchased'];
    if (!sources.contains(_source)) _source = sources.first;
    final hasDob = !_dobUnknown && _dob.text.trim().isNotEmpty;
    final raw = _edit
        ? asMap(Hive.box('animals').get(widget.animalKey) ?? {})
        : <String, dynamic>{};
    final currentId = _edit ? txt(raw, 'id') : nextId(widget.type);
    final self = txt(raw, 'name');

    final nameLabel = isCow
        ? (_male
              ? bi('Bull name', 'காளையின் பெயர்')
              : bi('Cow name', 'மாட்டின் பெயர்'))
        : bi('Calf name', 'கன்றின் பெயர்');
    final genderLabels = isCow
        ? [bi('Cow · Female', 'பசு · பெண்'), bi('Bull · Male', 'காளை · ஆண்')]
        : [
            bi('Heifer · Female', 'கிடேரி · பெண்'),
            bi('Bull calf · Male', 'காளைக் கன்று · ஆண்'),
          ];

    return FormPage(
      title: _edit
          ? (isCow
                ? (_male ? bi('Edit Bull', 'காளையைத் திருத்து') : 'Edit Cow')
                : 'Edit Calf')
          : (isCow
                ? (_male ? bi('Add Bull', 'காளையைச் சேர்') : 'Add Cow')
                : 'Add Calf'),
      children: [
        _photoHero(currentId),
        const SizedBox(height: Space.s20),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          decoration: fieldStyle(nameLabel, icon: CupertinoIcons.pencil),
        ),
        const SizedBox(height: Space.s12),
        Glass(
          radius: Gold.r21,
          blur: Space.s12,
          padding: const EdgeInsets.all(Space.s4),
          elevation: 0.62,
          child: LiquidSegmentBar(
            labels: genderLabels,
            index: _male ? 1 : 0,
            onChanged: (value) => setState(() {
              _gender = value == 1 ? 'Male' : 'Female';
              if (_male && isCow && _maleUse.isEmpty) {
                _maleUse = maleUses.first;
              }
            }),
          ),
        ),
        AnimatedSize(
          duration: Gold.base,
          curve: Gold.ease,
          alignment: Alignment.topCenter,
          child: _male
              ? Padding(
                  padding: const EdgeInsets.only(top: Space.s20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MaleUsePicker(
                        value: _maleUse,
                        calf: !isCow,
                        onChanged: (v) => setState(() => _maleUse = v),
                      ),
                      if (_roleFields(self).isNotEmpty) ...[
                        const SizedBox(height: Space.s4),
                        ..._roleFields(self),
                      ],
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: Space.s20),
        PickerField<String>(
          initialValue: _breed,
          isExpanded: true,
          borderRadius: BorderRadius.circular(Gold.r21),
          decoration: fieldStyle('Breed', icon: CupertinoIcons.square_grid_2x2),
          items: [
            for (final b in breeds)
              DropdownMenuItem<String>(value: b, child: AppText(b)),
          ],
          onChanged: (v) => setState(() => _breed = v ?? _breed),
        ),
        const SizedBox(height: Space.s12),
        Glass(
          radius: Gold.r21,
          blur: Space.s12,
          padding: const EdgeInsets.all(Space.s4),
          elevation: 0.62,
          child: LiquidSegmentBar(
            labels: [for (final s in sources) ui(s)],
            index: math.max(0, sources.indexOf(_source)),
            onChanged: (value) => setState(() {
              _source = sources[value];
              if (!isCow && _source == 'Born' && _dob.text.isEmpty) {
                _dob.text = todayDate();
                _dobUnknown = false;
              }
            }),
          ),
        ),
        const SizedBox(height: Space.s20),
        UnknownToggleField(
          label: bi('Date of birth', 'பிறந்த தேதி'),
          unknown: _dobUnknown,
          onUnknownChanged: (v) => setState(() => _dobUnknown = v),
          child: DateField(
            controller: _dob,
            label: '',
            clearable: true,
            onChanged: () => setState(() {}),
          ),
        ),
        if (!hasDob) ...[
          const SizedBox(height: Space.s16),
          UnknownToggleField(
            label: bi('Age', 'வயது'),
            unknown: _ageUnknown,
            onUnknownChanged: (v) => setState(() => _ageUnknown = v),
            child: AgeSelector(
              label: '',
              enabled: true,
              years: _y,
              months: _m,
              days: _d,
              onChanged: (y, m, d) => setState(() {
                _y = y;
                _m = m;
                _d = d;
              }),
            ),
          ),
        ],
        if (!isCow) ...[
          const SizedBox(height: Space.s16),
          PickerField<String>(
            initialValue: motherNames().contains(_mother)
                ? _mother
                : 'Unknown Mother',
            isExpanded: true,
            borderRadius: BorderRadius.circular(Gold.r21),
            decoration: fieldStyle(
              'Mother Cow',
              icon: Icons.family_restroom_rounded,
            ),
            items: [
              for (final n in motherNames())
                DropdownMenuItem<String>(value: n, child: AppText(n)),
            ],
            onChanged: (v) => setState(() => _mother = v ?? _mother),
          ),
        ],
        const SizedBox(height: Space.s16),
        UnknownToggleField(
          label: bi('Farm arrival date', 'தொழுவத்திற்கு வந்த தேதி'),
          unknown: _arrivalUnknown,
          onUnknownChanged: (v) => setState(() {
            _arrivalUnknown = v;
            if (!v && _arrival.text.isEmpty) _arrival.text = todayDate();
          }),
          child: DateField(
            controller: _arrival,
            label: '',
            onChanged: () => setState(() {}),
          ),
        ),
        if (_source == 'Purchased') ...[
          const SizedBox(height: Space.s12),
          TextField(
            controller: _purchase,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: fieldStyle(
              'Purchase Amount',
              icon: Icons.currency_rupee_rounded,
            ),
          ),
        ],
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle('Notes (optional)'),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: _edit
              ? 'Save Changes'
              : (isCow
                    ? (_male ? bi('Save Bull', 'காளையைச் சேமி') : 'Save Cow')
                    : 'Save Calf'),
          icon: CupertinoIcons.checkmark_alt,
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
//  Milk / feed entry
// -----------------------------------------------------------------------------

/// "Record by voice" at the top of the milk form.
class _VoiceModeBanner extends StatelessWidget {
  final VoidCallback onTap;
  const _VoiceModeBanner({required this.onTap});

  @override
  Widget build(BuildContext context) => Glass(
    radius: Gold.r21,
    elevation: .7,
    padding: const EdgeInsets.fromLTRB(
      Space.s12,
      Space.s12,
      Space.s16,
      Space.s12,
    ),
    onTap: onTap,
    child: Row(
      children: [
        VoiceMilkButton(onPressed: onTap),
        const SizedBox(width: Space.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(
                bi('Voice milk mode', 'குரல் பால் பதிவு'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Ink.navy,
                ),
              ),
              AppText(
                bi(
                  'Say "Hey Vimo, Maina 5 litre"',
                  '"ஹே விமோ, மைனா 5 லிட்டர்" என்று சொல்லுங்கள்',
                ),
                style: TextStyle(fontSize: 13, color: Ink.muted),
              ),
            ],
          ),
        ),
        Icon(CupertinoIcons.chevron_right, size: 16, color: Ink.faint),
      ],
    ),
  );
}

class AddEntryScreen extends StatefulWidget {
  final String? initialCow;
  const AddEntryScreen({super.key, this.initialCow});

  @override
  State<AddEntryScreen> createState() => _AddEntryScreenState();
}

class _AddEntryScreenState extends State<AddEntryScreen> {
  int _mode = 0;
  int _stockItem = 0;
  String _session = milkSessionForTime(DateTime.now());
  String _cow = '';
  bool _saving = false;

  final _milk = TextEditingController();
  final _milkFocus = FocusNode();
  final _qty = TextEditingController();
  final _expenseName = TextEditingController();
  final _amount = TextEditingController();
  final _notes = TextEditingController();

  static const List<String> _stockItems = ['Vaikol', 'Thavudu'];
  static const List<String> _stockIcons = ['dryGrass', 'bag'];

  @override
  void initState() {
    super.initState();
    final cows = cowNames();
    _cow = widget.initialCow ?? (cows.isEmpty ? '' : cows.first);
    // Unsaved voice entries are saved or deleted before typing by hand.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(settleVoiceDraftBeforeManual(context));
    });
  }

  @override
  void dispose() {
    _milk.dispose();
    _milkFocus.dispose();
    _qty.dispose();
    _expenseName.dispose();
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  /// The next cow to milk after [_cow]: the first one, in list order after
  /// it, that has no entry for this session today (or simply the next one).
  String _nextCow() {
    final cows = cowNames();
    if (cows.length < 2) return _cow;
    final start = cows.indexOf(_cow);
    for (int step = 1; step < cows.length; step++) {
      final candidate = cows[(start + step) % cows.length];
      if (milkRecordedFor(candidate, _session, todayDate()) <= 0) {
        return candidate;
      }
    }
    return cows[(start + 1) % cows.length];
  }

  Future<void> _save({bool next = false}) async {
    if (_saving) return;
    String? saved;
    try {
      if (!canRecordEntries) {
        snack(
          context,
          'Your ranch role does not allow adding entries',
          tone: SnackTone.error,
        );
        return;
      }
      if (_mode == 0) {
        final quantity = toDouble(_milk.text);
        final cow = milkCowByName(_cow);
        if (cow == null) {
          snack(
            context,
            tamilUi ? 'மாட்டை தேர்வு செய்யவும்' : 'Please select a cow',
            tone: SnackTone.error,
          );
          return;
        }
        if (!validMilkQuantity(quantity)) {
          snack(
            context,
            tamilUi ? 'பால் அளவை உள்ளிடவும்' : 'Please enter the milk quantity',
            tone: SnackTone.error,
          );
          return;
        }
        setState(() => _saving = true);
        await Hive.box('milk_records').add(
          milkRecord(
            cow,
            quantity,
            DateTime.now(),
            _session,
            _notes.text.trim(),
          ),
        );
        saved = bi(
          'Saved ${formatLitres(quantity)} · $_cow · ${ui(_session)}',
          '${formatLitres(quantity)} சேமிக்கப்பட்டது · $_cow · ${ui(_session)}',
        );
        if (next && mounted) {
          final following = _nextCow();
          setState(() {
            _cow = following;
            _milk.clear();
            _notes.clear();
            _saving = false;
          });
          snack(context, saved, tone: SnackTone.success);
          _milkFocus.requestFocus();
          return;
        }
      } else if (_mode == 1) {
        final quantity = toDouble(_qty.text);
        if (quantity <= 0) {
          snack(
            context,
            tamilUi ? 'அளவை உள்ளிடவும்' : 'Please enter the quantity',
            tone: SnackTone.error,
          );
          return;
        }
        final item = _stockItems[_stockItem];
        final available = stockBalance(item);
        if (quantity > available) {
          snack(
            context,
            bi(
              'Only ${available.toStringAsFixed(1)} ${stockUnit(item)} of $item is available',
              '${ui(item)} ${available.toStringAsFixed(1)} ${stockUnit(item)} மட்டுமே உள்ளது',
            ),
            tone: SnackTone.error,
          );
          return;
        }
        setState(() => _saving = true);
        await Hive.box('stock_records').add({
          'movement': 'Usage',
          'item': item,
          'target': 'Ranch',
          'quantityKg': quantity,
          'unit': stockUnit(item),
          'amount': 0.0,
          'date': todayDate(),
          'time': currentTime(),
          'notes': _notes.text.trim(),
          'addedBy': currentUserName(),
          'createdAt': DateTime.now().toIso8601String(),
        });
        saved = bi(
          'Used ${quantity.toStringAsFixed(1)} ${stockUnit(item)} of $item',
          '${ui(item)} ${quantity.toStringAsFixed(1)} ${stockUnit(item)} பயன்படுத்தப்பட்டது',
        );
      } else {
        final name = _expenseName.text.trim();
        final amount = toDouble(_amount.text);
        if (name.isEmpty) {
          snack(
            context,
            'Please enter the expense name',
            tone: SnackTone.error,
          );
          return;
        }
        if (amount <= 0) {
          snack(
            context,
            'Please enter the expense amount',
            tone: SnackTone.error,
          );
          return;
        }
        setState(() => _saving = true);
        await Hive.box('expense_records').add({
          'category': 'Others',
          'name': name,
          'amount': amount,
          'date': todayDate(),
          'time': currentTime(),
          'notes': _notes.text.trim(),
          'addedBy': currentUserName(),
          'createdAt': DateTime.now().toIso8601String(),
        });
        saved = bi(
          'Saved $name · ${money(amount)}',
          '$name · ${money(amount)} சேமிக்கப்பட்டது',
        );
      }

      if (mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        Navigator.of(context).pop();
        // The snack bar lives on the app's messenger, so it stays visible on
        // the screen people return to.
        if (messenger != null) {
          snack(context, saved, tone: SnackTone.success, messenger: messenger);
        }
      }
    } catch (_) {
      if (mounted) {
        snack(
          context,
          tamilUi
              ? 'சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.'
              : 'Could not save. Please try again.',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _milkForm() {
    final cows = cowNames();
    if (cows.isNotEmpty && !cows.contains(_cow)) _cow = cows.first;

    return Column(
      children: [
        if (cows.isNotEmpty) ...[
          _VoiceModeBanner(
            onTap: () => Navigator.of(context).pushReplacement(
              LiquidRoute<void>(builder: (_) => const VoiceMilkScreen()),
            ),
          ),
          const SizedBox(height: Space.s12),
        ],
        if (cows.isEmpty)
          const EmptyNote(
            icon: CupertinoIcons.info_circle,
            title: 'No cows yet',
            message: 'Add a cow before recording milk.',
          )
        else
          PickerField<String>(
            initialValue: _cow,
            isExpanded: true,
            borderRadius: BorderRadius.circular(Gold.r21),
            decoration: fieldStyle(
              tamilUi ? 'மாடு' : 'Cow',
              prefix: const Padding(
                padding: EdgeInsets.only(left: Space.s12, right: Space.s8),
                child: CowHoofIcon(size: Space.s32),
              ),
            ),
            items: [
              for (final c in cows)
                DropdownMenuItem<String>(value: c, child: AppText(c)),
            ],
            onChanged: (v) => setState(() => _cow = v ?? _cow),
          ),
        const SizedBox(height: Space.s12),
        Glass(
          radius: Gold.r21,
          blur: Space.s12,
          padding: const EdgeInsets.all(Space.s4),
          elevation: 0.62,
          // The ranch milks twice a day: morning and evening.
          child: LiquidSegmentBar(
            labels: tamilUi
                ? const ['காலை', 'மாலை']
                : const ['Morning', 'Evening'],
            index: _session == 'Evening' ? 1 : 0,
            onChanged: (value) =>
                setState(() => _session = const ['Morning', 'Evening'][value]),
          ),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _milk,
          focusNode: _milkFocus,
          autofocus: cows.isNotEmpty,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(next: cows.length > 1),
          decoration: fieldStyle(
            tamilUi ? 'பால் அளவு (லிட்டர்)' : 'Milk Quantity (Liter)',
            icon: CupertinoIcons.drop,
          ),
        ),
        if (cows.isNotEmpty) _milkHints(),
      ],
    );
  }

  /// One-tap help under the quantity: this cow's last quantity for the
  /// session (most cows give a steady amount), and a note when this session
  /// is already recorded today so it is not entered twice by mistake.
  Widget _milkHints() {
    final last = lastMilkQuantityFor(_cow, _session);
    final already = milkRecordedFor(_cow, _session, todayDate());
    if (last == null && already <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Space.s8),
      child: Wrap(
        spacing: Space.s8,
        runSpacing: Space.s8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (last != null)
            ActionChip(
              avatar: Icon(
                CupertinoIcons.arrow_counterclockwise,
                size: 16,
                color: Ink.violetDeep,
              ),
              label: Text(
                bi(
                  'Last: ${formatLitres(last)}',
                  'கடைசியாக: ${formatLitres(last)}',
                ),
              ),
              labelStyle: TextStyle(
                color: Ink.violetDeep,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
              backgroundColor: Ink.lavender,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onPressed: () {
                selectionFeedback();
                final text = last == last.roundToDouble()
                    ? last.toStringAsFixed(0)
                    : last.toString();
                _milk.value = TextEditingValue(
                  text: text,
                  selection: TextSelection.collapsed(offset: text.length),
                );
              },
            ),
          if (already > 0)
            Text(
              bi(
                'Already recorded ${formatLitres(already)} this session today',
                'இன்று இந்த நேரத்தில் ${formatLitres(already)} ஏற்கனவே பதிவாகியுள்ளது',
              ),
              style: TextStyle(
                color: Ink.amberText,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }

  Widget _stockUseForm() {
    return Column(
      children: [
        for (int i = 0; i < _stockItems.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s8),
            child: Pressable(
              radius: Gold.r21,
              onTap: () => setState(() => _stockItem = i),
              child: AnimatedContainer(
                duration: Gold.base,
                curve: Gold.ease,
                padding: const EdgeInsets.all(Space.s12),
                decoration: ShapeDecoration(
                  shape: SquircleBorder(
                    radius: Gold.r21,
                    side: BorderSide(
                      color: _stockItem == i
                          ? Colors.transparent
                          : Ink.surface.withValues(alpha: 0.80),
                    ),
                  ),
                  gradient: _stockItem == i
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Ink.violet, Ink.violetDeep],
                        )
                      : LinearGradient(
                          colors: [
                            Ink.surface.withValues(alpha: 0.72),
                            Ink.surface.withValues(alpha: 0.48),
                          ],
                        ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: Space.s32,
                      height: Space.s32,
                      decoration: ShapeDecoration(
                        shape: const SquircleBorder(radius: Gold.r13),
                        color: _stockItem == i
                            ? Colors.white.withValues(alpha: 0.20)
                            : Ink.violet.withValues(alpha: 0.10),
                      ),
                      child: Center(
                        child: RanchIcon(
                          type: _stockIcons[i],
                          size: Space.s20,
                          color: _stockItem == i ? Colors.white : Ink.violet,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.s12),
                    Expanded(
                      child: AppText(
                        _stockItems[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _stockItem == i ? Colors.white : Ink.navy,
                          fontWeight: FontWeight.w600,
                          fontSize: Gold.t13,
                        ),
                      ),
                    ),
                    AppText(
                      tamilUi
                          ? '${stockBalance(_stockItems[i]).toStringAsFixed(1)} ${stockUnit(_stockItems[i])} உள்ளது'
                          : '${stockBalance(_stockItems[i]).toStringAsFixed(1)} ${stockUnit(_stockItems[i])} left',
                      style: TextStyle(
                        color: _stockItem == i
                            ? Colors.white.withValues(alpha: 0.80)
                            : Ink.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _qty,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle(
            tamilUi
                ? 'பயன்படுத்திய அளவு (${stockUnit(_stockItems[_stockItem])})'
                : 'Quantity used (${stockUnit(_stockItems[_stockItem])})',
            icon: CupertinoIcons.cube_box,
          ),
        ),
      ],
    );
  }

  Widget _otherExpenseForm() {
    return Column(
      children: [
        SuggestionField(
          controller: _expenseName,
          suggestions: frequentNameSuggestions(expenseRows(), 'name'),
          label: 'Expense Name',
          icon: CupertinoIcons.doc_text,
          // Picking a usual expense offers its last amount, still editable.
          onSelected: (name) {
            if (_amount.text.trim().isNotEmpty) return;
            final last = lastExpenseAmountFor(name);
            if (last != null) _amount.text = last.toStringAsFixed(0);
          },
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle('Amount', icon: Icons.currency_rupee_rounded),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: tamilUi ? 'புதிய பதிவு' : 'Add Entry',
      children: [
        Glass(
          radius: Gold.r21,
          blur: Space.s12,
          padding: const EdgeInsets.all(Space.s4),
          elevation: 0.62,
          child: LiquidSegmentBar(
            labels: tamilUi
                ? const ['பால்', 'தீவனம்', 'இதர செலவு']
                : const ['Milk', 'Stock Use', 'Others'],
            icons: const [
              CupertinoIcons.drop_fill,
              CupertinoIcons.cube_box_fill,
              CupertinoIcons.doc_text_fill,
            ],
            index: _mode,
            onChanged: (value) => setState(() => _mode = value),
          ),
        ),
        const SizedBox(height: Space.s20),
        AnimatedSize(
          duration: Gold.base,
          curve: Gold.ease,
          alignment: Alignment.topCenter,
          child: switch (_mode) {
            0 => _milkForm(),
            1 => _stockUseForm(),
            _ => _otherExpenseForm(),
          },
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle(
            tamilUi ? 'குறிப்பு (விருப்பம்)' : 'Notes (optional)',
          ),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: switch (_mode) {
            0 => tamilUi ? 'பால் பதிவை சேமி' : 'Save Milk Entry',
            1 => tamilUi ? 'தீவனத்தை கழி' : 'Use Stock',
            _ => 'Save Other Expense',
          },
          icon: CupertinoIcons.checkmark_alt,
          busy: _saving,
          onPressed: _save,
        ),
        if (_mode == 0 && cowNames().length > 1) ...[
          const SizedBox(height: Space.s12),
          GhostButton(
            label: bi('Save & Next Cow', 'சேமித்து அடுத்த மாடு'),
            icon: CupertinoIcons.arrow_right,
            onPressed: _saving ? null : () => _save(next: true),
          ),
        ],
      ],
    );
  }
}

// =============================================================================
//  PART 12 — DOCTOR, CALVING, SALE, DEATH
// =============================================================================

class DoctorScreen extends StatefulWidget {
  final dynamic animalKey;
  const DoctorScreen({super.key, required this.animalKey});

  @override
  State<DoctorScreen> createState() => _DoctorScreenState();
}

class _DoctorScreenState extends State<DoctorScreen> {
  int _visit = 0;
  // The breed injection used most often on this ranch comes first.
  String _semen = _usualSemen();
  bool _saving = false;

  static String _usualSemen() {
    final used = frequentNameSuggestions(
      doctorRows(),
      'injection',
      where: (r) => txt(r, 'type') == 'Pregnancy Injection',
    );
    for (final name in used) {
      if (semenTypes.contains(name)) return name;
    }
    return semenTypes.first;
  }

  final _problem = TextEditingController();
  final _medicine = TextEditingController();
  final _cost = TextEditingController();
  final _notes = TextEditingController();

  @override
  void dispose() {
    _problem.dispose();
    _medicine.dispose();
    _cost.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!canRecordEntries) {
      snack(
        context,
        tamilUi
            ? 'இந்த பதிவு செய்ய அனுமதி இல்லை'
            : 'Your ranch role does not allow doctor entries',
        tone: SnackTone.error,
      );
      return;
    }
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      snack(context, 'Animal not found', tone: SnackTone.error);
      return;
    }
    if (_visit == 0 && _problem.text.trim().isEmpty) {
      snack(
        context,
        tamilUi
            ? 'உடல்நிலை பிரச்சனையை எழுதவும்'
            : 'Please describe the problem',
        tone: SnackTone.error,
      );
      return;
    }
    final animal = withKey(widget.animalKey, raw);
    if (_visit == 1 && txt(animal, 'gender', 'Female') != 'Female') {
      snack(
        context,
        'Pregnancy can only be recorded for a female animal',
        tone: SnackTone.error,
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await Hive.box('doctor_records').add({
        'cow': txt(animal, 'name'),
        'type': _visit == 0 ? 'Problem / Treatment' : 'Pregnancy Injection',
        'problem': _visit == 0 ? _problem.text.trim() : 'Pregnancy injection',
        'injection': _visit == 0 ? _medicine.text.trim() : _semen,
        'cost': toDouble(_cost.text),
        'date': todayDate(),
        'time': currentTime(),
        'notes': _notes.text.trim(),
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      });

      if (_visit == 1) {
        await updateAnimalEntryFields(widget.animalKey, {
          'pregnancyStartDate': todayDate(),
          'pregnancyInjection': _semen,
          'milkingStopDate': '',
        });
        await addRanchNotification(
          title: 'Pregnancy recorded',
          titleTa: 'சினைப் பதிவு சேமிக்கப்பட்டது',
          message: '${txt(animal, 'name')} • ${todayDate()} • $_semen',
          type: 'important',
          sourceId: 'pregnancy-${txt(animal, 'name')}-${todayDate()}',
        );
      }
      AutoSyncService.scheduleSync(reason: 'doctor visit saved');
      if (mounted) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final name = txt(animal, 'name');
        Navigator.of(context).pop();
        snack(
          context,
          _visit == 1
              ? bi(
                  'Pregnancy recorded · $name',
                  'சினைப் பதிவு சேமிக்கப்பட்டது · $name',
                )
              : bi(
                  'Doctor visit saved · $name',
                  'மருத்துவர் பதிவு சேமிக்கப்பட்டது · $name',
                ),
          tone: SnackTone.success,
          messenger: messenger,
        );
      }
    } catch (error) {
      if (mounted) {
        snack(
          context,
          '${bi('Could not save', 'சேமிக்க முடியவில்லை')}: $error',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      return FormPage(
        title: tamilUi ? 'மருத்துவர் பதிவு' : 'Doctor Visit',
        children: const [
          EmptyNote(
            icon: CupertinoIcons.search,
            title: 'Animal not found',
            message: 'This record is no longer available.',
          ),
        ],
      );
    }
    final animal = asMap(raw);
    final female = !isMaleAnimal(animal);
    if (!female) _visit = 0;

    return FormPage(
      title: !female
          ? bi('Add Doctor Visit', 'மருத்துவர் பதிவு')
          : tamilUi
          ? 'மருத்துவர் / சினை பதிவு'
          : 'Add Doctor Visit',
      children: [
        Glass(
          radius: Gold.r21,
          padding: const EdgeInsets.all(Space.s16),
          elevation: 0.62,
          child: Row(
            children: [
              CowHoofIcon(size: Gold.t21, color: Ink.violet),
              const SizedBox(width: Space.s12),
              Expanded(
                child: AppText(
                  txt(animal, 'name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t16,
                  ),
                ),
              ),
              AppText(
                '#${txt(animal, 'id')}',
                style: TextStyle(
                  color: Ink.muted,
                  fontWeight: FontWeight.w700,
                  fontSize: Gold.t11,
                ),
              ),
            ],
          ),
        ),
        if (female) ...[
          const SizedBox(height: Space.s12),
          Glass(
            radius: Gold.r21,
            blur: Space.s12,
            padding: const EdgeInsets.all(Space.s4),
            elevation: 0.62,
            child: LiquidSegmentBar(
              labels: tamilUi
                  ? const ['மருத்துவம்', 'சினை ஊசி']
                  : const ['Problem', 'Pregnancy Injection'],
              index: _visit,
              onChanged: (value) => setState(() => _visit = value),
            ),
          ),
        ],
        const SizedBox(height: Space.s12),
        if (_visit == 0) ...[
          // Problems and medicines already used on this ranch are offered
          // as people type, most frequent first.
          SuggestionField(
            controller: _problem,
            suggestions: frequentNameSuggestions(
              doctorRows(),
              'problem',
              where: (r) => txt(r, 'type') != 'Pregnancy Injection',
            ),
            label: tamilUi ? 'உடல்நிலை பிரச்சனை' : 'Problem',
            icon: Icons.healing_rounded,
          ),
          const SizedBox(height: Space.s12),
          SuggestionField(
            controller: _medicine,
            suggestions: frequentNameSuggestions(
              doctorRows(),
              'injection',
              where: (r) => txt(r, 'type') != 'Pregnancy Injection',
            ),
            label: tamilUi ? 'ஊசி / மருந்து' : 'Injection / Medicine',
            icon: Icons.vaccines_rounded,
          ),
        ] else
          PickerField<String>(
            initialValue: _semen,
            isExpanded: true,
            borderRadius: BorderRadius.circular(Gold.r21),
            decoration: fieldStyle(
              tamilUi ? 'சினை ஊசி வகை' : 'Breed Injection Name',
              icon: Icons.science_outlined,
            ),
            items: [
              for (final s in semenTypes)
                DropdownMenuItem<String>(value: s, child: AppText(s)),
            ],
            onChanged: (v) => setState(() => _semen = v ?? _semen),
          ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle(
            tamilUi ? 'செலவு' : 'Cost',
            icon: Icons.currency_rupee_rounded,
          ),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle(
            tamilUi ? 'குறிப்பு (விருப்பம்)' : 'Notes (optional)',
          ),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: tamilUi ? 'பதிவை சேமி' : 'Save Doctor Visit',
          icon: CupertinoIcons.checkmark_alt,
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
//  Calf born
// -----------------------------------------------------------------------------

class CalfBornScreen extends StatefulWidget {
  final dynamic motherKey;
  const CalfBornScreen({super.key, required this.motherKey});

  @override
  State<CalfBornScreen> createState() => _CalfBornScreenState();
}

class _CalfBornScreenState extends State<CalfBornScreen> {
  final _name = TextEditingController();
  final _notes = TextEditingController();
  String _breed = breeds.first;
  String _gender = 'Female';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final raw = Hive.box('animals').get(widget.motherKey);
    if (raw is Map) {
      final motherBreed = txt(asMap(raw), 'breed');
      if (breeds.contains(motherBreed)) _breed = motherBreed;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!canEditAnimals) {
      snack(
        context,
        'Only admins and editors can register a calf birth',
        tone: SnackTone.error,
      );
      return;
    }
    final raw = Hive.box('animals').get(widget.motherKey);
    if (raw == null) {
      snack(context, 'Mother not found', tone: SnackTone.error);
      return;
    }

    final mother = withKey(widget.motherKey, raw);
    if (txt(mother, 'pregnancyStartDate').isEmpty) {
      snack(
        context,
        'No active pregnancy is recorded for this animal',
        tone: SnackTone.error,
      );
      return;
    }
    // Compute the id once; calling nextId twice would allocate two numbers and
    // leave a gap, or worse, disagree with the name that was defaulted from it.
    final calfId = nextId('calf');
    final calfName = _name.text.trim().isEmpty ? calfId : _name.text.trim();

    final taken = animals(
      all: true,
    ).any((a) => txt(a, 'name').toLowerCase() == calfName.toLowerCase());
    if (taken) {
      snack(
        context,
        bi(
          'An animal named "$calfName" already exists',
          '"$calfName" என்ற பெயரில் ஏற்கெனவே ஒரு கால்நடை உள்ளது',
        ),
        tone: SnackTone.error,
      );
      return;
    }

    setState(() => _saving = true);
    final animalsBox = Hive.box('animals');
    final calvingBox = Hive.box('calving_records');
    dynamic calfKey;
    dynamic calvingKey;
    try {
      final birthDate = todayDate();
      final birthTime = currentTime();
      final wasCalf = txt(mother, 'type') == 'calf';
      final motherCowId = wasCalf ? nextId('cow') : txt(mother, 'id');
      final newborn = <String, dynamic>{
        'type': 'calf',
        'name': calfName,
        'id': calfId,
        'breed': _breed,
        'dob': birthDate,
        'ageYears': 0,
        'ageMonths': 0,
        'ageDays': 0,
        'status': 'Active',
        'mother': txt(mother, 'name'),
        'motherId': motherCowId,
        'arrivalDate': birthDate,
        'source': 'Born',
        'purchaseAmount': 0.0,
        'gender': _gender,
        'birthTime': birthTime,
        'pregnancyStartDate': '',
        'pregnancyInjection': '',
        'milkingStopDate': '',
        'notes': _notes.text.trim(),
        'imageUrl': '',
        'imageData': '',
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      };
      calfKey = await animalsBox.add(newborn);

      calvingKey = await calvingBox.add({
        'mother': txt(mother, 'name'),
        'motherId': motherCowId,
        'calfName': calfName,
        'calfId': calfId,
        'date': birthDate,
        'time': birthTime,
        'gender': _gender,
        'breed': _breed,
        'notes': _notes.text.trim(),
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      });

      // First calving promotes a heifer from Calves to Cows and starts her
      // lactation. A cow remains a cow and simply begins the next lactation.
      await animalsBox.put(
        widget.motherKey,
        motherAfterCalving(
          asMap(raw),
          cowId: motherCowId,
          calfName: calfName,
          calfId: calfId,
          birthDate: birthDate,
          birthTime: birthTime,
        ),
      );

      await addRanchNotification(
        title: 'New calf born',
        titleTa: 'புதிய கன்று பிறந்தது',
        message: '$calfName • Mother ${txt(mother, 'name')} • $birthDate',
        messageTa: '$calfName • தாய் ${txt(mother, 'name')} • $birthDate',
        type: 'important',
        sourceId: 'calf-$calfId-$birthDate',
      );

      AutoSyncService.scheduleSync(reason: 'calf birth saved');
      if (!mounted) return;
      snack(
        context,
        wasCalf
            ? '${txt(mother, 'name')} moved to Cows and milking started'
            : 'Newborn calf saved and milking restarted',
        tone: SnackTone.success,
      );
      Navigator.of(context).pop();
      Navigator.of(context).maybePop();
    } catch (error) {
      // Keep mother/newborn/calving history consistent if any write fails.
      if (calvingKey != null) await calvingBox.delete(calvingKey);
      if (calfKey != null) await animalsBox.delete(calfKey);
      await animalsBox.put(widget.motherKey, asMap(raw));
      if (mounted) {
        snack(
          context,
          'Birth was not saved. Please try again',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = Hive.box('animals').get(widget.motherKey);
    final motherName = raw == null ? '' : txt(asMap(raw), 'name');

    return FormPage(
      title: 'Calf Born',
      children: [
        Glass(
          radius: Gold.r21,
          padding: const EdgeInsets.all(Space.s16),
          elevation: 0.62,
          child: Row(
            children: [
              Icon(
                Icons.family_restroom_rounded,
                color: Ink.violet,
                size: Gold.t21,
              ),
              const SizedBox(width: Space.s12),
              Expanded(
                child: AppText(
                  '${bi('Mother', 'தாய்')}  ${localizedAnimalLabel(motherName)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t13,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.words,
          decoration: fieldStyle(
            'Calf Name (auto if blank)',
            icon: CupertinoIcons.pencil,
          ),
        ),
        const SizedBox(height: Space.s12),
        PickerField<String>(
          initialValue: _breed,
          isExpanded: true,
          borderRadius: BorderRadius.circular(Gold.r21),
          decoration: fieldStyle('Breed', icon: CupertinoIcons.square_grid_2x2),
          items: [
            for (final b in breeds)
              DropdownMenuItem<String>(value: b, child: AppText(b)),
          ],
          onChanged: (v) => setState(() => _breed = v ?? _breed),
        ),
        const SizedBox(height: Space.s12),
        PickerField<String>(
          initialValue: _gender,
          isExpanded: true,
          borderRadius: BorderRadius.circular(Gold.r21),
          decoration: fieldStyle('Gender', icon: Icons.wc_rounded),
          items: const [
            DropdownMenuItem<String>(value: 'Female', child: AppText('Female')),
            DropdownMenuItem<String>(value: 'Male', child: AppText('Male')),
          ],
          onChanged: (v) => setState(() => _gender = v ?? _gender),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle('Notes (optional)'),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: 'Save Newborn Calf',
          icon: CupertinoIcons.checkmark_alt,
          start: Ink.green,
          end: const Color(0xFF1B7A4A),
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
//  Sell an animal
// -----------------------------------------------------------------------------

List<Map<String, dynamic>> ranchCustomers() {
  if (!Hive.isBoxOpen('ranch_customers')) return const [];
  final rows = Hive.box('ranch_customers').values
      .whereType<Map>()
      .map(asMap)
      .where((row) => txt(row, 'name').isNotEmpty)
      .toList();
  rows.sort((a, b) => txt(a, 'name').compareTo(txt(b, 'name')));
  return rows;
}

class PregnantCowsScreen extends StatelessWidget {
  const PregnantCowsScreen({super.key});

  /// Average cattle gestation length used for the expected calving date.
  static const gestationDays = 283;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Ink.canvasTop,
    appBar: AppBar(
      centerTitle: true,
      leading: const _BackButton(),
      title: AppText(tamilUi ? 'சினை மாடுகள்' : 'Pregnant Cows'),
    ),
    body: ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('animals').listenable(),
      builder: (_, _, _) {
        final cows =
            animals()
                .where(
                  (animal) =>
                      txt(animal, 'gender', 'Female') == 'Female' &&
                      txt(animal, 'pregnancyStartDate').isNotEmpty &&
                      txt(animal, 'status', 'Active') == 'Active',
                )
                .toList()
              ..sort(
                (a, b) => txt(
                  a,
                  'pregnancyStartDate',
                ).compareTo(txt(b, 'pregnancyStartDate')),
              );
        return Shell(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: Gold.contentWidth + Space.s88,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  Space.s20,
                  Space.s12,
                  Space.s20,
                  Space.s56,
                ),
                children: [
                  if (cows.isNotEmpty) ...[
                    _PregnancySummary(count: cows.length),
                    const SizedBox(height: Space.s16),
                  ],
                  if (cows.isEmpty)
                    SizedBox(
                      width: double.infinity,
                      child: EmptyNote(
                        icon: CupertinoIcons.heart,
                        title: bi('No pregnant cows', 'சினை மாடுகள் இல்லை'),
                        message: bi(
                          'Record a pregnancy injection from a cow profile to see her here.',
                          'மாட்டின் profile-ல் சினை ஊசியைப் பதிவு செய்தால் இங்கே தெரியும்.',
                        ),
                        actionLabel: bi('Open cows', 'மாடுகளைத் திற'),
                        onAction: () => push(
                          context,
                          const AnimalsScreen(initialTab: 0, standalone: true),
                        ),
                      ),
                    )
                  else
                    for (final cow in cows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s12),
                        child: _PregnancyCard(animal: cow),
                      ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _PregnancySummary extends StatelessWidget {
  final int count;
  const _PregnancySummary({required this.count});

  @override
  Widget build(BuildContext context) => Glass(
    radius: Gold.r27,
    padding: const EdgeInsets.all(Space.s20),
    elevation: 0.9,
    child: Row(
      children: [
        Container(
          width: Space.s56,
          height: Space.s56,
          decoration: ShapeDecoration(
            shape: SquircleBorder(radius: Gold.r21),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Ink.violet, Ink.violetDeep],
            ),
          ),
          child: const Icon(
            CupertinoIcons.heart_fill,
            color: Colors.white,
            size: Gold.t27,
          ),
        ),
        const SizedBox(width: Space.s16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(
                '$count',
                style: TextStyle(
                  color: Ink.navy,
                  fontSize: Gold.t34,
                  fontWeight: FontWeight.w700,
                  height: 1.05,
                ),
              ),
              Text(
                bi(
                  count == 1 ? 'Pregnant cow' : 'Pregnant cows',
                  'சினை மாடுகள்',
                ),
                style: TextStyle(
                  color: Ink.muted,
                  fontSize: Gold.t13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _PregnancyCard extends StatelessWidget {
  final Map<String, dynamic> animal;
  const _PregnancyCard({required this.animal});

  @override
  Widget build(BuildContext context) {
    final start = DateTime.tryParse(txt(animal, 'pregnancyStartDate'));
    final days = start == null
        ? 0
        : daysSince(txt(animal, 'pregnancyStartDate'));
    const total = PregnantCowsScreen.gestationDays;
    final progress = (days / total).clamp(0.0, 1.0);
    final due = start?.add(const Duration(days: total));
    final left = total - days;
    final dueText = due == null
        ? ''
        : '${due.year}-${two(due.month)}-${two(due.day)}';
    return Glass(
      radius: Gold.r27,
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: () => push(context, AnimalProfileScreen(animalKey: animal['key'])),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AnimalAvatar(animal: animal, radius: Space.s28),
              const SizedBox(width: Space.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(
                      txt(animal, 'name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: Gold.t16,
                        fontWeight: FontWeight.w700,
                        color: Ink.navy,
                      ),
                    ),
                    const SizedBox(height: Space.s2),
                    Text(
                      [
                        ui(txt(animal, 'breed', 'Unknown breed')),
                        if (txt(animal, 'pregnancyInjection').isNotEmpty)
                          ui(txt(animal, 'pregnancyInjection')),
                      ].join(' \u2022 '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Ink.muted,
                        fontSize: Gold.t11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(CupertinoIcons.chevron_right, color: Ink.faint),
            ],
          ),
          const SizedBox(height: Space.s12),
          ClipRRect(
            borderRadius: BorderRadius.circular(Gold.r8),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: Space.s8,
              color: left <= 14 ? Ink.amber : Ink.violetDeep,
              backgroundColor: Ink.violet.withValues(alpha: .12),
            ),
          ),
          const SizedBox(height: Space.s8),
          Row(
            children: [
              Expanded(
                child: Text(
                  bi('Day $days of $total', '$total-ல் $days-வது நாள்'),
                  style: TextStyle(
                    color: Ink.body,
                    fontSize: Gold.t13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (dueText.isNotEmpty)
                Text(
                  left > 0
                      ? bi('Due $dueText', 'கன்று ஈனும் தேதி $dueText')
                      : bi('Due now', 'கன்று ஈனும் நேரம்'),
                  style: TextStyle(
                    color: left <= 14 ? Ink.amberText : Ink.violetDeep,
                    fontSize: Gold.t13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GlobalSwipeBack extends StatefulWidget {
  final Widget child;
  const _GlobalSwipeBack({required this.child});
  @override
  State<_GlobalSwipeBack> createState() => _GlobalSwipeBackState();
}

class _GlobalSwipeBackState extends State<_GlobalSwipeBack>
    with WidgetsBindingObserver {
  Timer? _keyboardTimer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_revealInput);
  }

  @override
  void didChangeMetrics() => _revealInput();
  void _revealInput() {
    _keyboardTimer?.cancel();
    _keyboardTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null || !focusContext.mounted) return;
      Scrollable.ensureVisible(
        focusContext,
        alignment: .35,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _keyboardTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_revealInput);
    super.dispose();
  }

  Offset? _start;
  bool _pageAbove = false;
  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) {
      _start = event.position;
      // A pushed page has the native interactive back swipe from the leading
      // edge; this listener only handles that edge on the root workspace.
      _pageAbove = rootNavigatorKey.currentState?.canPop() ?? false;
    },
    onPointerCancel: (_) => _start = null,
    onPointerUp: (event) {
      final start = _start;
      _start = null;
      if (vendorSwipeInProgress) return;
      if (start == null) return;
      final width = MediaQuery.sizeOf(context).width;
      if (start.dx > 28 && start.dx < width - 28) return;
      final delta = event.position - start;
      if (((start.dx <= 28 && delta.dx > 78 && !_pageAbove) ||
              (start.dx >= width - 28 && delta.dx < -78)) &&
          delta.dy.abs() < 56) {
        FocusManager.instance.primaryFocus?.unfocus();
        final navigator = rootNavigatorKey.currentState;
        navigator?.maybePop();
      }
    },
    child: widget.child,
  );
}

Map<String, dynamic>? ranchCustomerNamed(String name) {
  final folded = name.trim().toLowerCase();
  for (final customer in ranchCustomers()) {
    if (txt(customer, 'name').toLowerCase() == folded) return customer;
  }
  return null;
}

Future<Map<String, dynamic>> saveRanchCustomer({
  required String name,
  String place = '',
  String contact = '',
}) async {
  final cleanName = name.trim();
  final existing = ranchCustomerNamed(cleanName);
  final id = txt(existing ?? {}, 'customerId', cloudSafeId(cleanName));
  final row = <String, dynamic>{
    ...?existing,
    'customerId': id,
    'name': cleanName,
    'place': place.trim(),
    'contact': contact.trim(),
    'updatedAtMillis': DateTime.now().millisecondsSinceEpoch,
    'updatedAtText': DateTime.now().toIso8601String(),
    'pendingUpload': true,
    'addedBy': currentUserName(),
  };
  await Hive.box('ranch_customers').put(id, row);
  AutoSyncService.markDirty(reason: 'ranch customer');
  return row;
}

Future<Map<String, dynamic>?> showAddRanchCustomer(BuildContext context) async {
  final name = TextEditingController();
  final place = TextEditingController();
  final contact = TextEditingController();
  String? error;
  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AppleAlert(
        shape: const SquircleBorder(radius: Gold.r27),
        backgroundColor: const Color(0xF7FFFFFF),
        title: AppText(tamilUi ? 'வாடிக்கையாளரை சேர்' : 'Add customer'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: fieldStyle(tamilUi ? 'பெயர்' : 'Customer name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: place,
                textCapitalization: TextCapitalization.words,
                decoration: fieldStyle(
                  tamilUi ? 'இடம் (விருப்பம்)' : 'Place (optional)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: contact,
                keyboardType: TextInputType.phone,
                decoration: fieldStyle(
                  tamilUi ? 'தொடர்பு (விருப்பம்)' : 'Contact (optional)',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                AppText(error!, style: TextStyle(color: Ink.red)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const AppText('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (name.text.trim().isEmpty) {
                update(
                  () => error = tamilUi
                      ? 'பெயரை உள்ளிடவும்'
                      : 'Enter a customer name',
                );
                return;
              }
              final saved = await saveRanchCustomer(
                name: name.text,
                place: place.text,
                contact: contact.text,
              );
              if (dialogContext.mounted) Navigator.pop(dialogContext, saved);
            },
            child: const AppText('Save'),
          ),
        ],
      ),
    ),
  );
  name.dispose();
  place.dispose();
  contact.dispose();
  return result;
}

Widget customerPicker({
  required BuildContext context,
  required TextEditingController customer,
  required TextEditingController place,
  required TextEditingController contact,
  required VoidCallback refresh,
  bool allowOwnUse = false,
}) {
  final customers = ranchCustomers();
  final selected = ranchCustomerNamed(customer.text) == null
      ? null
      : customer.text;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: PickerField<String>(
              key: ValueKey('customer-${customer.text}-${customers.length}'),
              initialValue: selected,
              isExpanded: true,
              decoration: fieldStyle(
                tamilUi ? 'வாடிக்கையாளரை தேர்வு செய்' : 'Select customer',
                icon: CupertinoIcons.person,
              ),
              items: [
                for (final item in customers)
                  DropdownMenuItem(
                    value: txt(item, 'name'),
                    child: AppText(txt(item, 'name')),
                  ),
              ],
              onChanged: (value) {
                customer.text = value ?? '';
                final saved = ranchCustomerNamed(customer.text);
                place.text = txt(saved ?? {}, 'place');
                contact.text = txt(saved ?? {}, 'contact');
                refresh();
              },
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: () async {
              final saved = await showAddRanchCustomer(context);
              if (saved == null) return;
              customer.text = txt(saved, 'name');
              place.text = txt(saved, 'place');
              contact.text = txt(saved, 'contact');
              refresh();
            },
            icon: const Icon(CupertinoIcons.person_badge_plus_fill),
            label: AppText(tamilUi ? 'சேர்' : 'Add customer'),
          ),
        ],
      ),
      if (allowOwnUse) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: ChoiceChip(
            key: const ValueKey('own-use-customer'),
            label: AppText(ownUseDisplayName),
            selected: isOwnUseCustomer(customer.text),
            showCheckmark: false,
            selectedColor: Ink.tint,
            labelStyle: TextStyle(
              color: isOwnUseCustomer(customer.text)
                  ? Colors.white
                  : Ink.violetDeep,
              fontWeight: FontWeight.w700,
            ),
            onSelected: (enabled) {
              customer.text = enabled ? ownUseDisplayName : '';
              if (!enabled) {
                place.clear();
                contact.clear();
              }
              refresh();
            },
          ),
        ),
      ],
      if (customer.text.isNotEmpty && !isOwnUseCustomer(customer.text)) ...[
        const SizedBox(height: 8),
        AppText(
          [
                place.text,
                contact.text,
              ].where((value) => value.trim().isNotEmpty).join(' · ').isEmpty
              ? (tamilUi ? 'விவரம் இல்லை' : 'No additional details')
              : [
                  place.text,
                  contact.text,
                ].where((value) => value.trim().isNotEmpty).join(' · '),
          style: TextStyle(color: Ink.muted, fontSize: 12),
        ),
      ],
    ],
  );
}

class SellAnimalScreen extends StatefulWidget {
  final dynamic animalKey;
  const SellAnimalScreen({super.key, required this.animalKey});

  @override
  State<SellAnimalScreen> createState() => _SellAnimalScreenState();
}

class _SellAnimalScreenState extends State<SellAnimalScreen> {
  final _amount = TextEditingController();
  final _notes = TextEditingController();
  final _customer = TextEditingController();
  final _customerPlace = TextEditingController();
  final _customerContact = TextEditingController();
  bool _withCalves = false;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    _customer.dispose();
    _customerPlace.dispose();
    _customerContact.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Guard before any await: a double tap must never record two sales.
    if (_saving) return;
    if (!canEditAnimals) {
      snack(
        context,
        'Only admins and editors can sell animals',
        tone: SnackTone.error,
      );
      return;
    }
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      snack(context, 'Animal not found', tone: SnackTone.error);
      return;
    }

    final animal = withKey(widget.animalKey, raw);
    if (txt(animal, 'status') == 'Sold') {
      snack(
        context,
        bi('This animal is already sold', 'இது ஏற்கனவே விற்கப்பட்டது'),
        tone: SnackTone.error,
      );
      return;
    }
    final price = toDouble(_amount.text);
    if (price <= 0) {
      snack(context, 'Please enter the sale amount', tone: SnackTone.error);
      return;
    }
    if (_customer.text.trim().isEmpty) {
      snack(context, 'Please select a customer', tone: SnackTone.error);
      return;
    }

    setState(() => _saving = true);
    try {
      final customer = await saveRanchCustomer(
        name: _customer.text,
        place: _customerPlace.text,
        contact: _customerContact.text,
      );
      final isCow = txt(animal, 'type') == 'cow';

      await Hive.box('sale_records').add({
        'category': isCow ? 'Cow Sale' : 'Calf Sale',
        'animal': txt(animal, 'name'),
        // Capitalised to match the Sell screen, so milk-sale filtering and any
        // report grouping see one consistent vocabulary.
        'type': isCow ? 'Cow' : 'Calf',
        'quantity': 1.0,
        'unit': 'Animal',
        'pricePerUnit': price,
        'amount': price,
        'customerId': txt(customer, 'customerId'),
        'customerName': txt(customer, 'name'),
        'customerPlace': txt(customer, 'place'),
        'customerContact': txt(customer, 'contact'),
        'date': todayDate(),
        'time': currentTime(),
        'notes': _notes.text.trim(),
        'withCalves': _withCalves,
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      });

      updateAnimal(animal, {'status': 'Sold'});
      if (_withCalves) {
        for (final calf in calvesOf(txt(animal, 'name'))) {
          updateAnimal(calf, {'status': 'Sold'});
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        snack(
          context,
          bi(
            'Could not save the sale. Try again.',
            'விற்பனையைச் சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.',
          ),
          tone: SnackTone.error,
        );
      }
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      return const FormPage(
        title: 'Sell Animal',
        children: [
          EmptyNote(
            icon: CupertinoIcons.search,
            title: 'Animal not found',
            message: 'This record is no longer available.',
          ),
        ],
      );
    }

    final animal = withKey(widget.animalKey, raw);
    final calfCount = calvesOf(txt(animal, 'name')).length;

    return FormPage(
      title: 'Sell Animal',
      children: [
        Glass(
          radius: Gold.r21,
          padding: const EdgeInsets.all(Space.s16),
          elevation: 0.62,
          child: Row(
            children: [
              AnimalAvatar(animal: animal, radius: Space.s20, decorate: false),
              const SizedBox(width: Space.s12),
              Expanded(
                child: AppText(
                  txt(animal, 'name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t16,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s12),
        customerPicker(
          context: context,
          customer: _customer,
          place: _customerPlace,
          contact: _customerContact,
          refresh: () => setState(() {}),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle(
            'Sale Price / Income',
            icon: Icons.currency_rupee_rounded,
          ),
        ),
        if (calfCount > 0) ...[
          const SizedBox(height: Space.s12),
          Glass(
            radius: Gold.r21,
            padding: const EdgeInsets.symmetric(
              horizontal: Space.s16,
              vertical: Space.s4,
            ),
            elevation: 0.62,
            child: SoundSwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _withCalves,
              activeThumbColor: Ink.violet,
              title: AppText(
                calfCount == 1
                    ? 'Sell 1 calf together'
                    : bi(
                        'Sell $calfCount calves together',
                        '$calfCount கன்றுகளையும் சேர்த்து விற்கவும்',
                      ),
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: Gold.t13,
                  color: Ink.navy,
                ),
              ),
              onChanged: (v) => setState(() => _withCalves = v),
            ),
          ),
        ],
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle('Notes (optional)'),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: 'Save Sale',
          icon: CupertinoIcons.checkmark_alt,
          start: Ink.green,
          end: const Color(0xFF1B7A4A),
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
//  Death record
// -----------------------------------------------------------------------------

class DeathScreen extends StatefulWidget {
  final dynamic animalKey;
  const DeathScreen({super.key, required this.animalKey});

  @override
  State<DeathScreen> createState() => _DeathScreenState();
}

class _DeathScreenState extends State<DeathScreen> {
  String _reason = deathReasons.first;
  final _cost = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _cost.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // One confirmation at a time: repeated taps must not open two dialogs.
    if (_saving) return;
    if (!canEditAnimals) {
      snack(
        context,
        'Only admins and editors can update animal status',
        tone: SnackTone.error,
      );
      return;
    }
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      snack(context, 'Animal not found', tone: SnackTone.error);
      return;
    }
    if (txt(withKey(widget.animalKey, raw), 'status') == 'Died') {
      snack(
        context,
        bi('Death already recorded', 'இறப்பு ஏற்கனவே பதிவு செய்யப்பட்டது'),
        tone: SnackTone.error,
      );
      return;
    }

    setState(() => _saving = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppleAlert(
        shape: const SquircleBorder(radius: Gold.r27),
        backgroundColor: Ink.surface,
        title: const AppText(
          'Record this death?',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: Gold.t16),
        ),
        content: const AppText(
          'The animal will be marked as died and removed from active lists. '
          'Its records stay in your reports.',
          style: TextStyle(fontSize: Gold.t13, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const AppText('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: AppText(
              'Confirm',
              style: TextStyle(color: Ink.red, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      if (mounted) setState(() => _saving = false);
      return;
    }

    try {
      final animal = withKey(widget.animalKey, raw);

      await Hive.box('death_records').add({
        'animal': txt(animal, 'name'),
        'type': txt(animal, 'type'),
        'reason': _reason,
        'cost': toDouble(_cost.text),
        'date': todayDate(),
        'time': currentTime(),
        'notes': _notes.text.trim(),
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      });

      updateAnimal(animal, {'status': 'Died'});
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        snack(
          context,
          bi(
            'Could not save. Try again.',
            'சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.',
          ),
          tone: SnackTone.error,
        );
      }
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final raw = Hive.box('animals').get(widget.animalKey);
    if (raw == null) {
      return const FormPage(
        title: 'Death Record',
        children: [
          EmptyNote(
            icon: CupertinoIcons.search,
            title: 'Animal not found',
            message: 'This record is no longer available.',
          ),
        ],
      );
    }
    final animal = asMap(raw);

    return FormPage(
      title: 'Death Record',
      children: [
        Glass(
          radius: Gold.r21,
          padding: const EdgeInsets.all(Space.s16),
          elevation: 0.62,
          child: Row(
            children: [
              CowHoofIcon(size: Gold.t21, color: Ink.red),
              const SizedBox(width: Space.s12),
              Expanded(
                child: AppText(
                  txt(animal, 'name'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t16,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s12),
        PickerField<String>(
          initialValue: _reason,
          isExpanded: true,
          borderRadius: BorderRadius.circular(Gold.r21),
          decoration: fieldStyle(
            'Reason',
            icon: CupertinoIcons.question_circle,
          ),
          items: [
            for (final r in deathReasons)
              DropdownMenuItem<String>(value: r, child: AppText(r)),
          ],
          onChanged: (v) => setState(() => _reason = v ?? _reason),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle(
            'Cost / Expense',
            icon: Icons.currency_rupee_rounded,
          ),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _notes,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: fieldStyle('Notes (optional)'),
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: 'Save Death Record',
          icon: CupertinoIcons.checkmark_alt,
          start: Ink.red,
          end: const Color(0xFFA82638),
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

// =============================================================================
//  PART 13 — SELL, RECORDS, REPORTS
// =============================================================================

class SellScreen extends StatefulWidget {
  final bool embedded;
  final int initialSection;
  const SellScreen({super.key, this.embedded = false, this.initialSection = 0});

  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  static const List<String> _types = ['Milk', 'Cow', 'Calf', 'Manure'];
  static const List<String> _stockItems = ['Vaikol', 'Thavudu'];

  late final int _section = widget.initialSection;
  int _type = 0;
  int _stockItem = 0;
  String _animal = '';
  bool _saving = false;
  bool _wasOwnUse = false;
  String _lastSalePrice = '';

  final _customer = TextEditingController();
  final _customerPlace = TextEditingController();
  final _customerContact = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  final _notes = TextEditingController();
  final _stockQty = TextEditingController();
  final _stockAmount = TextEditingController();
  final _stockNotes = TextEditingController();
  final _stockSupplier = TextEditingController();
  final _stockSupplierPlace = TextEditingController();
  final _stockSupplierContact = TextEditingController();

  @override
  void initState() {
    super.initState();
    _qty.addListener(_refresh);
    _price.addListener(_refresh);
    _customer.addListener(_customerChanged);
    _price.text = defaultMilkPrice().toStringAsFixed(0);
  }

  bool get _ownUse => _type == 0 && isOwnUseCustomer(_customer.text);

  void _customerChanged() {
    final ownUse = _ownUse;
    if (ownUse && !_wasOwnUse) {
      _lastSalePrice = _price.text;
      _price.text = '0';
    } else if (!ownUse && _wasOwnUse) {
      _price.text = _lastSalePrice.isEmpty
          ? defaultMilkPrice().toStringAsFixed(0)
          : _lastSalePrice;
    }
    _wasOwnUse = ownUse;
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _qty.removeListener(_refresh);
    _price.removeListener(_refresh);
    _customer.removeListener(_customerChanged);
    _customer.dispose();
    _customerPlace.dispose();
    _customerContact.dispose();
    _qty.dispose();
    _price.dispose();
    _notes.dispose();
    _stockQty.dispose();
    _stockAmount.dispose();
    _stockNotes.dispose();
    _stockSupplier.dispose();
    _stockSupplierPlace.dispose();
    _stockSupplierContact.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _sellable {
    if (_type == 1) return animalsBy('cow');
    if (_type == 2) return animalsBy('calf');
    return const [];
  }

  String get _unit => _type == 0 ? 'Liter' : (_type == 3 ? 'Load' : 'Animal');

  bool get _isAnimalSale => _type == 1 || _type == 2;

  double get _amount => _ownUse
      ? 0.0
      : _isAnimalSale
      ? toDouble(_price.text)
      : toDouble(_qty.text) * toDouble(_price.text);

  Future<void> _save() async {
    if (_saving) return;
    try {
      if (_isAnimalSale && !canEditAnimals) {
        snack(
          context,
          'Only admins and editors can sell cows or calves',
          tone: SnackTone.error,
        );
        return;
      }
      if (!_isAnimalSale && !canRecordEntries) {
        snack(
          context,
          'Your ranch role does not allow recording sales',
          tone: SnackTone.error,
        );
        return;
      }
      final amount = _amount;
      if (!amount.isFinite || (!_ownUse && amount <= 0)) {
        snack(context, 'Please enter an amount', tone: SnackTone.error);
        return;
      }

      String item = _types[_type];
      double quantity = toDouble(_qty.text);
      double perUnit = _ownUse ? 0.0 : toDouble(_price.text);
      if (!_isAnimalSale && (quantity <= 0 || (!_ownUse && perUnit <= 0))) {
        snack(
          context,
          'Please enter a valid quantity and price',
          tone: SnackTone.error,
        );
        return;
      }

      if (!_ownUse) {
        if (_customer.text.trim().isEmpty) {
          snack(
            context,
            'Please enter the customer name',
            tone: SnackTone.error,
          );
          return;
        }
      }
      if (_type == 0) {
        if (!quantity.isFinite || quantity <= 0) {
          snack(
            context,
            'Please enter the milk quantity',
            tone: SnackTone.error,
          );
          return;
        }
        if (quantity > availableMilk('Today')) {
          snack(
            context,
            'Cannot sell more than the milk available today',
            tone: SnackTone.error,
          );
          return;
        }
      }

      Map<String, dynamic>? animal;
      if (_isAnimalSale) {
        final list = _sellable;
        if (list.isEmpty) {
          snack(context, 'No animals available to sell', tone: SnackTone.error);
          return;
        }
        final selected = _animal.isEmpty ? '${list.first['key']}' : _animal;
        final matches = list.where((a) => '${a['key']}' == selected).toList();
        if (matches.isEmpty) {
          snack(context, 'Please choose an animal', tone: SnackTone.error);
          return;
        }
        animal = matches.first;
        item = txt(animal, 'name');
        quantity = 1;
        perUnit = amount;
      }

      setState(() => _saving = true);

      final customer = _ownUse
          ? <String, dynamic>{}
          : await saveRanchCustomer(
              name: _customer.text,
              place: _customerPlace.text,
              contact: _customerContact.text,
            );

      await Hive.box('sale_records').add({
        'category': _ownUse ? 'Milk Own Use' : '${_types[_type]} Sale',
        'ownUse': _ownUse,
        'animal': item,
        'customerId': txt(customer, 'customerId'),
        'customerName': _ownUse
            ? ownUseDisplayName
            : txt(customer, 'name', _customer.text.trim()),
        'customerPlace': txt(customer, 'place'),
        'customerContact': txt(customer, 'contact'),
        'type': _types[_type],
        'quantity': quantity,
        'unit': _unit,
        'pricePerUnit': perUnit,
        'amount': amount,
        'date': todayDate(),
        'time': currentTime(),
        'notes': _notes.text.trim(),
        'addedBy': currentUserName(),
        'createdAt': DateTime.now().toIso8601String(),
      });

      if (animal != null) updateAnimal(animal, {'status': 'Sold'});

      if (!mounted) return;
      snack(
        context,
        _ownUse
            ? bi(
                'Own use milk saved',
                'சொந்த பயன்பாட்டுப் பால் சேமிக்கப்பட்டது',
              )
            : bi('Sale saved', 'விற்பனை சேமிக்கப்பட்டது'),
        tone: SnackTone.success,
      );
      setState(() {
        _saving = false;
        _qty.clear();
        _customer.clear();
        _customerPlace.clear();
        _customerContact.clear();
        _notes.clear();
        _animal = '';
        _price.text = _type == 0 ? defaultMilkPrice().toStringAsFixed(0) : '';
      });
    } catch (_) {
      if (mounted) {
        snack(
          context,
          tamilUi
              ? 'சேமிக்க முடியவில்லை. மீண்டும் முயற்சிக்கவும்.'
              : 'Could not save. Please try again.',
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _customerFields() {
    return customerPicker(
      context: context,
      customer: _customer,
      place: _customerPlace,
      contact: _customerContact,
      allowOwnUse: _type == 0,
      refresh: () {
        if (_type == 0 && _customer.text.isNotEmpty) {
          final previous = lastMilkQuantityForCustomer(_customer.text);
          if (previous != null) _qty.text = previous.toStringAsFixed(1);
        }
        setState(() {});
      },
    );
  }

  Widget _milkBalance() {
    final collected = milkTotal('Today');
    final sold = milkSold('Today');
    final ownUse = milkOwnUse('Today');
    final available = availableMilk('Today');
    final selling = toDouble(_qty.text);
    final after = (available - selling).clamp(0.0, double.infinity);
    final over = selling > available;

    return Glass(
      radius: Gold.r27,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(
            tamilUi ? 'இன்றைய பால் இருப்பு' : "Today's Milk Balance",
            style: TextStyle(
              fontSize: Gold.t16,
              fontWeight: FontWeight.w700,
              color: Ink.navy,
            ),
          ),
          const SizedBox(height: Space.s12),
          _BalanceRow(
            label: tamilUi ? 'கறந்த பால்' : 'Collected',
            value: '${collected.toStringAsFixed(1)} L',
            color: Ink.violet,
          ),
          _BalanceRow(
            label: tamilUi ? 'ஏற்கனவே விற்றது' : 'Already sold',
            value: '${sold.toStringAsFixed(1)} L',
            color: Ink.amber,
          ),
          _BalanceRow(
            label: ownUseDisplayName,
            value: '${ownUse.toStringAsFixed(1)} L',
            color: Ink.blue,
          ),
          _BalanceRow(
            label: tamilUi ? 'மீதம் உள்ளது' : 'Available',
            value: '${available.toStringAsFixed(1)} L',
            color: Ink.green,
            emphasise: true,
          ),
          if (selling > 0) ...[
            Divider(
              height: Space.s20,
              color: Ink.violet.withValues(alpha: 0.10),
            ),
            _BalanceRow(
              label: tamilUi
                  ? (over ? 'பால் போதவில்லை' : 'விற்ற பின் மீதம்')
                  : (over ? 'Not enough milk' : 'Balance after sale'),
              value: '${after.toStringAsFixed(1)} L',
              color: over ? Ink.red : Ink.blue,
              emphasise: true,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _saveStockPurchase() async {
    if (!canRecordEntries) {
      snack(
        context,
        'Your ranch role does not allow adding stock',
        tone: SnackTone.error,
      );
      return;
    }
    final quantity = toDouble(_stockQty.text);
    final amount = toDouble(_stockAmount.text);
    if (_stockSupplier.text.trim().isEmpty) {
      snack(
        context,
        'Please select a customer or supplier',
        tone: SnackTone.error,
      );
      return;
    }
    if (quantity <= 0) {
      snack(
        context,
        'Please enter the purchased quantity',
        tone: SnackTone.error,
      );
      return;
    }
    if (amount <= 0) {
      snack(context, 'Please enter the purchase amount', tone: SnackTone.error);
      return;
    }
    setState(() => _saving = true);
    final supplier = await saveRanchCustomer(
      name: _stockSupplier.text,
      place: _stockSupplierPlace.text,
      contact: _stockSupplierContact.text,
    );
    await Hive.box('stock_records').add({
      'movement': 'Purchase',
      'item': _stockItems[_stockItem],
      'quantityKg': quantity,
      'unit': stockUnit(_stockItems[_stockItem]),
      'amount': amount,
      'date': todayDate(),
      'time': currentTime(),
      'notes': _stockNotes.text.trim(),
      'supplierId': txt(supplier, 'customerId'),
      'supplierName': txt(supplier, 'name'),
      'supplierPlace': txt(supplier, 'place'),
      'supplierContact': txt(supplier, 'contact'),
      'addedBy': currentUserName(),
      'createdAt': DateTime.now().toIso8601String(),
    });
    if (!mounted) return;
    snack(
      context,
      '${_stockItems[_stockItem]} stock added',
      tone: SnackTone.success,
    );
    setState(() {
      _saving = false;
      _stockQty.clear();
      _stockAmount.clear();
      _stockNotes.clear();
      _stockSupplier.clear();
      _stockSupplierPlace.clear();
      _stockSupplierContact.clear();
    });
  }

  Widget _stockScreen() => ValueListenableBuilder<Box<dynamic>>(
    valueListenable: Hive.box('stock_records').listenable(),
    builder: (_, _, _) {
      final recent = stockRows().take(8).toList();
      return Shell(
        edgeToEdge: true,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            Space.s20,
            Space.s8,
            Space.s20,
            floatingBarClearance(context, addButton: true),
          ),
          children: [
            Row(
              children: [
                for (int i = 0; i < _stockItems.length; i++) ...[
                  if (i > 0) const SizedBox(width: Space.s12),
                  Expanded(
                    child: Glass(
                      radius: Gold.r27,
                      gradient: LinearGradient(
                        colors: [
                          (i == 0 ? Ink.amber : Ink.violet).withValues(
                            alpha: 0.19,
                          ),
                          Ink.surface.withValues(alpha: 0.55),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            i == 0
                                ? Icons.grass_rounded
                                : CupertinoIcons.cube_box_fill,
                            color: i == 0 ? Ink.amber : Ink.violet,
                          ),
                          const SizedBox(height: Space.s12),
                          AppText(
                            tamilUi
                                ? (i == 0 ? 'வைக்கோல்' : 'தவிடு')
                                : _stockItems[i],
                            style: TextStyle(
                              color: Ink.muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          AppText(
                            '${stockBalance(_stockItems[i]).toStringAsFixed(1)} ${stockUnit(_stockItems[i])}',
                            style: TextStyle(
                              color: Ink.navy,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: Space.s20),
            SectionTitle(
              title: tamilUi ? 'வாங்கிய தீவனத்தை சேர்' : 'Add Purchased Stock',
            ),
            Glass(
              radius: Gold.r27,
              blur: Space.s20,
              child: Column(
                children: [
                  LiquidSegmentBar(
                    labels: tamilUi ? const ['வைக்கோல்', 'தவிடு'] : _stockItems,
                    index: _stockItem,
                    onChanged: (value) => setState(() => _stockItem = value),
                  ),
                  const SizedBox(height: Space.s12),
                  customerPicker(
                    context: context,
                    customer: _stockSupplier,
                    place: _stockSupplierPlace,
                    contact: _stockSupplierContact,
                    refresh: () => setState(() {}),
                  ),
                  const SizedBox(height: Space.s12),
                  TextField(
                    controller: _stockQty,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: fieldStyle(
                      tamilUi
                          ? 'வாங்கிய அளவு (${stockUnit(_stockItems[_stockItem])})'
                          : 'Purchased Quantity (${stockUnit(_stockItems[_stockItem])})',
                      icon: Icons.scale_rounded,
                    ),
                  ),
                  const SizedBox(height: Space.s12),
                  TextField(
                    controller: _stockAmount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: fieldStyle(
                      tamilUi ? 'மொத்த தொகை' : 'Total Purchase Amount',
                      icon: Icons.currency_rupee_rounded,
                    ),
                  ),
                  const SizedBox(height: Space.s12),
                  TextField(
                    controller: _stockNotes,
                    maxLines: 2,
                    decoration: fieldStyle(
                      tamilUi ? 'குறிப்பு (விருப்பம்)' : 'Notes (optional)',
                    ),
                  ),
                  const SizedBox(height: Space.s20),
                  LiquidButton(
                    label: tamilUi ? 'இருப்பில் சேர்' : 'Add to Stock',
                    icon: CupertinoIcons.plus_square_fill,
                    busy: _saving,
                    onPressed: _saveStockPurchase,
                  ),
                ],
              ),
            ),
            if (recent.isNotEmpty) ...[
              const SizedBox(height: Space.s20),
              SectionTitle(
                title: tamilUi
                    ? 'சமீபத்திய தீவன பதிவுகள்'
                    : 'Recent Stock Movements',
              ),
              for (final record in recent)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s8),
                  child: Glass(
                    radius: Gold.r21,
                    padding: const EdgeInsets.all(Space.s12),
                    child: Row(
                      children: [
                        Icon(
                          txt(record, 'movement') == 'Usage'
                              ? CupertinoIcons.minus_circle
                              : CupertinoIcons.add_circled,
                          color: txt(record, 'movement') == 'Usage'
                              ? Ink.red
                              : Ink.green,
                        ),
                        const SizedBox(width: Space.s12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText(
                                '${txt(record, 'item')} · ${txt(record, 'movement')}',
                                style: TextStyle(
                                  color: Ink.navy,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              AppText(
                                '${txt(record, 'date')} · ${txt(record, 'target', txt(record, 'addedBy'))}',
                                style: TextStyle(color: Ink.muted),
                              ),
                            ],
                          ),
                        ),
                        AppText(
                          '${txt(record, 'movement') == 'Usage' ? '-' : '+'}${numv(record, 'quantityKg').toStringAsFixed(1)} ${stockUnit(txt(record, 'item'))}',
                          style: TextStyle(
                            color: txt(record, 'movement') == 'Usage'
                                ? Ink.red
                                : Ink.green,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final child = _content(context);
    return widget.embedded
        ? child
        : Scaffold(
            resizeToAvoidBottomInset: true,
            appBar: AppBar(
              title: AppText(['Sell', 'Stock', 'Reports'][_section]),
              actions: [
                if (_section == 2)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s8),
                    child: IconButton(
                      tooltip: ui('Export'),
                      icon: Icon(
                        CupertinoIcons.arrow_down_doc,
                        color: Ink.violetDeep,
                      ),
                      onPressed: () => push(
                        context,
                        const ExportReportScreen(ranchOnly: true),
                      ),
                    ),
                  ),
              ],
            ),
            body: child,
          );
  }

  Widget _content(BuildContext context) {
    if (_section == 1) return _stockScreen();
    if (_section == 2) return const ReportsScreen();
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('sale_records').listenable(),
      builder: (_, _, _) => ValueListenableBuilder<Box<dynamic>>(
        valueListenable: Hive.box('milk_records').listenable(),
        builder: (_, _, _) {
          final list = _sellable;
          if (_isAnimalSale &&
              list.isNotEmpty &&
              !list.any((a) => '${a['key']}' == _animal)) {
            _animal = '${list.first['key']}';
          }

          return Shell(
            edgeToEdge: true,
            child: ListView(
              // The app bar already names the page; content starts right
              // beneath it.
              padding: EdgeInsets.fromLTRB(
                Space.s20,
                Space.s8,
                Space.s20,
                floatingBarClearance(context, addButton: true),
              ),
              children: [
                if (!isDataEntryUser)
                  Reveal(
                    index: 1,
                    child: Glass(
                      radius: Gold.r27,
                      blur: Space.s12,
                      padding: const EdgeInsets.all(Space.s4),
                      elevation: 0.62,
                      child: LiquidSegmentBar(
                        labels: _types,
                        index: _type,
                        onChanged: (value) {
                          if ((value == 1 || value == 2) && !canEditAnimals) {
                            snack(
                              context,
                              'Only admins and editors can sell cows or calves',
                              tone: SnackTone.error,
                            );
                            return;
                          }
                          setState(() {
                            _type = value;
                            _animal = '';
                            _customer.clear();
                            _customerPlace.clear();
                            _customerContact.clear();
                            _qty.clear();
                            _price.text = value == 0
                                ? defaultMilkPrice().toStringAsFixed(0)
                                : '';
                          });
                        },
                      ),
                    ),
                  ),
                const SizedBox(height: Space.s12),
                if (_type == 0) ...[
                  Reveal(index: 3, child: _milkBalance()),
                  const SizedBox(height: Space.s12),
                ],
                Reveal(index: 4, child: _customerFields()),
                const SizedBox(height: Space.s12),
                if (_isAnimalSale) ...[
                  Reveal(
                    index: 4,
                    child: list.isEmpty
                        ? EmptyNote(
                            icon: CupertinoIcons.tray_fill,
                            title: 'Nothing to sell',
                            message: _type == 1
                                ? 'There are no active cows on the ranch.'
                                : 'There are no active calves on the ranch.',
                          )
                        : PickerField<String>(
                            initialValue: _animal.isEmpty ? null : _animal,
                            isExpanded: true,
                            borderRadius: BorderRadius.circular(Gold.r21),
                            decoration: fieldStyle(
                              _type == 1 ? 'Select Cow' : 'Select Calf',
                              prefix: const Padding(
                                padding: EdgeInsets.only(
                                  left: Space.s12,
                                  right: Space.s8,
                                ),
                                child: CowHoofIcon(size: Space.s32),
                              ),
                            ),
                            items: [
                              for (final a in list)
                                DropdownMenuItem<String>(
                                  value: '${a['key']}',
                                  child: AppText(
                                    '${txt(a, 'name')}  #${txt(a, 'id')}',
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => _animal = v ?? _animal),
                          ),
                  ),
                  const SizedBox(height: Space.s12),
                  Reveal(
                    index: 5,
                    child: TextField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: fieldStyle(
                        'Sale Amount',
                        icon: Icons.currency_rupee_rounded,
                      ),
                    ),
                  ),
                ] else ...[
                  Reveal(
                    index: 5,
                    child: TextField(
                      controller: _qty,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: fieldStyle(
                        tamilUi ? 'பால் அளவு (லிட்டர்)' : 'Quantity ($_unit)',
                        icon: CupertinoIcons.cube_box,
                      ),
                    ),
                  ),
                  const SizedBox(height: Space.s12),
                  Reveal(
                    index: 6,
                    child: TextField(
                      controller: _price,
                      readOnly: _ownUse,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: fieldStyle(
                        tamilUi
                            ? 'ஒரு லிட்டர் விலை'
                            : (_type == 0
                                  ? 'Price per Liter'
                                  : 'Price per Load'),
                        icon: CupertinoIcons.tag,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: Space.s12),
                Reveal(
                  index: 6,
                  child: Glass(
                    radius: Gold.r27,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Ink.green.withValues(alpha: 0.20),
                        Ink.green.withValues(alpha: 0.08),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: Space.s32,
                          height: Space.s32,
                          decoration: ShapeDecoration(
                            shape: const SquircleBorder(radius: Gold.r13),
                            color: Ink.green.withValues(alpha: 0.18),
                          ),
                          child: Icon(
                            Icons.calculate_rounded,
                            color: Ink.green,
                            size: Gold.t21,
                          ),
                        ),
                        const SizedBox(width: Space.s12),
                        Expanded(
                          child: AppText(
                            tamilUi ? 'மொத்த தொகை' : 'Calculated Amount',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Ink.navy,
                              fontSize: Gold.t13,
                            ),
                          ),
                        ),
                        FlowText(
                          money(_amount),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 22,
                            color: Ink.navy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: Space.s12),
                Reveal(
                  index: 7,
                  child: TextField(
                    controller: _notes,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: fieldStyle(
                      tamilUi ? 'குறிப்பு (விருப்பம்)' : 'Notes (optional)',
                    ),
                  ),
                ),
                const SizedBox(height: Space.s20),
                Reveal(
                  index: 8,
                  child: LiquidButton(
                    label: _ownUse
                        ? bi('Save own use', 'சொந்த பயன்பாட்டை சேமி')
                        : tamilUi
                        ? 'பால் விற்பனையை சேமி'
                        : bi(
                            'Save ${_types[_type]} Sale',
                            '${ui(_types[_type])} விற்பனையைச் சேமி',
                          ),
                    icon: CupertinoIcons.checkmark_circle_fill,
                    start: Ink.green,
                    end: const Color(0xFF1B7A4A),
                    busy: _saving,
                    onPressed: _save,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _BalanceRow extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool emphasise;

  const _BalanceRow({
    required this.label,
    required this.value,
    required this.color,
    this.emphasise = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s4),
      child: Row(
        children: [
          Container(
            width: Space.s8,
            height: Space.s8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: AppText(
              label,
              style: TextStyle(
                fontWeight: emphasise ? FontWeight.w600 : FontWeight.w600,
                fontSize: Gold.t13,
                color: emphasise ? Ink.navy : Ink.body,
              ),
            ),
          ),
          AppText(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: emphasise ? Gold.t16 : Gold.t13,
              color: emphasise ? color : Ink.navy,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Record list
// -----------------------------------------------------------------------------

class RecordListScreen extends StatelessWidget {
  final String title;
  final String recordType;

  const RecordListScreen({
    super.key,
    required this.title,
    required this.recordType,
  });

  @override
  Widget build(BuildContext context) {
    final isMilk = recordType == 'milk';

    final list = isMilk
        ? milkRows()
        : <Map<String, dynamic>>[
            ...foodRows().map((r) => {...r, 'cat': 'Food'}),
            ...stockRows()
                .where((r) => txt(r, 'movement') == 'Purchase')
                .map((r) => {...r, 'cat': 'Stock'}),
            ...expenseRows().map((r) => {...r, 'cat': 'Others'}),
            ...doctorRows().map((r) => {...r, 'cat': 'Doctor'}),
            ...purchaseRows().map((r) => {...r, 'cat': 'Purchase'}),
            ...deathRows().map((r) => {...r, 'cat': 'Death'}),
          ].where((r) => matchPeriod(txt(r, 'date'), 'This Month')).toList();

    if (!isMilk) {
      // Four separately-ordered sources were concatenated above, so without
      // this the list shows every food record, then every doctor record, and
      // so on, instead of the most recent activity first.
      list.sort((a, b) => activityDate(b).compareTo(activityDate(a)));
    }

    double amountOf(Map<String, dynamic> r) {
      switch (txt(r, 'cat')) {
        case 'Food':
          return numv(r, 'price');
        case 'Purchase':
        case 'Stock':
        case 'Others':
          return numv(r, 'amount');
        default:
          return numv(r, 'cost');
      }
    }

    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: AppText(title), leading: const _BackButton()),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s56,
            Space.s20,
            Space.s56,
          ),
          children: [
            Reveal(
              index: 0,
              child: Row(
                children: [
                  for (final p in const ['Today', 'This Week', 'This Month'])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: Space.s8),
                        child: _MiniStat(
                          label: p,
                          value: isMilk
                              ? '${milkTotal(p).toStringAsFixed(1)} L'
                              : money(totalExpense(p)),
                          color: isMilk ? Ink.violet : Ink.red,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Space.s20),
            if (list.isEmpty)
              const Reveal(
                index: 1,
                child: EmptyNote(
                  icon: CupertinoIcons.doc_text_fill,
                  title: 'No records',
                  message: 'Entries you add will appear here.',
                ),
              ),
            for (int i = 0; i < list.length; i++)
              Reveal(
                index: 1 + i,
                child: isMilk
                    ? DataCard(
                        title: txt(list[i], 'cow'),
                        subtitle:
                            '${txt(list[i], 'date')} \u2022 ${txt(list[i], 'time')}',
                        icon: CupertinoIcons.drop_fill,
                        color: Ink.violet,
                        details: [
                          '${bi('Session', 'நேரம்')}: ${ui(txt(list[i], 'session'))}',
                          '${bi('Milk', 'பால்')}: ${numv(list[i], 'quantity').toStringAsFixed(1)} L',
                          '${bi('Notes', 'குறிப்பு')}: ${txt(list[i], 'notes', '-')}',
                        ],
                      )
                    : DataCard(
                        title: txt(list[i], 'cat'),
                        subtitle:
                            '${txt(list[i], 'date')} \u2022 ${txt(list[i], 'time', '--')}',
                        icon: Icons.currency_rupee_rounded,
                        color: Ink.red,
                        details: [
                          '${bi('Details', 'விவரம்')}: ${cleanFoodLabel(txt(list[i], 'foodLabel', txt(list[i], 'type', txt(list[i], 'reason', '-'))))}',
                          '${bi('Amount', 'தொகை')}: ${money(amountOf(list[i]))}',
                          '${bi('Notes', 'குறிப்பு')}: ${txt(list[i], 'notes', '-')}',
                        ],
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r21,
      padding: const EdgeInsets.all(Space.s12),
      elevation: 0.62,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Gold.t13,
              color: Ink.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.s4),
          AppText(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Gold.t16,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
//  PART 14 — REPORTS
// =============================================================================

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  String _period = 'This Month';

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([
      for (final box in [
        'milk_records',
        'sale_records',
        'food_records',
        'stock_records',
        'expense_records',
        'doctor_records',
        'purchase_records',
        'death_records',
        'vendor_entries',
      ])
        Hive.box(box).listenable(),
    ]),
    builder: (_, _) => _content(context),
  );

  Widget _content(BuildContext context) {
    final income = reportDetailRows(
      'income',
      _period,
    ).fold(0.0, (total, r) => total + numv(r, '_value'));
    final expense = reportDetailRows(
      'expense',
      _period,
    ).fold(0.0, (total, r) => total + numv(r, '_value'));
    final net = income - expense;

    return Shell(
      edgeToEdge: true,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          Space.s20,
          Space.s8,
          Space.s20,
          floatingBarClearance(context, addButton: true),
        ),
        children: [
          // The same plain segmented control as the vendor reports.
          LiquidSegmentBar(
            labels: const ['Today', 'Week', 'Month', 'Year'],
            index: periods.indexOf(_period).clamp(0, periods.length - 1),
            onChanged: (value) => setState(() => _period = periods[value]),
          ),
          const SizedBox(height: 18),
          Reveal(
            index: 2,
            child: LayoutBuilder(
              builder: (context, constraints) => GridView.count(
                crossAxisCount: constraints.maxWidth >= 800 ? 4 : 2,
                shrinkWrap: true,
                // Nested: the outer list already clears the tab bar.
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: Space.s12,
                mainAxisSpacing: Space.s12,
                mainAxisExtent: math.max(
                  164,
                  118 + 48 * MediaQuery.textScalerOf(context).scale(1),
                ),
                children: [
                  _SummaryTile(
                    label: 'Milk Collected',
                    onTap: () => push(
                      context,
                      ReportDetailsScreen(kind: 'collected', period: _period),
                    ),
                    value: '${milkTotal(_period).toStringAsFixed(1)} L',
                    icon: CupertinoIcons.drop_fill,
                    color: Ink.violet,
                  ),
                  _SummaryTile(
                    label: 'Milk Sold',
                    onTap: () => push(
                      context,
                      ReportDetailsScreen(kind: 'sold', period: _period),
                    ),
                    value:
                        '${reportDetailRows('sold', _period).fold(0.0, (total, r) => total + numv(r, '_value')).toStringAsFixed(1)} L',
                    icon: Icons.local_shipping_rounded,
                    color: Ink.blue,
                  ),
                  _SummaryTile(
                    label: 'Income',
                    onTap: () => push(
                      context,
                      ReportDetailsScreen(kind: 'income', period: _period),
                    ),
                    value: money(income),
                    icon: CupertinoIcons.arrow_up_right,
                    color: Ink.green,
                  ),
                  _SummaryTile(
                    label: 'Expense',
                    onTap: () => push(
                      context,
                      ReportDetailsScreen(kind: 'expense', period: _period),
                    ),
                    value: money(expense),
                    icon: CupertinoIcons.arrow_down_right,
                    color: Ink.red,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.s16),
          Reveal(
            index: 3,
            child: Glass(
              radius: Gold.r27,
              elevation: 1.1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: AppText(
                          'Net Result',
                          style: TextStyle(
                            fontSize: Gold.t16,
                            fontWeight: FontWeight.w700,
                            color: Ink.navy,
                          ),
                        ),
                      ),
                      FlowText(
                        money(net),
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: net >= 0 ? Ink.green : Ink.red,
                          letterSpacing: -0.8,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.s12),
                  ProfitBar(
                    income: income,
                    expense: expense,
                    showValues: false,
                  ),
                  const SizedBox(height: Space.s8),
                  AppText(
                    net >= 0
                        ? bi(
                            'Profit for ${_period.toLowerCase()}',
                            '${ui(_period)} லாபம்',
                          )
                        : bi(
                            'Loss for ${_period.toLowerCase()}',
                            '${ui(_period)} நஷ்டம்',
                          ),
                    style: TextStyle(
                      color: Ink.muted,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.s32),
          Reveal(
            index: 4,
            child: const SectionTitle(title: 'Detailed Reports'),
          ),
          Reveal(
            index: 5,
            child: _ReportLink(
              title: 'Daily Totals',
              subtitle: 'Day by day milk, expense, feed and sales',
              icon: CupertinoIcons.calendar_today,
              color: Ink.violet,
              onTap: () =>
                  push(context, const ReportDetailScreen(kind: 'daily')),
            ),
          ),
          Reveal(
            index: 6,
            child: _ReportLink(
              title: 'Monthly Totals',
              subtitle: 'Full month milk, expense and profit',
              icon: CupertinoIcons.chart_bar_fill,
              color: Ink.blue,
              onTap: () =>
                  push(context, const ReportDetailScreen(kind: 'monthly')),
            ),
          ),
          Reveal(
            index: 7,
            child: _ReportLink(
              title: 'Business Summary',
              subtitle: 'Overall performance across the whole ranch',
              icon: CupertinoIcons.chart_pie_fill,
              color: Ink.green,
              onTap: () =>
                  push(context, const ReportDetailScreen(kind: 'business')),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryTile extends StatelessWidget {
  final VoidCallback? onTap;
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _SummaryTile({
    this.onTap,
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      onTap: onTap,
      radius: Gold.r27,
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r27, Space.s16),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const Spacer(),
          AppText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              color: Ink.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.s2),
          FlowText(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: Ink.navy,
              height: 1,
              letterSpacing: -0.5,
            ),
          ),
        ],
      ),
    );
  }
}

/// Income versus expense as a single proportional bar.
class ProfitBar extends StatelessWidget {
  final double income;
  final double expense;

  /// Off where the amounts already sit on the same screen, so each figure
  /// appears once; the coloured labels still explain the bar.
  final bool showValues;

  const ProfitBar({
    super.key,
    required this.income,
    required this.expense,
    this.showValues = true,
  });

  @override
  Widget build(BuildContext context) {
    final total = income + expense;
    // With no activity at all, show a neutral split rather than dividing by 0.
    final incomeShare = total <= 0 ? 0.5 : income / total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A plain capsule clip: the squircle path degenerates on a bar this
        // thin and could hide the bar entirely.
        ClipRRect(
          borderRadius: BorderRadius.circular(Space.s8),
          child: SizedBox(
            height: Space.s12,
            child: Row(
              children: [
                Expanded(
                  flex: math.max(1, (incomeShare * 1000).round()),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Ink.green, Color(0xFF1B7A4A)],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  flex: math.max(1, ((1 - incomeShare) * 1000).round()),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Ink.red.withValues(alpha: 0.86),
                          const Color(0xFFA82638),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.s12),
        // Income sits under the green end of the bar and expense under the
        // red end, so each reads directly against its share.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _ProfitLegend(
                color: Ink.green,
                label: 'Income',
                value: showValues ? money(income) : '',
              ),
            ),
            const SizedBox(width: Space.s16),
            Expanded(
              child: _ProfitLegend(
                color: Ink.red,
                label: 'Expense',
                value: showValues ? money(expense) : '',
                end: true,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProfitLegend extends StatelessWidget {
  final Color color;
  final String label, value;
  final bool end;
  const _ProfitLegend({
    required this.color,
    required this.label,
    required this.value,
    this.end = false,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(color: color),
          const SizedBox(width: Space.s4),
          Flexible(
            child: AppText(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: Gold.t13,
                fontWeight: FontWeight.w600,
                color: Ink.muted,
              ),
            ),
          ),
        ],
      ),
      if (value.isNotEmpty) ...[
        const SizedBox(height: Space.s2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: end ? Alignment.centerRight : Alignment.centerLeft,
          child: AppText(
            value,
            style: TextStyle(
              fontSize: Gold.t16,
              fontWeight: FontWeight.w700,
              color: Ink.navy,
            ),
          ),
        ),
      ],
    ],
  );
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot({required this.color});

  @override
  Widget build(BuildContext context) => Container(
    width: Space.s8,
    height: Space.s8,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _ReportLink extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ReportLink({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r27, Space.s16),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t16,
                  ),
                ),
              ],
            ),
          ),
          Icon(CupertinoIcons.chevron_right, color: Ink.faint, size: Gold.t21),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Report detail
// -----------------------------------------------------------------------------

class ReportDetailScreen extends StatelessWidget {
  final String kind;
  const ReportDetailScreen({super.key, required this.kind});

  String get _title {
    if (kind == 'daily') return 'Daily Totals';
    if (kind == 'monthly') return 'Monthly Totals';
    return 'Business Summary';
  }

  /// Groups every dated record into buckets keyed by day or by month.
  List<MapEntry<String, Map<String, double>>> _buckets(bool byMonth) {
    final map = <String, Map<String, double>>{};

    Map<String, double> bucket(String date) {
      if (date.isEmpty) return {};
      final key = byMonth
          ? (date.length >= 7 ? date.substring(0, 7) : date)
          : date;
      return map.putIfAbsent(
        key,
        () => {'milk': 0, 'income': 0, 'expense': 0, 'feed': 0},
      );
    }

    for (final r in milkRows()) {
      bucket(txt(r, 'date'))['milk'] =
          (bucket(txt(r, 'date'))['milk'] ?? 0) + numv(r, 'quantity');
    }
    for (final r in saleRows()) {
      bucket(txt(r, 'date'))['income'] =
          (bucket(txt(r, 'date'))['income'] ?? 0) + numv(r, 'amount');
    }
    for (final r in foodRows()) {
      final b = bucket(txt(r, 'date'));
      b['feed'] = (b['feed'] ?? 0) + numv(r, 'price');
      b['expense'] = (b['expense'] ?? 0) + numv(r, 'price');
    }
    for (final r in stockRows().where(
      (record) => txt(record, 'movement') == 'Purchase',
    )) {
      final b = bucket(txt(r, 'date'));
      b['feed'] = (b['feed'] ?? 0) + numv(r, 'amount');
      b['expense'] = (b['expense'] ?? 0) + numv(r, 'amount');
    }
    for (final r in expenseRows()) {
      bucket(txt(r, 'date'))['expense'] =
          (bucket(txt(r, 'date'))['expense'] ?? 0) + numv(r, 'amount');
    }
    for (final r in doctorRows()) {
      bucket(txt(r, 'date'))['expense'] =
          (bucket(txt(r, 'date'))['expense'] ?? 0) + numv(r, 'cost');
    }
    for (final r in purchaseRows()) {
      bucket(txt(r, 'date'))['expense'] =
          (bucket(txt(r, 'date'))['expense'] ?? 0) + numv(r, 'amount');
    }
    for (final r in deathRows()) {
      bucket(txt(r, 'date'))['expense'] =
          (bucket(txt(r, 'date'))['expense'] ?? 0) + numv(r, 'cost');
    }

    final entries = map.entries.toList();
    // Newest first, so the most useful rows need no scrolling.
    entries.sort((a, b) => b.key.compareTo(a.key));
    return entries.take(60).toList();
  }

  Widget _business(BuildContext context) {
    final cows = animalsBy('cow').length;
    final calves = animalsBy('calf').length;
    final sold = animals(
      all: true,
    ).where((a) => txt(a, 'status') == 'Sold').length;
    final died = animals(
      all: true,
    ).where((a) => txt(a, 'status') == 'Died').length;

    final lifeIncome = saleIncome('All');
    final lifeExpense = totalExpense('All');

    return Column(
      children: [
        Glass(
          radius: Gold.r27,
          elevation: 1.1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(
                farmName(),
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Ink.navy,
                ),
              ),
              AppText(
                '${ownerName()} \u2022 ${placeName()}',
                style: TextStyle(color: Ink.muted, fontSize: Gold.t11),
              ),
              const SizedBox(height: Space.s16),
              ProfitBar(income: lifeIncome, expense: lifeExpense),
            ],
          ),
        ),
        const SizedBox(height: Space.s16),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          // Nested: the outer list already clears the tab bar.
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: Space.s12,
          mainAxisSpacing: Space.s12,
          childAspectRatio: Gold.sqrtPhi,
          children: [
            _SummaryTile(
              label: 'Active Cows',
              value: '$cows',
              icon: Icons.pets_rounded,
              color: Ink.violet,
            ),
            _SummaryTile(
              label: 'Active Calves',
              value: '$calves',
              icon: Icons.child_care_rounded,
              color: Ink.amber,
            ),
            _SummaryTile(
              label: 'Sold',
              value: '$sold',
              icon: CupertinoIcons.tag_fill,
              color: Ink.green,
            ),
            _SummaryTile(
              label: 'Lost',
              value: '$died',
              icon: CupertinoIcons.exclamationmark_triangle_fill,
              color: Ink.red,
            ),
          ],
        ),
        const SizedBox(height: Space.s16),
        InfoRow(
          title: 'Lifetime Milk',
          value: '${milkTotal('All').toStringAsFixed(1)} L',
          icon: CupertinoIcons.drop_fill,
          color: Ink.violet,
        ),
        const SizedBox(height: Space.s12),

        InfoRow(
          title: 'Net Result',
          value: money(lifeIncome - lifeExpense),
          icon: CupertinoIcons.building_2_fill,
          color: lifeIncome - lifeExpense >= 0 ? Ink.green : Ink.red,
        ),
        const SizedBox(height: Space.s20),
        LiquidButton(
          label: 'Export Reports',
          icon: CupertinoIcons.arrow_down_doc,
          onPressed: () =>
              push(context, const ExportReportScreen(ranchOnly: true)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (kind == 'business') {
      return Scaffold(
        backgroundColor: Ink.canvasTop,
        extendBodyBehindAppBar: true,
        appBar: AppBar(title: AppText(_title), leading: const _BackButton()),
        body: Shell(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.s20,
              Space.s56,
              Space.s20,
              Space.s56,
            ),
            children: [Reveal(index: 0, child: _business(context))],
          ),
        ),
      );
    }
    final byMonth = kind == 'monthly';
    final buckets = _buckets(byMonth);

    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: AppText(_title), leading: const _BackButton()),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s56,
            Space.s20,
            Space.s56,
          ),
          children: [
            if (buckets.isEmpty)
              const Reveal(
                index: 0,
                child: EmptyNote(
                  icon: CupertinoIcons.graph_circle_fill,
                  title: 'Nothing to report yet',
                  message: 'Totals appear here once you record milk or money.',
                ),
              ),
            for (int i = 0; i < buckets.length; i++)
              Reveal(
                index: i,
                child: Builder(
                  builder: (_) {
                    final b = buckets[i].value;
                    final income = b['income'] ?? 0;
                    final expense = b['expense'] ?? 0;
                    final net = income - expense;

                    return Glass(
                      radius: Gold.r27,
                      margin: const EdgeInsets.only(bottom: Space.s12),
                      padding: const EdgeInsets.all(Space.s16),
                      elevation: 0.8,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: AppText(
                                  buckets[i].key,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Ink.navy,
                                    fontSize: Gold.t16,
                                  ),
                                ),
                              ),
                              AppText(
                                money(net),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: Gold.t16,
                                  color: net >= 0 ? Ink.green : Ink.red,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: Space.s12),
                          Row(
                            children: [
                              _Cell(
                                label: 'Milk',
                                value:
                                    '${(b['milk'] ?? 0).toStringAsFixed(1)} L',
                              ),
                              _Cell(label: 'Income', value: money(income)),
                              _Cell(label: 'Expense', value: money(expense)),
                              _Cell(
                                label: 'Stock',
                                value: money(b['feed'] ?? 0),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  final String label;
  final String value;

  const _Cell({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Ink.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Space.s2),
          AppText(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: Gold.t11,
              fontWeight: FontWeight.w700,
              color: Ink.navy,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  Export
// -----------------------------------------------------------------------------

class ExportReportScreen extends StatelessWidget {
  final bool ranchOnly;
  const ExportReportScreen({super.key, this.ranchOnly = false});

  String _milkCsv() {
    final b = StringBuffer(
      'Date,Time,Session,Cow,Quantity (L),Notes,Added By\n',
    );
    for (final r in milkRows()) {
      b.writeln(
        [
          csv(txt(r, 'date')),
          csv(txt(r, 'time')),
          csv(txt(r, 'session')),
          csv(txt(r, 'cow')),
          csv(numv(r, 'quantity').toStringAsFixed(2)),
          csv(txt(r, 'notes')),
          csv(txt(r, 'addedBy')),
        ].join(','),
      );
    }
    return b.toString();
  }

  String _expenseCsv() {
    final b = StringBuffer('Date,Category,Details,Amount,Notes,Added By\n');

    void line(
      String date,
      String cat,
      String detail,
      double amount,
      String notes,
      String by,
    ) {
      b.writeln(
        [
          csv(date),
          csv(cat),
          csv(detail),
          csv(amount.toStringAsFixed(2)),
          csv(notes),
          csv(by),
        ].join(','),
      );
    }

    for (final r in foodRows()) {
      line(
        txt(r, 'date'),
        'Feed',
        cleanFoodLabel(txt(r, 'foodLabel')),
        numv(r, 'price'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    for (final r in stockRows().where(
      (record) => txt(record, 'movement') == 'Purchase',
    )) {
      line(
        txt(r, 'date'),
        'Stock Purchase',
        '${txt(r, 'item')} - ${numv(r, 'quantityKg').toStringAsFixed(2)} ${stockUnit(txt(r, 'item'))}',
        numv(r, 'amount'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    for (final r in expenseRows()) {
      line(
        txt(r, 'date'),
        'Others',
        txt(r, 'name'),
        numv(r, 'amount'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    for (final r in doctorRows()) {
      line(
        txt(r, 'date'),
        'Doctor',
        '${txt(r, 'cow')} - ${txt(r, 'problem')}',
        numv(r, 'cost'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    for (final r in purchaseRows()) {
      line(
        txt(r, 'date'),
        'Purchase',
        txt(r, 'animal'),
        numv(r, 'amount'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    for (final r in deathRows()) {
      line(
        txt(r, 'date'),
        'Loss',
        '${txt(r, 'animal')} - ${txt(r, 'reason')}',
        numv(r, 'cost'),
        txt(r, 'notes'),
        txt(r, 'addedBy'),
      );
    }
    return b.toString();
  }

  String _saleCsv() {
    final b = StringBuffer(
      'Date,Time,Category,Customer,Item,Quantity,Unit,Price Per Unit,Amount,Notes,Added By\n',
    );
    for (final r in saleRows()) {
      b.writeln(
        [
          csv(txt(r, 'date')),
          csv(txt(r, 'time')),
          csv(txt(r, 'category')),
          csv(txt(r, 'customerName')),
          csv(txt(r, 'animal')),
          csv(numv(r, 'quantity').toStringAsFixed(2)),
          csv(txt(r, 'unit')),
          csv(numv(r, 'pricePerUnit').toStringAsFixed(2)),
          csv(numv(r, 'amount').toStringAsFixed(2)),
          csv(txt(r, 'notes')),
          csv(txt(r, 'addedBy')),
        ].join(','),
      );
    }
    return b.toString();
  }

  String _animalCsv() {
    final b = StringBuffer(
      'ID,Name,Type,Breed,Gender,Date of Birth,Age,Status,Mother,Source,Arrival Date,Purchase Amount,Notes\n',
    );
    for (final a in animals(all: true)) {
      b.writeln(
        [
          csv(txt(a, 'id')),
          csv(txt(a, 'name')),
          csv(txt(a, 'type')),
          csv(txt(a, 'breed')),
          csv(txt(a, 'gender')),
          csv(txt(a, 'dob')),
          csv(ageText(a)),
          csv(displayStatus(a)),
          csv(txt(a, 'mother')),
          csv(txt(a, 'source')),
          csv(txt(a, 'arrivalDate')),
          csv(numv(a, 'purchaseAmount').toStringAsFixed(2)),
          csv(txt(a, 'notes')),
        ].join(','),
      );
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final stamp = safeFileName('${farmName()}_${todayDate()}');

    return FormPage(
      title: 'Export',
      children: [
        _ExportTile(
          title: ranchOnly
              ? 'Ranch - Excel Workbook'
              : 'All Data - Excel Workbook',
          subtitle:
              'Animals, milk, stock, sales, expenses, visits and settings in one file',
          icon: CupertinoIcons.square_stack_3d_up_fill,
          color: Ink.green,
          onTap: () async {
            if (await downloadExcelFile(
                  'vimo_all_data_$stamp.xls',
                  buildCompleteExcelWorkbook(includeVendor: !ranchOnly),
                ) &&
                context.mounted) {
              snack(context, 'Complete Excel workbook downloaded');
            }
          },
        ),
        const SizedBox(height: Space.s8),
        const SectionTitle(title: 'Individual files'),
        _ExportTile(
          title: 'Milk Records',
          subtitle: '${milkRows().length} entries',
          icon: CupertinoIcons.drop_fill,
          color: Ink.violet,
          onTap: () async {
            if (await downloadCsvFile('milk_$stamp.csv', _milkCsv()) &&
                context.mounted) {
              snack(context, 'Milk records downloaded');
            }
          },
        ),
        _ExportTile(
          title: 'Expenses',
          subtitle: 'Stock, others, doctor, purchase and loss',
          icon: Icons.currency_rupee_rounded,
          color: Ink.red,
          onTap: () async {
            if (await downloadCsvFile('expenses_$stamp.csv', _expenseCsv()) &&
                context.mounted) {
              snack(context, 'Expenses downloaded');
            }
          },
        ),
        _ExportTile(
          title: 'Sales',
          subtitle: '${saleRows().length} entries',
          icon: CupertinoIcons.tag_fill,
          color: Ink.green,
          onTap: () async {
            if (await downloadCsvFile('sales_$stamp.csv', _saleCsv()) &&
                context.mounted) {
              snack(context, 'Sales downloaded');
            }
          },
        ),
        _ExportTile(
          title: 'Animals',
          subtitle: '${animals(all: true).length} cows and calves',
          icon: Icons.pets_rounded,
          color: Ink.blue,
          onTap: () async {
            if (await downloadCsvFile('animals_$stamp.csv', _animalCsv()) &&
                context.mounted) {
              snack(context, 'Animal list downloaded');
            }
          },
        ),
        const SizedBox(height: Space.s8),
        _ExportTile(
          title: 'Full Backup',
          subtitle: 'Everything, as a JSON file you can restore later',
          icon: CupertinoIcons.cloud_upload_fill,
          color: Ink.violetDeep,
          onTap: () async {
            if (await downloadJsonFile(
                  'vimo_backup_$stamp.json',
                  buildBackupJson(),
                ) &&
                context.mounted) {
              snack(context, 'Backup downloaded');
            }
          },
        ),
      ],
    );
  }
}

class _ExportTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ExportTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r27, Space.s16),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t13,
                  ),
                ),
              ],
            ),
          ),
          Icon(CupertinoIcons.arrow_down_doc, color: Ink.faint, size: Gold.t21),
        ],
      ),
    );
  }
}

// =============================================================================
//  PART 15 — SETTINGS, FAMILY, SYNC
// =============================================================================

/// Settings row for VIMO Team members. Membership is looked up once, not on
/// every settings write while a sync runs.
class _TeamConsoleLink extends StatefulWidget {
  const _TeamConsoleLink();
  @override
  State<_TeamConsoleLink> createState() => _TeamConsoleLinkState();
}

class _TeamConsoleLinkState extends State<_TeamConsoleLink> {
  late final Future<bool> _member = VimoTeam.isMember();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _member,
    builder: (context, team) => team.data == true
        ? Reveal(
            index: 3,
            child: _SettingLink(
              title: 'VIMO Team console',
              subtitle: bi(
                'Reports and messages from people',
                'மக்களின் அறிக்கைகளும் செய்திகளும்',
              ),
              icon: CupertinoIcons.shield_lefthalf_fill,
              color: Ink.orange,
              onTap: () => push(context, const VimoTeamConsole()),
            ),
          )
        : const SizedBox.shrink(),
  );
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('settings').listenable(),
      builder: (_, _, _) => Scaffold(
        backgroundColor: Ink.canvasTop,
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          title: const AppText('Settings'),
          leading: const _BackButton(),
        ),
        body: Shell(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.s20,
              Space.s56,
              Space.s20,
              Space.s56,
            ),
            children: [
              Reveal(
                index: 0,
                child: Glass(
                  radius: Gold.r34,
                  elevation: 1.3,
                  padding: const EdgeInsets.all(Space.s20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const BrandMark(size: Space.s88),
                      const SizedBox(width: Space.s20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AppText(
                              appName(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                color: Ink.navy,
                                letterSpacing: 1.8,
                                height: 1,
                              ),
                            ),
                            const SizedBox(height: Space.s4),
                            AppText(
                              ranchId().isEmpty && firebaseReady
                                  ? (accountFullName.isNotEmpty
                                        ? accountFullName
                                        : currentUserName())
                                  : farmName(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: Gold.t16,
                                fontWeight: FontWeight.w600,
                                color: Ink.body,
                              ),
                            ),
                            if (ranchId().isNotEmpty &&
                                ranchDetails().isNotEmpty)
                              AppText(
                                ranchDetails(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: Gold.t13,
                                  color: Ink.muted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            const SizedBox(height: Space.s12),
                            const SyncChip(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.s20),
              Reveal(
                index: 1,
                child: _SettingLink(
                  title: 'App Settings',
                  subtitle: bi(
                    'Language, appearance and preferences',
                    'மொழி, தோற்றம் மற்றும் விருப்பங்கள்',
                  ),
                  icon: CupertinoIcons.slider_horizontal_3,
                  color: Ink.violet,
                  onTap: () => push(context, const AppSettingsScreen()),
                ),
              ),
              if (workspaceEnabled('Vendor'))
                Reveal(
                  index: 2,
                  child: _SettingLink(
                    title: bi(
                      'Customize customers',
                      'வாடிக்கையாளர் பட்டியலை மாற்று',
                    ),
                    subtitle: bi(
                      'Group by place, volume buttons for the ride',
                      'இடவாரியாகக் குழு, சவாரிக்கு volume பொத்தான்கள்',
                    ),
                    icon: CupertinoIcons.slider_horizontal_3,
                    color: Ink.violetDeep,
                    onTap: () => openVendorCustomize(context),
                  ),
                ),
              // Once Google is on the account there is nothing left to add.
              if (firebaseReady &&
                  FirebaseAuth.instance.currentUser != null &&
                  !GoogleAccount.linked)
                const Reveal(index: 2, child: _GoogleLinkRow()),
              // Help lives where buying and selling happen (My orders, an
              // order, an item), not in everyday Settings.
              if (firebaseReady && FirebaseAuth.instance.currentUser != null)
                const _TeamConsoleLink(),
              // Ranch details live on the Ranch tab. Without that tab, keep a
              // way in so members can still be managed.
              if (ranchId().isNotEmpty && !workspaceEnabled('Ranch'))
                Reveal(
                  index: 2,
                  child: _SettingLink(
                    title: 'Ranch Settings',
                    subtitle: bi(
                      'Ranch details and family users',
                      'தொழுவ விவரங்கள் மற்றும் குடும்ப உறுப்பினர்கள்',
                    ),
                    icon: CupertinoIcons.house_fill,
                    color: Ink.blue,
                    onTap: () => push(context, const RanchSettingsScreen()),
                  ),
                ),
              const SizedBox(height: Space.s16),
              Reveal(index: 4, child: const SectionTitle(title: 'Data')),
              Reveal(
                index: 5,
                child: _SettingLink(
                  title: 'Cloud Sync',
                  subtitle: 'Sync status, manual upload and download',
                  icon: CupertinoIcons.arrow_2_circlepath,
                  color: Ink.green,
                  onTap: () => push(context, const FirebaseSyncScreen()),
                ),
              ),
              Reveal(
                index: 7,
                child: _SettingLink(
                  title: 'Export and Backup',
                  subtitle: 'Excel workbook, CSV reports or a full backup',
                  icon: CupertinoIcons.arrow_down_doc,
                  color: Ink.violetDeep,
                  onTap: () => push(context, const ExportReportScreen()),
                ),
              ),
              Reveal(
                index: 8,
                child: _SettingLink(
                  title: 'Restore Backup',
                  subtitle: 'Load a previously downloaded backup file',
                  icon: CupertinoIcons.arrow_counterclockwise,
                  color: Ink.red,
                  onTap: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AppleAlert(
                        shape: const SquircleBorder(radius: Gold.r27),
                        backgroundColor: Ink.surface,
                        title: const AppText(
                          'Restore from backup?',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: Gold.t16,
                          ),
                        ),
                        content: const AppText(
                          'This replaces everything currently on this device '
                          'with the contents of the backup file.',
                          style: TextStyle(fontSize: Gold.t13, height: 1.45),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const AppText('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: AppText(
                              'Choose file',
                              style: TextStyle(
                                color: Ink.violetDeep,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                    if (ok == true && context.mounted) {
                      await restoreBackupData(context);
                    }
                  },
                ),
              ),
              _ActionRow(
                icon: CupertinoIcons.info_circle,
                label: 'Info',
                onTap: () => push(context, const AppInfoScreen()),
              ),
              if (firebaseReady &&
                  FirebaseAuth.instance.currentUser != null) ...[
                const SizedBox(height: Space.s20),
                Reveal(
                  index: 9,
                  child: GhostButton(
                    label: 'Sign Out',
                    icon: CupertinoIcons.square_arrow_right,
                    color: Ink.red,
                    onPressed: () async {
                      await FirebaseAuth.instance.signOut();
                      if (context.mounted) Navigator.of(context).maybePop();
                    },
                  ),
                ),
              ],
              const SizedBox(height: Space.s20),
              Center(
                child: AppText(
                  'Manage. Care. Grow.',
                  style: TextStyle(
                    color: Ink.faint,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Settings row that adds Google sign-in to an account made with email and
/// password (same account, same ranch and records), or shows it is added.
class _GoogleLinkRow extends StatefulWidget {
  const _GoogleLinkRow();

  @override
  State<_GoogleLinkRow> createState() => _GoogleLinkRowState();
}

class _GoogleLinkRowState extends State<_GoogleLinkRow> {
  bool _busy = false;

  Future<void> _link() async {
    if (GoogleAccount.linked) {
      snack(
        context,
        bi(
          'Google is already added. You can sign in with it any time.',
          'Google ஏற்கனவே சேர்க்கப்பட்டது. எப்போதும் அதன் மூலம் உள்நுழையலாம்.',
        ),
      );
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await GoogleAccount.link();
      if (mounted) {
        snack(
          context,
          bi(
            'Google added. Next time, Continue with Google signs you in.',
            'Google சேர்ந்தது. அடுத்த முறை Google மூலம் உள்நுழையலாம்.',
          ),
          tone: SnackTone.success,
        );
      }
    } catch (error) {
      if (mounted) {
        snack(
          context,
          GoogleAccount.friendlyError(error),
          tone: SnackTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = GoogleAccount.linked;
    // Added just now: the row goes away, as there is nothing left to do.
    if (linked && !_busy) return const SizedBox.shrink();
    return _SettingLink(
      title: linked
          ? bi('Google account added', 'Google கணக்கு சேர்க்கப்பட்டது')
          : bi('Add Google account', 'Google கணக்கைச் சேர்'),
      subtitle: _busy
          ? bi('Opening Google…', 'Google திறக்கிறது…')
          : linked
          ? (FirebaseAuth.instance.currentUser?.providerData
                    .firstWhere(
                      (p) => p.providerId == 'google.com',
                      orElse: () =>
                          FirebaseAuth.instance.currentUser!.providerData.first,
                    )
                    .email ??
                '')
          : bi(
              'Sign in with Google too, without a password',
              'கடவுச்சொல் இல்லாமல் Google மூலமும் உள்நுழையலாம்',
            ),
      icon: linked
          ? CupertinoIcons.checkmark_seal_fill
          : CupertinoIcons.person_crop_circle_badge_plus,
      color: linked ? Ink.green : Ink.blue,
      onTap: _link,
    );
  }
}

class _SettingLink extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _SettingLink({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: SquircleBorder(
                radius: Gold.concentric(Gold.r27, Space.s16),
              ),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(icon, color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Ink.navy,
                    fontSize: Gold.t13,
                  ),
                ),
              ],
            ),
          ),
          Icon(CupertinoIcons.chevron_right, color: Ink.faint, size: Gold.t21),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
//  App settings
// -----------------------------------------------------------------------------

class RanchSettingsScreen extends StatefulWidget {
  const RanchSettingsScreen({super.key});

  @override
  State<RanchSettingsScreen> createState() => _RanchSettingsScreenState();
}

class _RanchSettingsScreenState extends State<RanchSettingsScreen> {
  late final TextEditingController _farm;
  late final TextEditingController _owner;
  late final TextEditingController _place;
  late final TextEditingController _price;
  late final TextEditingController _ranch;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _farm = TextEditingController(text: farmName());
    _owner = TextEditingController(text: ownerName());
    _place = TextEditingController(text: placeName());
    _price = TextEditingController(text: defaultMilkPrice().toStringAsFixed(0));
    _ranch = TextEditingController(text: ranchId());
  }

  @override
  void dispose() {
    _farm.dispose();
    _owner.dispose();
    _place.dispose();
    _price.dispose();
    _ranch.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!canManageRanch) {
      snack(context, 'Only the ranch admin can change ranch settings');
      return;
    }
    setState(() => _saving = true);

    await setSetting(
      'farmName',
      _farm.text.trim().isEmpty ? 'My Ranch' : _farm.text.trim(),
    );
    await setSetting('ownerName', _owner.text.trim());
    await setSetting('place', _place.text.trim());
    final price = toDouble(_price.text);
    await setSetting('defaultMilkPrice', price <= 0 ? 60.0 : price);

    await CloudSyncService.uploadAll();

    if (!mounted) return;
    setState(() => _saving = false);
    snack(context, 'Settings saved');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return FormPage(
      title: 'Ranch Settings',
      children: [
        TextField(
          controller: _farm,
          textCapitalization: TextCapitalization.words,
          decoration: fieldStyle('Farm Name', icon: CupertinoIcons.house),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _owner,
          textCapitalization: TextCapitalization.words,
          decoration: fieldStyle('Owner Name', icon: CupertinoIcons.person),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _place,
          textCapitalization: TextCapitalization.words,
          decoration: fieldStyle('Place', icon: CupertinoIcons.location),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _price,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: fieldStyle(
            'Default Milk Price per Liter',
            icon: CupertinoIcons.tag,
          ),
        ),
        const SizedBox(height: Space.s12),
        TextField(
          controller: _ranch,
          readOnly: true,
          decoration: fieldStyle(
            'Ranch ID (permanent)',
            icon: CupertinoIcons.lock_shield,
          ),
        ),
        const SizedBox(height: Space.s8),

        const SizedBox(height: Space.s20),
        LiquidButton(
          label: 'Save Settings',
          icon: CupertinoIcons.checkmark_alt,
          busy: _saving,
          onPressed: canManageRanch
              ? _save
              : () => snack(
                  context,
                  'Only the ranch admin can change these settings',
                ),
        ),
        const SizedBox(height: Space.s28),
        _SettingLink(
          title: 'Family Users',
          subtitle: 'Admin, Editor and Data Entry access',
          icon: CupertinoIcons.person_3_fill,
          color: Ink.blue,
          onTap: () => push(context, const FamilyUsersScreen()),
        ),
      ],
    );
  }
}

/// How the app looks and works on this phone: language, appearance and the
/// workspaces in use.
class AppSettingsScreen extends StatelessWidget {
  const AppSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Box<dynamic>>(
    valueListenable: Hive.box('settings').listenable(
      keys: const [
        'languageMode',
        'appearance',
        'performanceMode',
        'lowEndDevice',
        'purposeProfiles',
        UiSound.settingKey,
      ],
    ),
    builder: (_, _, _) => Scaffold(
      backgroundColor: Ink.canvasTop,
      appBar: AppBar(title: const AppText('App Settings')),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s12,
            Space.s20,
            Space.s56,
          ),
          children: [
            _InsetGroup(
              children: [
                ListTile(
                  leading: Icon(CupertinoIcons.globe, color: _blue),
                  title: const AppText('Language'),
                  trailing: PickerButton<String>(
                    value: appLanguage.mode,
                    items: [
                      for (final l in appLanguages)
                        DropdownMenuItem(value: l.mode, child: Text(l.native)),
                    ],
                    onChanged: (v) async {
                      await loadAppLanguage(v);
                      await setSetting('languageMode', v);
                    },
                  ),
                ),
                // Offline voice packs are no longer downloaded to the phone:
                // VIMO's AI data and models live in the owner's Drive only.
                _ActionRow(
                  icon: CupertinoIcons.slider_horizontal_3,
                  label: 'Preferences',
                  onTap: () => push(context, const PreferencesScreen()),
                ),
                if (workspaceEnabled('Ranch') && canManageRanch)
                  _ActionRow(icon: Icons.auto_awesome,
                    label: 'VIMO • சோதனை',
                    onTap: () => push(context, const CompanionSettings())),
                // Every family member who records milk turns VIMO AI on for
                // their own voice here.
                if (workspaceEnabled('Ranch') && canRecordEntries)
                  _ActionRow(
                    icon: CupertinoIcons.waveform,
                    label: bi('VIMO Voice', 'VIMO குரல்'),
                    onTap: () => push(context, const VoiceBridgeScreen()),
                  ),
                if ((workspaceEnabled('Vendor') || workspaceEnabled('Ranch')) &&
                    MarketService.available)
                  _ActionRow(
                    icon: CupertinoIcons.bag,
                    label: bi('Market listing', 'சந்தைப் பட்டியல்'),
                    onTap: () => push(context, const MarketListingScreen()),
                  ),
                if (signedInUid.isNotEmpty)
                  _ActionRow(
                    icon: CupertinoIcons.doc_on_doc,
                    label: bi('Product drafts', 'பொருள் வரைவுகள்'),
                    onTap: () => push(context, const ShopDraftsScreen()),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

// -----------------------------------------------------------------------------
//  Family users
// -----------------------------------------------------------------------------

class FamilyUsersScreen extends StatelessWidget {
  const FamilyUsersScreen({super.key});

  static Color roleColor(String role) => switch (normalizeFamilyRole(role)) {
    'Admin' => Ink.goldDeep,
    'Editor' => Ink.violet,
    'Data Entry' => Ink.green,
    _ => Ink.blue,
  };

  static IconData roleIcon(String role) => switch (normalizeFamilyRole(role)) {
    'Admin' => CupertinoIcons.shield_lefthalf_fill,
    'Editor' => CupertinoIcons.square_pencil,
    'Data Entry' => CupertinoIcons.checkmark_circle,
    _ => CupertinoIcons.eye_fill,
  };

  Future<void> _reviewRequest(
    BuildContext context,
    Map<String, dynamic> request,
  ) async {
    String role = 'Data Entry';
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AppleAlert(
          shape: const SquircleBorder(radius: Gold.r27),
          title: AppText(
            '${txt(request, 'name', 'New member')} wants to join',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(
                txt(request, 'email'),
                style: TextStyle(color: Ink.muted),
              ),
              const SizedBox(height: Space.s12),
              PickerField<String>(
                initialValue: role,
                isExpanded: true,
                decoration: fieldStyle(
                  'Permission after approval',
                  icon: CupertinoIcons.person_crop_rectangle,
                ),
                items: [
                  for (final value in familyRoles.where((r) => r != 'Admin'))
                    DropdownMenuItem(value: value, child: AppText(value)),
                ],
                onChanged: (value) =>
                    setLocal(() => role = value ?? 'Data Entry'),
              ),
              const SizedBox(height: Space.s12),
              AppText(
                rolePermissionSummary(role),
                style: TextStyle(color: Ink.muted, height: 1.35),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const AppText('Later'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: AppText(
                'Reject',
                style: TextStyle(color: Ink.red, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: AppText(
                'Accept',
                style: TextStyle(color: Ink.green, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
    if (approved == null) return;
    try {
      if (approved) {
        await RanchAccessService.approveRequest(ranchId(), request, role: role);
        if (context.mounted) {
          snack(context, '${txt(request, 'name')} joined as $role');
        }
      } else {
        await RanchAccessService.rejectRequest(ranchId(), request);
        if (context.mounted) snack(context, 'Join request rejected');
      }
    } catch (error) {
      if (context.mounted) {
        snack(context, '$error'.replaceFirst('Bad state: ', ''));
      }
    }
  }

  Future<void> _manageMember(
    BuildContext context,
    Map<String, dynamic> member,
  ) async {
    final memberUid = txt(member, 'uid');
    if (!canManageRanch || memberUid == RanchAccessService.uid) return;
    String role = normalizeFamilyRole(txt(member, 'role', 'Data Entry'));
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AppleAlert(
          shape: const SquircleBorder(radius: Gold.r27),
          title: AppText(
            bi(
              'Manage ${txt(member, 'name', 'member')}',
              '${txt(member, 'name', 'உறுப்பினர்')} - நிர்வகி',
            ),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PickerField<String>(
                initialValue: role == 'Admin' ? 'Editor' : role,
                isExpanded: true,
                decoration: fieldStyle(
                  'Permission',
                  icon: CupertinoIcons.person_crop_circle_badge_checkmark,
                ),
                items: [
                  for (final value in familyRoles.where((r) => r != 'Admin'))
                    DropdownMenuItem(value: value, child: AppText(value)),
                ],
                onChanged: (value) => setLocal(() => role = value ?? role),
              ),
              const SizedBox(height: Space.s12),
              AppText(
                rolePermissionSummary(role),
                style: TextStyle(color: Ink.muted, height: 1.35),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              child: AppText(
                'Remove',
                style: TextStyle(color: Ink.red, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const AppText('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'save'),
              child: AppText(
                'Save Role',
                style: TextStyle(
                  color: Ink.violetDeep,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (action == null) return;
    if (!context.mounted) return;
    try {
      if (action == 'save') {
        await RanchAccessService.updateMemberRole(ranchId(), memberUid, role);
        if (context.mounted) {
          snack(
            context,
            bi(
              'Permission updated to $role',
              'அனுமதி ${ui(role)} ஆக மாற்றப்பட்டது',
            ),
          );
        }
      } else {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AppleAlert(
            shape: const SquircleBorder(radius: Gold.r27),
            title: const AppText(
              'Remove from ranch?',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            content: AppText(
              '${txt(member, 'name', 'This member')} will immediately lose access to ranch data.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const AppText('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: AppText(
                  'Remove',
                  style: TextStyle(color: Ink.red, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        );
        if (confirm == true) {
          await RanchAccessService.removeMember(ranchId(), memberUid);
          if (context.mounted) snack(context, 'Member removed');
        }
      }
    } catch (error) {
      if (context.mounted) {
        snack(context, '$error'.replaceFirst('Bad state: ', ''));
      }
    }
  }

  Widget _memberCard(BuildContext context, Map<String, dynamic> member) {
    final role = normalizeFamilyRole(txt(member, 'role', 'Data Entry'));
    final color = roleColor(role);
    final self = txt(member, 'uid') == RanchAccessService.uid;
    return Glass(
      radius: Gold.r27,
      margin: const EdgeInsets.only(bottom: Space.s12),
      padding: const EdgeInsets.all(Space.s16),
      elevation: 0.8,
      onTap: canManageRanch && !self
          ? () => _manageMember(context, member)
          : null,
      child: Row(
        children: [
          Container(
            width: Space.s32,
            height: Space.s32,
            decoration: ShapeDecoration(
              shape: const SquircleBorder(radius: Gold.r13),
              color: color.withValues(alpha: 0.13),
            ),
            child: Icon(roleIcon(role), color: color, size: Gold.t21),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(
                  '${txt(member, 'name', 'Ranch Member')}${self ? ' (You)' : ''}',
                  style: TextStyle(
                    color: Ink.navy,
                    fontWeight: FontWeight.w700,
                    fontSize: Gold.t13,
                  ),
                ),
                AppText(
                  txt(member, 'email'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Ink.muted, fontSize: 11),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.s8,
              vertical: Space.s4,
            ),
            decoration: ShapeDecoration(
              shape: const SquircleBorder(radius: Gold.r13),
              color: color.withValues(alpha: 0.14),
            ),
            child: AppText(
              role,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final members = RanchAccessService.ranchRef(
      ranchId(),
    ).collection('members').snapshots();
    final requests = RanchAccessService.ranchRef(
      ranchId(),
    ).collection('join_requests').snapshots();

    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const AppText('Ranch Members'),
        leading: const _BackButton(),
      ),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s88,
            Space.s20,
            Space.s56,
          ),
          children: [
            Glass(
              radius: Gold.r27,
              padding: const EdgeInsets.all(Space.s16),
              child: Row(
                children: [
                  Icon(Icons.key_rounded, color: Ink.violet),
                  const SizedBox(width: Space.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(
                          'Ranch ID',
                          style: TextStyle(color: Ink.muted, fontSize: 11),
                        ),
                        AppText(
                          ranchId(),
                          style: TextStyle(
                            color: Ink.navy,
                            fontWeight: FontWeight.w700,
                            fontSize: Gold.t16,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (canManageRanch) ...[
              const SizedBox(height: Space.s20),
              AppText(
                'Join Requests',
                style: TextStyle(
                  color: Ink.navy,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: Space.s12),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: requests,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return EmptyNote(
                      icon: CupertinoIcons.exclamationmark_circle,
                      title: 'Could not load join requests',
                      message: '${snapshot.error}',
                    );
                  }
                  if (!snapshot.hasData) {
                    return Center(child: CupertinoActivityIndicator());
                  }
                  final rows =
                      snapshot.data?.docs
                          .map((doc) => {...doc.data(), 'uid': doc.id})
                          .where((row) => txt(row, 'status') == 'pending')
                          .toList() ??
                      <Map<String, dynamic>>[];
                  if (rows.isEmpty) {
                    return const EmptyNote(
                      icon: CupertinoIcons.envelope_open,
                      title: 'No pending requests',
                      message:
                          'New requests will appear here for admin approval.',
                    );
                  }
                  return Column(
                    children: [
                      for (final request in rows)
                        Glass(
                          radius: Gold.r27,
                          margin: const EdgeInsets.only(bottom: Space.s12),
                          padding: const EdgeInsets.all(Space.s16),
                          onTap: () => _reviewRequest(context, request),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.person_badge_plus_fill,
                                color: Ink.violet,
                              ),
                              const SizedBox(width: Space.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText(
                                      txt(request, 'name', 'New member'),
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: Ink.navy,
                                      ),
                                    ),
                                    AppText(
                                      txt(request, 'email'),
                                      style: TextStyle(
                                        color: Ink.muted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              AppText(
                                'Review',
                                style: TextStyle(
                                  color: Ink.violetDeep,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: Space.s20),
            AppText(
              'Members',
              style: TextStyle(
                color: Ink.navy,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: Space.s12),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: members,
              builder: (context, snapshot) {
                final rows =
                    snapshot.data?.docs
                        .map((doc) => {...doc.data(), 'uid': doc.id})
                        .where((row) => row['active'] != false)
                        .toList() ??
                    <Map<String, dynamic>>[];
                rows.sort((a, b) {
                  final ra = familyRoles.indexOf(
                    normalizeFamilyRole(txt(a, 'role', 'Data Entry')),
                  );
                  final rb = familyRoles.indexOf(
                    normalizeFamilyRole(txt(b, 'role', 'Data Entry')),
                  );
                  return ra != rb
                      ? ra.compareTo(rb)
                      : txt(a, 'name').compareTo(txt(b, 'name'));
                });
                if (snapshot.hasError) {
                  return EmptyNote(
                    icon: CupertinoIcons.exclamationmark_circle,
                    title: 'Could not load members',
                    message: '${snapshot.error}',
                  );
                }
                return Column(
                  children: [
                    for (final member in rows) _memberCard(context, member),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class LegacyFamilyUsersScreen extends StatelessWidget {
  const LegacyFamilyUsersScreen({super.key});

  static const Map<String, String> roleNotes = {
    'Owner': 'Full access - manage everything',
    'Manager': 'Manage animals and records',
    'Data Entry': 'Tamil entry view - records only',
  };

  static IconData roleIcon(String role) {
    if (role == 'Owner') return CupertinoIcons.rosette;
    if (role == 'Manager') return CupertinoIcons.person_3_fill;
    return CupertinoIcons.eye_fill;
  }

  static Color roleColor(String role) {
    if (role == 'Owner') return Ink.goldDeep;
    if (role == 'Manager') return Ink.violet;
    return Ink.blue;
  }

  Future<void> _addUser(BuildContext context) async {
    final name = TextEditingController();
    String role = 'Data Entry';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AppleAlert(
          shape: const SquircleBorder(radius: Gold.r27),
          backgroundColor: Ink.surface,
          title: const AppText(
            'Add family user',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: Gold.t16),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: fieldStyle('Name', icon: CupertinoIcons.person),
              ),
              const SizedBox(height: Space.s12),
              PickerField<String>(
                initialValue: role,
                isExpanded: true,
                borderRadius: BorderRadius.circular(Gold.r21),
                decoration: fieldStyle(
                  'Role',
                  icon: CupertinoIcons.person_crop_rectangle,
                ),
                items: [
                  for (final r in familyRoles)
                    DropdownMenuItem<String>(value: r, child: AppText(r)),
                ],
                onChanged: (v) => setLocal(() => role = v ?? role),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const AppText('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: AppText(
                'Add',
                style: TextStyle(
                  color: Ink.violetDeep,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (saved != true) return;
    final clean = name.text.trim();
    if (clean.isEmpty) return;

    final users = Hive.box('family_users');
    final key = userKeyFor(clean, role);
    // A family member has one stable key even when their role changes.
    await users.put(key, {
      'userId': key,
      'name': clean,
      'role': role,
      'email': '',
      'phone': '',
      'active': true,
      'createdAt': DateTime.now().toIso8601String(),
      'addedBy': currentUserName(),
    });

    if (context.mounted) snack(context, '$clean added as $role');
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('family_users').listenable(),
      builder: (_, box, _) {
        final users = deduplicateFamilyUsers(box.values.whereType<Map>());
        users.sort((a, b) {
          final ra = familyRoles.indexOf(
            normalizeFamilyRole(txt(a, 'role', 'Data Entry')),
          );
          final rb = familyRoles.indexOf(
            normalizeFamilyRole(txt(b, 'role', 'Data Entry')),
          );
          if (ra != rb) return ra.compareTo(rb);
          return txt(a, 'name').compareTo(txt(b, 'name'));
        });

        return Scaffold(
          backgroundColor: Ink.canvasTop,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: const AppText('Family Users'),
            leading: const _BackButton(),
          ),
          body: Shell(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.s20,
                Space.s56,
                Space.s20,
                Space.s56,
              ),
              children: [
                const Reveal(
                  index: 0,
                  child: EmptyNote(
                    icon: CupertinoIcons.person_3_fill,
                    title: 'Manage together as a family',
                    message:
                        'Everyone sharing your Ranch ID sees the same animals and records.',
                  ),
                ),
                const SizedBox(height: Space.s20),
                for (int i = 0; i < users.length; i++)
                  Reveal(
                    index: 1 + i,
                    child: Builder(
                      builder: (_) {
                        final u = users[i];
                        final role = normalizeFamilyRole(
                          txt(u, 'role', 'Data Entry'),
                        );
                        final color = roleColor(role);

                        return Glass(
                          radius: Gold.r27,
                          margin: const EdgeInsets.only(bottom: Space.s12),
                          padding: const EdgeInsets.all(Space.s16),
                          elevation: 0.8,
                          child: Row(
                            children: [
                              Container(
                                width: Space.s32,
                                height: Space.s32,
                                decoration: ShapeDecoration(
                                  shape: SquircleBorder(
                                    radius: Gold.concentric(
                                      Gold.r27,
                                      Space.s16,
                                    ),
                                  ),
                                  color: color.withValues(alpha: 0.13),
                                ),
                                child: Icon(
                                  roleIcon(role),
                                  color: color,
                                  size: Gold.t21,
                                ),
                              ),
                              const SizedBox(width: Space.s12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText(
                                      txt(u, 'name'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: Ink.navy,
                                        fontSize: Gold.t16,
                                      ),
                                    ),
                                    AppText(
                                      roleNotes[role] ?? role,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Ink.muted,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: Space.s8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: Space.s8,
                                  vertical: Space.s4,
                                ),
                                decoration: ShapeDecoration(
                                  shape: const SquircleBorder(radius: Gold.r8),
                                  color: color.withValues(alpha: 0.14),
                                ),
                                child: AppText(
                                  role,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: color,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: Space.s8),
                LiquidButton(
                  label: 'Add Family User',
                  icon: CupertinoIcons.person_badge_plus_fill,
                  onPressed: () => _addUser(context),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
//  Cloud sync
// -----------------------------------------------------------------------------

class FirebaseSyncScreen extends StatefulWidget {
  const FirebaseSyncScreen({super.key});

  @override
  State<FirebaseSyncScreen> createState() => _FirebaseSyncScreenState();
}

class _FirebaseSyncScreenState extends State<FirebaseSyncScreen> {
  bool _busy = false;
  Map<String, int>? _counts;

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        snack(
          context,
          done == 'Sync complete' && pendingSyncCount() > 0
              ? bi(
                  '${pendingSyncCount()} records still pending',
                  '${pendingSyncCount()} பதிவுகள் இன்னும் நிலுவையில் உள்ளன',
                )
              : done,
        );
      }
    } catch (e) {
      if (mounted) snack(context, '${bi('Failed', 'தோல்வி')}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Box<dynamic>>(
      valueListenable: Hive.box('settings').listenable(),
      builder: (_, _, _) {
        final signedIn =
            firebaseReady && FirebaseAuth.instance.currentUser != null;

        return Scaffold(
          backgroundColor: Ink.canvasTop,
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            title: const AppText('Cloud Sync'),
            leading: const _BackButton(),
          ),
          body: Shell(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.s20,
                Space.s56,
                Space.s20,
                Space.s56,
              ),
              children: [
                Reveal(
                  index: 0,
                  child: Glass(
                    radius: Gold.r34,
                    elevation: 1.3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              signedIn
                                  ? CupertinoIcons.checkmark_seal
                                  : CupertinoIcons.wifi_slash,
                              color: signedIn ? Ink.green : Ink.amber,
                              size: Gold.t27,
                            ),
                            const SizedBox(width: Space.s12),
                            Expanded(
                              child: AppText(
                                signedIn && isOnlineNow()
                                    ? 'Signed in'
                                    : 'Working offline',
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: Ink.navy,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: Space.s16),
                Reveal(
                  index: 1,
                  child: InfoRow(
                    title: 'Last Synced',
                    value: lastSyncedText(),
                    icon: CupertinoIcons.clock,
                    color: Ink.violet,
                  ),
                ),
                const SizedBox(height: Space.s12),
                Reveal(
                  index: 2,
                  child: InfoRow(
                    title: 'Status',
                    value: settingText('syncStatus', 'Waiting'),
                    icon: CupertinoIcons.info_circle,
                    color: Ink.blue,
                  ),
                ),
                const SizedBox(height: Space.s12),
                Reveal(
                  index: 3,
                  child: InfoRow(
                    title: 'Pending Records',
                    value: '${pendingSyncCount()}',
                    icon: CupertinoIcons.clock_fill,
                    color: pendingSyncCount() > 0 ? Ink.amber : Ink.green,
                  ),
                ),
                if (settingText('lastSyncError', '').isNotEmpty) ...[
                  const SizedBox(height: Space.s12),
                  Glass(
                    child: AppText(
                      syncFailureHint(settingText('lastSyncError', '')),
                      style: TextStyle(color: Ink.amber, fontSize: Gold.t13),
                    ),
                  ),
                ],
                const SizedBox(height: Space.s12),
                Reveal(
                  index: 4,
                  child: InfoRow(
                    title: 'Ranch ID',
                    value: ranchId(),
                    icon: CupertinoIcons.lock_shield,
                    color: Ink.violetDeep,
                  ),
                ),
                const SizedBox(height: Space.s16),
                Reveal(
                  index: 5,
                  child: Glass(
                    radius: Gold.r27,
                    padding: const EdgeInsets.symmetric(
                      horizontal: Space.s16,
                      vertical: Space.s4,
                    ),
                    elevation: 0.8,
                    child: ListTile(
                      leading: Icon(
                        CupertinoIcons.arrow_2_circlepath,
                        color: Ink.violet,
                      ),
                      title: Text(bi('Automatic sync', 'தானியங்கி ஒத்திசைவு')),
                      subtitle: Text(
                        bi(
                          'Every change is saved locally and sent when connected.',
                          'ஒவ்வொரு மாற்றமும் கருவியில் சேமிக்கப்பட்டு இணையம் வந்ததும் அனுப்பப்படும்.',
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: Space.s20),
                if (!signedIn)
                  const Reveal(
                    index: 6,
                    child: EmptyNote(
                      icon: CupertinoIcons.square_arrow_left,
                      title: 'Sign in to sync',
                      message:
                          'Cloud actions need an account. Your local data stays safe either way.',
                    ),
                  )
                else ...[
                  Reveal(
                    index: 8,
                    child: GhostButton(
                      label: 'Download Cloud to This Device',
                      icon: CupertinoIcons.cloud_download_fill,
                      onPressed: _busy
                          ? null
                          : () => _run(
                              CloudSyncService.downloadAll,
                              'Download complete',
                            ),
                    ),
                  ),
                  const SizedBox(height: Space.s12),
                  Reveal(
                    index: 9,
                    child: GhostButton(
                      label: 'Check Cloud Record Counts',
                      icon: CupertinoIcons.checkmark_rectangle,
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              final counts =
                                  await CloudSyncService.cloudCounts();
                              if (mounted) setState(() => _counts = counts);
                            }, 'Counts updated'),
                    ),
                  ),
                  if (_counts != null) ...[
                    const SizedBox(height: Space.s16),
                    panel('Cloud Records', 'Nothing in the cloud yet.', [
                      for (final entry in _counts!.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.s4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: AppText(
                                  entry.key.replaceAll('_', ' '),
                                  style: TextStyle(
                                    fontSize: Gold.t11,
                                    color: Ink.body,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              AppText(
                                '${entry.value}',
                                style: TextStyle(
                                  fontSize: Gold.t11,
                                  fontWeight: FontWeight.w700,
                                  color: Ink.navy,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ]),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
//  Offline explainer
// -----------------------------------------------------------------------------

class WorksOfflineScreen extends StatelessWidget {
  const WorksOfflineScreen({super.key});

  static const List<List<String>> _points = [
    [
      'Everything works offline',
      'Add animals, milk, feed, doctor visits and sales with no network at all.',
    ],
    [
      'Nothing is lost',
      'Records are written to this device the moment you save them.',
    ],
    [
      'Automatic catch-up',
      'When the network returns, pending records upload on their own.',
    ],
    [
      'Every 4 hours',
      'A background sync runs regularly, and again each time you open the app.',
    ],
    [
      'Shared with your family',
      'Anyone using the same Ranch ID sees the same records after a sync.',
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ink.canvasTop,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const AppText('Works Offline'),
        leading: const _BackButton(),
      ),
      body: Shell(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.s20,
            Space.s56,
            Space.s20,
            Space.s56,
          ),
          children: [
            const Reveal(
              index: 0,
              child: EmptyNote(
                icon: CupertinoIcons.wifi_slash,
                title: 'Use anytime, anywhere',
                message:
                    'The ranch does not wait for a signal, and neither does this app.',
              ),
            ),
            const SizedBox(height: Space.s20),
            for (int i = 0; i < _points.length; i++)
              Reveal(
                index: 1 + i,
                child: Glass(
                  radius: Gold.r27,
                  margin: const EdgeInsets.only(bottom: Space.s12),
                  padding: const EdgeInsets.all(Space.s16),
                  elevation: 0.8,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: Space.s28,
                        height: Space.s28,
                        decoration: ShapeDecoration(
                          shape: const SquircleBorder(radius: Gold.r8),
                          color: Ink.green.withValues(alpha: 0.14),
                        ),
                        child: Icon(
                          CupertinoIcons.checkmark_alt,
                          color: Ink.green,
                          size: Gold.t13,
                        ),
                      ),
                      const SizedBox(width: Space.s12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(
                              _points[i][0],
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Ink.navy,
                                fontSize: Gold.t13,
                              ),
                            ),
                            const SizedBox(height: Space.s2),
                            AppText(
                              _points[i][1],
                              style: TextStyle(
                                color: Ink.muted,
                                fontSize: 11,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: Space.s8),
            const SyncChip(),
          ],
        ),
      ),
    );
  }
}
