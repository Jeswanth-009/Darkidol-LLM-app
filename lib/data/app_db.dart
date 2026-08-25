import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

part 'app_db.g.dart';

/// Conversation table
class Conversations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withDefault(const Constant('New Chat'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get lastPreview => text().withDefault(const Constant(''))();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get modelPath => text().nullable()();
  IntColumn get systemPromptHash => integer().nullable()();
}

/// Message table
class Messages extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get conversationId => integer().references(Conversations, #id)();
  TextColumn get role => text()(); // 'system', 'user', 'assistant'
  TextColumn get content => text()();
  TextColumn get imagePath => text().nullable()();
  TextColumn get mimeType => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get tokenCount => integer().nullable()();
  IntColumn get latencyMs => integer().nullable()();
  RealColumn get tps => real().nullable()(); // tokens per second
}

@DriftDatabase(tables: [Conversations, Messages])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: (Migrator m, int from, int to) async {
        // Future migrations go here
      },
    );
  }

  // ===== Conversation Operations =====

  /// Get all conversations ordered by updatedAt desc, pinned first
  Future<List<Conversation>> getAllConversations() {
    return (select(conversations)
          ..orderBy([
            (t) => OrderingTerm(expression: t.pinned, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
          ]))
        .get();
  }

  /// Get a single conversation by ID
  Future<Conversation?> getConversation(int id) {
    return (select(conversations)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Create a new conversation
  Future<int> createConversation({
    String? title,
    String? modelPath,
    int? systemPromptHash,
  }) {
    return into(conversations).insert(ConversationsCompanion.insert(
      title: Value(title ?? 'New Chat'),
      modelPath: Value(modelPath),
      systemPromptHash: Value(systemPromptHash),
    ));
  }

  /// Update conversation
  Future<bool> updateConversation(int id, ConversationsCompanion companion) {
    return (update(conversations)..where((t) => t.id.equals(id)))
        .write(companion)
        .then((rows) => rows > 0);
  }

  /// Update conversation title
  Future<bool> renameConversation(int id, String newTitle) {
    return updateConversation(
      id,
      ConversationsCompanion(
        title: Value(newTitle),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Toggle conversation pinned status
  Future<bool> togglePinned(int id) async {
    final conv = await getConversation(id);
    if (conv == null) return false;
    return updateConversation(
      id,
      ConversationsCompanion(
        pinned: Value(!conv.pinned),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Delete a conversation and all its messages
  Future<void> deleteConversation(int id) async {
    await (delete(messages)..where((t) => t.conversationId.equals(id))).go();
    await (delete(conversations)..where((t) => t.id.equals(id))).go();
  }

  /// Update conversation preview and updatedAt
  Future<void> updateConversationPreview(int id, String preview) {
    return updateConversation(
      id,
      ConversationsCompanion(
        lastPreview: Value(preview.length > 100 ? '${preview.substring(0, 100)}...' : preview),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  // ===== Message Operations =====

  /// Get all messages for a conversation
  Future<List<Message>> getMessages(int conversationId) {
    return (select(messages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  /// Get message by ID
  Future<Message?> getMessage(int id) {
    return (select(messages)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// Add a new message
  Future<int> addMessage({
    required int conversationId,
    required String role,
    required String content,
    String? imagePath,
    String? mimeType,
    int? tokenCount,
    int? latencyMs,
    double? tps,
  }) async {
    final id = await into(messages).insert(MessagesCompanion.insert(
      conversationId: conversationId,
      role: role,
      content: content,
      imagePath: Value(imagePath),
      mimeType: Value(mimeType),
      tokenCount: Value(tokenCount),
      latencyMs: Value(latencyMs),
      tps: Value(tps),
    ));

    // Update conversation preview
    if (role == 'assistant' || role == 'user') {
      await updateConversationPreview(conversationId, content);
    }

    return id;
  }

  /// Update message content (for streaming updates)
  Future<bool> updateMessageContent(int id, String content) {
    return (update(messages)..where((t) => t.id.equals(id)))
        .write(MessagesCompanion(content: Value(content)))
        .then((rows) => rows > 0);
  }

  /// Update message with final stats
  Future<bool> updateMessageStats(
    int id, {
    required String content,
    int? tokenCount,
    int? latencyMs,
    double? tps,
  }) {
    return (update(messages)..where((t) => t.id.equals(id)))
        .write(MessagesCompanion(
          content: Value(content),
          tokenCount: Value(tokenCount),
          latencyMs: Value(latencyMs),
          tps: Value(tps),
        ))
        .then((rows) => rows > 0);
  }

  /// Delete a message
  Future<int> deleteMessage(int id) {
    return (delete(messages)..where((t) => t.id.equals(id))).go();
  }

  /// Delete last message (for resend functionality)
  Future<void> deleteLastMessage(int conversationId) async {
    final msgs = await getMessages(conversationId);
    if (msgs.isNotEmpty) {
      await deleteMessage(msgs.last.id);
    }
  }

  /// Search messages by content
  Future<List<Message>> searchMessages(String query) {
    return (select(messages)
          ..where((t) => t.content.like('%$query%'))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  /// Search messages within a conversation
  Future<List<Message>> searchMessagesInConversation(
    int conversationId,
    String query,
  ) {
    return (select(messages)
          ..where((t) =>
              t.conversationId.equals(conversationId) &
              t.content.like('%$query%'))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  /// Get message count for a conversation
  Future<int> getMessageCount(int conversationId) async {
    final count = countAll();
    final query = selectOnly(messages)
      ..addColumns([count])
      ..where(messages.conversationId.equals(conversationId));
    final result = await query.getSingle();
    return result.read(count) ?? 0;
  }

  /// Watch conversations for live updates
  Stream<List<Conversation>> watchConversations() {
    return (select(conversations)
          ..orderBy([
            (t) => OrderingTerm(expression: t.pinned, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
          ]))
        .watch();
  }

  /// Watch messages for a conversation
  Stream<List<Message>> watchMessages(int conversationId) {
    return (select(messages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'darkidol.db'));
    return NativeDatabase.createInBackground(file);
  });
}
