import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/app_db.dart';
import '../data/chat_repository.dart';
import '../llm/llm_service.dart';
import '../model/model_paths.dart';
import '../model/settings_provider.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  bool _isLoading = true;
  bool _modelExists = false;
  bool _modelLoaded = false;
  String? _loadError;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _checkAndLoadModel();
  }

  Future<void> _checkAndLoadModel() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final foundPath = await ModelPaths.findModel();
      _modelExists = foundPath != null;

      if (_modelExists) {
        final settings = context.read<SettingsProvider>();
        final llmService = context.read<LlmService>();

        String? mmprojPath;
        if (settings.visionEnabled && await ModelPaths.mmprojExists()) {
          mmprojPath = ModelPaths.mmprojPath;
        }

        _modelLoaded = await llmService.initModel(
          modelPath: ModelPaths.modelPath,
          contextSize: settings.contextSize,
          threads: settings.threads,
          seed: settings.seed,
          mmprojPath: mmprojPath,
        );

        if (!_modelLoaded) {
          _loadError = 'Failed to initialize model. Check logs for details.';
        }
      } else {
        _modelLoaded = false;
      }
    } catch (e) {
      _modelLoaded = false;
      _loadError = e.toString();
    }

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _selectModelFile() async {
    try {
      final llmService = context.read<LlmService>();
      
      setState(() {
        _isLoading = true;
        _loadError = 'Selecting and copying model file...';
      });

      // Use native picker and copy
      final destPath = await llmService.pickAndCopyModel();
      
      if (destPath == null) {
        // User cancelled or error
        setState(() {
          _isLoading = false;
          _loadError = null;
        });
        return;
      }

      // Update model path and reload
      ModelPaths.setCustomModelPath(destPath);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Model copied successfully!')),
        );
      }
      
      await _checkAndLoadModel();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Failed to select file: $e';
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to select file: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _createNewChat() async {
    if (!_modelLoaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Model not loaded')),
      );
      return;
    }

    final settings = context.read<SettingsProvider>();
    final chatRepo = context.read<ChatRepository>();

    final id = await chatRepo.createConversation(
      systemPromptHash: settings.systemPromptHash,
    );

    if (mounted) {
      Navigator.pushNamed(context, '/chat', arguments: {'conversationId': id});
    }
  }

  void _openChat(int conversationId) {
    if (!_modelLoaded) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Model not loaded')),
      );
      return;
    }

    Navigator.pushNamed(context, '/chat', arguments: {'conversationId': conversationId});
  }

  Future<void> _deleteChat(Conversation conversation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Chat'),
        content: Text('Delete "${conversation.title}"? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await context.read<ChatRepository>().deleteConversation(conversation.id);
    }
  }

  Future<void> _renameChat(Conversation conversation) async {
    final controller = TextEditingController(text: conversation.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Chat'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Enter new title',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newTitle != null && newTitle.isNotEmpty) {
      await context.read<ChatRepository>().renameConversation(conversation.id, newTitle);
    }
  }

  Future<void> _exportChat(Conversation conversation) async {
    final chatRepo = context.read<ChatRepository>();

    try {
      final format = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Export Format'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'json'),
              child: const Text('JSON'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'txt'),
              child: const Text('Plain Text'),
            ),
          ],
        ),
      );

      if (format == null) return;

      String content;
      String fileName;
      List<String> extensions;
      if (format == 'json') {
        content = await chatRepo.exportToJson(conversation.id);
        fileName = '${conversation.title.replaceAll(RegExp(r'[^\w\s-]'), '')}.json';
        extensions = ['json'];
      } else {
        content = await chatRepo.exportToText(conversation.id);
        fileName = '${conversation.title.replaceAll(RegExp(r'[^\w\s-]'), '')}.txt';
        extensions = ['txt'];
      }

      final savePath = await FileSelectorPlatform.instance.getSavePath(
        suggestedName: fileName,
        acceptedTypeGroups: [
          XTypeGroup(label: 'Export', extensions: extensions),
        ],
      );

      if (savePath != null) {
        await File(savePath).writeAsString(content);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Chat exported successfully')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Loading model...'),
            ],
          ),
        ),
      );
    }

    if (!_modelExists) {
      return _buildModelMissingScreen();
    }

    if (!_modelLoaded) {
      return _buildModelErrorScreen();
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('DarkIdol Offline Chat'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => Navigator.pushNamed(context, '/settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search messages...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
              ),
              onChanged: (value) {
                setState(() => _searchQuery = value);
              },
            ),
          ),
          Expanded(
            child: _buildConversationList(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createNewChat,
        icon: const Icon(Icons.add),
        label: const Text('New Chat'),
      ),
    );
  }

  Widget _buildModelMissingScreen() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DarkIdol Offline Chat'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 64,
                color: Colors.orange,
              ),
              const SizedBox(height: 16),
              const Text(
                'Model Not Found',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.grey[900],
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  ModelPaths.missingModelInstructions,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton.icon(
                    onPressed: _selectModelFile,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Select Model'),
                  ),
                  const SizedBox(width: 16),
                  ElevatedButton.icon(
                    onPressed: _checkAndLoadModel,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModelErrorScreen() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DarkIdol Offline Chat'),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                size: 64,
                color: Colors.red,
              ),
              const SizedBox(height: 16),
              const Text(
                'Model Load Failed',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              if (_loadError != null)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.grey[900],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    _loadError!,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
              const SizedBox(height: 24),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton.icon(
                    onPressed: _checkAndLoadModel,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pushNamed(context, '/settings'),
                    icon: const Icon(Icons.settings),
                    label: const Text('Settings'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConversationList() {
    final chatRepo = context.read<ChatRepository>();

    return StreamBuilder<List<Conversation>>(
      stream: chatRepo.watchConversations(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        final conversations = snapshot.data ?? [];

        if (conversations.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.chat_bubble_outline,
                  size: 64,
                  color: Colors.grey[600],
                ),
                const SizedBox(height: 16),
                Text(
                  'No conversations yet',
                  style: TextStyle(
                    fontSize: 18,
                    color: Colors.grey[400],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Tap + to start a new chat',
                  style: TextStyle(color: Colors.grey[500]),
                ),
              ],
            ),
          );
        }

        var filteredConversations = conversations;
        if (_searchQuery.isNotEmpty) {
          final query = _searchQuery.toLowerCase();
          filteredConversations = conversations.where((c) {
            return c.title.toLowerCase().contains(query) ||
                c.lastPreview.toLowerCase().contains(query);
          }).toList();
        }

        return ListView.builder(
          itemCount: filteredConversations.length,
          itemBuilder: (context, index) {
            final conversation = filteredConversations[index];
            return _buildConversationTile(conversation);
          },
        );
      },
    );
  }

  Widget _buildConversationTile(Conversation conversation) {
    final dateFormat = DateFormat('MMM d, h:mm a');

    return Dismissible(
      key: Key('conv_${conversation.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red,
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      confirmDismiss: (_) async {
        return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Chat'),
            content: const Text('Delete this chat? This cannot be undone.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
      },
      onDismissed: (_) => _deleteChat(conversation),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: conversation.pinned
              ? Theme.of(context).colorScheme.primary
              : Colors.grey[700],
          child: Icon(
            conversation.pinned ? Icons.push_pin : Icons.chat,
            color: Colors.white,
            size: 20,
          ),
        ),
        title: Text(
          conversation.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (conversation.lastPreview.isNotEmpty)
              Text(
                conversation.lastPreview,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.grey[400]),
              ),
            Text(
              dateFormat.format(conversation.updatedAt),
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[500],
              ),
            ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) async {
            switch (value) {
              case 'pin':
                await context.read<ChatRepository>().togglePinned(conversation.id);
                break;
              case 'rename':
                await _renameChat(conversation);
                break;
              case 'export':
                await _exportChat(conversation);
                break;
              case 'delete':
                await _deleteChat(conversation);
                break;
            }
          },
          itemBuilder: (ctx) => [
            PopupMenuItem(
              value: 'pin',
              child: Row(
                children: [
                  Icon(conversation.pinned ? Icons.push_pin_outlined : Icons.push_pin),
                  const SizedBox(width: 8),
                  Text(conversation.pinned ? 'Unpin' : 'Pin'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'rename',
              child: Row(
                children: [
                  Icon(Icons.edit),
                  SizedBox(width: 8),
                  Text('Rename'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'export',
              child: Row(
                children: [
                  Icon(Icons.download),
                  SizedBox(width: 8),
                  Text('Export'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'delete',
              child: Row(
                children: [
                  Icon(Icons.delete, color: Colors.red),
                  SizedBox(width: 8),
                  Text('Delete', style: TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ],
        ),
        onTap: () => _openChat(conversation.id),
      ),
    );
  }
}
