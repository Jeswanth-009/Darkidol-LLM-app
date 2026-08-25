import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:file_selector/file_selector.dart';

import '../data/app_db.dart';
import '../data/chat_repository.dart';
import '../llm/llm_service.dart';
import '../llm/prompt_formatter.dart' as formatter;
import '../model/model_paths.dart';
import '../model/settings_provider.dart';
import '../perf/perf_service.dart';
import '../widgets/markdown_bubble.dart';

class ChatScreen extends StatefulWidget {
  final int? conversationId;

  const ChatScreen({super.key, this.conversationId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final _focusNode = FocusNode();

  int? _conversationId;
  List<Message> _messages = [];
  bool _isGenerating = false;
  String _currentResponse = '';
  int? _streamingMessageId;
  StreamSubscription<LlmEvent>? _generationSubscription;

  // Image attachment
  String? _attachedImagePath;
  String? _attachedMimeType;

  // Metrics
  int? _timeToFirstToken;
  int _tokenCount = 0;
  int _startTime = 0;
  double _currentTps = 0;

  // Perf overlay
  StreamSubscription<PerfStats>? _perfSubscription;
  PerfStats? _currentPerfStats;

  @override
  void initState() {
    super.initState();
    _conversationId = widget.conversationId;
    _loadMessages();
    _setupPerfMonitoring();
  }

  void _setupPerfMonitoring() {
    final settings = context.read<SettingsProvider>();
    if (settings.perfOverlayEnabled) {
      final perfService = context.read<PerfService>();
      perfService.startMonitoring();
      _perfSubscription = perfService.statsStream.listen((stats) {
        if (mounted) {
          setState(() => _currentPerfStats = stats);
          
          // Check for memory warnings
          final warning = perfService.getMemoryWarning();
          if (warning != null && _isGenerating) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(warning),
                backgroundColor: Colors.orange,
                duration: const Duration(seconds: 5),
              ),
            );
          }
        }
      });
    }
  }

  Future<void> _loadMessages() async {
    if (_conversationId == null) return;

    final chatRepo = context.read<ChatRepository>();
    final messages = await chatRepo.getMessages(_conversationId!);
    
    if (mounted) {
      setState(() => _messages = messages);
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    _generationSubscription?.cancel();
    _perfSubscription?.cancel();
    
    // Stop perf monitoring if it was started
    context.read<PerfService>().stopMonitoring();
    
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty && _attachedImagePath == null) return;
    if (_isGenerating) return;
    if (_conversationId == null) return;

    final chatRepo = context.read<ChatRepository>();
    final llmService = context.read<LlmService>();
    final settings = context.read<SettingsProvider>();

    _messageController.clear();
    setState(() => _isGenerating = true);

    try {
      // Add user message
      await chatRepo.addUserMessage(
        conversationId: _conversationId!,
        content: text,
        imagePath: _attachedImagePath,
        mimeType: _attachedMimeType,
      );

      // Clear attached image
      final imagePath = _attachedImagePath;
      setState(() {
        _attachedImagePath = null;
        _attachedMimeType = null;
      });

      // Reload messages to show user message
      await _loadMessages();

      // Update title if first message
      if (_messages.length == 1) {
        await chatRepo.renameConversation(
          _conversationId!,
          chatRepo.generateTitle(text),
        );
      }

      // Create streaming message placeholder
      _streamingMessageId = await chatRepo.createStreamingMessage(_conversationId!);
      await _loadMessages();

      // Reset metrics
      _timeToFirstToken = null;
      _tokenCount = 0;
      _currentTps = 0;
      _currentResponse = '';
      _startTime = DateTime.now().millisecondsSinceEpoch;

      // Build prompt
      final history = await chatRepo.buildChatHistory(
        _conversationId!,
        maxMessages: 20, // Limit history to prevent context overflow
      );
      
      // Remove the empty assistant message from history
      final filteredHistory = history.where((m) => m.content.isNotEmpty).toList();
      
      final prompt = llmService.buildPrompt(
        systemPrompt: settings.systemPrompt,
        history: filteredHistory,
        userMessage: text,
      );

      // Start generation
      Stream<LlmEvent> stream;
      if (imagePath != null && settings.visionEnabled && await ModelPaths.mmprojExists()) {
        stream = llmService.startVisionGeneration(
          prompt: prompt,
          imagePath: imagePath,
          temperature: settings.temperature,
          topP: settings.topP,
          repeatPenalty: settings.repeatPenalty,
          maxTokens: settings.maxTokens,
        );
      } else {
        if (imagePath != null && (!settings.visionEnabled || !await ModelPaths.mmprojExists())) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Vision not configured - image will be ignored'),
              backgroundColor: Colors.orange,
            ),
          );
        }
        stream = llmService.startTextGeneration(
          prompt: prompt,
          temperature: settings.temperature,
          topP: settings.topP,
          repeatPenalty: settings.repeatPenalty,
          maxTokens: settings.maxTokens,
        );
      }

      // Start perf monitoring during generation
      context.read<PerfService>().startMonitoring();

      _generationSubscription = stream.listen(
        (event) async {
          switch (event.type) {
            case LlmEventType.token:
              if (event.delta != null) {
                _currentResponse += event.delta!;
                _tokenCount++;
                
                // Calculate live TPS
                final elapsed = DateTime.now().millisecondsSinceEpoch - _startTime;
                if (elapsed > 0) {
                  _currentTps = (_tokenCount / elapsed) * 1000;
                }
                
                // Update UI
                setState(() {});
                _scrollToBottom();

                // Throttled DB update
                if (_streamingMessageId != null) {
                  await chatRepo.updateStreamingContent(
                    _streamingMessageId!,
                    _currentResponse,
                  );
                }
              }
              break;

            case LlmEventType.firstToken:
              _timeToFirstToken = event.ms;
              setState(() {});
              break;

            case LlmEventType.done:
              // Clean response
              final cleanedResponse = llmService.cleanResponse(_currentResponse);
              
              // Finalize in DB
              if (_streamingMessageId != null) {
                await chatRepo.finalizeStreamingMessage(
                  messageId: _streamingMessageId!,
                  finalContent: cleanedResponse,
                  conversationId: _conversationId!,
                  tokenCount: event.tokens ?? _tokenCount,
                  latencyMs: event.totalMs,
                  tps: event.tps ?? _currentTps,
                );
              }

              _currentResponse = cleanedResponse;
              _streamingMessageId = null;
              
              setState(() => _isGenerating = false);
              await _loadMessages();
              
              // Stop intensive perf monitoring
              context.read<PerfService>().stopMonitoring();
              break;

            case LlmEventType.error:
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Error: ${event.errorMessage}'),
                  backgroundColor: Colors.red,
                ),
              );
              setState(() => _isGenerating = false);
              context.read<PerfService>().stopMonitoring();
              break;
          }
        },
        onError: (error) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Stream error: $error'),
              backgroundColor: Colors.red,
            ),
          );
          setState(() => _isGenerating = false);
          context.read<PerfService>().stopMonitoring();
        },
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: $e'),
          backgroundColor: Colors.red,
        ),
      );
      setState(() => _isGenerating = false);
    }
  }

  Future<void> _stopGeneration() async {
    final llmService = context.read<LlmService>();
    await llmService.stopGeneration();
    
    // Finalize the current response
    if (_streamingMessageId != null && _currentResponse.isNotEmpty) {
      final chatRepo = context.read<ChatRepository>();
      final llmService = context.read<LlmService>();
      
      await chatRepo.finalizeStreamingMessage(
        messageId: _streamingMessageId!,
        finalContent: llmService.cleanResponse(_currentResponse),
        conversationId: _conversationId!,
        tokenCount: _tokenCount,
        latencyMs: DateTime.now().millisecondsSinceEpoch - _startTime,
        tps: _currentTps,
      );
    }

    _streamingMessageId = null;
    setState(() => _isGenerating = false);
    await _loadMessages();
    context.read<PerfService>().stopMonitoring();
  }

  Future<void> _resendLastMessage() async {
    if (_messages.isEmpty) return;
    if (_isGenerating) return;

    // Find the last user message
    Message? lastUserMessage;
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].role == 'user') {
        lastUserMessage = _messages[i];
        break;
      }
    }

    if (lastUserMessage == null) return;

    // Delete messages after the last user message
    final chatRepo = context.read<ChatRepository>();
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].id == lastUserMessage.id) break;
      await chatRepo.deleteMessage(_messages[i].id);
    }
    await chatRepo.deleteMessage(lastUserMessage.id);

    // Set message text and resend
    _messageController.text = lastUserMessage.content;
    if (lastUserMessage.imagePath != null) {
      _attachedImagePath = lastUserMessage.imagePath;
      _attachedMimeType = lastUserMessage.mimeType;
    }
    
    await _loadMessages();
    await _sendMessage();
  }

  Future<void> _attachImage() async {
    try {
      final result = await openFile(
        acceptedTypeGroups: [const XTypeGroup(label: 'images', mimeTypes: ['image/*'])],
      );

      if (result != null) {
        final path = result.path;
        if (path.isEmpty) return;

        // Copy to app storage
        await ModelPaths.ensureImagesDirExists();
        final extension = result.mimeType?.split('/').last ?? result.name.split('.').last;
        final destPath = await ModelPaths.generateImagePath(extension);
        
        await File(path).copy(destPath);

        setState(() {
          _attachedImagePath = destPath;
          _attachedMimeType = result.mimeType ?? 'image/$extension';
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to attach image: $e')),
      );
    }
  }

  void _removeAttachedImage() {
    setState(() {
      _attachedImagePath = null;
      _attachedMimeType = null;
    });
  }

  void _copyMessage(String content) {
    Clipboard.setData(ClipboardData(text: content));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied to clipboard'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chat'),
        actions: [
          if (_isGenerating)
            IconButton(
              icon: const Icon(Icons.stop),
              onPressed: _stopGeneration,
              tooltip: 'Stop generation',
            ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _isGenerating ? null : _resendLastMessage,
            tooltip: 'Resend last message',
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Messages list
              Expanded(
                child: _buildMessageList(),
              ),
              // Input area
              _buildInputArea(),
            ],
          ),
          // Performance overlay
          if (settings.perfOverlayEnabled && _currentPerfStats != null)
            Positioned(
              top: 8,
              right: 8,
              child: _buildPerfOverlay(),
            ),
        ],
      ),
    );
  }

  Widget _buildMessageList() {
    if (_messages.isEmpty && !_isGenerating) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: Colors.grey[600],
            ),
            const SizedBox(height: 12),
            Text(
              'Start a conversation',
              style: TextStyle(color: Colors.grey[400]),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: _messages.length + (_isGenerating && _streamingMessageId != null ? 0 : 0),
      itemBuilder: (context, index) {
        final message = _messages[index];
        
        // Check if this is the streaming message
        final isStreamingMessage = _streamingMessageId != null && 
            message.id == _streamingMessageId;
        
        final content = isStreamingMessage ? _currentResponse : message.content;
        
        return _buildMessageBubble(
          message: message,
          content: content,
          isStreaming: isStreamingMessage,
        );
      },
    );
  }

  Widget _buildMessageBubble({
    required Message message,
    required String content,
    bool isStreaming = false,
  }) {
    final isUser = message.role == 'user';
    final settings = context.read<SettingsProvider>();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!isUser)
            CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primary,
              radius: 16,
              child: const Icon(Icons.smart_toy, size: 18, color: Colors.white),
            ),
          if (!isUser) const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                // Image if present
                if (message.imagePath != null)
                  GestureDetector(
                    onTap: () {
                      Navigator.pushNamed(
                        context,
                        '/image_viewer',
                        arguments: {
                          'imagePath': message.imagePath,
                          'heroTag': 'msg_${message.id}',
                        },
                      );
                    },
                    child: Hero(
                      tag: 'msg_${message.id}',
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        constraints: const BoxConstraints(maxWidth: 200, maxHeight: 200),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.file(
                          File(message.imagePath!),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                // Message content
                Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.75,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isUser
                        ? Theme.of(context).colorScheme.primary.withOpacity(0.8)
                        : const Color(0xFF313244),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: isUser
                      ? SelectableText(
                          content,
                          style: const TextStyle(color: Colors.white),
                        )
                      : MarkdownBubble(
                          content: content,
                          isStreaming: isStreaming,
                        ),
                ),
                // Actions and metrics
                if (!isUser)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Copy button
                        IconButton(
                          icon: const Icon(Icons.copy, size: 16),
                          onPressed: () => _copyMessage(content),
                          tooltip: 'Copy',
                          visualDensity: VisualDensity.compact,
                          color: Colors.grey[500],
                        ),
                        // Metrics
                        if (settings.showTokenMetrics && !isStreaming && message.tps != null)
                          Text(
                            '${message.tokenCount ?? 0} tokens • ${message.tps!.toStringAsFixed(1)} t/s',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey[500],
                            ),
                          ),
                        // Live metrics during streaming
                        if (isStreaming)
                          Text(
                            '$_tokenCount tokens • ${_currentTps.toStringAsFixed(1)} t/s'
                            '${_timeToFirstToken != null ? ' • TTFT: ${_timeToFirstToken}ms' : ''}',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey[400],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (isUser) const SizedBox(width: 8),
          if (isUser)
            CircleAvatar(
              backgroundColor: Colors.grey[700],
              radius: 16,
              child: const Icon(Icons.person, size: 18, color: Colors.white),
            ),
        ],
      ),
    );
  }

  Widget _buildInputArea() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2E),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        child: Column(
          children: [
            // Attached image preview
            if (_attachedImagePath != null)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                height: 80,
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(_attachedImagePath!),
                        height: 80,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: _removeAttachedImage,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close, size: 16, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // Input row
            Row(
              children: [
                // Attach image button
                IconButton(
                  icon: const Icon(Icons.image),
                  onPressed: _isGenerating ? null : _attachImage,
                  tooltip: 'Attach image',
                ),
                // Text field
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    focusNode: _focusNode,
                    maxLines: 4,
                    minLines: 1,
                    decoration: const InputDecoration(
                      hintText: 'Type a message...',
                      border: InputBorder.none,
                    ),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    enabled: !_isGenerating,
                  ),
                ),
                // Send button
                IconButton(
                  icon: Icon(_isGenerating ? Icons.hourglass_top : Icons.send),
                  onPressed: _isGenerating ? null : _sendMessage,
                  tooltip: 'Send',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPerfOverlay() {
    final stats = _currentPerfStats!;
    final bgColor = stats.isMemoryLow
        ? Colors.red.withOpacity(0.9)
        : stats.isMemoryWarning
            ? Colors.orange.withOpacity(0.9)
            : Colors.black.withOpacity(0.7);

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'App: ${stats.appPssMb.toStringAsFixed(0)}MB',
            style: const TextStyle(fontSize: 11, color: Colors.white),
          ),
          Text(
            'RAM: ${(stats.totalMemMb - stats.availMemMb).toStringAsFixed(0)}/${stats.totalMemMb.toStringAsFixed(0)}MB',
            style: const TextStyle(fontSize: 11, color: Colors.white),
          ),
          Text(
            'CPU: ${stats.cpuPercent.toStringAsFixed(1)}%',
            style: const TextStyle(fontSize: 11, color: Colors.white),
          ),
          if (stats.thermalStatus != null)
            Text(
              'Thermal: ${stats.thermalStatus}',
              style: const TextStyle(fontSize: 11, color: Colors.white),
            ),
        ],
      ),
    );
  }
}
