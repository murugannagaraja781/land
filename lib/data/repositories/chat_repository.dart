import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../core/config/api_config.dart';
import '../local/local_storage_service.dart';
import '../../models/agent.dart';
import '../../models/chat_message.dart';
import '../../models/property.dart';

class ChatRepository {
  final LocalStorageService _storage;
  final Map<String, int> _lastSeqIdByConv = {};

  ChatRepository(this._storage);

  void clearSyncCache() {
    _lastSeqIdByConv.clear();
  }

  List<ChatConversation> getConversations() {
    return _storage.getConversations();
  }

  ChatConversation? getConversationById(String id) {
    try {
      return getConversations().firstWhere((c) => c.id == id);
    } catch (_) {
      return null;
    }
  }

  Future<void> syncRemoteMessages(String conversationId) async {
    try {
      final lastId = _lastSeqIdByConv[conversationId] ?? 0;
      final url = '${ApiConfig.instance.serverUrl}/chat.php?action=messages&conversation_id=$conversationId&last_id=$lastId';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['messages'] is List) {
          final remoteLastId = int.tryParse((data['last_id'] ?? '').toString()) ?? lastId;
          if (remoteLastId > lastId) {
            _lastSeqIdByConv[conversationId] = remoteLastId;
          }
          final user = _storage.getUserProfile();
          final conv = getConversationById(conversationId);
          if (conv != null) {
            final cleanUserPhone = user.phone.replaceAll(RegExp(r'[^0-9]'), '');
            final userSuffix = cleanUserPhone.length >= 10
                ? cleanUserPhone.substring(cleanUserPhone.length - 10)
                : cleanUserPhone;
            final userEmail = user.email.trim().toLowerCase();

            for (final m in data['messages']) {
              final rawSender = (m['sender_phone'] ?? '').toString().trim();
              final cleanSenderPhone = rawSender.replaceAll(RegExp(r'[^0-9]'), '');
              final senderSuffix = cleanSenderPhone.length >= 10
                  ? cleanSenderPhone.substring(cleanSenderPhone.length - 10)
                  : cleanSenderPhone;
              final senderEmail = (m['sender_email'] ?? rawSender).toString().trim().toLowerCase();

              final isMe = (userSuffix.isNotEmpty && senderSuffix.isNotEmpty && userSuffix == senderSuffix) ||
                           (userEmail.isNotEmpty && senderEmail.isNotEmpty && userEmail == senderEmail);

              final msgId = (m['id'] ?? 'msg_${DateTime.now().millisecondsSinceEpoch}').toString();
              final msgText = (m['message'] ?? '').toString();
              final msgTime = DateTime.tryParse(m['created_at'] ?? '') ?? DateTime.now();

              final exists = conv.messages.any((existing) =>
                  existing.id == msgId ||
                  (existing.text == msgText &&
                      existing.isFromUser == isMe &&
                      existing.timestamp.difference(msgTime).inSeconds.abs() < 30));
              if (!exists) {
                final newMsg = ChatMessage(
                  id: msgId,
                  conversationId: conversationId,
                  text: msgText,
                  isFromUser: isMe,
                  timestamp: msgTime,
                );
                await _storage.addMessageToConversation(conversationId, newMsg);
              }
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> syncAllUserConversations(String userPhone, {String? userEmail}) async {
    final cleanP = userPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final cleanEmail = (userEmail ?? '').trim().toLowerCase();
    if (cleanP.isEmpty && cleanEmail.isEmpty) return;

    try {
      final url = '${ApiConfig.instance.serverUrl}/chat.php?action=conversations&user_phone=$cleanP&user_email=${Uri.encodeComponent(cleanEmail)}';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['conversations'] is List) {
          final convList = data['conversations'] as List;
          final existingConvs = _storage.getConversations();
          final existingById = {for (final lc in existingConvs) lc.id: lc};
          final updatedConvs = <ChatConversation>[];

          for (final c in convList) {
            final convId = (c['id'] ?? '').toString();
            if (convId.isEmpty) continue;

            final rawSeller = (c['seller_phone'] ?? '').toString().trim();
            final rawBuyer = (c['buyer_phone'] ?? '').toString().trim();
            final sPhone = rawSeller.replaceAll(RegExp(r'[^0-9]'), '');
            final sEmail = (c['seller_email'] ?? (rawSeller.contains('@') ? rawSeller : '')).toString().trim().toLowerCase();
            final bEmail = (c['buyer_email'] ?? (rawBuyer.contains('@') ? rawBuyer : '')).toString().trim().toLowerCase();

            final isSeller = (cleanP.isNotEmpty && sPhone.isNotEmpty && (sPhone.endsWith(cleanP) || cleanP.endsWith(sPhone))) ||
                (cleanEmail.isNotEmpty && sEmail.isNotEmpty && cleanEmail == sEmail);

            final counterpartName = isSeller ? (c['buyer_name'] ?? 'Buyer') : (c['seller_name'] ?? 'Direct Owner');
            final counterpartRaw = isSeller ? rawBuyer : rawSeller;
            final counterpartPhone = counterpartRaw.contains('@') ? '' : counterpartRaw;
            final counterpartEmail = isSeller ? bEmail : sEmail;

            final prev = existingById[convId];
            updatedConvs.add(
              ChatConversation(
                id: convId,
                agent: Agent(
                  id: 'agent_$convId',
                  name: counterpartName,
                  agencyName: isSeller ? 'வாங்குபவர் (Buyer)' : 'சொத்து உரிமையாளர் (Owner)',
                  phone: counterpartPhone,
                  email: counterpartEmail,
                  avatarKey: 'agent_1',
                  rating: 5.0,
                  reviewsCount: 1,
                  experienceYears: 2,
                  totalListings: 1,
                  isVerified: true,
                  about: '',
                ),
                property: prev?.property ??
                    ChatPropertySummary(
                      id: c['property_id'] ?? '',
                      title: c['property_title'] ?? 'Property',
                      price: 0,
                      location: 'Tenkasi',
                      propertyType: 'Property',
                      areaSqFt: 0,
                    ),
                lastMessage: c['last_message'] ?? prev?.lastMessage ?? '',
                lastMessageTime: DateTime.tryParse(c['last_message_time'] ?? '') ?? prev?.lastMessageTime ?? DateTime.now(),
                unreadCount: prev?.unreadCount ?? 0,
                messages: prev?.messages ?? const [],
              ),
            );
          }

          await _storage.saveConversations(updatedConvs);
          for (final uc in updatedConvs) {
            await syncRemoteMessages(uc.id);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> syncAdminAllConversations() async {
    try {
      final url = '${ApiConfig.instance.serverUrl}/chat.php?action=admin_all';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['success'] == true && data['conversations'] is List) {
          final convList = data['conversations'] as List;
          final localConvs = _storage.getConversations();

          for (final c in convList) {
            final convId = c['id'] ?? '';
            if (convId.isEmpty) continue;

            final buyerName = c['buyer_name'] ?? 'Buyer';
            final buyerPhone = c['buyer_phone'] ?? '';
            final sellerName = c['seller_name'] ?? 'Seller';
            final sellerPhone = c['seller_phone'] ?? '';

            final existingIndex = localConvs.indexWhere((lc) => lc.id == convId);

            if (existingIndex == -1) {
              final newConv = ChatConversation(
                id: convId,
                agent: Agent(
                  id: 'agent_$convId',
                  name: '$buyerName ⇄ $sellerName',
                  agencyName: 'Buyer: $buyerPhone | Seller: $sellerPhone',
                  phone: sellerPhone.isNotEmpty ? sellerPhone : buyerPhone,
                  email: '',
                  avatarKey: 'agent_1',
                  rating: 5.0,
                  reviewsCount: 1,
                  experienceYears: 2,
                  totalListings: 1,
                  isVerified: true,
                  about: '',
                ),
                property: ChatPropertySummary(
                  id: c['property_id'] ?? '',
                  title: c['property_title'] ?? 'Property',
                  price: 0,
                  location: 'Tenkasi',
                  propertyType: 'Property',
                  areaSqFt: 0,
                ),
                lastMessage: c['last_message'] ?? '',
                lastMessageTime: DateTime.tryParse(c['last_message_time'] ?? '') ?? DateTime.now(),
                unreadCount: 0,
                messages: const [],
              );
              localConvs.insert(0, newConv);
              await _storage.saveConversations(localConvs);
            }
            await syncRemoteMessages(convId);
          }
        }
      }
    } catch (e) {
      debugPrint('Admin sync conversations error: $e');
    }
  }

  Future<void> sendMessage({
    required String conversationId,
    required String text,
    required Function(ChatMessage) onAgentReplied,
  }) async {
    final userMsg = ChatMessage(
      id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
      conversationId: conversationId,
      text: text,
      isFromUser: true,
      timestamp: DateTime.now(),
    );

    // 1. Persist user message locally
    await _storage.addMessageToConversation(conversationId, userMsg);

    final conv = getConversationById(conversationId);
    final user = _storage.getUserProfile();
    final cleanUserP = user.phone.replaceAll(RegExp(r'[^0-9]'), '');
    final userSuffix = cleanUserP.length >= 10
        ? cleanUserP.substring(cleanUserP.length - 10)
        : cleanUserP;
    final cleanAgentP = (conv?.agent.phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final agentSuffix = cleanAgentP.length >= 10
        ? cleanAgentP.substring(cleanAgentP.length - 10)
        : cleanAgentP;
    final cleanUserEmail = user.email.trim().toLowerCase();
    final cleanAgentEmail = (conv?.agent.email ?? '').trim().toLowerCase();

    // When synced via syncAllUserConversations for the seller, agent.agencyName is 'வாங்குபவர் (Buyer)'
    // and agent holds the buyer's details. When created by buyer, agent holds the seller's details.
    final isCounterpartBuyer = (conv?.agent.agencyName ?? '').contains('Buyer');
    final isSameAsAgent = (userSuffix.isNotEmpty && agentSuffix.isNotEmpty && userSuffix == agentSuffix) ||
        (cleanUserEmail.isNotEmpty && cleanAgentEmail.isNotEmpty && cleanUserEmail == cleanAgentEmail);
    final isSeller = isCounterpartBuyer || isSameAsAgent;

    final userIdentifier = cleanUserP.isNotEmpty ? user.phone : (user.email.isNotEmpty ? user.email : 'Customer');

    // 2. Real-time Cloud Firestore push (instant Socket-like delivery)
    try {
      await FirebaseFirestore.instance
          .collection('chats')
          .doc(conversationId)
          .collection('messages')
          .doc(userMsg.id)
          .set({
        'id': userMsg.id,
        'conversation_id': conversationId,
        'sender_phone': userIdentifier,
        'sender_email': user.email,
        'sender_name': user.name.isNotEmpty ? user.name : (isSeller ? 'Owner' : 'Customer'),
        'sender_role': isSeller ? 'seller' : 'buyer',
        'message': text,
        'created_at': DateTime.now().toIso8601String(),
      }).timeout(const Duration(seconds: 3));
    } catch (_) {}

    // 3. Send to live server chat.php (MySQL/JSON + FCM Push Notification)
    try {
      final url = '${ApiConfig.instance.serverUrl}/chat.php';
      await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'action': 'send',
          'id': userMsg.id,
          'conversation_id': conversationId,
          'property_id': conv?.property.id ?? '',
          'property_title': conv?.property.title ?? '',
          'buyer_name': isSeller ? (conv?.agent.name ?? 'Customer') : (user.name.isNotEmpty ? user.name : 'Customer'),
          'buyer_phone': isSeller ? (conv?.agent.phone ?? '') : userIdentifier,
          'buyer_email': isSeller ? (conv?.agent.email ?? '') : user.email,
          'seller_name': isSeller ? (user.name.isNotEmpty ? user.name : 'Direct Owner') : (conv?.agent.name ?? 'Direct Owner'),
          'seller_phone': isSeller ? userIdentifier : (conv?.agent.phone ?? ''),
          'seller_email': isSeller ? user.email : (conv?.agent.email ?? ''),
          'sender_phone': userIdentifier,
          'sender_email': user.email,
          'sender_name': user.name.isNotEmpty ? user.name : (isSeller ? 'Owner' : 'Customer'),
          'sender_role': isSeller ? 'seller' : 'buyer',
          'message': text,
        }),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<void> startConversationForProperty(Property property) async {
    await _storage.createOrGetConversation(property);
  }

  /// Real-time Firestore stream (WebSocket/gRPC push) for instant 2-way chat
  Stream<void> watchRealtimeMessages(String conversationId) {
    return FirebaseFirestore.instance
        .collection('chats')
        .doc(conversationId)
        .collection('messages')
        .orderBy('created_at')
        .snapshots()
        .asyncMap((snapshot) async {
      final conv = getConversationById(conversationId);
      if (conv == null) return;
      final user = _storage.getUserProfile();
      final cleanUserPhone = user.phone.replaceAll(RegExp(r'[^0-9]'), '');
      final userSuffix = cleanUserPhone.length >= 10
          ? cleanUserPhone.substring(cleanUserPhone.length - 10)
          : cleanUserPhone;
      final userEmail = user.email.trim().toLowerCase();

      for (final doc in snapshot.docs) {
        final m = doc.data();
        final rawSender = (m['sender_phone'] ?? '').toString().trim();
        final cleanSenderPhone = rawSender.replaceAll(RegExp(r'[^0-9]'), '');
        final senderSuffix = cleanSenderPhone.length >= 10
            ? cleanSenderPhone.substring(cleanSenderPhone.length - 10)
            : cleanSenderPhone;
        final senderEmail = (m['sender_email'] ?? rawSender).toString().trim().toLowerCase();

        final isMe = (userSuffix.isNotEmpty && senderSuffix.isNotEmpty && userSuffix == senderSuffix) ||
            (userEmail.isNotEmpty && senderEmail.isNotEmpty && userEmail == senderEmail);

        final msgId = (m['id'] ?? doc.id).toString();
        final msgText = (m['message'] ?? '').toString();
        if (msgText.isEmpty) continue;
        final msgTime = DateTime.tryParse((m['created_at'] ?? '').toString()) ?? DateTime.now();

        final currentConv = getConversationById(conversationId);
        final exists = (currentConv?.messages ?? []).any((existing) =>
            existing.id == msgId ||
            (existing.text == msgText &&
                existing.isFromUser == isMe &&
                existing.timestamp.difference(msgTime).inSeconds.abs() < 30));
        if (!exists) {
          final newMsg = ChatMessage(
            id: msgId,
            conversationId: conversationId,
            text: msgText,
            isFromUser: isMe,
            timestamp: msgTime,
          );
          await _storage.addMessageToConversation(conversationId, newMsg);
        }
      }
    });
  }
}
