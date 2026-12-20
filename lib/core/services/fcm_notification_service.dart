import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:http/http.dart' as http;
import '../../admin_main.dart';
import '../../firebase_options.dart';
import '../../models/agent.dart';
import '../../models/property.dart';
import '../config/api_config.dart';
import '../../features/admin/incoming_ad_alert_dialog.dart';
import '../../features/admin/admin_dashboard_screen.dart';
import '../../features/chat/conversation_screen.dart';
import '../../features/property_detail/property_detail_screen.dart';

final GlobalKey<NavigatorState> userNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  } catch (_) {}

  // If a new property ad alert arrives in background/killed, sound the alarm
  final data = message.data;
  if (data['type'] == 'new_property_ad') {
    try {
      FlutterRingtonePlayer().play(
        android: AndroidSounds.alarm,
        ios: IosSounds.alarm,
        looping: true,
        volume: 1.0,
      );
    } catch (_) {}
  }
}

class FcmNotificationService {
  static final FcmNotificationService _instance = FcmNotificationService._internal();
  factory FcmNotificationService() => _instance;
  FcmNotificationService._internal();

  GlobalKey<NavigatorState>? _navKey;
  BuildContext? _currentContext;
  bool _isInitialized = false;
  bool _isUserInitialized = false;
  VoidCallback? _onChatMessageReceived;
  VoidCallback? _onNewPropertyReceived;
  String _userPhone = '';
  String _userEmail = '';

  void updateContext(BuildContext context) {
    _currentContext = context;
  }

  void setNavigatorKey(GlobalKey<NavigatorState> navKey) {
    _navKey = navKey;
  }

  BuildContext? get _context => _navKey?.currentContext ?? _currentContext;

  Future<void> initialize([dynamic contextOrKey]) async {
    if (contextOrKey is GlobalKey<NavigatorState>) {
      _navKey = contextOrKey;
    } else if (contextOrKey is BuildContext) {
      _currentContext = contextOrKey;
    } else {
      _navKey = adminNavigatorKey;
    }

    if (_isInitialized) return;
    _isInitialized = true;

    try {
      final messaging = FirebaseMessaging.instance;

      // Request notification permissions (including Android 13+)
      await messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: true,
        provisional: false,
        sound: true,
      );

      // Subscribe to Super Admin new ads topic
      await messaging.subscribeToTopic('admin_new_ads');

      // Foreground message listener
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        _handleIncomingMessage(message, isClick: false);
      });

      // Notification click listener (when app opened from notification)
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _handleIncomingMessage(message, isClick: true);
      });

      // Check if app was opened from terminated state by a notification
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        _handleIncomingMessage(initialMessage, isClick: true);
      }
    } catch (e) {
      debugPrint('FCM initialization note: $e');
    }
  }

  Future<void> _handleIncomingMessage(RemoteMessage message, {required bool isClick}) async {
    // Stop any background alarm playing
    try {
      FlutterRingtonePlayer().stop();
    } catch (_) {}

    final data = message.data;
    if (data['type'] != 'new_property_ad') return;

    final propId = data['property_id'] ?? '';
    if (propId.isEmpty) return;

    if (isClick) {
      debugPrint('FCM Notification tapped! Opening pending tab for propId: $propId');
      // Wait briefly for framework to settle
      await Future.delayed(const Duration(milliseconds: 150));

      // 1. Pop back to dashboard if deep inside another route
      _navKey?.currentState?.popUntil((route) => route.isFirst);

      // 2. Switch to Pending tab & show incoming ad alert / pending list
      if (AdminDashboardScreen.instance != null && AdminDashboardScreen.instance!.mounted) {
        AdminDashboardScreen.openPendingTab(propertyId: propId);
      } else {
        _navKey?.currentState?.pushReplacement(
          MaterialPageRoute(
            builder: (_) => AdminDashboardScreen(
              initialTab: 3,
              pendingPropertyId: propId,
            ),
          ),
        );
      }
      return;
    }

    // Foreground message handling
    // Fetch full property details
    Property? property;
    try {
      final url = Uri.parse('${ApiConfig.instance.serverUrl}/properties.php?id=$propId');
      final res = await http.get(url).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final resData = jsonDecode(res.body);
        if (resData['property'] != null) {
          property = Property.fromMap(resData['property'] as Map<String, dynamic>);
        }
      }
    } catch (_) {}

    // Fallback: build lightweight property from FCM data if API is slow
    property ??= Property(
      id: propId,
      title: data['property_title'] ?? 'புதிய விளம்பரம்',
      description: 'Super Admin Approval Request',
      price: double.tryParse(data['price']?.toString() ?? '0') ?? 0,
      location: data['location'] ?? 'தென்காசி',
      city: 'தென்காசி',
      propertyType: data['property_type'] ?? 'Land',
      areaSqFt: 0,
      contactPhone: data['seller_phone'] ?? '',
      agent: Agent(
        id: 'agent_$propId',
        name: data['seller_name'] ?? 'பயனர்',
        agencyName: 'Direct Owner',
        phone: data['seller_phone'] ?? '',
        email: '',
        avatarKey: 'avatar_user',
        rating: 5.0,
        reviewsCount: 0,
        experienceYears: 0,
        totalListings: 1,
        isVerified: true,
        about: '',
      ),
      postedDate: DateTime.now(),
      status: 'pending',
    );

    final ctx = _context;
    if (ctx != null && ctx.mounted) {
      IncomingAdAlertDialog.show(
        ctx,
        property,
        onHandled: () {
          AdminDashboardScreen.openPendingTab(propertyId: propId);
        },
      );
    }
  }

  /// Initialize FCM for logged-in User App:
  /// - Subscribes to `all_users` topic for new property ad broadcasts
  /// - Registers user's device FCM token on server for 1-to-1 chat notifications
  /// - Listens for foreground/tapped `chat_message` and `user_new_property` pushes
  Future<void> initializeUserApp(
    GlobalKey<NavigatorState> navKey, {
    String? userPhone,
    String? userEmail,
    VoidCallback? onChatMessageReceived,
    VoidCallback? onNewPropertyReceived,
  }) async {
    _navKey = navKey;
    if (onChatMessageReceived != null) {
      _onChatMessageReceived = onChatMessageReceived;
    }
    if (onNewPropertyReceived != null) {
      _onNewPropertyReceived = onNewPropertyReceived;
    }
    if (userPhone != null && userPhone.trim().isNotEmpty) {
      _userPhone = userPhone.trim();
    }
    if (userEmail != null && userEmail.trim().isNotEmpty) {
      _userEmail = userEmail.trim();
    }

    if (_isUserInitialized) {
      if (_userPhone.isNotEmpty || _userEmail.isNotEmpty) {
        await registerUserFcmToken(_userPhone, _userEmail);
      }
      return;
    }
    _isUserInitialized = true;

    try {
      final messaging = FirebaseMessaging.instance;

      await messaging.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: false,
        provisional: false,
        sound: true,
      );

      if (!kIsWeb) {
        await messaging.subscribeToTopic('all_users');
      }

      if (_userPhone.isNotEmpty || _userEmail.isNotEmpty) {
        await registerUserFcmToken(_userPhone, _userEmail);
      }

      messaging.onTokenRefresh.listen((newToken) {
        if (_userPhone.isNotEmpty || _userEmail.isNotEmpty) {
          _postUserFcmToken(_userPhone, _userEmail, newToken);
        }
      });

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        _handleUserIncomingMessage(message, isClick: false);
      });

      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _handleUserIncomingMessage(message, isClick: true);
      });

      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        _handleUserIncomingMessage(initialMessage, isClick: true);
      }
    } catch (e) {
      debugPrint('User FCM initialization note: $e');
    }
  }

  Future<void> registerUserFcmToken(String phone, String email) async {
    _userPhone = phone.trim();
    _userEmail = email.trim();
    if (_userPhone.isEmpty && _userEmail.isEmpty) return;

    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      await _postUserFcmToken(_userPhone, _userEmail, token);
    } catch (e) {
      debugPrint('registerUserFcmToken error: $e');
    }
  }

  Future<void> _postUserFcmToken(String phone, String email, String token) async {
    try {
      final url = Uri.parse('${ApiConfig.instance.serverUrl}/users.php?action=register_fcm_token');
      await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'register_fcm_token',
              'phone': phone,
              'email': email,
              'fcm_token': token,
            }),
          )
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('_postUserFcmToken error: $e');
    }
  }

  OverlayEntry? _activeBannerEntry;
  Timer? _bannerTimer;

  void _dismissTopBanner() {
    _bannerTimer?.cancel();
    _bannerTimer = null;
    try {
      _activeBannerEntry?.remove();
    } catch (_) {}
    _activeBannerEntry = null;
  }

  void _showTopFcmBanner({
    required String title,
    required String body,
    required IconData icon,
    required Color accentColor,
    String? imageUrl,
    VoidCallback? onTap,
  }) {
    final overlay = _navKey?.currentState?.overlay;
    if (overlay == null) {
      final ctx = _context;
      if (ctx != null && ctx.mounted) {
        ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
            content: Text('$title: $body', maxLines: 2, overflow: TextOverflow.ellipsis),
            action: onTap != null ? SnackBarAction(label: 'Open', onPressed: onTap) : null,
          ),
        );
      }
      return;
    }

    _dismissTopBanner();

    _activeBannerEntry = OverlayEntry(
      builder: (context) {
        final topPadding = MediaQuery.of(context).padding.top;
        return Positioned(
          top: topPadding + 10,
          left: 12,
          right: 12,
          child: Material(
            color: Colors.transparent,
            child: GestureDetector(
              onTap: () {
                _dismissTopBanner();
                onTap?.call();
              },
              onVerticalDragEnd: (_) => _dismissTopBanner(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accentColor.withValues(alpha: 0.28)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.16),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    if (imageUrl != null && imageUrl.startsWith('http'))
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          imageUrl,
                          width: 46,
                          height: 46,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(icon, color: accentColor, size: 22),
                          ),
                        ),
                      )
                    else
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, color: accentColor, size: 22),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          if (body.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              body,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18, color: Color(0xFF94A3B8)),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: _dismissTopBanner,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    overlay.insert(_activeBannerEntry!);
    _bannerTimer = Timer(const Duration(seconds: 5), _dismissTopBanner);
  }

  Future<void> _handleUserIncomingMessage(RemoteMessage message, {required bool isClick}) async {
    final data = message.data;
    final type = data['type']?.toString() ?? '';

    if (type == 'chat_message') {
      _onChatMessageReceived?.call();
      final convId = data['conversation_id']?.toString() ?? '';

      if (isClick) {
        if (convId.isEmpty) return;
        await Future.delayed(const Duration(milliseconds: 150));
        _navKey?.currentState?.push(
          MaterialPageRoute(
            builder: (_) => ConversationScreen(conversationId: convId),
          ),
        );
        return;
      }

      final title = message.notification?.title ?? data['sender_name']?.toString() ?? 'New Message';
      final body = message.notification?.body ??
          data['message']?.toString() ??
          data['message_text']?.toString() ??
          '';
      _showTopFcmBanner(
        title: title,
        body: body,
        icon: Icons.chat_bubble_rounded,
        accentColor: const Color(0xFF008069),
        onTap: convId.isEmpty
            ? null
            : () {
                _navKey?.currentState?.push(
                  MaterialPageRoute(
                    builder: (_) => ConversationScreen(conversationId: convId),
                  ),
                );
              },
      );
      return;
    }

    if (type == 'user_new_property') {
      _onNewPropertyReceived?.call();
      final propId = data['property_id']?.toString() ?? '';
      if (isClick) {
        if (propId.isEmpty) return;
        await Future.delayed(const Duration(milliseconds: 150));
        _navKey?.currentState?.push(
          MaterialPageRoute(
            builder: (_) => PropertyDetailScreen(propertyId: propId),
          ),
        );
        return;
      }

      final title = message.notification?.title ?? 'புதிய சொத்து விளம்பரம்!';
      final body = message.notification?.body ?? data['property_title']?.toString() ?? '';
      final imageUrl = data['image_url']?.toString() ?? message.notification?.android?.imageUrl;
      _showTopFcmBanner(
        title: title,
        body: body,
        icon: Icons.home_work_rounded,
        accentColor: const Color(0xFF1D4ED8),
        imageUrl: imageUrl,
        onTap: propId.isEmpty
            ? null
            : () {
                _navKey?.currentState?.push(
                  MaterialPageRoute(
                    builder: (_) => PropertyDetailScreen(propertyId: propId),
                  ),
                );
              },
      );
    }
  }
}

