import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models/pa_event.dart';
import '../core/services/pa_engine.dart';
import '../profiles/profile_controller.dart';
import '../routes.dart';
import 'chat_history_store.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _controller = PaProfileController.instance;
  final _historyStore = PaChatHistoryStore.instance;

  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  PaEngine? _engine;
  StreamSubscription<PaEvent>? _eventSub;
  Timer? _saveTimer;

  final List<PaChatEntry> _messages = <PaChatEntry>[];

  String _actionStatus = '';
  String _tokenStream = '';
  String _lastLanguage = 'en';
  String _lastAssistantResponse = '';

  String? _historyProfileId;
  bool _historyLoaded = false;
  bool _isGenerating = false;
  int? _pendingAssistantIndex;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onProfileChanged);
    _bindEngine();
    _loadHistoryForActiveProfile();
  }

  @override
  void dispose() {
    _controller.removeListener(_onProfileChanged);
    _eventSub?.cancel();
    _saveTimer?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onProfileChanged() {
    final activeId = _controller.activeProfile?.profileId;
    if (activeId != _historyProfileId) {
      _loadHistoryForActiveProfile();
      return;
    }

    if (mounted) {
      setState(() {});
    }
  }

  void _bindEngine() {
    try {
      _engine = PaEngine.singleton();
      _eventSub?.cancel();
      _eventSub = _engine!.events.listen(_onEvent);
    } catch (_) {
      _actionStatus = 'Native engine is unavailable on this platform.';
    }
  }

  Future<void> _loadHistoryForActiveProfile() async {
    final profileId = _controller.activeProfile?.profileId;
    if (profileId == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _historyProfileId = null;
        _historyLoaded = true;
        _applySnapshot(PaChatHistorySnapshot.empty);
      });
      return;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _historyProfileId = profileId;
      _historyLoaded = false;
      _applySnapshot(PaChatHistorySnapshot.empty);
      _actionStatus = 'Loading chat history...';
    });

    final snapshot = await _historyStore.load(profileId);

    if (!mounted) {
      return;
    }
    if (_controller.activeProfile?.profileId != profileId) {
      return;
    }

    setState(() {
      _historyProfileId = profileId;
      _historyLoaded = true;
      _applySnapshot(snapshot);
      if (_actionStatus.isEmpty) {
        _actionStatus = 'Chat history loaded.';
      }
    });

    _scrollToBottomSoon();
  }

  void _applySnapshot(PaChatHistorySnapshot snapshot) {
    _messages
      ..clear()
      ..addAll(snapshot.conversation.take(300));
    _tokenStream = snapshot.tokenStream;
    _lastLanguage = snapshot.lastLanguage;
    _lastAssistantResponse = snapshot.lastAssistantResponse;
    _actionStatus = snapshot.actionStatus;
    _inputController.text = snapshot.promptText;
    _pendingAssistantIndex = null;
    _isGenerating = false;
  }

  PaChatHistorySnapshot _snapshot() {
    return PaChatHistorySnapshot(
      conversation: List<PaChatEntry>.from(_messages),
      eventLines: const <String>[],
      tokenStream: _tokenStream,
      lastTranscript: '',
      lastLanguage: _lastLanguage,
      lastAssistantResponse: _lastAssistantResponse,
      actionStatus: _actionStatus,
      promptText: _inputController.text,
      ttsText: PaChatHistorySnapshot.empty.ttsText,
      knowledgePath: PaChatHistorySnapshot.empty.knowledgePath,
    );
  }

  void _saveHistorySoon() {
    final profileId = _controller.activeProfile?.profileId;
    if (!_historyLoaded || profileId == null) {
      return;
    }

    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_persistHistory(profileId));
    });
  }

  Future<void> _persistHistory(String profileId) async {
    if (_controller.activeProfile?.profileId != profileId) {
      return;
    }
    await _historyStore.save(profileId, _snapshot());
  }

  void _onEvent(PaEvent event) {
    if (!mounted) {
      return;
    }

    setState(() {
      if (event.language != null && event.language!.isNotEmpty) {
        _lastLanguage = event.language!;
      }

      switch (event.type) {
        case PaEventType.llmToken:
          final token = event.text ?? '';
          _tokenStream += token;
          _setPendingAssistantText(_tokenStream);
          break;
        case PaEventType.llmDone:
          final finalText =
              (event.text ?? '').isEmpty ? _tokenStream : event.text!;
          _lastAssistantResponse = finalText;
          if (finalText.isNotEmpty) {
            _setPendingAssistantText(finalText, fallbackToAppend: true);
          }
          _pendingAssistantIndex = null;
          _isGenerating = false;
          _actionStatus = 'Response ready.';
          break;
        case PaEventType.error:
          _pendingAssistantIndex = null;
          _isGenerating = false;
          _actionStatus = 'Engine error (code ${event.code}).';
          break;
        default:
          break;
      }
    });

    _saveHistorySoon();
    _scrollToBottomSoon();
  }

  void _setPendingAssistantText(
    String text, {
    bool fallbackToAppend = false,
  }) {
    final index = _pendingAssistantIndex;
    if (index != null && index >= 0 && index < _messages.length) {
      final existing = _messages[index];
      _messages[index] = PaChatEntry(
        role: 'assistant',
        text: text,
        timestampMs: existing.timestampMs,
      );
      return;
    }

    if (fallbackToAppend && text.isNotEmpty) {
      _messages.add(
        PaChatEntry(
          role: 'assistant',
          text: text,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  void _sendPrompt() {
    final engine = _engine;
    final profile = _controller.activeProfile;
    final prompt = _inputController.text.trim();

    if (prompt.isEmpty) {
      return;
    }

    if (engine == null || profile == null) {
      setState(() {
        _actionStatus = 'No active profile or engine unavailable.';
      });
      return;
    }

    setState(() {
      final now = DateTime.now().millisecondsSinceEpoch;
      _messages.add(
        PaChatEntry(role: 'user', text: prompt, timestampMs: now),
      );
      _messages.add(
        PaChatEntry(role: 'assistant', text: '...', timestampMs: now),
      );
      _pendingAssistantIndex = _messages.length - 1;
      _isGenerating = true;
      _tokenStream = '';
      _actionStatus = 'Generating response...';
      _inputController.clear();
    });

    final loadCode = engine.llmLoad(
      modelPath: 'local-model.gguf',
      threads: 4,
      contextTokens: 4096,
    );
    final generateCode = loadCode == 0 ? engine.llmGenerate(prompt) : loadCode;

    if (generateCode != 0) {
      setState(() {
        _isGenerating = false;
        _actionStatus =
            'Generate failed: load=$loadCode, generate=$generateCode';
        _setPendingAssistantText(
          'Generation failed (code $generateCode).',
          fallbackToAppend: true,
        );
        _pendingAssistantIndex = null;
      });
    }

    _saveHistorySoon();
    _scrollToBottomSoon();
  }

  Future<void> _clearConversationHistory() async {
    final profileId = _controller.activeProfile?.profileId;
    if (profileId == null) {
      return;
    }

    setState(() {
      _messages.clear();
      _tokenStream = '';
      _lastAssistantResponse = '';
      _actionStatus = 'History cleared.';
      _pendingAssistantIndex = null;
      _isGenerating = false;
    });
    await _historyStore.clear(profileId);
    _saveHistorySoon();
  }

  void _scrollToBottomSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  String _formatTimestamp(int timestampMs) {
    if (timestampMs <= 0) {
      return '--:--';
    }
    final time = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final profile = _controller.activeProfile;

    if (profile == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('PA Chat')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('No active profile.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () {
                  Navigator.of(context)
                      .pushReplacementNamed(PaRoutes.onboarding);
                },
                child: const Text('Go To Onboarding'),
              ),
            ],
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('PA Chat'),
          actions: [
            IconButton(
              onPressed: () {
                Navigator.of(context).pushNamed(PaRoutes.settings);
              },
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Active profile: ${profile.displayName}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  if (_isGenerating)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ),
            if (_actionStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _actionStatus,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.secondary),
                  ),
                ),
              ),
            const TabBar(
              tabs: [
                Tab(text: 'Chat'),
                Tab(text: 'History'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  Column(
                    children: [
                      Expanded(
                        child: !_historyLoaded
                            ? const Center(child: CircularProgressIndicator())
                            : _messages.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Send a message to start the conversation.',
                                    ),
                                  )
                                : ListView.separated(
                                    controller: _scrollController,
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      8,
                                      12,
                                      12,
                                    ),
                                    itemCount: _messages.length,
                                    itemBuilder: (context, index) {
                                      return _ChatBubble(
                                          message: _messages[index]);
                                    },
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(height: 8),
                                  ),
                      ),
                      const Divider(height: 1),
                      SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _inputController,
                                  textInputAction: TextInputAction.send,
                                  minLines: 1,
                                  maxLines: 4,
                                  onChanged: (_) => _saveHistorySoon(),
                                  onSubmitted: (_) => _sendPrompt(),
                                  decoration: const InputDecoration(
                                    hintText: 'Type your message',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filled(
                                onPressed: _sendPrompt,
                                icon: const Icon(Icons.send),
                                tooltip: 'Send',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${_messages.length} messages',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: _messages.isEmpty
                                  ? null
                                  : _clearConversationHistory,
                              child: const Text('Clear history'),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: _messages.isEmpty
                            ? const Center(child: Text('No chat history yet.'))
                            : ListView.separated(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 12),
                                itemCount: _messages.length,
                                itemBuilder: (context, index) {
                                  final entry = _messages[index];
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 4),
                                    title: Text(
                                      entry.text,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${entry.role == 'user' ? 'You' : 'Assistant'} • ${_formatTimestamp(entry.timestampMs)}',
                                    ),
                                  );
                                },
                                separatorBuilder: (_, __) => const Divider(),
                              ),
                      ),
                    ],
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

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});

  final PaChatEntry message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final colors = Theme.of(context).colorScheme;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color:
                isUser ? colors.primaryContainer : colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              message.text,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ),
      ),
    );
  }
}
