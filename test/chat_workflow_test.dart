import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:real_estate_app/data/local/local_storage_service.dart';
import 'package:real_estate_app/data/repositories/chat_repository.dart';
import 'package:real_estate_app/models/agent.dart';
import 'package:real_estate_app/models/chat_message.dart';
import 'package:real_estate_app/models/property.dart';
import 'package:real_estate_app/models/user_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chat Workflow Unit Tests', () {
    late LocalStorageService storage;
    late ChatRepository repo;

    final sampleProperty = Property(
      id: 'prop_unit_1',
      title: 'Test Land in Tenkasi',
      description: 'DTCP approved plot',
      price: 1500000,
      location: 'Tenkasi, Tamil Nadu',
      city: 'Tenkasi',
      propertyType: 'Land',
      areaSqFt: 1200,
      agent: const Agent(
        id: 'agent_1',
        name: 'Seller One',
        agencyName: 'Direct Owner',
        phone: '+91 98941 74944',
        email: 'seller@tenkasidreams.com',
        avatarKey: 'agent_1',
        rating: 4.8,
        reviewsCount: 5,
        experienceYears: 3,
        totalListings: 2,
        isVerified: true,
        about: '',
      ),
      postedDate: DateTime(2026, 12, 1),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = await LocalStorageService.init();
      repo = ChatRepository(storage);
    });

    test('Buyer starts conversation and sends message locally', () async {
      await storage.saveUserProfile(
        const UserProfile(
          name: 'Buyer One',
          email: 'buyer@gmail.com',
          phone: '',
          city: 'Tenkasi',
          isLoggedIn: true,
        ),
      );

      await repo.startConversationForProperty(sampleProperty);
      final convs = repo.getConversations();
      expect(convs.length, 1);

      final convId = convs.first.id;
      await repo.sendMessage(
        conversationId: convId,
        text: 'Is this plot still available?',
        onAgentReplied: (_) {},
      );

      final updated = repo.getConversationById(convId)!;
      expect(updated.messages.any((m) => m.text == 'Is this plot still available?' && m.isFromUser), isTrue);
      expect(updated.lastMessage, 'Is this plot still available?');
    });

    test('Message deduplication prevents duplicate local messages', () async {
      await repo.startConversationForProperty(sampleProperty);
      final convId = repo.getConversations().first.id;

      final msg = ChatMessage(
        id: 'msg_dup_1',
        conversationId: convId,
        text: 'Hello',
        isFromUser: true,
        timestamp: DateTime.now(),
      );

      await storage.addMessageToConversation(convId, msg);
      await storage.addMessageToConversation(convId, msg);

      final conv = repo.getConversationById(convId)!;
      final helloCount = conv.messages.where((m) => m.id == 'msg_dup_1').length;
      expect(helloCount, 1);
    });
  });
}
