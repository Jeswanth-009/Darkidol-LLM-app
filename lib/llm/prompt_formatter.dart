/// Prompt formatter for Llama 3.1 Instruct format.
/// 
/// Format:
/// <|begin_of_text|><|start_header_id|>system<|end_header_id|>
/// 
/// {system_prompt}<|eot_id|><|start_header_id|>user<|end_header_id|>
/// 
/// {user_message}<|eot_id|><|start_header_id|>assistant<|end_header_id|>
/// 
class PromptFormatter {
  PromptFormatter._();

  /// Special tokens for Llama 3.1 format
  static const String beginOfText = '<|begin_of_text|>';
  static const String startHeaderId = '<|start_header_id|>';
  static const String endHeaderId = '<|end_header_id|>';
  static const String eotId = '<|eot_id|>';

  /// Stop tokens that signal generation should end
  static const List<String> stopTokens = [
    '<|eot_id|>',
    '<|end_of_text|>',
    '<|start_header_id|>',
  ];

  /// Format a complete prompt with system message, conversation history, and new user message
  static String formatPrompt({
    required String systemPrompt,
    required List<ChatMessage> history,
    required String userMessage,
  }) {
    final buffer = StringBuffer();

    // Begin of text token
    buffer.write(beginOfText);

    // System message
    buffer.write('$startHeaderId system$endHeaderId\n\n');
    buffer.write(systemPrompt);
    buffer.write(eotId);

    // Conversation history
    for (final message in history) {
      if (message.role == 'user') {
        buffer.write('$startHeaderId user$endHeaderId\n\n');
        buffer.write(message.content);
        buffer.write(eotId);
      } else if (message.role == 'assistant') {
        buffer.write('$startHeaderId assistant$endHeaderId\n\n');
        buffer.write(message.content);
        buffer.write(eotId);
      }
    }

    // New user message
    buffer.write('$startHeaderId user$endHeaderId\n\n');
    buffer.write(userMessage);
    buffer.write(eotId);

    // Assistant header (model will generate the response)
    buffer.write('$startHeaderId assistant$endHeaderId\n\n');

    return buffer.toString();
  }

  /// Format a prompt with just system and user message (no history)
  static String formatSimplePrompt({
    required String systemPrompt,
    required String userMessage,
  }) {
    return formatPrompt(
      systemPrompt: systemPrompt,
      history: [],
      userMessage: userMessage,
    );
  }

  /// Format a prompt for vision/multimodal input
  static String formatVisionPrompt({
    required String systemPrompt,
    required List<ChatMessage> history,
    required String userMessage,
    String? imageDescription,
  }) {
    // For vision models, we might include image context
    final enhancedMessage = imageDescription != null
        ? '[Image attached]\n$userMessage'
        : userMessage;

    return formatPrompt(
      systemPrompt: systemPrompt,
      history: history,
      userMessage: enhancedMessage,
    );
  }

  /// Clean response text by removing any stray special tokens
  static String cleanResponse(String response) {
    var cleaned = response;
    for (final token in stopTokens) {
      cleaned = cleaned.replaceAll(token, '');
    }
    return cleaned.trim();
  }

  /// Check if text contains a stop token
  static bool containsStopToken(String text) {
    for (final token in stopTokens) {
      if (text.contains(token)) {
        return true;
      }
    }
    return false;
  }

  /// Truncate text at stop token if present
  static String truncateAtStopToken(String text) {
    for (final token in stopTokens) {
      final index = text.indexOf(token);
      if (index != -1) {
        return text.substring(0, index);
      }
    }
    return text;
  }
}

/// Simple chat message for history formatting
class ChatMessage {
  final String role; // 'system', 'user', 'assistant'
  final String content;

  const ChatMessage({
    required this.role,
    required this.content,
  });
}
