import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models/pa_event.dart';
import '../core/services/pa_engine.dart';
import '../core/state_machine/pa_state.dart';
import '../profiles/profile_controller.dart';
import '../profiles/profile_settings.dart';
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
  String _lastTranscript = '';
  String _lastAssistantResponse = '';
  bool _isVoiceListening = false;

  int _perfTurns = 0;
  int _perfErrors = 0;
  int _perfAvgFirstTokenMs = 0;
  int _perfAvgTotalMs = 0;
  int? _requestStartedAtMs;
  int? _firstTokenLatencyMs;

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
    _lastTranscript = snapshot.lastTranscript;
    _lastLanguage = snapshot.lastLanguage;
    _lastAssistantResponse = snapshot.lastAssistantResponse;
    _actionStatus = snapshot.actionStatus;
    _perfTurns = snapshot.perfTurns;
    _perfErrors = snapshot.perfErrors;
    _perfAvgFirstTokenMs = snapshot.perfAvgFirstTokenMs;
    _perfAvgTotalMs = snapshot.perfAvgTotalMs;
    _inputController.text = snapshot.promptText;
    _pendingAssistantIndex = null;
    _isGenerating = false;
    _isVoiceListening = false;
    _requestStartedAtMs = null;
    _firstTokenLatencyMs = null;
  }

  PaChatHistorySnapshot _snapshot() {
    return PaChatHistorySnapshot(
      conversation: List<PaChatEntry>.from(_messages),
      eventLines: const <String>[],
      tokenStream: _tokenStream,
      lastTranscript: _lastTranscript,
      lastLanguage: _lastLanguage,
      lastAssistantResponse: _lastAssistantResponse,
      actionStatus: _actionStatus,
      perfTurns: _perfTurns,
      perfErrors: _perfErrors,
      perfAvgFirstTokenMs: _perfAvgFirstTokenMs,
      perfAvgTotalMs: _perfAvgTotalMs,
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

    bool shouldAutoSpeak = false;
    String autoSpeakText = '';
    setState(() {
      _isVoiceListening = event.state == PaState.listening;
      if (event.language != null && event.language!.isNotEmpty) {
        _lastLanguage = event.language!;
      }

      switch (event.type) {
        case PaEventType.sttPartial:
          final text = event.text ?? '';
          if (text.isNotEmpty) {
            _lastTranscript = text;
          }
          break;
        case PaEventType.sttFinal:
          final text = event.text ?? '';
          if (text.isNotEmpty) {
            _lastTranscript = text;
          }
          break;
        case PaEventType.llmToken:
          final token = event.text ?? '';
          if (_requestStartedAtMs != null && _firstTokenLatencyMs == null) {
            _firstTokenLatencyMs =
                DateTime.now().millisecondsSinceEpoch - _requestStartedAtMs!;
          }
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

          final wasCancelled = event.code != 0;
          _perfTurns += 1;
          if (_firstTokenLatencyMs != null) {
            _perfAvgFirstTokenMs = _rollingAverage(
              oldAverage: _perfAvgFirstTokenMs,
              oldCount: _perfTurns - 1,
              newSample: _firstTokenLatencyMs!,
            );
          }
          if (_requestStartedAtMs != null) {
            final totalLatency =
                DateTime.now().millisecondsSinceEpoch - _requestStartedAtMs!;
            _perfAvgTotalMs = _rollingAverage(
              oldAverage: _perfAvgTotalMs,
              oldCount: _perfTurns - 1,
              newSample: totalLatency,
            );
            final latencySummary = _firstTokenLatencyMs == null
                ? 'total=${totalLatency}ms'
                : 'first=${_firstTokenLatencyMs}ms total=${totalLatency}ms';
            _actionStatus = wasCancelled
                ? 'Generation cancelled. $latencySummary'
                : 'Response ready. $latencySummary';
          } else {
            _actionStatus =
                wasCancelled ? 'Generation cancelled.' : 'Response ready.';
          }

          if (!wasCancelled &&
              finalText.isNotEmpty &&
              (_controller.activeProfile?.autoSpeakResponses ?? false)) {
            shouldAutoSpeak = true;
            autoSpeakText = finalText;
          }

          _requestStartedAtMs = null;
          _firstTokenLatencyMs = null;
          _pendingAssistantIndex = null;
          _isGenerating = false;
          break;
        case PaEventType.error:
          _perfErrors += 1;
          _requestStartedAtMs = null;
          _firstTokenLatencyMs = null;
          _pendingAssistantIndex = null;
          _isGenerating = false;
          _actionStatus = 'Engine error (code ${event.code}).';
          break;
        default:
          break;
      }
    });

    if (shouldAutoSpeak) {
      _speakAssistantReply(autoSpeakText);
    }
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

  void _toggleVoiceInput() {
    if (_isVoiceListening) {
      _stopListeningAndSendTranscription();
      return;
    }
    _startListening();
  }

  void _cancelGeneration() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final cancelCode = engine.llmCancel();
    final interruptCode = engine.interrupt();
    final ttsStopCode = engine.ttsStop();
    setState(() {
      _actionStatus =
          'Cancel requested (llm=$cancelCode, interrupt=$interruptCode, ttsStop=$ttsStopCode).';
    });
  }

  void _speakAssistantReply(String text) {
    final engine = _engine;
    if (engine == null || text.trim().isEmpty) {
      return;
    }

    final loadCode = engine.ttsLoad(
      voicePackPath: 'voice-pack-$_lastLanguage.onnx',
      lang: _lastLanguage,
    );
    final speakCode = loadCode == 0 ? engine.ttsSpeak(text) : loadCode;
    if (speakCode != 0 && mounted) {
      setState(() {
        _actionStatus = 'Auto-speak failed (load=$loadCode, speak=$speakCode).';
      });
    }
  }

  void _startListening() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final code = engine.startListening();
    setState(() {
      if (code != 0) {
        _actionStatus = 'Start listening failed (code $code).';
        return;
      }
      _isVoiceListening = true;
      _actionStatus = 'Listening... tap mic again to transcribe and send.';
    });
  }

  void _stopListeningAndSendTranscription() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final stopCode = engine.stopListening();
    if (stopCode != 0) {
      setState(() {
        _isVoiceListening = false;
        _actionStatus = 'Stop listening failed (code $stopCode).';
      });
      return;
    }

    final stt = engine.transcribeLastUtterance();
    if (stt == null || stt.text.trim().isEmpty) {
      setState(() {
        _isVoiceListening = false;
        _actionStatus = 'No speech captured. Try again.';
      });
      return;
    }

    setState(() {
      _isVoiceListening = false;
      _lastLanguage = stt.language;
      _lastTranscript = stt.text;
      _actionStatus = 'Transcribed (${stt.confidence.toStringAsFixed(2)}).';
    });
    _sendPrompt(overridePrompt: stt.text);
  }

  int _rollingAverage({
    required int oldAverage,
    required int oldCount,
    required int newSample,
  }) {
    if (oldCount <= 0) {
      return newSample;
    }
    final total = oldAverage * oldCount + newSample;
    return (total / (oldCount + 1)).round();
  }

  void _sendPrompt({String? overridePrompt}) {
    final engine = _engine;
    final profile = _controller.activeProfile;
    final prompt = (overridePrompt ?? _inputController.text).trim();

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
      _requestStartedAtMs = now;
      _firstTokenLatencyMs = null;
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
      if (overridePrompt == null) {
        _inputController.clear();
      }
    });

    final loadCode = engine.ensureLlmLoaded(
      modelPath: profile.llmModelPath,
      threads: profile.llmThreads,
      contextTokens: profile.llmContextTokens,
    );
    final generateCode = loadCode == 0 ? engine.llmGenerate(prompt) : loadCode;

    if (generateCode != 0) {
      setState(() {
        _perfErrors += 1;
        _requestStartedAtMs = null;
        _firstTokenLatencyMs = null;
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
      _lastTranscript = '';
      _lastAssistantResponse = '';
      _actionStatus = 'History cleared.';
      _pendingAssistantIndex = null;
      _isGenerating = false;
      _perfTurns = 0;
      _perfErrors = 0;
      _perfAvgFirstTokenMs = 0;
      _perfAvgTotalMs = 0;
      _requestStartedAtMs = null;
      _firstTokenLatencyMs = null;
    });
    await _historyStore.clear(profileId);
    _saveHistorySoon();
  }

  Future<void> _startNewConversation() async {
    final shouldStartNew = await showDialog<bool>(
          context: context,
          builder: (context) {
            return AlertDialog(
              title: const Text('Start New Conversation'),
              content: const Text(
                'This will clear the current chat thread for this profile.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Start New'),
                ),
              ],
            );
          },
        ) ??
        false;
    if (!shouldStartNew) {
      return;
    }

    await _clearConversationHistory();
    if (!mounted) {
      return;
    }
    setState(() {
      _actionStatus = 'Started a new conversation.';
    });
  }

  Future<void> _openHistorySheet() async {
    final searchController = TextEditingController();
    String query = '';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final filtered = query.trim().isEmpty
                ? _messages
                : _messages
                    .where(
                      (entry) =>
                          entry.text.toLowerCase().contains(query.toLowerCase()),
                    )
                    .toList(growable: false);

            return DraggableScrollableSheet(
              initialChildSize: 0.75,
              minChildSize: 0.45,
              maxChildSize: 0.95,
              expand: false,
              builder: (context, scrollController) {
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(22)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x33000000),
                        blurRadius: 24,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .outline
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                        child: TextField(
                          controller: searchController,
                          onChanged: (value) {
                            setSheetState(() {
                              query = value;
                            });
                          },
                          decoration: const InputDecoration(
                            hintText: 'Search conversation history',
                            prefixIcon: Icon(Icons.search),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                query.trim().isEmpty
                                    ? '${_messages.length} messages'
                                    : '${filtered.length} of ${_messages.length} messages',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            TextButton(
                              onPressed: _messages.isEmpty
                                  ? null
                                  : () async {
                                      await _clearConversationHistory();
                                      if (!context.mounted) {
                                        return;
                                      }
                                      setSheetState(() {
                                        query = '';
                                        searchController.clear();
                                      });
                                    },
                              child: const Text('Clear'),
                            ),
                          ],
                        ),
                      ),
                      if (_lastTranscript.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Last transcript: $_lastTranscript',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ),
                      Expanded(
                        child: filtered.isEmpty
                            ? const Center(
                                child: Text('No conversation history found.'),
                              )
                            : ListView.separated(
                                controller: scrollController,
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 14),
                                itemCount: filtered.length,
                                itemBuilder: (context, index) {
                                  final entry = filtered[index];
                                  final roleLabel =
                                      entry.role == 'user' ? 'You' : 'Assistant';
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    leading: Icon(
                                      entry.role == 'user'
                                          ? Icons.person_outline
                                          : Icons.smart_toy_outlined,
                                      size: 18,
                                    ),
                                    title: Text(
                                      entry.text,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '$roleLabel • ${_formatTimestamp(entry.timestampMs)}',
                                    ),
                                  );
                                },
                                separatorBuilder: (_, __) => const Divider(),
                              ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );

    searchController.dispose();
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

  String _languageLabel(String code) {
    switch (code) {
      case 'hi':
        return 'Hindi';
      case 'te':
        return 'Telugu';
      case 'en':
      default:
        return 'English';
    }
  }

  Widget _buildConversationPanel() {
    if (!_historyLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 34,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.45),
            ),
            const SizedBox(height: 10),
            Text(
              'Start a conversation',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Type your message below and press send.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).hintColor),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        return _ChatBubble(message: _messages[index]);
      },
      separatorBuilder: (_, __) => const SizedBox(height: 8),
    );
  }

  Widget _buildComposer() {
    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.outline.withValues(alpha: 0.35)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1A0F8CFF),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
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
                  hintText: 'Type a message',
                  border: InputBorder.none,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: IconButton.filled(
                onPressed: () => _sendPrompt(),
                icon: const Icon(Icons.arrow_upward_rounded),
                tooltip: 'Send',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeBar(PaProfileSettings profile) {
    final colors = Theme.of(context).colorScheme;
    final statusColor = _isGenerating
        ? colors.primary
        : (_isVoiceListening ? colors.secondary : colors.outline);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.76),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.outline.withValues(alpha: 0.26)),
          ),
          child: SizedBox(
            height: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _HomeBarButton(
                  icon: Icons.add_comment_outlined,
                  tooltip: 'New conversation',
                  onPressed: _startNewConversation,
                ),
                _HomeBarButton(
                  icon: Icons.history_rounded,
                  tooltip: 'History',
                  onPressed: _openHistorySheet,
                ),
                _HomeBarButton(
                  icon: _isGenerating
                      ? Icons.stop_circle_outlined
                      : (_isVoiceListening
                          ? Icons.mic_off_rounded
                          : Icons.mic_none_rounded),
                  tooltip: _isGenerating
                      ? 'Cancel generation'
                      : (_isVoiceListening
                          ? 'Stop and transcribe'
                          : 'Voice input'),
                  active: _isGenerating || _isVoiceListening,
                  onPressed:
                      _isGenerating ? _cancelGeneration : _toggleVoiceInput,
                ),
                PopupMenuButton<String>(
                  tooltip: 'Language',
                  icon: Icon(
                    Icons.translate_rounded,
                    color: colors.onSurface.withValues(alpha: 0.72),
                    size: 20,
                  ),
                  onSelected: (value) {
                    _controller.updatePreferredLanguage(value);
                    setState(() {
                      _lastLanguage = value;
                      _actionStatus =
                          'Preferred language: ${_languageLabel(value)}';
                    });
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem<String>(
                      value: 'en',
                      child: Text('English'),
                    ),
                    PopupMenuItem<String>(
                      value: 'hi',
                      child: Text('Hindi'),
                    ),
                    PopupMenuItem<String>(
                      value: 'te',
                      child: Text('Telugu'),
                    ),
                  ],
                ),
                _HomeBarButton(
                  icon: Icons.settings_outlined,
                  tooltip: 'Settings',
                  onPressed: () {
                    Navigator.of(context).pushNamed(PaRoutes.settings);
                  },
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = _controller.activeProfile;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;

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

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFF4F8FF),
              Color(0xFFEAF2FF),
              Color(0xFFF9FCFF),
            ],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              top: -90,
              right: -80,
              child: Container(
                width: 220,
                height: 220,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Color(0x6633C6FF),
                      Color(0x0033C6FF),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 120,
              left: -60,
              child: Container(
                width: 180,
                height: 180,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Color(0x4D12E3D2),
                      Color(0x0012E3D2),
                    ],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Expanded(child: _buildConversationPanel()),
                  _buildComposer(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: keyboardVisible
                        ? const SizedBox(
                            key: ValueKey<String>('composer-focus-spacer'),
                            height: 8,
                          )
                        : KeyedSubtree(
                            key: const ValueKey<String>('homebar'),
                            child: _buildHomeBar(profile),
                          ),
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
        constraints: const BoxConstraints(maxWidth: 360),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: isUser
                ? const LinearGradient(
                    colors: [Color(0xFF0F8CFF), Color(0xFF5A5DFF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: isUser ? null : colors.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isUser
                  ? const Color(0x33000000)
                  : colors.outline.withValues(alpha: 0.28),
            ),
            boxShadow: [
              BoxShadow(
                color: (isUser ? const Color(0xFF0F8CFF) : const Color(0xFF1C2E4A))
                    .withValues(alpha: 0.12),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            child: Text(
              message.text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: isUser ? Colors.white : colors.onSurface,
                    fontWeight: isUser ? FontWeight.w600 : FontWeight.w500,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeBarButton extends StatelessWidget {
  const _HomeBarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 20,
      splashRadius: 18,
      icon: Icon(
        icon,
        color: active
            ? colors.primary
            : colors.onSurface.withValues(alpha: 0.72),
      ),
    );
  }
}
