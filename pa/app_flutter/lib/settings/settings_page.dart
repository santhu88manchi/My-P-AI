import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/models/pa_event.dart';
import '../core/services/pa_engine.dart';
import '../profiles/profile_controller.dart';
import '../profiles/profile_settings.dart';
import '../routes.dart';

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

  PaEngine? _engine;
  StreamSubscription<PaEvent>? _eventSub;

  String? _boundProfileId;
  String _actionStatus = '';
  String _tokenStream = '';
  String _lastTranscript = '';
  String _lastLanguage = 'en';
  String _lastAssistantResponse = '';

  final List<String> _eventLines = <String>[];

  @override
  void initState() {
    super.initState();
    _profileController.addListener(_onProfileUpdate);
    _syncInstructions();
    _bindEngine();
  }

  @override
  void dispose() {
    _profileController.removeListener(_onProfileUpdate);
    _eventSub?.cancel();
    _instructionsController.dispose();
    _ttsController.dispose();
    _knowledgePathController.dispose();
    super.dispose();
  }

  void _onProfileUpdate() {
    _syncInstructions();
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

    final loadCode = engine.ttsLoad(
      voicePackPath: 'voice-pack-$_lastLanguage.onnx',
      lang: _lastLanguage,
    );
    final speakCode = loadCode == 0 ? engine.ttsSpeak(text) : loadCode;

    setState(() {
      _actionStatus = 'Speak request: load=$loadCode, speak=$speakCode';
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

    return Scaffold(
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
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Profile Configuration',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: profile.profileId,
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
            onChanged: (value) {
              _profileController.updateAdultMode(value);
            },
            title: const Text('Adult mode'),
            subtitle: const Text('Allow explicit consensual 18+ content.'),
          ),
          SwitchListTile(
            value: profile.learningEnabled,
            onChanged: (value) {
              _profileController.updateLearningEnabled(value);
            },
            title: const Text('Learning enabled'),
            subtitle: const Text('Learn from conversations and corrections.'),
          ),
          DropdownButtonFormField<int>(
            value: profile.wakewordMode,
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
          const SizedBox(height: 20),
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
                  onPressed: _startWakeword,
                  child: const Text('Wakeword Start')),
              ElevatedButton(
                  onPressed: _stopWakeword, child: const Text('Wakeword Stop')),
              ElevatedButton(
                  onPressed: _startListening,
                  child: const Text('Start Listening')),
              ElevatedButton(
                  onPressed: _stopListening,
                  child: const Text('Stop Listening')),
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
              child: Text(_actionStatus.isEmpty
                  ? 'No engine action run yet.'
                  : _actionStatus),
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
      ),
    );
  }
}
