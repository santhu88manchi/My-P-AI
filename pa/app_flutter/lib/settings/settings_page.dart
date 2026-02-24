import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/models/pa_event.dart';
import '../core/services/pa_engine.dart';
import '../knowledge/shared_knowledge_store.dart';
import '../profiles/profile_controller.dart';
import '../profiles/profile_settings.dart';
import '../routes.dart';
import '../vision/live_scene_analyzer.dart';
import '../vision/vision_memory_store.dart';

class _MemoryRow {
  const _MemoryRow({required this.index, required this.experience});

  final int index;
  final PaLearningExperience experience;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _profileController = PaProfileController.instance;
  final _instructionsController = TextEditingController();
  final _ttsController =
      TextEditingController(text: 'Hello. I am ready to talk.');
  final _knowledgePathController =
      TextEditingController(text: '/tmp/pa_knowledge_import.txt');
  final _llmModelPathController =
      TextEditingController(text: PaProfileSettings.defaultLlmModelPath);
  final _llmThreadsController =
      TextEditingController(text: '${PaProfileSettings.defaultLlmThreads}');
  final _llmContextController = TextEditingController(
      text: '${PaProfileSettings.defaultLlmContextTokens}');
  final _sttModelPathController =
      TextEditingController(text: PaProfileSettings.defaultSttModelPath);
  final _sttThreadsController =
      TextEditingController(text: '${PaProfileSettings.defaultSttThreads}');
  final _wakewordSensitivityController = TextEditingController(
      text: PaProfileSettings.defaultWakewordSensitivity.toStringAsFixed(2));
  final _wakewordBackendController =
      TextEditingController(text: PaProfileSettings.defaultWakewordBackend);
  final _sttBackendController =
      TextEditingController(text: PaProfileSettings.defaultSttBackend);
  final _llmBackendController =
      TextEditingController(text: PaProfileSettings.defaultLlmBackend);
  final _ttsBackendController =
      TextEditingController(text: PaProfileSettings.defaultTtsBackend);

  final _memoryUserController = TextEditingController();
  final _memoryAssistantController = TextEditingController();
  final _memoryLanguageController = TextEditingController(text: 'en');

  PaEngine? _engine;
  StreamSubscription<PaEvent>? _eventSub;

  String? _boundProfileId;
  String _actionStatus = '';
  String _tokenStream = '';
  String _lastTranscript = '';
  String _lastLanguage = 'en';
  String _lastAssistantResponse = '';

  int _memoryFeedback = 1;
  bool _memoryLoading = false;
  final List<_MemoryRow> _memoryRows = <_MemoryRow>[];
  bool _profileKnowledgeLoading = false;
  final List<SharedKnowledgeEntry> _sharedKnowledgeEntries =
      <SharedKnowledgeEntry>[];
  final List<LearnedVisionItem> _visionKnowledgeEntries = <LearnedVisionItem>[];

  final List<String> _eventLines = <String>[];

  @override
  void initState() {
    super.initState();
    _profileController.addListener(_onProfileUpdate);
    _syncInstructions();
    _bindEngine();
    unawaited(_refreshMemoryTimeline());
    unawaited(_refreshProfileKnowledge());
  }

  @override
  void dispose() {
    _profileController.removeListener(_onProfileUpdate);
    _eventSub?.cancel();
    _instructionsController.dispose();
    _ttsController.dispose();
    _knowledgePathController.dispose();
    _llmModelPathController.dispose();
    _llmThreadsController.dispose();
    _llmContextController.dispose();
    _sttModelPathController.dispose();
    _sttThreadsController.dispose();
    _wakewordSensitivityController.dispose();
    _wakewordBackendController.dispose();
    _sttBackendController.dispose();
    _llmBackendController.dispose();
    _ttsBackendController.dispose();
    _memoryUserController.dispose();
    _memoryAssistantController.dispose();
    _memoryLanguageController.dispose();
    super.dispose();
  }

  void _onProfileUpdate() {
    final previousProfileId = _boundProfileId;
    _syncInstructions();
    if (previousProfileId != _boundProfileId) {
      unawaited(_refreshMemoryTimeline());
      unawaited(_refreshProfileKnowledge());
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _syncInstructions() {
    final profile = _profileController.activeProfile;
    if (profile == null) {
      _boundProfileId = null;
      _instructionsController.text = '';
      return;
    }

    if (_boundProfileId != profile.profileId) {
      _boundProfileId = profile.profileId;
      _instructionsController.text = profile.customSystemInstructions;
      _llmModelPathController.text = profile.llmModelPath;
      _llmThreadsController.text = '${profile.llmThreads}';
      _llmContextController.text = '${profile.llmContextTokens}';
      _sttModelPathController.text = profile.sttModelPath;
      _sttThreadsController.text = '${profile.sttThreads}';
      _wakewordSensitivityController.text =
          profile.wakewordSensitivity.toStringAsFixed(2);
      _wakewordBackendController.text = profile.wakewordBackend;
      _sttBackendController.text = profile.sttBackend;
      _llmBackendController.text = profile.llmBackend;
      _ttsBackendController.text = profile.ttsBackend;
      _memoryLanguageController.text = _lastLanguage;
    }
  }

  void _saveRuntimeConfig() {
    final llmThreads = int.tryParse(_llmThreadsController.text.trim()) ??
        PaProfileSettings.defaultLlmThreads;
    final llmContextTokens = int.tryParse(_llmContextController.text.trim()) ??
        PaProfileSettings.defaultLlmContextTokens;
    final sttThreads = int.tryParse(_sttThreadsController.text.trim()) ??
        PaProfileSettings.defaultSttThreads;
    final wakewordSensitivity =
        double.tryParse(_wakewordSensitivityController.text.trim()) ??
            PaProfileSettings.defaultWakewordSensitivity;

    _profileController.updateLlmConfig(
      modelPath: _llmModelPathController.text,
      threads: llmThreads,
      contextTokens: llmContextTokens,
    );
    _profileController.updateSttConfig(
      modelPath: _sttModelPathController.text,
      threads: sttThreads,
    );
    _profileController.updateWakewordSensitivity(wakewordSensitivity);
    _profileController.updateRuntimeBackends(
      wakewordBackend: _wakewordBackendController.text,
      sttBackend: _sttBackendController.text,
      llmBackend: _llmBackendController.text,
      ttsBackend: _ttsBackendController.text,
    );

    setState(() {
      _actionStatus = 'Runtime config saved and synced to native engine.';
    });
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

  void _onEvent(PaEvent event) {
    final line = _formatEventLine(event);

    setState(() {
      _eventLines.insert(0, line);
      if (_eventLines.length > 200) {
        _eventLines.removeRange(200, _eventLines.length);
      }

      if (event.language != null && event.language!.isNotEmpty) {
        _lastLanguage = event.language!;
      }

      switch (event.type) {
        case PaEventType.sttPartial:
          if ((event.text ?? '').isNotEmpty) {
            _lastTranscript = event.text!;
          }
          break;
        case PaEventType.sttFinal:
          if ((event.text ?? '').isNotEmpty) {
            _lastTranscript = event.text!;
            if (_memoryLanguageController.text.trim().isEmpty) {
              _memoryLanguageController.text = _lastLanguage;
            }
          }
          break;
        case PaEventType.llmToken:
          _tokenStream += event.text ?? '';
          break;
        case PaEventType.llmDone:
          _lastAssistantResponse = event.text ?? _tokenStream;
          _actionStatus = 'Response ready.';
          break;
        case PaEventType.error:
          _actionStatus = 'Engine error (code ${event.code}).';
          break;
        default:
          break;
      }
    });
  }

  String _formatEventLine(PaEvent event) {
    final time = DateTime.fromMillisecondsSinceEpoch(event.timestampMs);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final ss = time.second.toString().padLeft(2, '0');

    final parts = <String>[
      '$hh:$mm:$ss',
      event.type.name,
      'state=${event.state.name}',
      if (event.language != null && event.language!.isNotEmpty)
        'lang=${event.language}',
      if (event.text != null && event.text!.isNotEmpty) 'text=${event.text}',
      if (event.code != 0) 'code=${event.code}',
    ];
    return parts.join(' | ');
  }

  Future<void> _refreshMemoryTimeline() async {
    final engine = _engine;
    if (engine == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _memoryRows.clear();
        _memoryLoading = false;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _memoryLoading = true;
      });
    }

    final count = engine.learningExperienceCount();
    if (count == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _memoryLoading = false;
        _actionStatus = 'Failed to load memory entries.';
      });
      return;
    }

    final rows = <_MemoryRow>[];
    for (int index = 0; index < count; index++) {
      final experience = engine.learningExperienceAt(index);
      if (experience == null) {
        continue;
      }
      rows.add(_MemoryRow(index: index, experience: experience));
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _memoryRows
        ..clear()
        ..addAll(rows.reversed);
      _memoryLoading = false;
    });
  }

  Future<void> _refreshProfileKnowledge() async {
    final profile = _profileController.activeProfile;
    if (profile == null) {
      if (!mounted) {
        return;
      }
      setState(() {
        _profileKnowledgeLoading = false;
        _sharedKnowledgeEntries.clear();
        _visionKnowledgeEntries.clear();
      });
      return;
    }

    final profileId = profile.profileId;
    if (mounted) {
      setState(() {
        _profileKnowledgeLoading = true;
      });
    }

    final loaded = await Future.wait([
      SharedKnowledgeStore.instance.load(profileId),
      VisionMemoryStore.instance.load(profileId),
    ]);

    if (!mounted) {
      return;
    }

    final activeProfileId = _profileController.activeProfile?.profileId;
    if (activeProfileId != profileId) {
      return;
    }

    final sharedEntries = List<SharedKnowledgeEntry>.from(
      loaded[0] as List<SharedKnowledgeEntry>,
    )..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    final visionEntries = List<LearnedVisionItem>.from(
      loaded[1] as List<LearnedVisionItem>,
    )..sort((a, b) => b.taughtAtMs.compareTo(a.taughtAtMs));

    setState(() {
      _profileKnowledgeLoading = false;
      _sharedKnowledgeEntries
        ..clear()
        ..addAll(sharedEntries);
      _visionKnowledgeEntries
        ..clear()
        ..addAll(visionEntries);
    });
  }

  Future<void> _addMemoryEntry() async {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final userText = _memoryUserController.text.trim();
    final assistantText = _memoryAssistantController.text.trim();
    final language = _memoryLanguageController.text.trim().isEmpty
        ? _lastLanguage
        : _memoryLanguageController.text.trim();

    if (userText.isEmpty || assistantText.isEmpty) {
      setState(() {
        _actionStatus = 'Memory add failed: trigger and response are required.';
      });
      return;
    }

    final code = engine.ingestLearningTurn(
      userText: userText,
      assistantText: assistantText,
      language: language,
      userFeedback: _memoryFeedback,
    );

    setState(() {
      _actionStatus =
          code == 0 ? 'Memory entry added.' : 'Memory add failed (code=$code).';
      if (code == 0) {
        _memoryUserController.clear();
        _memoryAssistantController.clear();
      }
    });

    await _refreshMemoryTimeline();
  }

  Future<void> _editMemoryEntry(_MemoryRow row) async {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final userController = TextEditingController(text: row.experience.userText);
    final assistantController =
        TextEditingController(text: row.experience.assistantText);
    final languageController =
        TextEditingController(text: row.experience.language);
    int feedback = row.experience.userFeedback;

    final shouldSave = await showDialog<bool>(
          context: context,
          builder: (context) {
            return StatefulBuilder(
              builder: (context, setDialogState) {
                return AlertDialog(
                  title: const Text('Edit Memory Entry'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: userController,
                          decoration: const InputDecoration(
                            labelText: 'When user says',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: assistantController,
                          minLines: 2,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: 'Assistant response',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: languageController,
                          decoration: const InputDecoration(
                            labelText: 'Language (en/hi/te)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<int>(
                          initialValue: feedback,
                          items: const [-2, -1, 0, 1, 2]
                              .map(
                                (value) => DropdownMenuItem<int>(
                                  value: value,
                                  child: Text('Feedback $value'),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (value) {
                            if (value == null) {
                              return;
                            }
                            setDialogState(() {
                              feedback = value;
                            });
                          },
                          decoration: const InputDecoration(
                            labelText: 'Feedback weight',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Save'),
                    ),
                  ],
                );
              },
            );
          },
        ) ??
        false;

    if (!shouldSave) {
      userController.dispose();
      assistantController.dispose();
      languageController.dispose();
      return;
    }

    final updatedUser = userController.text.trim();
    final updatedAssistant = assistantController.text.trim();
    final updatedLanguage = languageController.text.trim().isEmpty
        ? _lastLanguage
        : languageController.text.trim();

    userController.dispose();
    assistantController.dispose();
    languageController.dispose();

    if (updatedUser.isEmpty || updatedAssistant.isEmpty) {
      setState(() {
        _actionStatus =
            'Memory update failed: trigger and response are required.';
      });
      return;
    }

    final code = engine.updateLearningExperience(
      index: row.index,
      userText: updatedUser,
      assistantText: updatedAssistant,
      language: updatedLanguage,
      userFeedback: feedback,
    );

    setState(() {
      _actionStatus = code == 0
          ? 'Memory entry updated.'
          : 'Memory update failed (code=$code).';
    });

    await _refreshMemoryTimeline();
  }

  Future<void> _deleteMemoryEntry(_MemoryRow row) async {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final code = engine.deleteLearningExperience(row.index);
    setState(() {
      _actionStatus = code == 0
          ? 'Memory entry deleted.'
          : 'Memory delete failed (code=$code).';
    });

    await _refreshMemoryTimeline();
  }

  void _startListening() {
    _runEngineAction('Start listening', () => _engine?.startListening() ?? -1);
  }

  void _startWakeword() {
    _runEngineAction(
      'Wakeword start',
      () => _engine?.wakewordStart(mode: 2, sensitivity: 0.55) ?? -1,
    );
  }

  void _stopWakeword() {
    _runEngineAction('Wakeword stop', () => _engine?.wakewordStop() ?? -1);
  }

  void _stopListening() {
    _runEngineAction('Stop listening', () => _engine?.stopListening() ?? -1);
  }

  void _interrupt() {
    _runEngineAction('Interrupt', () => _engine?.interrupt() ?? -1);
  }

  void _triggerWakewordForTest() {
    _runEngineAction(
      'Test wakeword',
      () => _engine?.testTriggerWakeword() ?? -1,
    );
  }

  void _injectTestAudioBurst() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final speech = Int16List(160)..fillRange(0, 160, 1200);
    final silence = Int16List(160);
    int lastCode = engine.testInjectAudioFrame(
      speech,
      sampleRateHz: 16000,
      channels: 1,
    );
    for (int i = 0; i < 12 && lastCode == 0; ++i) {
      lastCode = engine.testInjectAudioFrame(
        silence,
        sampleRateHz: 16000,
        channels: 1,
      );
    }

    setState(() {
      _actionStatus = 'Inject test audio -> code=$lastCode';
    });
  }

  void _importKnowledgeFile() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final path = _knowledgePathController.text.trim();
    if (path.isEmpty) {
      setState(() {
        _actionStatus = 'Knowledge file path is empty.';
      });
      return;
    }

    final code = engine.importKnowledgeFile(path);
    final count = engine.importedKnowledgeCount();
    setState(() {
      _actionStatus =
          'Import knowledge -> code=$code, imported=${count ?? 'unknown'}';
    });
  }

  void _clearImportedKnowledge() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final code = engine.clearImportedKnowledge();
    final count = engine.importedKnowledgeCount();
    setState(() {
      _actionStatus =
          'Clear imported knowledge -> code=$code, imported=${count ?? 'unknown'}';
    });
  }

  void _transcribe() {
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _actionStatus = 'Engine unavailable.';
      });
      return;
    }

    final result = engine.transcribeLastUtterance();
    setState(() {
      if (result == null) {
        _actionStatus = 'Transcribe failed.';
        return;
      }
      _lastTranscript = result.text;
      _lastLanguage = result.language;
      _actionStatus =
          'Transcribed (${result.language}, conf=${result.confidence.toStringAsFixed(2)}).';
    });
  }

  void _speak() {
    final engine = _engine;
    final profile = _profileController.activeProfile;
    if (engine == null || profile == null) {
      setState(() {
        _actionStatus = 'No active profile or engine unavailable.';
      });
      return;
    }

    final text = _ttsController.text.trim().isEmpty
        ? (_lastAssistantResponse.isEmpty ? 'Hello.' : _lastAssistantResponse)
        : _ttsController.text.trim();
    final language = PaProfileSettings.normalizePreferredLanguage(
      _lastLanguage.isEmpty ? profile.preferredLanguage : _lastLanguage,
    );
    final voicePackCandidates = PaProfileSettings.ttsVoicePackCandidates(
      language,
      profile.ttsVoiceGender,
    );
    String? voicePackPath;
    for (final candidate in voicePackCandidates) {
      if (File(candidate).existsSync()) {
        voicePackPath = candidate;
        break;
      }
    }
    voicePackPath ??= voicePackCandidates.last;

    final loadCode = engine.ttsLoad(
      voicePackPath: voicePackPath,
      lang: language,
    );
    final speakCode = loadCode == 0 ? engine.ttsSpeak(text) : loadCode;

    setState(() {
      _actionStatus = 'Speak request: voice=$voicePackPath '
          '(gender=${profile.ttsVoiceGender}), load=$loadCode, speak=$speakCode';
    });
  }

  void _clearEventStream() {
    setState(() {
      _eventLines.clear();
      _tokenStream = '';
      _lastAssistantResponse = '';
      _actionStatus = 'Cleared event stream.';
    });
  }

  void _runEngineAction(String label, int Function() action) {
    final code = action();
    setState(() {
      _actionStatus = '$label -> code=$code';
    });
  }

  String _formatTimestamp(int timestampMs) {
    if (timestampMs <= 0) {
      return '--';
    }
    final time = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    return '${time.year}-$month-$day $hh:$mm';
  }

  String _sourceTypeLabel(SharedKnowledgeSourceType sourceType) {
    switch (sourceType) {
      case SharedKnowledgeSourceType.website:
        return 'Website';
      case SharedKnowledgeSourceType.pdf:
        return 'PDF';
      case SharedKnowledgeSourceType.image:
        return 'Image';
      case SharedKnowledgeSourceType.video:
        return 'Video';
      case SharedKnowledgeSourceType.text:
        return 'Text';
      case SharedKnowledgeSourceType.file:
        return 'File';
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profileController.activeProfile;
    final allProfiles = _profileController.profiles;

    if (profile == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('No profile found.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () {
                  Navigator.of(context)
                      .pushReplacementNamed(PaRoutes.onboarding);
                },
                child: const Text('Create Profile'),
              ),
            ],
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Settings'),
          actions: [
            IconButton(
              onPressed: () {
                Navigator.of(context).pushReplacementNamed(PaRoutes.chat);
              },
              icon: const Icon(Icons.chat_bubble_outline),
              tooltip: 'Back to Chat',
            ),
            IconButton(
              onPressed: () {
                Navigator.of(context).pushNamed(PaRoutes.onboarding);
              },
              icon: const Icon(Icons.person_add),
              tooltip: 'Add profile',
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Profile'),
              Tab(text: 'Runtime'),
              Tab(text: 'Memory'),
              Tab(text: 'Tools'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_actionStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(_actionStatus),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _buildProfileTab(context, profile, allProfiles),
                  _buildRuntimeTab(context),
                  _buildMemoryTab(context, profile),
                  _buildToolsTab(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileTab(
    BuildContext context,
    PaProfileSettings profile,
    List<PaProfileSettings> allProfiles,
  ) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          initialValue: profile.profileId,
          items: allProfiles
              .map(
                (item) => DropdownMenuItem<String>(
                  value: item.profileId,
                  child: Text(item.displayName),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value == null) {
              return;
            }
            _profileController.switchProfile(value);
          },
          decoration: const InputDecoration(
            labelText: 'Active profile',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          value: profile.adultModeEnabled,
          onChanged: _profileController.updateAdultMode,
          title: const Text('Adult mode'),
          subtitle: const Text('Allow explicit consensual 18+ content.'),
        ),
        SwitchListTile(
          value: profile.learningEnabled,
          onChanged: _profileController.updateLearningEnabled,
          title: const Text('Learning enabled'),
          subtitle: const Text('Learn from conversations and corrections.'),
        ),
        SwitchListTile(
          value: profile.autoSpeakResponses,
          onChanged: _profileController.updateAutoSpeakResponses,
          title: const Text('Auto-speak assistant replies'),
          subtitle: const Text('Read replies aloud after generation.'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: profile.ttsVoiceGender,
          items: PaProfileSettings.supportedTtsVoiceGenders
              .map(
                (voiceGender) => DropdownMenuItem<String>(
                  value: voiceGender,
                  child: Text(
                    PaProfileSettings.ttsVoiceGenderLabel(voiceGender),
                  ),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value == null) {
              return;
            }
            _profileController.updateTtsVoiceGender(value);
          },
          decoration: const InputDecoration(
            labelText: 'Voice profile',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Used by auto-speak/live view narration. Place matching voice packs like `voice-pack-en-female.onnx` or `voice-pack-en-male.onnx`.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: profile.preferredLanguage,
          items: const [
            DropdownMenuItem<String>(
              value: 'en',
              child: Text('English (en)'),
            ),
            DropdownMenuItem<String>(
              value: 'hi',
              child: Text('Hindi (hi)'),
            ),
            DropdownMenuItem<String>(
              value: 'te',
              child: Text('Telugu (te)'),
            ),
          ],
          onChanged: (value) {
            if (value == null) {
              return;
            }
            _profileController.updatePreferredLanguage(value);
          },
          decoration: const InputDecoration(
            labelText: 'Preferred response language',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Used for text replies when language is ambiguous (for example, English-script prompts).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: profile.uiScalePreset,
          items: PaProfileSettings.supportedUiScalePresets
              .map(
                (preset) => DropdownMenuItem<String>(
                  value: preset,
                  child: Text(PaProfileSettings.uiScaleLabel(preset)),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value == null) {
              return;
            }
            _profileController.updateUiScalePreset(value);
          },
          decoration: const InputDecoration(
            labelText: 'Display size',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Controls icon and font sizing across the app (Small, Medium, Large).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: profile.wakewordMode,
          items: PaWakewordMode.all
              .map(
                (mode) => DropdownMenuItem<int>(
                  value: mode,
                  child: Text(PaWakewordMode.label(mode)),
                ),
              )
              .toList(growable: false),
          onChanged: (value) {
            if (value == null) {
              return;
            }
            _profileController.updateWakewordMode(value);
          },
          decoration: const InputDecoration(
            labelText: 'Wake word mode',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _instructionsController,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: 'Custom system instructions',
            hintText: 'Set persona, tone, and behavior details.',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: ElevatedButton(
                onPressed: () {
                  _profileController.updateCustomInstructions(
                    _instructionsController.text,
                  );
                },
                child: const Text('Save Instructions'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  _instructionsController.clear();
                  _profileController.updateCustomInstructions('');
                },
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_profileController.statusMessage),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'Profile Knowledge',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              onPressed: () {
                unawaited(_refreshMemoryTimeline());
                unawaited(_refreshProfileKnowledge());
              },
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh profile knowledge',
            ),
          ],
        ),
        Text(
          'Conversation memory + live view learning saved for this profile.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (_profileKnowledgeLoading || _memoryLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Center(child: CircularProgressIndicator()),
          ),
        Card(
          child: ExpansionTile(
            title: Text('Conversation Memory (${_memoryRows.length})'),
            subtitle:
                const Text('Learnt trigger-response pairs from conversations'),
            children: _memoryRows.isEmpty
                ? const [
                    ListTile(
                      title: Text('No conversation memory saved yet.'),
                    ),
                  ]
                : _memoryRows
                    .map(
                      (row) => ListTile(
                        leading: const Icon(Icons.chat_bubble_outline),
                        title: Text(
                          row.experience.userText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          'Reply: ${row.experience.assistantText}\n'
                          '${_formatTimestamp(row.experience.timestampMs)}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: true,
                      ),
                    )
                    .toList(growable: false),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: ExpansionTile(
            title: Text('Shared Knowledge (${_sharedKnowledgeEntries.length})'),
            subtitle: const Text(
              'Knowledge learned from conversation uploads and shares',
            ),
            children: _sharedKnowledgeEntries.isEmpty
                ? const [
                    ListTile(
                      title: Text('No shared knowledge saved yet.'),
                    ),
                  ]
                : _sharedKnowledgeEntries
                    .map(
                      (entry) => ListTile(
                        leading: const Icon(Icons.auto_stories_outlined),
                        title: Text(
                          entry.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_sourceTypeLabel(entry.sourceType)} | '
                          '${_formatTimestamp(entry.createdAtMs)}\n'
                          '${entry.summary}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: true,
                      ),
                    )
                    .toList(growable: false),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: ExpansionTile(
            title:
                Text('Live View Knowledge (${_visionKnowledgeEntries.length})'),
            subtitle: const Text('Objects/regions learned through camera view'),
            children: _visionKnowledgeEntries.isEmpty
                ? const [
                    ListTile(
                      title: Text('No live view knowledge saved yet.'),
                    ),
                  ]
                : _visionKnowledgeEntries
                    .map(
                      (item) => ListTile(
                        leading: const Icon(Icons.visibility_outlined),
                        title: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_formatTimestamp(item.taughtAtMs)}\n'
                          'Region radius: ${item.region.radiusNorm.toStringAsFixed(2)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: false,
                      ),
                    )
                    .toList(growable: false),
          ),
        ),
      ],
    );
  }

  Widget _buildRuntimeTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Runtime Configuration',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _wakewordSensitivityController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Wakeword sensitivity (0.05 to 1.0)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _llmModelPathController,
          decoration: const InputDecoration(
            labelText: 'LLM model path',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _llmThreadsController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'LLM threads',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _llmContextController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'LLM context',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _sttModelPathController,
          decoration: const InputDecoration(
            labelText: 'STT model path',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Offline Whisper CLI: use `whisper-cli:/absolute/path/to/model.bin`.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _sttThreadsController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'STT threads',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _wakewordBackendController,
          decoration: const InputDecoration(
            labelText: 'Wakeword backend ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _sttBackendController,
          decoration: const InputDecoration(
            labelText: 'STT backend ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _llmBackendController,
          decoration: const InputDecoration(
            labelText: 'LLM backend ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _ttsBackendController,
          decoration: const InputDecoration(
            labelText: 'TTS backend ID',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Offline Piper CLI uses local voice files like `voice-pack-en-female.onnx`, `voice-pack-en-male.onnx` (and fallback `voice-pack-en.onnx`).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: _saveRuntimeConfig,
          child: const Text('Save Runtime Config'),
        ),
      ],
    );
  }

  Widget _buildMemoryTab(BuildContext context, PaProfileSettings profile) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Text(
              'Memory Timeline',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            IconButton(
              onPressed: () {
                unawaited(_refreshMemoryTimeline());
              },
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh',
            ),
          ],
        ),
        Text(
          'Entries: ${_memoryRows.length}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (!profile.learningEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Learning is currently off. New memory entries will not be retained until enabled.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          controller: _memoryUserController,
          decoration: const InputDecoration(
            labelText: 'When user says',
            hintText: 'Example: hi',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _memoryAssistantController,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Assistant should respond',
            hintText: 'Example: Hello boss',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _memoryLanguageController,
                decoration: const InputDecoration(
                  labelText: 'Language',
                  hintText: 'en',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: _memoryFeedback,
                items: const [-2, -1, 0, 1, 2]
                    .map(
                      (value) => DropdownMenuItem<int>(
                        value: value,
                        child: Text('Feedback $value'),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _memoryFeedback = value;
                  });
                },
                decoration: const InputDecoration(
                  labelText: 'Weight',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ElevatedButton.icon(
          onPressed: _addMemoryEntry,
          icon: const Icon(Icons.add),
          label: const Text('Add Memory Entry'),
        ),
        const SizedBox(height: 16),
        if (_memoryLoading) const Center(child: CircularProgressIndicator()),
        if (!_memoryLoading && _memoryRows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('No memory entries yet.'),
            ),
          ),
        ..._memoryRows.map(
          (row) {
            final experience = row.experience;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'If user says: ${experience.userText}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text('Reply: ${experience.assistantText}'),
                    const SizedBox(height: 6),
                    Text(
                      'Lang: ${experience.language} • Feedback: ${experience.userFeedback} • ${_formatTimestamp(experience.timestampMs)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _editMemoryEntry(row),
                          icon: const Icon(Icons.edit, size: 16),
                          label: const Text('Edit'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () => _deleteMemoryEntry(row),
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildToolsTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Engine Tools',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'Use these controls for wakeword/audio/transcription/testing.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ElevatedButton(
                onPressed: _startWakeword, child: const Text('Wakeword Start')),
            ElevatedButton(
                onPressed: _stopWakeword, child: const Text('Wakeword Stop')),
            ElevatedButton(
                onPressed: _startListening,
                child: const Text('Start Listening')),
            ElevatedButton(
                onPressed: _stopListening, child: const Text('Stop Listening')),
            ElevatedButton(
                onPressed: _transcribe, child: const Text('Transcribe')),
            ElevatedButton(onPressed: _speak, child: const Text('Speak')),
            OutlinedButton(
                onPressed: _interrupt, child: const Text('Interrupt')),
            OutlinedButton(
              onPressed: _triggerWakewordForTest,
              child: const Text('Test Wakeword'),
            ),
            OutlinedButton(
              onPressed: _injectTestAudioBurst,
              child: const Text('Inject Test Audio'),
            ),
            OutlinedButton(
              onPressed: _importKnowledgeFile,
              child: const Text('Import Knowledge'),
            ),
            OutlinedButton(
              onPressed: _clearImportedKnowledge,
              child: const Text('Clear Knowledge'),
            ),
            OutlinedButton(
                onPressed: _clearEventStream,
                child: const Text('Clear Events')),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ttsController,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Speak text (for TTS)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _knowledgePathController,
          minLines: 1,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Knowledge file path (external import)',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Last transcript ($_lastLanguage): '
              '${_lastTranscript.isEmpty ? '(empty)' : _lastTranscript}',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Token stream: ${_tokenStream.isEmpty ? '(empty)' : _tokenStream}',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Assistant final: ${_lastAssistantResponse.isEmpty ? '(empty)' : _lastAssistantResponse}',
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'Event stream',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Container(
          height: 260,
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(8),
          ),
          child: _eventLines.isEmpty
              ? const Center(child: Text('No events yet.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: _eventLines.length,
                  itemBuilder: (context, index) => Text(_eventLines[index]),
                  separatorBuilder: (_, __) => const Divider(height: 12),
                ),
        ),
      ],
    );
  }
}
