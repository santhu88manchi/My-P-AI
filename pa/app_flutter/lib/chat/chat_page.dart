import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../core/models/pa_event.dart';
import '../core/services/pa_engine.dart';
import '../core/state_machine/pa_state.dart';
import '../knowledge/shared_knowledge_ingestion_service.dart';
import '../knowledge/shared_knowledge_store.dart';
import '../profiles/profile_controller.dart';
import '../profiles/profile_settings.dart';
import '../routes.dart';
import '../vision/live_scene_analyzer.dart';
import '../vision/vision_memory_store.dart';
import 'chat_history_store.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _controller = PaProfileController.instance;
  final _historyStore = PaChatHistoryStore.instance;
  final _sharedKnowledgeStore = SharedKnowledgeStore.instance;
  final _sharedKnowledgeIngestion = SharedKnowledgeIngestionService();
  final _visionMemoryStore = VisionMemoryStore.instance;

  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  PaEngine? _engine;
  StreamSubscription<PaEvent>? _eventSub;
  Timer? _saveTimer;
  Timer? _tokenUiFlushTimer;
  Timer? _visionNarrationTimer;
  CameraController? _cameraController;
  CameraDescription? _activeVisionCamera;
  CameraLensDirection _visionLensDirection = CameraLensDirection.back;
  FaceDetector? _faceDetector;
  ObjectDetector? _objectDetector;
  final LiveSceneAnalyzer _liveSceneAnalyzer = LiveSceneAnalyzer();
  final List<SharedKnowledgeEntry> _sharedKnowledgeEntries =
      <SharedKnowledgeEntry>[];

  final List<PaChatEntry> _messages = <PaChatEntry>[];
  final StringBuffer _pendingTokenBuffer = StringBuffer();

  String _actionStatus = '';
  String _tokenStream = '';
  String _lastLanguage = 'en';
  String _lastTranscript = '';
  String _lastAssistantResponse = '';
  bool _isVoiceListening = false;
  bool _showVisionPanel = false;
  bool _isVisionStarting = false;
  bool _isVisionRunning = false;
  bool _visionAutoSpeakEnabled = true;
  bool _isAnalyzingFrame = false;
  bool _isDetectingFaces = false;
  bool _isDetectingObjects = false;
  int _lastVisionAnalysisAtMs = 0;
  int _lastVisionSpokenAtMs = 0;
  int _lastVisionRecognitionAtMs = 0;
  int _lastFaceDetectionAtMs = 0;
  int _lastObjectDetectionAtMs = 0;
  int _lastVisualCueAtMs = 0;
  int _latestHumanCount = 0;
  List<Rect> _latestFaceBoxesNorm = const <Rect>[];
  String _lastSpokenVisionSummary = '';
  String _pendingVisionNarration = '';
  String _pendingVisionNarrationLanguage = 'en';
  bool _resumeVisionWhenForegrounded = false;
  LiveSceneObservation? _latestSceneObservation;
  LumaFrameSnapshot? _latestLumaFrame;
  LearnedVisionMatch? _latestVisionMatch;
  LiveVisualCue? _latestVisualCue;
  List<_VisionRecognitionBox> _objectDetectionBoxes =
      const <_VisionRecognitionBox>[];
  List<_VisionRecognitionBox> _visionRecognitionBoxes =
      const <_VisionRecognitionBox>[];
  final List<LearnedVisionItem> _learnedVisionItems = <LearnedVisionItem>[];
  VisionSelectionRegion? _selectedVisionRegion;
  List<Offset> _selectionStroke = const <Offset>[];
  String _visionStatus = '';

  int _perfTurns = 0;
  int _perfErrors = 0;
  int _perfAvgFirstTokenMs = 0;
  int _perfAvgTotalMs = 0;
  int? _requestStartedAtMs;
  int? _firstTokenLatencyMs;
  String? _loadedTtsVoicePackPath;
  FlutterTts? _systemTts;
  bool _systemTtsConfigured = false;
  bool _systemTtsSpeaking = false;

  String? _historyProfileId;
  bool _historyLoaded = false;
  bool _isGenerating = false;
  int? _pendingAssistantIndex;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onProfileChanged);
    _bindEngine();
    _loadHistoryForActiveProfile();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onProfileChanged);
    _eventSub?.cancel();
    _saveTimer?.cancel();
    _tokenUiFlushTimer?.cancel();
    _visionNarrationTimer?.cancel();
    _disposeVisionCamera();
    unawaited(_disposeFaceDetector());
    unawaited(_disposeObjectDetector());
    unawaited(_systemTts?.stop() ?? Future<void>.value());
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_resumeVisionWhenForegrounded &&
          _showVisionPanel &&
          !_isVisionRunning &&
          !_isVisionStarting) {
        _resumeVisionWhenForegrounded = false;
        unawaited(_startLiveVision());
      }
      return;
    }

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _resumeVisionWhenForegrounded = _showVisionPanel;
      if (_isVisionRunning || _isVisionStarting) {
        unawaited(_stopLiveVision(updateStatus: false));
      }
    }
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

  void _disposeVisionCamera() {
    final cameraController = _cameraController;
    _cameraController = null;
    _activeVisionCamera = null;
    _isVisionRunning = false;
    _isVisionStarting = false;
    _isAnalyzingFrame = false;
    _isDetectingFaces = false;
    _isDetectingObjects = false;
    _lastVisionAnalysisAtMs = 0;
    _lastVisionSpokenAtMs = 0;
    _lastVisionRecognitionAtMs = 0;
    _lastFaceDetectionAtMs = 0;
    _lastObjectDetectionAtMs = 0;
    _lastVisualCueAtMs = 0;
    _latestHumanCount = 0;
    _latestFaceBoxesNorm = const <Rect>[];
    _lastSpokenVisionSummary = '';
    _latestSceneObservation = null;
    _latestLumaFrame = null;
    _latestVisionMatch = null;
    _latestVisualCue = null;
    _objectDetectionBoxes = const <_VisionRecognitionBox>[];
    _visionRecognitionBoxes = const <_VisionRecognitionBox>[];
    _selectionStroke = const <Offset>[];
    _selectedVisionRegion = null;
    _liveSceneAnalyzer.reset();
    if (cameraController != null) {
      unawaited(cameraController.dispose());
    }
  }

  Future<void> _disposeFaceDetector() async {
    final detector = _faceDetector;
    _faceDetector = null;
    if (detector == null) {
      return;
    }
    try {
      await detector.close();
    } catch (_) {}
  }

  Future<void> _toggleVisionPanel() async {
    final shouldShow = !_showVisionPanel;
    setState(() {
      _showVisionPanel = shouldShow;
      if (!shouldShow) {
        _resumeVisionWhenForegrounded = false;
      }
      if (shouldShow && _visionStatus.isEmpty) {
        _visionStatus = LiveSceneNarrator.warmupMessage(
            _controller.activeProfile?.preferredLanguage ?? _lastLanguage);
      }
    });

    if (shouldShow) {
      await _startLiveVision();
    } else {
      await _stopLiveVision(updateStatus: false);
    }
  }

  Future<void> _disposeObjectDetector() async {
    final detector = _objectDetector;
    _objectDetector = null;
    if (detector == null) {
      return;
    }
    try {
      await detector.close();
    } catch (_) {}
  }

  Future<void> _startLiveVision() async {
    if (_isVisionRunning || _isVisionStarting) {
      return;
    }

    setState(() {
      _isVisionStarting = true;
      _visionStatus = LiveSceneNarrator.warmupMessage(
          _controller.activeProfile?.preferredLanguage ?? _lastLanguage);
    });

    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) {
          return;
        }
        setState(() {
          _isVisionStarting = false;
          _isVisionRunning = false;
          _visionStatus = 'No camera device found.';
        });
        return;
      }

      final preferredCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == _visionLensDirection,
        orElse: () => cameras.first,
      );
      controller = CameraController(
        preferredCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      await controller.startImageStream(_onVisionFrame);

      if (!mounted) {
        await controller.dispose();
        return;
      }

      final previous = _cameraController;
      _cameraController = controller;
      _activeVisionCamera = preferredCamera;
      if (previous != null) {
        await previous.dispose();
      }

      setState(() {
        _isVisionStarting = false;
        _isVisionRunning = true;
        _resumeVisionWhenForegrounded = false;
        _lastVisionSpokenAtMs = 0;
        _lastSpokenVisionSummary = '';
        _pendingVisionNarration = '';
        _lastFaceDetectionAtMs = 0;
        _lastObjectDetectionAtMs = 0;
        _lastVisualCueAtMs = 0;
        _latestHumanCount = 0;
        _latestFaceBoxesNorm = const <Rect>[];
        _latestVisualCue = null;
        _objectDetectionBoxes = const <_VisionRecognitionBox>[];
        _visionRecognitionBoxes = const <_VisionRecognitionBox>[];
        _visionStatus = LiveSceneNarrator.warmupMessage(
            _controller.activeProfile?.preferredLanguage ?? _lastLanguage);
      });
    } on CameraException catch (error) {
      if (controller != null) {
        await controller.dispose();
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _isVisionStarting = false;
        _isVisionRunning = false;
        _visionStatus =
            'Camera start failed: ${error.description ?? error.code}';
      });
    } catch (error) {
      if (controller != null) {
        await controller.dispose();
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _isVisionStarting = false;
        _isVisionRunning = false;
        _visionStatus = 'Camera start failed: $error';
      });
    }
  }

  Future<void> _toggleVisionCameraFacing() async {
    if (_isVisionStarting) {
      return;
    }

    final nextDirection = _visionLensDirection == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    final wasRunning = _isVisionRunning;

    setState(() {
      _visionLensDirection = nextDirection;
      if (wasRunning) {
        _visionStatus = nextDirection == CameraLensDirection.front
            ? 'Switching to front camera...'
            : 'Switching to rear camera...';
      } else {
        _visionStatus = nextDirection == CameraLensDirection.front
            ? 'Front camera selected. Tap Start camera.'
            : 'Rear camera selected. Tap Start camera.';
      }
    });

    if (!wasRunning) {
      return;
    }

    await _stopLiveVision(updateStatus: false);
    await _startLiveVision();
  }

  Future<void> _stopLiveVision({bool updateStatus = true}) async {
    final cameraController = _cameraController;
    if (mounted) {
      setState(() {
        _cameraController = null;
        _activeVisionCamera = null;
        _isVisionRunning = false;
        _isVisionStarting = false;
        _isAnalyzingFrame = false;
        _isDetectingFaces = false;
        _isDetectingObjects = false;
        _latestSceneObservation = null;
        _latestLumaFrame = null;
        _latestVisionMatch = null;
        _latestVisualCue = null;
        _latestHumanCount = 0;
        _latestFaceBoxesNorm = const <Rect>[];
        _objectDetectionBoxes = const <_VisionRecognitionBox>[];
        _visionRecognitionBoxes = const <_VisionRecognitionBox>[];
        _selectedVisionRegion = null;
        _selectionStroke = const <Offset>[];
        _lastVisionRecognitionAtMs = 0;
        _lastFaceDetectionAtMs = 0;
        _lastObjectDetectionAtMs = 0;
        _lastVisualCueAtMs = 0;
        _lastSpokenVisionSummary = '';
        _pendingVisionNarration = '';
        _lastVisionSpokenAtMs = 0;
        _visionNarrationTimer?.cancel();
        _visionNarrationTimer = null;
        if (updateStatus) {
          _visionStatus = LiveSceneNarrator.cameraOffMessage(
            _controller.activeProfile?.preferredLanguage ?? _lastLanguage,
          );
        }
      });
    } else {
      _cameraController = null;
      _activeVisionCamera = null;
      _isVisionRunning = false;
      _isVisionStarting = false;
      _isAnalyzingFrame = false;
      _isDetectingFaces = false;
      _isDetectingObjects = false;
      _latestSceneObservation = null;
      _latestLumaFrame = null;
      _latestVisionMatch = null;
      _latestVisualCue = null;
      _latestHumanCount = 0;
      _latestFaceBoxesNorm = const <Rect>[];
      _objectDetectionBoxes = const <_VisionRecognitionBox>[];
      _visionRecognitionBoxes = const <_VisionRecognitionBox>[];
      _selectedVisionRegion = null;
      _selectionStroke = const <Offset>[];
      _lastVisionRecognitionAtMs = 0;
      _lastFaceDetectionAtMs = 0;
      _lastObjectDetectionAtMs = 0;
      _lastVisualCueAtMs = 0;
      _lastSpokenVisionSummary = '';
      _pendingVisionNarration = '';
      _lastVisionSpokenAtMs = 0;
      _visionNarrationTimer?.cancel();
      _visionNarrationTimer = null;
    }
    _liveSceneAnalyzer.reset();
    unawaited(_systemTts?.stop() ?? Future<void>.value());

    if (cameraController == null) {
      return;
    }

    if (cameraController.value.isStreamingImages) {
      try {
        await cameraController.stopImageStream();
      } catch (_) {}
    }
    await cameraController.dispose();
  }

  void _onVisionFrame(CameraImage image) {
    if (!mounted || !_isVisionRunning) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_isAnalyzingFrame || nowMs - _lastVisionAnalysisAtMs < 750) {
      return;
    }

    _isAnalyzingFrame = true;
    _lastVisionAnalysisAtMs = nowMs;
    try {
      final frame = _liveSceneAnalyzer.captureLumaFrame(image);
      if (frame == null) {
        return;
      }
      _latestLumaFrame = frame;
      final observation = _liveSceneAnalyzer.analyzeFrame(frame);
      final observationWithHumans = _withHumanCount(
        observation,
        _latestHumanCount,
      );
      final language =
          _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
      LiveVisualCue? visualCue = _latestVisualCue;
      if (nowMs - _lastVisualCueAtMs >= 1200 ||
          (_selectedVisionRegion != null && visualCue == null)) {
        _lastVisualCueAtMs = nowMs;
        visualCue = _liveSceneAnalyzer.analyzeVisualCue(
          image: image,
          selectedRegion: _selectedVisionRegion,
        );
      }
      LearnedVisionMatch? recognition;
      if (_learnedVisionItems.isNotEmpty &&
          nowMs - _lastVisionRecognitionAtMs >= 1200) {
        _lastVisionRecognitionAtMs = nowMs;
        recognition = _liveSceneAnalyzer.recognizeFromLumaFrame(
          frame: frame,
          taughtItems: _learnedVisionItems,
        );
      } else {
        recognition = _latestVisionMatch;
      }
      final summary = LiveSceneNarrator.describe(
        observation: observationWithHumans,
        languageCode: language,
        recognizedItem: recognition,
        visualCue: visualCue,
        humanCount: _latestHumanCount,
      );

      if (mounted) {
        setState(() {
          _latestSceneObservation = observationWithHumans;
          _latestVisionMatch = recognition;
          _latestVisualCue = visualCue;
          _rebuildVisionRecognitionBoxes();
          if (summary != _visionStatus) {
            _visionStatus = summary;
          }
        });
      } else {
        _latestSceneObservation = observationWithHumans;
        _latestVisionMatch = recognition;
        _latestVisualCue = visualCue;
        _rebuildVisionRecognitionBoxes();
      }

      if (_visionAutoSpeakEnabled &&
          summary != _lastSpokenVisionSummary &&
          nowMs - _lastVisionSpokenAtMs >= 5000) {
        _queueVisionNarration(summary, languageCode: language);
      }
      _scheduleObjectDetection(image, nowMs);
      _scheduleHumanDetection(image, nowMs);
    } finally {
      _isAnalyzingFrame = false;
    }
  }

  LiveSceneObservation _withHumanCount(
    LiveSceneObservation observation,
    int humanCount,
  ) {
    return LiveSceneObservation(
      brightness: observation.brightness,
      motion: observation.motion,
      averageLuma: observation.averageLuma,
      motionScore: observation.motionScore,
      humanCount: humanCount.clamp(0, 20),
      timestampMs: observation.timestampMs,
    );
  }

  void _rebuildVisionRecognitionBoxes() {
    final boxes = <_VisionRecognitionBox>[
      ..._objectDetectionBoxes,
    ];
    for (final faceRect in _latestFaceBoxesNorm) {
      boxes.add(
        _VisionRecognitionBox(
          rectNorm: faceRect,
          label: 'Person',
          strokeColor: const Color(0xFF7C4DFF),
          fillColor: const Color(0x337C4DFF),
        ),
      );
    }
    final match = _latestVisionMatch;
    if (match != null) {
      boxes.add(
        _VisionRecognitionBox(
          rectNorm: _regionToRectNorm(match.item.region),
          label:
              '${match.item.label} ${(match.confidence * 100).round().clamp(0, 100)}%',
          strokeColor: const Color(0xFF00C853),
          fillColor: const Color(0x3300C853),
        ),
      );
    }
    _visionRecognitionBoxes = boxes.take(12).toList(growable: false);
  }

  Rect _regionToRectNorm(VisionSelectionRegion region) {
    final radius = region.radiusNorm.clamp(0.02, 0.48).toDouble();
    final centerX = region.centerXNorm.clamp(0.0, 1.0).toDouble();
    final centerY = region.centerYNorm.clamp(0.0, 1.0).toDouble();
    final left = (centerX - radius).clamp(0.0, 1.0).toDouble();
    final top = (centerY - radius).clamp(0.0, 1.0).toDouble();
    final right = (centerX + radius).clamp(0.0, 1.0).toDouble();
    final bottom = (centerY + radius).clamp(0.0, 1.0).toDouble();
    return Rect.fromLTRB(left, top, right, bottom);
  }

  VisionSelectionRegion _regionFromRectNorm(Rect rectNorm) {
    final left = rectNorm.left.clamp(0.0, 1.0).toDouble();
    final top = rectNorm.top.clamp(0.0, 1.0).toDouble();
    final right = rectNorm.right.clamp(0.0, 1.0).toDouble();
    final bottom = rectNorm.bottom.clamp(0.0, 1.0).toDouble();
    final centerX = ((left + right) / 2).clamp(0.0, 1.0).toDouble();
    final centerY = ((top + bottom) / 2).clamp(0.0, 1.0).toDouble();
    final radius =
        (math.max(right - left, bottom - top) / 2).clamp(0.02, 0.48).toDouble();
    return VisionSelectionRegion(
      centerXNorm: centerX,
      centerYNorm: centerY,
      radiusNorm: radius,
    );
  }

  Rect? _normalizeRectToPreview({
    required Rect rect,
    required int imageWidth,
    required int imageHeight,
    required CameraDescription camera,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) {
      return null;
    }
    final rotated =
        camera.sensorOrientation == 90 || camera.sensorOrientation == 270;
    final sourceWidth =
        rotated ? imageHeight.toDouble() : imageWidth.toDouble();
    final sourceHeight =
        rotated ? imageWidth.toDouble() : imageHeight.toDouble();
    if (sourceWidth <= 0 || sourceHeight <= 0) {
      return null;
    }

    var left = (rect.left / sourceWidth).clamp(0.0, 1.0).toDouble();
    var top = (rect.top / sourceHeight).clamp(0.0, 1.0).toDouble();
    var right = (rect.right / sourceWidth).clamp(0.0, 1.0).toDouble();
    var bottom = (rect.bottom / sourceHeight).clamp(0.0, 1.0).toDouble();

    if (camera.lensDirection == CameraLensDirection.front) {
      final mirroredLeft = (1.0 - right).clamp(0.0, 1.0).toDouble();
      final mirroredRight = (1.0 - left).clamp(0.0, 1.0).toDouble();
      left = mirroredLeft;
      right = mirroredRight;
    }

    if (right <= left || bottom <= top) {
      return null;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  List<_VisionRecognitionBox> _buildObjectDetectionBoxes({
    required List<DetectedObject> objects,
    required CameraImage image,
    required CameraDescription camera,
  }) {
    final boxes = <_VisionRecognitionBox>[];
    for (final object in objects) {
      final rectNorm = _normalizeRectToPreview(
        rect: object.boundingBox,
        imageWidth: image.width,
        imageHeight: image.height,
        camera: camera,
      );
      if (rectNorm == null) {
        continue;
      }
      final label =
          object.labels.isNotEmpty ? object.labels.first.text.trim() : 'Object';
      final normalizedLabel = label.isEmpty ? 'Object' : label;
      final confidence = object.labels.isNotEmpty
          ? object.labels.first.confidence.clamp(0.0, 1.0)
          : null;
      final confidenceSuffix = confidence == null
          ? ''
          : ' ${(confidence * 100).round().clamp(0, 100)}%';
      boxes.add(
        _VisionRecognitionBox(
          rectNorm: rectNorm,
          label: '$normalizedLabel$confidenceSuffix',
          strokeColor: const Color(0xFFF9A825),
          fillColor: const Color(0x33F9A825),
        ),
      );
      if (boxes.length >= 10) {
        break;
      }
    }
    return boxes;
  }

  void _scheduleObjectDetection(CameraImage image, int nowMs) {
    final activeCamera = _activeVisionCamera;
    if (!_isVisionRunning ||
        _isDetectingObjects ||
        activeCamera == null ||
        nowMs - _lastObjectDetectionAtMs < 1200) {
      return;
    }

    _isDetectingObjects = true;
    _lastObjectDetectionAtMs = nowMs;

    unawaited(() async {
      try {
        final detector = _objectDetector ??= ObjectDetector(
          options: ObjectDetectorOptions(
            mode: DetectionMode.stream,
            classifyObjects: true,
            multipleObjects: true,
          ),
        );
        final inputImage = _cameraImageToInputImage(image, activeCamera);
        if (inputImage == null) {
          return;
        }

        final objects = await detector.processImage(inputImage);
        final objectBoxes = _buildObjectDetectionBoxes(
          objects: objects,
          image: image,
          camera: activeCamera,
        );

        if (!mounted || !_isVisionRunning) {
          return;
        }

        setState(() {
          _objectDetectionBoxes = objectBoxes;
          _rebuildVisionRecognitionBoxes();
        });
      } catch (_) {
        // Keep the live camera loop resilient if object detection fails.
      } finally {
        _isDetectingObjects = false;
      }
    }());
  }

  void _scheduleHumanDetection(CameraImage image, int nowMs) {
    final activeCamera = _activeVisionCamera;
    if (!_isVisionRunning ||
        _isDetectingFaces ||
        activeCamera == null ||
        nowMs - _lastFaceDetectionAtMs < 1500) {
      return;
    }
    _isDetectingFaces = true;
    _lastFaceDetectionAtMs = nowMs;

    unawaited(() async {
      try {
        final detector = _faceDetector ??= FaceDetector(
          options: FaceDetectorOptions(
            performanceMode: FaceDetectorMode.fast,
            minFaceSize: 0.08,
            enableContours: false,
            enableLandmarks: false,
            enableTracking: false,
            enableClassification: false,
          ),
        );
        final inputImage = _cameraImageToInputImage(image, activeCamera);
        if (inputImage == null) {
          return;
        }

        final faces = await detector.processImage(inputImage);
        final count = faces.length;
        final faceBoxes = <Rect>[];
        for (final face in faces) {
          final rectNorm = _normalizeRectToPreview(
            rect: face.boundingBox,
            imageWidth: image.width,
            imageHeight: image.height,
            camera: activeCamera,
          );
          if (rectNorm != null) {
            faceBoxes.add(rectNorm);
          }
        }
        if (!mounted || !_isVisionRunning) {
          return;
        }

        final language =
            _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
        final observation = _latestSceneObservation;
        final recognition = _latestVisionMatch;
        if (observation == null) {
          setState(() {
            _latestHumanCount = count;
            _latestFaceBoxesNorm = faceBoxes;
            _rebuildVisionRecognitionBoxes();
          });
          return;
        }

        final mergedObservation = _withHumanCount(observation, count);
        final summary = LiveSceneNarrator.describe(
          observation: mergedObservation,
          languageCode: language,
          recognizedItem: recognition,
          visualCue: _latestVisualCue,
          humanCount: count,
        );

        setState(() {
          _latestHumanCount = count;
          _latestFaceBoxesNorm = faceBoxes;
          _latestSceneObservation = mergedObservation;
          _rebuildVisionRecognitionBoxes();
          _visionStatus = summary;
        });

        final speakNow = DateTime.now().millisecondsSinceEpoch;
        if (_visionAutoSpeakEnabled &&
            summary != _lastSpokenVisionSummary &&
            speakNow - _lastVisionSpokenAtMs >= 2800) {
          _queueVisionNarration(summary, languageCode: language);
        }
      } catch (_) {
        // Keep camera loop resilient even if face detection fails on a frame.
      } finally {
        _isDetectingFaces = false;
      }
    }());
  }

  InputImage? _cameraImageToInputImage(
    CameraImage image,
    CameraDescription camera,
  ) {
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) {
      return null;
    }

    final rotation = InputImageRotationValue.fromRawValue(
          camera.sensorOrientation,
        ) ??
        InputImageRotation.rotation0deg;
    final bytesBuilder = BytesBuilder(copy: false);
    for (final plane in image.planes) {
      bytesBuilder.add(plane.bytes);
    }
    final bytes = bytesBuilder.takeBytes();
    if (bytes.isEmpty) {
      return null;
    }

    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  void _describeCurrentScene({bool speak = true, bool saveToChat = true}) {
    final profile = _controller.activeProfile;
    final language = profile?.preferredLanguage ?? _lastLanguage;

    final summary = _latestSceneObservation == null
        ? (_isVisionRunning
            ? LiveSceneNarrator.buildRecognitionReply(
                languageCode: language,
                match: _latestVisionMatch,
              )
            : LiveSceneNarrator.cameraOffMessage(language))
        : LiveSceneNarrator.describe(
            observation: _latestSceneObservation!,
            languageCode: language,
            recognizedItem: _latestVisionMatch,
            visualCue: _latestVisualCue,
            humanCount: _latestHumanCount,
          );

    if (saveToChat) {
      final now = DateTime.now().millisecondsSinceEpoch;
      setState(() {
        _messages.add(
          PaChatEntry(role: 'assistant', text: summary, timestampMs: now),
        );
        _lastAssistantResponse = summary;
        _actionStatus = 'Scene description added.';
      });
      _saveHistorySoon();
      _scrollToBottomSoon();
    } else if (mounted) {
      setState(() {
        _actionStatus = summary;
      });
    }

    if (speak) {
      _speakAssistantReply(summary, languageCode: language);
    }
  }

  void _toggleVisionAutoSpeak(bool enabled) {
    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    var shouldSpeakNow = false;
    var speakText = '';
    setState(() {
      _visionAutoSpeakEnabled = enabled;
      if (enabled) {
        _lastVisionSpokenAtMs = 0;
        _lastSpokenVisionSummary = '';
        _actionStatus = 'Live scene auto-speak enabled.';
        if (_visionStatus.trim().isNotEmpty) {
          shouldSpeakNow = true;
          speakText = _visionStatus;
        }
      } else {
        _actionStatus = 'Live scene auto-speak disabled.';
      }
    });
    if (shouldSpeakNow) {
      _queueVisionNarration(speakText, languageCode: language);
    }
  }

  void _queueVisionNarration(
    String text, {
    required String languageCode,
  }) {
    final trimmed = text.trim();
    if (!_visionAutoSpeakEnabled || trimmed.isEmpty) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (trimmed == _lastSpokenVisionSummary &&
        nowMs - _lastVisionSpokenAtMs < 12000) {
      return;
    }

    _pendingVisionNarration = trimmed;
    _pendingVisionNarrationLanguage = languageCode;

    _visionNarrationTimer?.cancel();
    _visionNarrationTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || !_visionAutoSpeakEnabled || !_isVisionRunning) {
        return;
      }

      final speakText = _pendingVisionNarration.trim();
      if (speakText.isEmpty) {
        return;
      }

      final speakNowMs = DateTime.now().millisecondsSinceEpoch;
      if (speakNowMs - _lastVisionSpokenAtMs < 4200) {
        return;
      }

      _lastVisionSpokenAtMs = speakNowMs;
      _lastSpokenVisionSummary = speakText;
      _speakAssistantReply(
        speakText,
        languageCode: _pendingVisionNarrationLanguage,
        allowInterrupt: false,
      );
    });
  }

  void _addUserMessage(String text) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _messages.add(PaChatEntry(role: 'user', text: text, timestampMs: now));
  }

  void _addAssistantMessage(String text, {bool speak = false}) {
    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    final now = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      _messages
          .add(PaChatEntry(role: 'assistant', text: text, timestampMs: now));
      _lastAssistantResponse = text;
      _actionStatus = 'Response ready.';
    });
    _saveHistorySoon();
    _scrollToBottomSoon();
    if (speak) {
      _speakAssistantReply(text, languageCode: language);
    }
  }

  void _replyEnvironmentKnowledge() {
    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    final base = LiveSceneNarrator.buildTypicalHomeItemsReply(language);
    final recognition = LiveSceneNarrator.buildRecognitionReply(
      languageCode: language,
      match: _latestVisionMatch,
    );
    _addAssistantMessage('$base $recognition', speak: true);
  }

  void _replyCircleTeachingGuide() {
    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    final guide = LiveSceneNarrator.buildCircleTeachingGuide(language);
    _addAssistantMessage(guide, speak: true);
  }

  Future<bool> _tryIngestSharedKnowledgePrompt(
    String prompt, {
    required bool clearInputIfTyped,
  }) async {
    final request = SharedKnowledgeIngestionService.parseRequest(prompt);
    if (request == null) {
      return false;
    }

    setState(() {
      _addUserMessage(prompt);
      if (clearInputIfTyped) {
        _inputController.clear();
      }
      _actionStatus = 'Ingesting shared knowledge...';
    });

    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    try {
      final result = await _sharedKnowledgeIngestion.ingest(
        request: request,
        languageCode: language,
      );

      setState(() {
        _sharedKnowledgeEntries.removeWhere(
          (entry) => entry.sourceRef == result.entry.sourceRef,
        );
        _sharedKnowledgeEntries.insert(0, result.entry);
      });
      unawaited(_persistSharedKnowledge());

      _addAssistantMessage(result.userMessage, speak: true);
      final engine = _engine;
      if (engine != null) {
        engine.ingestLearningTurn(
          userText: 'shared:${result.entry.title}',
          assistantText: result.entry.summary,
          language: language,
          userFeedback: 2,
        );
      }
    } catch (error) {
      _addAssistantMessage(
        language == 'hi'
            ? 'शेयर की गई सामग्री से जानकारी लेने में त्रुटि हुई: $error'
            : (language == 'te'
                ? 'షేర్ చేసిన కంటెంట్ నుండి సమాచారం పొందడంలో లోపం: $error'
                : 'Failed to ingest shared content: $error'),
        speak: false,
      );
    }
    return true;
  }

  bool _tryRespondFromSharedKnowledge(
    String prompt, {
    required bool clearInputIfTyped,
  }) {
    final match = SharedKnowledgeMatcher.matchQuery(
      prompt,
      _sharedKnowledgeEntries,
    );
    if (match == null) {
      return false;
    }

    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    final response = _buildKnowledgeMatchReply(match, language);

    setState(() {
      _addUserMessage(prompt);
      if (clearInputIfTyped) {
        _inputController.clear();
      }
    });
    _addAssistantMessage(response, speak: true);
    return true;
  }

  String _buildKnowledgeMatchReply(
    SharedKnowledgeMatch match,
    String languageCode,
  ) {
    final entry = match.entry;
    if (languageCode == 'hi') {
      return 'आपने पहले "${entry.title}" शेयर किया था। उससे मुझे यह मिला: ${entry.summary}';
    }
    if (languageCode == 'te') {
      return 'మీరు ముందుగా "${entry.title}" షేర్ చేశారు. దానిలో నుంచి నాకు ఇది లభించింది: ${entry.summary}';
    }
    return 'From the shared source "${entry.title}", I found this: ${entry.summary}';
  }

  void _removeSharedKnowledgeEntry(SharedKnowledgeEntry entry) {
    setState(() {
      _sharedKnowledgeEntries.remove(entry);
      _actionStatus = 'Removed shared source: ${entry.title}';
    });
    unawaited(_persistSharedKnowledge());
  }

  Future<void> _openSharedKnowledgeSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.45,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, controller) {
            return DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(22)),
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
                    child: Row(
                      children: [
                        Text(
                          'Shared Knowledge Vault',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        if (_sharedKnowledgeEntries.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _sharedKnowledgeEntries.clear();
                                _actionStatus =
                                    'Cleared shared knowledge vault.';
                              });
                              unawaited(_persistSharedKnowledge());
                              Navigator.of(context).pop();
                            },
                            child: const Text('Clear all'),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _sharedKnowledgeEntries.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'No shared sources yet.\n\nShare a URL or local file path in chat using:\nshare <url-or-path>\nshare text: <notes>',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: controller,
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                            itemCount: _sharedKnowledgeEntries.length,
                            itemBuilder: (context, index) {
                              final entry = _sharedKnowledgeEntries[index];
                              final subtitle =
                                  '${entry.sourceType.name.toUpperCase()} • ${_formatTimestamp(entry.createdAtMs)}';
                              return ListTile(
                                title: Text(
                                  entry.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '$subtitle\n${entry.summary}',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                isThreeLine: true,
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () {
                                    _removeSharedKnowledgeEntry(entry);
                                    Navigator.of(context).pop();
                                  },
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
  }

  Future<void> _teachCircledItem() async {
    final frame = _latestLumaFrame;
    final region = _selectedVisionRegion;
    if (!_isVisionRunning || frame == null || region == null) {
      setState(() {
        _actionStatus = 'Need live camera + a circled region to teach an item.';
      });
      return;
    }

    var draftLabel = '';
    final label = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Teach Circled Item'),
          content: TextField(
            textInputAction: TextInputAction.done,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Item name (example: mug, remote, lamp)',
            ),
            onChanged: (value) => draftLabel = value,
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(draftLabel),
              child: const Text('Teach'),
            ),
          ],
        );
      },
    );

    final cleanedLabel = (label ?? '').trim();
    if (cleanedLabel.isEmpty) {
      return;
    }

    final taught = _liveSceneAnalyzer.teachFromLumaFrame(
      frame: frame,
      region: region,
      label: cleanedLabel,
      taughtAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (taught == null) {
      setState(() {
        _actionStatus = 'Unable to learn from the selected region.';
      });
      return;
    }

    setState(() {
      _learnedVisionItems.removeWhere(
        (entry) => entry.label.toLowerCase() == taught.label.toLowerCase(),
      );
      _learnedVisionItems.insert(0, taught);
      _latestVisionMatch = LearnedVisionMatch(item: taught, confidence: 1.0);
      _rebuildVisionRecognitionBoxes();
      _visionStatus =
          'Learned "${taught.label}". I will try to recognize this object now.';
      _actionStatus = 'Learned new vision item: ${taught.label}';
      _selectionStroke = const <Offset>[];
    });
    unawaited(_persistVisionMemory());

    final language =
        _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
    if (language == 'hi') {
      _addAssistantMessage('ठीक है, मैंने "$cleanedLabel" को याद कर लिया है।',
          speak: true);
    } else if (language == 'te') {
      _addAssistantMessage(
          'సరే, నేను "$cleanedLabel" అనే వస్తువును గుర్తుంచుకున్నాను.',
          speak: true);
    } else {
      _addAssistantMessage('Got it. I have learned "$cleanedLabel".',
          speak: true);
    }
  }

  void _removeLearnedVisionItem(LearnedVisionItem item) {
    setState(() {
      _learnedVisionItems.remove(item);
      if (_latestVisionMatch?.item.label == item.label) {
        _latestVisionMatch = null;
      }
      _rebuildVisionRecognitionBoxes();
      _actionStatus = 'Removed vision item: ${item.label}';
    });
    unawaited(_persistVisionMemory());
  }

  VisionSelectionRegion? _buildRegionFromStroke({
    required Size canvasSize,
    required List<Offset> stroke,
  }) {
    if (canvasSize.width <= 0 || canvasSize.height <= 0 || stroke.length < 2) {
      return null;
    }

    var minX = stroke.first.dx;
    var maxX = stroke.first.dx;
    var minY = stroke.first.dy;
    var maxY = stroke.first.dy;
    for (final point in stroke) {
      minX = math.min(minX, point.dx);
      maxX = math.max(maxX, point.dx);
      minY = math.min(minY, point.dy);
      maxY = math.max(maxY, point.dy);
    }

    final center = Offset((minX + maxX) / 2, (minY + maxY) / 2);
    final radius = math.max((maxX - minX).abs(), (maxY - minY).abs()) / 2;
    if (radius < 8) {
      return null;
    }

    final minDim = math.min(canvasSize.width, canvasSize.height);
    if (minDim <= 0) {
      return null;
    }

    final region = VisionSelectionRegion(
      centerXNorm: (center.dx / canvasSize.width).clamp(0.0, 1.0),
      centerYNorm: (center.dy / canvasSize.height).clamp(0.0, 1.0),
      radiusNorm: ((radius * 1.12) / minDim).clamp(0.02, 0.48),
    );
    return region;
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
        _sharedKnowledgeEntries.clear();
        _learnedVisionItems.clear();
        _latestVisionMatch = null;
        _objectDetectionBoxes = const <_VisionRecognitionBox>[];
        _latestFaceBoxesNorm = const <Rect>[];
        _rebuildVisionRecognitionBoxes();
        _selectedVisionRegion = null;
        _selectionStroke = const <Offset>[];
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
    final visionItems = await _visionMemoryStore.load(profileId);
    final sharedKnowledge = await _sharedKnowledgeStore.load(profileId);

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
      _learnedVisionItems
        ..clear()
        ..addAll(visionItems.take(120));
      _sharedKnowledgeEntries
        ..clear()
        ..addAll(sharedKnowledge.take(120));
      _latestVisionMatch = null;
      _objectDetectionBoxes = const <_VisionRecognitionBox>[];
      _latestFaceBoxesNorm = const <Rect>[];
      _rebuildVisionRecognitionBoxes();
      _selectedVisionRegion = null;
      _selectionStroke = const <Offset>[];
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
    _tokenUiFlushTimer?.cancel();
    _pendingTokenBuffer.clear();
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

  void _queueTokenUiFlush() {
    if (_tokenUiFlushTimer?.isActive ?? false) {
      return;
    }
    _tokenUiFlushTimer = Timer(const Duration(milliseconds: 48), () {
      _tokenUiFlushTimer = null;
      if (!mounted || _pendingTokenBuffer.isEmpty) {
        return;
      }
      setState(() {
        _flushPendingTokensLocked();
      });
      _saveHistorySoon();
      _scrollToBottomSoon();
    });
  }

  void _flushPendingTokensLocked() {
    if (_pendingTokenBuffer.isEmpty) {
      return;
    }
    _tokenStream += _pendingTokenBuffer.toString();
    _pendingTokenBuffer.clear();
    _setPendingAssistantText(_tokenStream);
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

  Future<void> _persistVisionMemory() async {
    final profileId = _controller.activeProfile?.profileId;
    if (profileId == null) {
      return;
    }
    await _visionMemoryStore.save(
      profileId,
      List<LearnedVisionItem>.from(_learnedVisionItems.take(120)),
    );
  }

  Future<void> _persistSharedKnowledge() async {
    final profileId = _controller.activeProfile?.profileId;
    if (profileId == null) {
      return;
    }
    await _sharedKnowledgeStore.save(
      profileId,
      List<SharedKnowledgeEntry>.from(_sharedKnowledgeEntries.take(120)),
    );
  }

  void _onEvent(PaEvent event) {
    if (!mounted) {
      return;
    }

    if (event.type == PaEventType.llmToken) {
      _handleLlmTokenEvent(event);
      return;
    }

    bool shouldAutoSpeak = false;
    String autoSpeakText = '';
    bool shouldSaveHistory = false;
    bool shouldScroll = false;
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
            shouldSaveHistory = true;
          }
          break;
        case PaEventType.llmDone:
          _tokenUiFlushTimer?.cancel();
          _flushPendingTokensLocked();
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
          shouldSaveHistory = true;
          shouldScroll = true;
          break;
        case PaEventType.error:
          _tokenUiFlushTimer?.cancel();
          _flushPendingTokensLocked();
          _perfErrors += 1;
          _requestStartedAtMs = null;
          _firstTokenLatencyMs = null;
          _pendingAssistantIndex = null;
          _isGenerating = false;
          _actionStatus = 'Engine error (code ${event.code}).';
          shouldSaveHistory = true;
          shouldScroll = true;
          break;
        default:
          break;
      }
    });

    if (shouldAutoSpeak) {
      _speakAssistantReply(autoSpeakText);
    }
    if (shouldSaveHistory) {
      _saveHistorySoon();
    }
    if (shouldScroll) {
      _scrollToBottomSoon();
    }
  }

  void _handleLlmTokenEvent(PaEvent event) {
    final token = event.text ?? '';
    if (token.isEmpty) {
      return;
    }

    if (event.language != null && event.language!.isNotEmpty) {
      _lastLanguage = event.language!;
    }
    if (_requestStartedAtMs != null && _firstTokenLatencyMs == null) {
      _firstTokenLatencyMs =
          DateTime.now().millisecondsSinceEpoch - _requestStartedAtMs!;
    }

    _pendingTokenBuffer.write(token);
    _queueTokenUiFlush();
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
    unawaited(_systemTts?.stop() ?? Future<void>.value());
    setState(() {
      _actionStatus =
          'Cancel requested (llm=$cancelCode, interrupt=$interruptCode, ttsStop=$ttsStopCode).';
    });
  }

  void _speakAssistantReply(
    String text, {
    String? languageCode,
    bool allowInterrupt = true,
  }) {
    final engine = _engine;
    if (engine == null || text.trim().isEmpty) {
      return;
    }

    final language = PaProfileSettings.normalizePreferredLanguage(
      languageCode ?? _lastLanguage,
    );
    final profile = _controller.activeProfile;
    final voiceGender = PaProfileSettings.normalizeTtsVoiceGender(
      profile?.ttsVoiceGender ?? PaProfileSettings.defaultTtsVoiceGender,
    );
    final voicePackCandidates = PaProfileSettings.ttsVoicePackCandidates(
      language,
      voiceGender,
    );
    String? voicePackPath;
    for (final candidate in voicePackCandidates) {
      if (File(candidate).existsSync()) {
        voicePackPath = candidate;
        break;
      }
    }

    var nativeSpeakCode = 1;
    var nativeLoadCode = 1;
    if (voicePackPath != null) {
      nativeLoadCode = 0;
      if (_loadedTtsVoicePackPath != voicePackPath) {
        nativeLoadCode = engine.ttsLoad(
          voicePackPath: voicePackPath,
          lang: language,
        );
        if (nativeLoadCode == 0) {
          _loadedTtsVoicePackPath = voicePackPath;
        }
      }
      nativeSpeakCode =
          nativeLoadCode == 0 ? engine.ttsSpeak(text) : nativeLoadCode;
      if (nativeSpeakCode == 0) {
        return;
      }
    }

    unawaited(
      _speakWithSystemTts(
        text,
        language,
        voiceGender: voiceGender,
        allowInterrupt: allowInterrupt,
      ),
    );
    if (voicePackPath != null && mounted) {
      setState(() {
        _actionStatus =
            'Native auto-speak fallback used (voice=$voicePackPath, load=$nativeLoadCode, speak=$nativeSpeakCode).';
      });
    }
  }

  Future<void> _speakWithSystemTts(
    String text,
    String languageCode, {
    required String voiceGender,
    bool allowInterrupt = true,
  }) async {
    final tts = _systemTts ??= FlutterTts();
    try {
      if (!_systemTtsConfigured) {
        tts.setStartHandler(() {
          _systemTtsSpeaking = true;
        });
        tts.setCompletionHandler(() {
          _systemTtsSpeaking = false;
        });
        tts.setCancelHandler(() {
          _systemTtsSpeaking = false;
        });
        tts.setErrorHandler((_) {
          _systemTtsSpeaking = false;
        });
        await tts.awaitSpeakCompletion(false);
        _systemTtsConfigured = true;
      }
      if (!allowInterrupt && _systemTtsSpeaking) {
        return;
      }
      await tts.setLanguage(_ttsLocaleForLanguage(languageCode));
      await _selectSystemVoice(
        tts,
        languageCode: languageCode,
        voiceGender: voiceGender,
      );
      await tts.setSpeechRate(_speechRateForVoice(voiceGender));
      await tts.setPitch(_pitchForVoice(voiceGender));
      await tts.setVolume(1.0);
      if (allowInterrupt) {
        await tts.stop();
      }
      await tts.speak(text);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _actionStatus = 'Auto-speak failed on device TTS.';
      });
    }
  }

  double _speechRateForVoice(String voiceGender) {
    final normalized = PaProfileSettings.normalizeTtsVoiceGender(voiceGender);
    switch (normalized) {
      case 'male':
        return 0.44;
      case 'female':
      default:
        return 0.48;
    }
  }

  double _pitchForVoice(String voiceGender) {
    final normalized = PaProfileSettings.normalizeTtsVoiceGender(voiceGender);
    switch (normalized) {
      case 'male':
        return 0.92;
      case 'female':
      default:
        return 1.04;
    }
  }

  Future<void> _selectSystemVoice(
    FlutterTts tts, {
    required String languageCode,
    required String voiceGender,
  }) async {
    try {
      final voicesRaw = await tts.getVoices;
      if (voicesRaw is! List) {
        return;
      }

      final targetLocale = _ttsLocaleForLanguage(languageCode).toLowerCase();
      final targetLanguage = targetLocale.split('-').first;
      final normalizedGender =
          PaProfileSettings.normalizeTtsVoiceGender(voiceGender);

      Map<dynamic, dynamic>? bestVoice;
      int bestScore = -1;
      for (final entry in voicesRaw) {
        if (entry is! Map) {
          continue;
        }

        final locale =
            _mapStringValue(entry, const ['locale', 'Locale']).toLowerCase();
        final name = _mapStringValue(entry, const ['name', 'Name']);
        final gender =
            _mapStringValue(entry, const ['gender', 'Gender']).toLowerCase();
        if (locale.isEmpty || name.isEmpty) {
          continue;
        }
        if (!(locale == targetLocale || locale.startsWith(targetLanguage))) {
          continue;
        }

        var score = 0;
        if (locale == targetLocale) {
          score += 7;
        } else if (locale.startsWith(targetLanguage)) {
          score += 4;
        }

        final lowerName = name.toLowerCase();
        if (gender.contains(normalizedGender)) {
          score += 6;
        } else if (normalizedGender == 'male' &&
            _looksLikeMaleVoice(lowerName)) {
          score += 3;
        } else if (normalizedGender == 'female' &&
            _looksLikeFemaleVoice(lowerName)) {
          score += 3;
        }

        if (lowerName.contains('neural') ||
            lowerName.contains('natural') ||
            lowerName.contains('enhanced') ||
            lowerName.contains('premium')) {
          score += 2;
        }

        if (score > bestScore) {
          bestScore = score;
          bestVoice = entry;
        }
      }

      if (bestVoice == null) {
        return;
      }

      final selectedName = _mapStringValue(bestVoice, const ['name', 'Name']);
      final selectedLocale =
          _mapStringValue(bestVoice, const ['locale', 'Locale']);
      if (selectedName.isEmpty || selectedLocale.isEmpty) {
        return;
      }
      await tts.setVoice({
        'name': selectedName,
        'locale': selectedLocale,
      });
    } catch (_) {
      // Best-effort: if voice selection fails, keep platform default voice.
    }
  }

  String _mapStringValue(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return '';
  }

  bool _looksLikeMaleVoice(String lowerName) {
    return lowerName.contains('male') ||
        lowerName.contains(' man') ||
        lowerName.startsWith('man ') ||
        lowerName.contains('masc') ||
        lowerName.contains('david') ||
        lowerName.contains('alex') ||
        lowerName.contains('mark') ||
        lowerName.contains('tom');
  }

  bool _looksLikeFemaleVoice(String lowerName) {
    return lowerName.contains('female') ||
        lowerName.contains(' woman') ||
        lowerName.startsWith('woman ') ||
        lowerName.contains('fem') ||
        lowerName.contains('zira') ||
        lowerName.contains('salli') ||
        lowerName.contains('aria') ||
        lowerName.contains('amy') ||
        lowerName.contains('ava');
  }

  String _ttsLocaleForLanguage(String code) {
    switch (code.trim().toLowerCase()) {
      case 'hi':
        return 'hi-IN';
      case 'te':
        return 'te-IN';
      case 'en':
      default:
        return 'en-US';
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

  Future<void> _sendPrompt({String? overridePrompt}) async {
    final engine = _engine;
    final profile = _controller.activeProfile;
    final prompt = (overridePrompt ?? _inputController.text).trim();

    if (prompt.isEmpty) {
      return;
    }

    if (await _tryIngestSharedKnowledgePrompt(
      prompt,
      clearInputIfTyped: overridePrompt == null,
    )) {
      return;
    }

    if (LiveSceneNarrator.looksLikeEnvironmentKnowledgeQuery(prompt)) {
      setState(() {
        _addUserMessage(prompt);
        if (overridePrompt == null) {
          _inputController.clear();
        }
      });
      _replyEnvironmentKnowledge();
      return;
    }

    if (LiveSceneNarrator.looksLikeTeachByCircleQuery(prompt)) {
      setState(() {
        _addUserMessage(prompt);
        if (overridePrompt == null) {
          _inputController.clear();
        }
      });
      _replyCircleTeachingGuide();
      return;
    }

    if (LiveSceneNarrator.looksLikeColorOrShapeQuery(prompt)) {
      final language =
          _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
      final response = LiveSceneNarrator.buildColorShapeReply(
        languageCode: language,
        visualCue: _latestVisualCue,
        isCameraRunning: _isVisionRunning,
      );
      setState(() {
        _addUserMessage(prompt);
        if (overridePrompt == null) {
          _inputController.clear();
        }
      });
      _addAssistantMessage(response, speak: true);
      return;
    }

    if (LiveSceneNarrator.looksLikeObjectIdentityQuery(prompt)) {
      final language =
          _controller.activeProfile?.preferredLanguage ?? _lastLanguage;
      final response = LiveSceneNarrator.buildRecognitionReply(
        languageCode: language,
        match: _latestVisionMatch,
      );
      setState(() {
        _addUserMessage(prompt);
        if (overridePrompt == null) {
          _inputController.clear();
        }
      });
      _addAssistantMessage(response, speak: true);
      return;
    }

    if (_tryRespondFromSharedKnowledge(
      prompt,
      clearInputIfTyped: overridePrompt == null,
    )) {
      return;
    }

    if (LiveSceneNarrator.looksLikeVisionQuery(prompt)) {
      setState(() {
        _addUserMessage(prompt);
        if (overridePrompt == null) {
          _inputController.clear();
        }
      });
      _describeCurrentScene(speak: true, saveToChat: true);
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
      _tokenUiFlushTimer?.cancel();
      _pendingTokenBuffer.clear();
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
      _tokenUiFlushTimer?.cancel();
      _pendingTokenBuffer.clear();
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
    final iconScale = PaProfileSettings.iconScaleFactor(
      _controller.activeProfile?.uiScalePreset ??
          PaProfileSettings.defaultUiScalePreset,
    );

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
                      (entry) => entry.text
                          .toLowerCase()
                          .contains(query.toLowerCase()),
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
                                  final roleLabel = entry.role == 'user'
                                      ? 'You'
                                      : 'Assistant';
                                  return ListTile(
                                    dense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    leading: Icon(
                                      entry.role == 'user'
                                          ? Icons.person_outline
                                          : Icons.smart_toy_outlined,
                                      size: 18 * iconScale,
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
      final max = _scrollController.position.maxScrollExtent;
      if (_isGenerating) {
        _scrollController.jumpTo(max);
        return;
      }
      _scrollController.animateTo(
        max,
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
    final profile = _controller.activeProfile;
    final iconScale = PaProfileSettings.iconScaleFactor(
      profile?.uiScalePreset ?? PaProfileSettings.defaultUiScalePreset,
    );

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
              size: 34 * iconScale,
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

  Widget _buildVisionPanel(PaProfileSettings profile) {
    final colors = Theme.of(context).colorScheme;
    final iconScale = PaProfileSettings.iconScaleFactor(profile.uiScalePreset);
    final cameraController = _cameraController;
    final isPreviewReady =
        cameraController != null && cameraController.value.isInitialized;
    final panelMessage = _visionStatus.isNotEmpty
        ? _visionStatus
        : (_isVisionRunning
            ? LiveSceneNarrator.warmupMessage(profile.preferredLanguage)
            : LiveSceneNarrator.cameraOffMessage(profile.preferredLanguage));

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.outline.withValues(alpha: 0.35)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1A0F8CFF),
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.remove_red_eye_outlined,
                    color: colors.primary,
                    size: 18 * iconScale,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Live Vision + Ears',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Hide live vision',
                    onPressed: () => unawaited(_toggleVisionPanel()),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  height: 290,
                  child: isPreviewReady
                      ? LayoutBuilder(
                          builder: (context, constraints) {
                            final canvasSize = Size(
                              constraints.maxWidth,
                              constraints.maxHeight,
                            );
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapDown: (details) {
                                if (!_isVisionRunning ||
                                    _visionRecognitionBoxes.isEmpty) {
                                  return;
                                }
                                final tap = details.localPosition;
                                final tapNorm = Offset(
                                  (tap.dx / canvasSize.width)
                                      .clamp(0.0, 1.0)
                                      .toDouble(),
                                  (tap.dy / canvasSize.height)
                                      .clamp(0.0, 1.0)
                                      .toDouble(),
                                );

                                _VisionRecognitionBox? hit;
                                for (final box
                                    in _visionRecognitionBoxes.reversed) {
                                  if (box.rectNorm.contains(tapNorm)) {
                                    hit = box;
                                    break;
                                  }
                                }
                                if (hit == null) {
                                  return;
                                }

                                setState(() {
                                  _selectedVisionRegion =
                                      _regionFromRectNorm(hit!.rectNorm);
                                  _selectionStroke = const <Offset>[];
                                  _actionStatus =
                                      'Selected object box: ${hit.label}';
                                });
                              },
                              onPanStart: (details) {
                                if (!_isVisionRunning) {
                                  return;
                                }
                                setState(() {
                                  _selectionStroke = <Offset>[
                                    details.localPosition,
                                  ];
                                });
                              },
                              onPanUpdate: (details) {
                                if (_selectionStroke.isEmpty) {
                                  return;
                                }
                                setState(() {
                                  _selectionStroke = <Offset>[
                                    ..._selectionStroke,
                                    details.localPosition,
                                  ];
                                });
                              },
                              onPanEnd: (_) {
                                final stroke = _selectionStroke;
                                if (stroke.isEmpty) {
                                  return;
                                }
                                final region = _buildRegionFromStroke(
                                  canvasSize: canvasSize,
                                  stroke: stroke,
                                );
                                setState(() {
                                  _selectedVisionRegion = region;
                                  _selectionStroke = const <Offset>[];
                                });
                              },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  CameraPreview(cameraController),
                                  CustomPaint(
                                    painter: _VisionSelectionPainter(
                                      selectedRegion: _selectedVisionRegion,
                                      strokePoints: _selectionStroke,
                                      recognizedBoxes: _visionRecognitionBoxes,
                                    ),
                                  ),
                                  Positioned(
                                    left: 10,
                                    top: 10,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.38),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          _selectedVisionRegion == null
                                              ? 'Tap a detected box or draw a free circle around an item'
                                              : 'Circled. Tap "Teach circled item".',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest
                                .withValues(alpha: 0.72),
                          ),
                          child: Center(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                _isVisionStarting
                                    ? 'Starting live camera...'
                                    : 'Live camera is off.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                panelMessage,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _isVisionStarting
                        ? null
                        : () {
                            if (_isVisionRunning) {
                              unawaited(_stopLiveVision());
                            } else {
                              unawaited(_startLiveVision());
                            }
                          },
                    icon: Icon(
                      _isVisionRunning
                          ? Icons.videocam_off_outlined
                          : Icons.videocam_outlined,
                    ),
                    label:
                        Text(_isVisionRunning ? 'Stop camera' : 'Start camera'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isVisionStarting
                        ? null
                        : () => unawaited(_toggleVisionCameraFacing()),
                    icon: const Icon(Icons.cameraswitch_outlined),
                    label: Text(
                      _visionLensDirection == CameraLensDirection.back
                          ? 'Use front camera'
                          : 'Use rear camera',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _describeCurrentScene(
                      speak: true,
                      saveToChat: true,
                    ),
                    icon: const Icon(Icons.auto_awesome_outlined),
                    label: const Text('Describe now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _selectedVisionRegion == null
                        ? null
                        : _teachCircledItem,
                    icon: const Icon(Icons.gesture_outlined),
                    label: const Text('Teach circled item'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _replyEnvironmentKnowledge,
                    icon: const Icon(Icons.home_work_outlined),
                    label: const Text('Home + colors/shapes'),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        _isGenerating ? _cancelGeneration : _toggleVoiceInput,
                    icon: Icon(
                      _isGenerating
                          ? Icons.stop_circle_outlined
                          : (_isVoiceListening
                              ? Icons.mic_off_rounded
                              : Icons.mic_none_rounded),
                    ),
                    label: Text(
                      _isGenerating
                          ? 'Cancel'
                          : (_isVoiceListening ? 'Stop listening' : 'Listen'),
                    ),
                  ),
                  FilterChip(
                    label: const Text('Auto speak scene'),
                    selected: _visionAutoSpeakEnabled,
                    onSelected:
                        _isVisionRunning ? _toggleVisionAutoSpeak : null,
                  ),
                ],
              ),
              if (_learnedVisionItems.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Learned objects (${_learnedVisionItems.length})',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _learnedVisionItems.take(12).map((item) {
                    final isActive =
                        _latestVisionMatch?.item.label == item.label;
                    return InputChip(
                      selected: isActive,
                      onPressed: () {
                        final language = profile.preferredLanguage;
                        final response =
                            LiveSceneNarrator.buildRecognitionReply(
                          languageCode: language,
                          match: LearnedVisionMatch(
                            item: item,
                            confidence:
                                _latestVisionMatch?.item.label == item.label
                                    ? _latestVisionMatch!.confidence
                                    : 0.74,
                          ),
                        );
                        _addAssistantMessage(response, speak: true);
                      },
                      onDeleted: () => _removeLearnedVisionItem(item),
                      label: Text(item.label),
                    );
                  }).toList(growable: false),
                ),
              ],
            ],
          ),
        ),
      ),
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
    final iconScale = PaProfileSettings.iconScaleFactor(profile.uiScalePreset);
    final iconSize = 20 * iconScale;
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
            height: 44 * iconScale,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _HomeBarButton(
                  icon: Icons.add_comment_outlined,
                  tooltip: 'New conversation',
                  iconSize: iconSize,
                  onPressed: _startNewConversation,
                ),
                _HomeBarButton(
                  icon: Icons.history_rounded,
                  tooltip: 'History',
                  iconSize: iconSize,
                  onPressed: _openHistorySheet,
                ),
                _HomeBarButton(
                  icon: Icons.library_books_outlined,
                  tooltip: 'Shared knowledge',
                  iconSize: iconSize,
                  active: _sharedKnowledgeEntries.isNotEmpty,
                  onPressed: _openSharedKnowledgeSheet,
                ),
                _HomeBarButton(
                  icon: _showVisionPanel
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  tooltip:
                      _showVisionPanel ? 'Hide live vision' : 'Live vision',
                  iconSize: iconSize,
                  active: _showVisionPanel || _isVisionRunning,
                  onPressed: () => unawaited(_toggleVisionPanel()),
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
                  iconSize: iconSize,
                  active: _isGenerating || _isVoiceListening,
                  onPressed:
                      _isGenerating ? _cancelGeneration : _toggleVoiceInput,
                ),
                PopupMenuButton<String>(
                  tooltip: 'Language',
                  icon: Icon(
                    Icons.translate_rounded,
                    color: colors.onSurface.withValues(alpha: 0.72),
                    size: iconSize,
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
                  iconSize: iconSize,
                  onPressed: () {
                    Navigator.of(context).pushNamed(PaRoutes.settings);
                  },
                ),
                Container(
                  width: 8 * iconScale,
                  height: 8 * iconScale,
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
    final showVisionPanelInline = _showVisionPanel && !keyboardVisible;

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
                  if (_showVisionPanel)
                    Visibility(
                      visible: showVisionPanelInline,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: false,
                      child: _buildVisionPanel(profile),
                    ),
                  _buildComposer(),
                  if (keyboardVisible)
                    const SizedBox(height: 8)
                  else
                    _buildHomeBar(profile),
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
                color:
                    (isUser ? const Color(0xFF0F8CFF) : const Color(0xFF1C2E4A))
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

class _VisionRecognitionBox {
  const _VisionRecognitionBox({
    required this.rectNorm,
    required this.label,
    required this.strokeColor,
    required this.fillColor,
  });

  final Rect rectNorm;
  final String label;
  final Color strokeColor;
  final Color fillColor;
}

class _VisionSelectionPainter extends CustomPainter {
  const _VisionSelectionPainter({
    required this.selectedRegion,
    required this.strokePoints,
    required this.recognizedBoxes,
  });

  final VisionSelectionRegion? selectedRegion;
  final List<Offset> strokePoints;
  final List<_VisionRecognitionBox> recognizedBoxes;

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0x3329B6F6);
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF29B6F6);
    final freeStrokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF66D7FF);

    for (final box in recognizedBoxes) {
      final left = (box.rectNorm.left.clamp(0.0, 1.0) * size.width);
      final top = (box.rectNorm.top.clamp(0.0, 1.0) * size.height);
      final right = (box.rectNorm.right.clamp(0.0, 1.0) * size.width);
      final bottom = (box.rectNorm.bottom.clamp(0.0, 1.0) * size.height);
      final rect = Rect.fromLTRB(left, top, right, bottom);
      if (rect.width < 6 || rect.height < 6) {
        continue;
      }

      final fill = Paint()
        ..style = PaintingStyle.fill
        ..color = box.fillColor;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = box.strokeColor;
      canvas.drawRect(rect, fill);
      canvas.drawRect(rect, stroke);

      final textSpan = TextSpan(
        text: box.label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      );
      final textPainter = TextPainter(
        text: textSpan,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(30, rect.width - 8));
      final badgeWidth = textPainter.width + 8;
      final badgeHeight = textPainter.height + 4;
      final badgeRect = Rect.fromLTWH(
        rect.left,
        math.max(0, rect.top - badgeHeight - 2),
        badgeWidth,
        badgeHeight,
      );
      final badgePaint = Paint()
        ..style = PaintingStyle.fill
        ..color = box.strokeColor;
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(4)),
        badgePaint,
      );
      textPainter.paint(canvas, Offset(badgeRect.left + 4, badgeRect.top + 2));
    }

    void drawCircle(Offset center, double radius) {
      canvas.drawCircle(center, radius, fillPaint);
      canvas.drawCircle(center, radius, strokePaint);
    }

    if (strokePoints.length >= 2) {
      final path = Path()..moveTo(strokePoints.first.dx, strokePoints.first.dy);
      for (final point in strokePoints.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, freeStrokePaint);

      var minX = strokePoints.first.dx;
      var maxX = strokePoints.first.dx;
      var minY = strokePoints.first.dy;
      var maxY = strokePoints.first.dy;
      for (final point in strokePoints) {
        minX = math.min(minX, point.dx);
        maxX = math.max(maxX, point.dx);
        minY = math.min(minY, point.dy);
        maxY = math.max(maxY, point.dy);
      }
      final center = Offset((minX + maxX) / 2, (minY + maxY) / 2);
      final radius = math.max((maxX - minX).abs(), (maxY - minY).abs()) / 2;
      if (radius >= 8) {
        drawCircle(center, radius);
      }
      return;
    }

    final selected = selectedRegion;
    if (selected == null) {
      return;
    }
    final center = Offset(
      (selected.centerXNorm.clamp(0.0, 1.0) * size.width),
      (selected.centerYNorm.clamp(0.0, 1.0) * size.height),
    );
    final radius = selected.radiusNorm.clamp(0.02, 0.48) *
        math.min(size.width, size.height);
    drawCircle(center, radius);
  }

  @override
  bool shouldRepaint(covariant _VisionSelectionPainter oldDelegate) {
    return oldDelegate.selectedRegion != selectedRegion ||
        oldDelegate.strokePoints.length != strokePoints.length ||
        oldDelegate.strokePoints != strokePoints ||
        oldDelegate.recognizedBoxes.length != recognizedBoxes.length ||
        oldDelegate.recognizedBoxes != recognizedBoxes;
  }
}

class _HomeBarButton extends StatelessWidget {
  const _HomeBarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.iconSize,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double iconSize;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: iconSize,
      splashRadius: iconSize + 2,
      icon: Icon(
        icon,
        color:
            active ? colors.primary : colors.onSurface.withValues(alpha: 0.72),
      ),
    );
  }
}
