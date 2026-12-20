import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_formatter.dart';
import '../../core/widgets/property_visual.dart';
import '../../models/chat_message.dart';
import '../../models/property.dart';
import '../../state/app_state_providers.dart';
import '../property_detail/agent_profile_screen.dart';
import '../property_detail/property_detail_screen.dart';

class ConversationScreen extends ConsumerStatefulWidget {
  final String conversationId;

  const ConversationScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends ConsumerState<ConversationScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final List<String> _quickReplies = [
    'விலை பேசலாமா? (Is price negotiable?)',
    'நாளை இடம் பார்க்க வரலாமா? (Visit tomorrow?)',
    'வங்கி கடன் வசதி உள்ளதா? (Bank loan available?)',
    'பத்திர நகல் பார்க்க முடியுமா? (Patta copy?)',
  ];

  Timer? _pollingTimer;
  StreamSubscription<void>? _realtimeSub;
  bool _isSyncingConversation = false;

  @override
  void initState() {
    super.initState();
    _ensureConversationAndSync();
    _realtimeSub = ref
        .read(chatRepositoryProvider)
        .watchRealtimeMessages(widget.conversationId)
        .listen((_) {
      if (mounted) {
        ref.read(conversationsProvider.notifier).refresh();
      }
    }, onError: (_) {});
    _pollingTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _syncMessages();
    });
  }

  Future<void> _ensureConversationAndSync() async {
    final existsLocally = ref
        .read(conversationsProvider)
        .any((c) => c.id == widget.conversationId);
    if (!existsLocally) {
      if (mounted) {
        setState(() => _isSyncingConversation = true);
      }
      try {
        await ref.read(conversationsProvider.notifier).syncRemoteConversations();
      } catch (_) {}
      if (mounted) {
        setState(() => _isSyncingConversation = false);
      }
    }
    await _syncMessages();
  }

  Future<void> _syncMessages() async {
    try {
      final repo = ref.read(chatRepositoryProvider);
      await repo.syncRemoteMessages(widget.conversationId);
      if (!mounted) return;
      ref.read(conversationsProvider.notifier).refresh();
    } catch (_) {}
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    _pollingTimer?.cancel();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final convs = ref.watch(conversationsProvider);
    final conv = convs.cast<ChatConversation?>().firstWhere(
          (c) => c?.id == widget.conversationId,
          orElse: () => null,
        );

    if (conv == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          title: const Text('Chat', style: TextStyle(color: Colors.white)),
        ),
        body: Center(
          child: _isSyncingConversation
              ? const CircularProgressIndicator(color: AppColors.primary)
              : const Text('Conversation not found.'),
        ),
      );
    }

    // Resolve the property's first image from live properties list if missing in summary
    final allProps = ref.watch(propertiesProvider);
    final matchedProp = allProps.cast<Property?>().firstWhere(
          (p) => p?.id == conv.property.id,
          orElse: () => null,
        );
    final propImageUrl = (conv.property.imageUrl != null && conv.property.imageUrl!.isNotEmpty)
        ? conv.property.imageUrl
        : matchedProp?.primaryImageUrl;
    final propImageBase64 =
        (conv.property.customImageBase64 != null && conv.property.customImageBase64!.isNotEmpty)
            ? conv.property.customImageBase64
            : matchedProp?.customImageBase64;
    final propPrice = conv.property.price > 0
        ? conv.property.price
        : (matchedProp?.price ?? 0);
    final propLocation = conv.property.location.isNotEmpty
        ? conv.property.location
        : (matchedProp?.location ?? 'Tenkasi');

    _scrollToBottom();

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        elevation: 1,
        titleSpacing: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => AgentProfileScreen(agent: conv.agent)),
            );
          },
          child: Row(
            children: [
              CircleAvatar(
                radius: 19,
                backgroundColor: Colors.white24,
                child: Text(
                  conv.agent.name.isNotEmpty ? conv.agent.name[0].toUpperCase() : 'U',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conv.agent.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (conv.agent.agencyName.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        conv.agent.agencyName,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (conv.agent.phone.trim().isNotEmpty)
            IconButton(
              icon: const Icon(Icons.phone_rounded, size: 21),
              tooltip: 'Call',
              onPressed: () async {
                final phone = conv.agent.phone.replaceAll(RegExp(r'[^0-9+]'), '');
                if (phone.isEmpty) return;
                final uri = Uri.parse('tel:$phone');
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri);
                }
              },
            ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            onSelected: (val) {
              if (val == 'view_property') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => PropertyDetailScreen(propertyId: conv.property.id)),
                );
              } else if (val == 'view_profile') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => AgentProfileScreen(agent: conv.agent)),
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'view_property', child: Text('சொத்தின் விவரம் (View Property)')),
              PopupMenuItem(value: 'view_profile', child: Text('சுயவிவரம் (View Profile)')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Top Property Card with First Image
          InkWell(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PropertyDetailScreen(propertyId: conv.property.id),
                ),
              );
            },
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  PropertyVisual(
                    propertyType: conv.property.propertyType,
                    customImageBase64: propImageBase64,
                    imageUrl: propImageUrl,
                    width: 64,
                    height: 64,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          conv.property.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          propLocation,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (propPrice > 0) ...[
                          const SizedBox(height: 3),
                          Text(
                            CurrencyFormatter.formatIndianPrice(propPrice),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const Icon(Icons.arrow_forward_ios_rounded, size: 15, color: AppColors.textMuted),
                ],
              ),
            ),
          ),

          // Messages List
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: conv.messages.length,
              itemBuilder: (context, index) {
                final msg = conv.messages[index];
                return _buildMessageBubble(msg);
              },
            ),
          ),

          // Quick Replies Chips
          Container(
            height: 38,
            margin: const EdgeInsets.only(bottom: 6),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _quickReplies.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final reply = _quickReplies[index];
                return ActionChip(
                  label: Text(
                    reply,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primaryDark,
                    ),
                  ),
                  backgroundColor: AppColors.primarySurface,
                  side: BorderSide(color: AppColors.primary.withValues(alpha: 0.25)),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  onPressed: () => _sendMessage(reply),
                );
              },
            ),
          ),

          // App-Theme Bottom Input Bar (Only working Send button)
          Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceAlt,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: TextField(
                          controller: _textController,
                          minLines: 1,
                          maxLines: 4,
                          textCapitalization: TextCapitalization.sentences,
                          style: const TextStyle(fontSize: 14.5, color: AppColors.textPrimary),
                          decoration: const InputDecoration(
                            hintText: 'செய்தி தட்டச்சு செய்யவும்... (Message)',
                            hintStyle: TextStyle(color: AppColors.textMuted, fontSize: 13.5),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(vertical: 11),
                          ),
                          onSubmitted: (val) {
                            if (val.trim().isNotEmpty) {
                              _sendMessage(val.trim());
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 46,
                      height: 46,
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                        tooltip: 'Send',
                        onPressed: () {
                          final text = _textController.text.trim();
                          if (text.isNotEmpty) {
                            _sendMessage(text);
                          }
                        },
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

  Widget _buildMessageBubble(ChatMessage msg) {
    final isMe = msg.isFromUser;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.78,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
              decoration: BoxDecoration(
                color: isMe ? AppColors.primary : AppColors.surface,
                border: isMe ? null : Border.all(color: AppColors.border),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isMe ? 16 : 4),
                  bottomRight: Radius.circular(isMe ? 4 : 16),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    msg.text,
                    style: TextStyle(
                      color: isMe ? Colors.white : AppColors.textPrimary,
                      fontSize: 14.5,
                      height: 1.38,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        DateFormatter.formatChatTime(msg.timestamp),
                        style: TextStyle(
                          color: isMe ? Colors.white70 : AppColors.textMuted,
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (isMe) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.done_all_rounded,
                          size: 14,
                          color: Colors.white70,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _sendMessage(String text) async {
    _textController.clear();
    await ref.read(conversationsProvider.notifier).sendMessage(widget.conversationId, text);
    _scrollToBottom();
  }
}
