import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_db.dart';
import '../llm/prompt_formatter.dart' as formatter;

/// Repository for chat data operations with caching and throttled updates
class ChatRepository {
  final AppDatabase _db;
  
  // Throttling for streaming updates
  DateTime? _lastUpdateTime;
  static const Duration _throttleDuration = Duration(milliseconds: 250);
  String? _pendingContent;
  int? _pendingMessageId;

  ChatRepository(this._db);

  // ===== Conversation Operations =====

  Future<List<Conversation>> getAllConversations() => _db.getAllConversations();

  Stream<List<Conversation>> watchConversations() => _db.watchConversations();

  Future<Conversation?> getConversation(int id) => _db.getConversation(id);

  Future<int> createConversation({
    String? title,
    String? modelPath,
    int? systemPromptHash,
  }) {
    return _db.createConversation(
      title: title,
      modelPath: modelPath,
      systemPromptHash: systemPromptHash,
    );
  }

  Future<bool> renameConversation(int id, String newTitle) {
    return _db.renameConversation(id, newTitle);
  }

  Future<bool> togglePinned(int id) => _db.togglePinned(id);

  Future<void> deleteConversation(int id) => _db.deleteConversation(id);

  // ===== Message Operations =====

  Future<List<Message>> getMessages(int conversationId) {
    return _db.getMessages(conversationId);
  }

  Stream<List<Message>> watchMessages(int conversationId) {
    return _db.watchMessages(conversationId);
  }

  Future<int> addUserMessage({
    required int conversationId,
    required String content,
    String? imagePath,
    String? mimeType,
  }) {
    return _db.addMessage(
      conversationId: conversationId,
      role: 'user',
      content: content,
      imagePath: imagePath,
      mimeType: mimeType,
    );
  }

  Future<int> addAssistantMessage({
    required int conversationId,
    required String content,
    int? tokenCount,
    int? latencyMs,
    double? tps,
  }) {
    return _db.addMessage(
      conversationId: conversationId,
      role: 'assistant',
      content: content,
      tokenCount: tokenCount,
      latencyMs: latencyMs,
      tps: tps,
    );
  }

  /// Create an empty assistant message for streaming (returns message ID)
  Future<int> createStreamingMessage(int conversationId) {
    return _db.addMessage(
      conversationId: conversationId,
      role: 'assistant',
      content: '',
    );
  }

  /// Update streaming message content with throttling
  Future<void> updateStreamingContent(int messageId, String content) async {
    _pendingContent = content;
    _pendingMessageId = messageId;

    final now = DateTime.now();
    if (_lastUpdateTime == null ||
        now.difference(_lastUpdateTime!) >= _throttleDuration) {
      await _flushPendingUpdate();
    }
  }

  /// Flush any pending update immediately
  Future<void> _flushPendingUpdate() async {
    if (_pendingContent != null && _pendingMessageId != null) {
      await _db.updateMessageContent(_pendingMessageId!, _pendingContent!);
      _lastUpdateTime = DateTime.now();
      _pendingContent = null;
    }
  }

  /// Finalize streaming message with stats
  Future<void> finalizeStreamingMessage({
    required int messageId,
    required String finalContent,
    required int conversationId,
    int? tokenCount,
    int? latencyMs,
    double? tps,
  }) async {
    // Flush any pending update first
    await _flushPendingUpdate();
    
    // Update with final content and stats
    await _db.updateMessageStats(
      messageId,
      content: finalContent,
      tokenCount: tokenCount,
      latencyMs: latencyMs,
      tps: tps,
    );

    // Update conversation preview
    await _db.updateConversationPreview(conversationId, finalContent);
  }

  Future<void> deleteMessage(int id) => _db.deleteMessage(id);

  Future<void> deleteLastMessage(int conversationId) {
    return _db.deleteLastMessage(conversationId);
  }

  // ===== Search Operations =====

  Future<List<Message>> searchMessages(String query) {
    return _db.searchMessages(query);
  }

  Future<List<Message>> searchMessagesInConversation(
    int conversationId,
    String query,
  ) {
    return _db.searchMessagesInConversation(conversationId, query);
  }

  // ===== History Building =====

  /// Build chat history for prompt formatting
  Future<List<formatter.ChatMessage>> buildChatHistory(
    int conversationId, {
    int? maxMessages,
  }) async {
    var messages = await getMessages(conversationId);
    
    // Filter to only user and assistant messages
    messages = messages
        .where((m) => m.role == 'user' || m.role == 'assistant')
        .toList();
    
    // Limit if specified
    if (maxMessages != null && messages.length > maxMessages) {
      messages = messages.sublist(messages.length - maxMessages);
    }

    return messages
        .map((m) => formatter.ChatMessage(role: m.role, content: m.content))
        .toList();
  }

  // ===== Export Operations =====

  /// Export conversation to JSON format
  Future<String> exportToJson(int conversationId) async {
    final conversation = await getConversation(conversationId);
    if (conversation == null) throw Exception('Conversation not found');

    final messages = await getMessages(conversationId);

    final export = {
      'title': conversation.title,
      'createdAt': conversation.createdAt.toIso8601String(),
      'updatedAt': conversation.updatedAt.toIso8601String(),
      'messages': messages.map((m) => {
        'role': m.role,
        'content': m.content,
        'createdAt': m.createdAt.toIso8601String(),
        if (m.imagePath != null) 'imagePath': m.imagePath,
        if (m.tokenCount != null) 'tokenCount': m.tokenCount,
        if (m.latencyMs != null) 'latencyMs': m.latencyMs,
        if (m.tps != null) 'tps': m.tps,
      }).toList(),
    };

    return const JsonEncoder.withIndent('  ').convert(export);
  }

  /// Export conversation to plain text format
  Future<String> exportToText(int conversationId) async {
    final conversation = await getConversation(conversationId);
    if (conversation == null) throw Exception('Conversation not found');

    final messages = await getMessages(conversationId);
    final buffer = StringBuffer();

    buffer.writeln('# ${conversation.title}');
    buffer.writeln('Created: ${conversation.createdAt}');
    buffer.writeln('=' * 50);
    buffer.writeln();

    for (final message in messages) {
      final role = message.role.toUpperCase();
      buffer.writeln('[$role]');
      buffer.writeln(message.content);
      if (message.role == 'assistant' && message.tps != null) {
        buffer.writeln(
            '(${message.tokenCount} tokens, ${message.tps!.toStringAsFixed(1)} t/s)');
      }
      buffer.writeln();
    }

    return buffer.toString();
  }

  /// Save export to file using SAF
  Future<void> saveExport(String content, String suggestedName) async {
    // This will be called from the UI with SAF createDocument
    final file = File(suggestedName);
    await file.writeAsString(content);
  }

  // ===== Auto-title Generation =====

  /// Generate a title from the first user message
  String generateTitle(String firstUserMessage) {
    var title = firstUserMessage.trim();
    
    // Remove any special characters at the start
    title = title.replaceFirst(RegExp(r'^[\s\W]+'), '');
    
    // Take first line or first 50 chars
    final firstLine = title.split('\n').first;
    if (firstLine.length > 50) {
      return '${firstLine.substring(0, 47)}...';
    }
    return firstLine.isEmpty ? 'New Chat' : firstLine;
  }
}
