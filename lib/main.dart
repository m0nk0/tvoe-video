
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'core/theme/app_theme.dart';
import 'data/models/audio_track.dart';
import 'data/models/keyframe.dart';
import 'data/models/photo_layer.dart';
import 'data/models/template.dart';
import 'data/models/text_layer.dart';
import 'data/models/video_project.dart';
import 'data/providers/projects_provider.dart';
import 'data/providers/media_storage_provider.dart';
import 'data/repositories/project_repository.dart';
import 'features/home/home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'data/services/media_storage_service.dart';
import 'data/services/bundled_music_service.dart';

const _brandBackground = Color(0xFF080833);

const _demoVersion = 2;
const _demoName = 'Демо: 3 Стиля';
const _demoVersionKey = 'demoShowcaseVersion';
const _demoIdKey = 'demoProjectId';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BootstrapApp());
}

// ==========================================
// Начальный запуск
// ==========================================

class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key});

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  AppServices? _services;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _startInitialization();
  }

  Future<void> _startInitialization() async {
    try {
      final services = await _initializeApp();

      if (!mounted) return;
      setState(() => _services = services);
    } catch (e, stackTrace) {
      debugPrint('Ошибка запуска приложения: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;
      setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = _services;

    if (services == null) {
      return MaterialApp(
        title: 'Твой Клип',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme.copyWith(
          scaffoldBackgroundColor: _brandBackground,
        ),
        home: _error != null
            ? _StartupError(error: _error!)
            : const _StartupLoading(),
      );
    }

    return ProviderScope(
      overrides: [
        projectRepositoryProvider.overrideWithValue(
          services.projectRepository,
        ),
        mediaStorageProvider.overrideWithValue(
          services.mediaStorage,
        ),
      ],
      child: MaterialApp(
        title: 'Твой Клип',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme.copyWith(
          scaffoldBackgroundColor: _brandBackground,
        ),
        home: MyApp(services: services),
      ),
    );
  }
}

// ==========================================
// Экран ожидания начальной инициализации
// ==========================================

class _StartupLoading extends StatelessWidget {
  const _StartupLoading();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: _brandBackground,
      body: SizedBox.expand(),
    );
  }
}

// ==========================================
// Сервисы приложения
// ==========================================

class AppServices {
  const AppServices({
    required this.projectRepository,
    required this.mediaStorage,
    required this.preferences,
    required this.onboardingSeen,
  });

  final ProjectRepository projectRepository;
  final MediaStorageService mediaStorage;
  final SharedPreferences preferences;
  final bool onboardingSeen;
}

// ==========================================
// Критическая инициализация
// ==========================================

Future<AppServices> _initializeApp() async {
  await Hive.initFlutter();

  Hive.registerAdapter(VideoProjectAdapter());
  Hive.registerAdapter(TransitionTypeAdapter());
  Hive.registerAdapter(PhotoLayerAdapter());
  Hive.registerAdapter(TextLayerAdapter());
  Hive.registerAdapter(AnimationTypeAdapter());
  Hive.registerAdapter(TemplateAdapter());
  Hive.registerAdapter(AudioTrackAdapter());
  Hive.registerAdapter(FilterTypeAdapter());
  Hive.registerAdapter(EntranceAnimationAdapter());
  Hive.registerAdapter(FitModeAdapter());
  Hive.registerAdapter(BackgroundTypeAdapter());
  Hive.registerAdapter(OverlayTypeAdapter());
  Hive.registerAdapter(LiveMotionAdapter());
  Hive.registerAdapter(KeyframeAdapter());

  final projectRepo = ProjectRepository();
  await projectRepo.init();

  final mediaStorage = MediaStorageService();
  await mediaStorage.init();

  final prefs = await SharedPreferences.getInstance();
  final onboardingSeen = prefs.getBool('onboardingSeen') ?? false;

  debugPrint('Основные сервисы приложения готовы.');

  return AppServices(
    projectRepository: projectRepo,
    mediaStorage: mediaStorage,
    preferences: prefs,
    onboardingSeen: onboardingSeen,
  );
}

// ==========================================
// Основное приложение
// ==========================================

class MyApp extends ConsumerStatefulWidget {
  const MyApp({
    required this.services,
    super.key,
  });

  final AppServices services;

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _runBackgroundTasks();
    });
  }

  Future<void> _runBackgroundTasks() async {
    final services = widget.services;
    final prefs = services.preferences;

    // 1. Устанавливаем встроенную музыку.
    final bundledMusic = BundledMusicService(services.mediaStorage);

    try {
      debugPrint('Фоновая установка встроенной музыки...');
      await bundledMusic.initialize();
      debugPrint('Встроенная музыка готова.');
    } catch (e, stackTrace) {
      debugPrint('Ошибка установки встроенной музыки: $e');
      debugPrintStack(stackTrace: stackTrace);
    }

    if (!mounted) return;

    // 2. Проверяем, требуется ли создание или обновление демо.
    final isFirstLaunch = prefs.getBool('isFirstLaunch') ?? true;
    final savedDemoVersion = prefs.getInt(_demoVersionKey) ?? 0;

    if (savedDemoVersion < _demoVersion || isFirstLaunch) {
      try {
        debugPrint('Фоновое создание демопроекта...');

        await _createDemoProject(
          services.projectRepository,
          services.mediaStorage,
          bundledMusic,
          prefs,
        );

        await prefs.setInt(_demoVersionKey, _demoVersion);
        await prefs.setBool('isFirstLaunch', false);

        // Обновляем список проектов в Riverpod.
        if (mounted) {
          ref.read(projectsProvider.notifier).refresh();
        }

        debugPrint('Демопроект успешно обновлён.');
      } catch (e, stackTrace) {
        debugPrint('Ошибка создания демо-проекта: $e');
        debugPrintStack(stackTrace: stackTrace);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return _OnboardingGate(
      initialSeen: widget.services.onboardingSeen,
    );
  }
}

// ==========================================
// Демо: шесть вертикальных сцен Story 9:16
// ==========================================

Future<void> _createDemoProject(
  ProjectRepository projectRepo,
  MediaStorageService mediaStorage,
  BundledMusicService bundledMusic,
  SharedPreferences prefs,
) async {
  final demoImageNames = [
    'demo_1.jpg',
    'demo_2.jpg',
    'demo_3.jpg',
    'demo_4.jpg',
    'demo_5.jpg',
    'demo_6.jpg',
  ];

  final durations = [
    3000,
    3000,
    2500,
    2500,
    2800,
    2800,
  ];

  final transitions = [
    TransitionType.none,
    TransitionType.fade,
    TransitionType.whipPan,
    TransitionType.glitch,
    TransitionType.crossZoom,
    TransitionType.circleReveal,
  ];

  final filters = [
    FilterType.film,
    FilterType.warm,
    FilterType.vintage,
    FilterType.sepia,
    FilterType.vivid,
    FilterType.cool,
  ];

  final filterIntensities = [
    0.85,
    0.75,
    0.80,
    0.70,
    0.90,
    0.80,
  ];

  final motions = [
    LiveMotion.zoomIn,
    LiveMotion.zoomOut,
    LiveMotion.panRight,
    LiveMotion.panLeft,
    LiveMotion.breathe,
    LiveMotion.zoomIn,
  ];

  final entrances = [
    EntranceAnimation.fadeIn,
    EntranceAnimation.slideFromBottom,
    EntranceAnimation.none,
    EntranceAnimation.fadeIn,
    EntranceAnimation.zoomIn,
    EntranceAnimation.slideFromTop,
  ];

  final overlays = [
    OverlayType.film,
    OverlayType.lightleak,
    OverlayType.vhs,
    OverlayType.film,
    OverlayType.cyber,
    OverlayType.bokeh,
  ];

  final overlayIntensities = [
    0.55,
    0.65,
    0.70,
    0.45,
    0.65,
    0.60,
  ];

  final titles = [
    'КИНО',
    'ТЁПЛЫЙ СВЕТ',
    'RETRO',
    'VHS ЭФФЕКТ',
    'CYBER',
    'НОВЫЙ СТИЛЬ',
  ];

  final subtitles = [
    'Мягкий цвет и движение',
    'Световые блики',
    'Винтажная палитра',
    'Шум и глитч',
    'Неон и динамика',
    'Смелая обработка',
  ];

  final photoLayers = <PhotoLayer>[];
  final texts = <TextLayer>[];

  final tempDir = await getTemporaryDirectory();

  int timelinePosition = 0;

  for (int i = 0; i < demoImageNames.length; i++) {
    final assetName = 'assets/demo/${demoImageNames[i]}';

    File? tempFile;

    try {
      final byteData = await rootBundle.load(assetName);

      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );

      tempFile = File('${tempDir.path}/demo_temp_$i.jpg');

      await tempFile.writeAsBytes(bytes, flush: true);

      final localPath = await mediaStorage.importPhoto(tempFile.path);

      if (localPath == null) continue;

      final duration = durations[i];

      photoLayers.add(
        PhotoLayer(
          imagePath: localPath,
          durationMilliseconds: duration,
          transition: transitions[i],
          transitionDurationMs: 650,
          filter: filters[i],
          filterIntensity: filterIntensities[i],
          fitMode: FitMode.cover,
          scale: 1.0,
          offsetX: 0.0,
          offsetY: 0.0,
          liveMotion: motions[i],
          entranceAnimation: entrances[i],
          entranceDurationMs: 600,
          overlayType: overlays[i],
          overlayIntensity: overlayIntensities[i],
        ),
      );

      texts.add(
        TextLayer(
          text: titles[i],
          fontFamily: 'Unbounded',
          fontSize: 28,
          startTimeMilliseconds: timelinePosition,
          endTimeMilliseconds: timelinePosition + duration,
          animation: AnimationType.fadeIn,
          positionX: 0.5,
          positionY: 0.17,
        ),
      );

      texts.add(
        TextLayer(
          text: subtitles[i],
          fontFamily: 'Manrope',
          fontSize: 15,
          startTimeMilliseconds: timelinePosition + 350,
          endTimeMilliseconds: timelinePosition + duration,
          animation: AnimationType.slideUp,
          positionX: 0.5,
          positionY: 0.50,
        ),
      );

      timelinePosition += duration;

      debugPrint('Демо: добавлена сцена ${i + 1}');
    } catch (e) {
      debugPrint('Ошибка демо-фото $assetName: $e');
    } finally {
      if (tempFile != null && await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  if (photoLayers.isEmpty) {
    throw StateError('Не удалось загрузить ни одной фотографии демо.');
  }

  // Музыка
  final musicFiles = await mediaStorage.listMusic();

  final musicFile = bundledMusic.pickForStyle('family') ??
      (musicFiles.isNotEmpty ? musicFiles.first : null);

  AudioTrack? audioTrack;

  if (musicFile != null) {
    audioTrack = AudioTrack(
      filePath: musicFile.path,
      title: MediaStorageService.displayName(musicFile),
      isFromInternet: false,
    );
  }

  // Ищем старое демо для обновления на месте.
  VideoProject? oldDemo;

  final savedDemoId = prefs.getString(_demoIdKey);

  if (savedDemoId != null) {
    oldDemo = projectRepo.getProject(savedDemoId);
  }

  if (oldDemo == null) {
    for (final project in projectRepo.getAllProjects()) {
      if (project.name == _demoName) {
        oldDemo = project;
        break;
      }
    }
  }

  final demoProject = VideoProject(
    id: oldDemo?.id ?? const Uuid().v4(),
    name: _demoName,
    photos: photoLayers,
    texts: texts,
    audioTrack: audioTrack,
    formatId: 0,
    overlayType: OverlayType.none,
    overlayIntensity: 0.0,
    cinematicIntensity: 0.5,
  );

  await projectRepo.saveProject(demoProject);
  await prefs.setString(_demoIdKey, demoProject.id);

  debugPrint(
    'Демо готово: ${photoLayers.length} сцен, '
    'формат Story 9:16, ${timelinePosition} мс.',
  );
}

// ==========================================
// Onboarding
// ==========================================

class _OnboardingGate extends StatefulWidget {
  const _OnboardingGate({
    required this.initialSeen,
  });

  final bool initialSeen;

  @override
  State<_OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<_OnboardingGate> {
  late bool _seen = widget.initialSeen;

  Future<void> _markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboardingSeen', true);

    if (mounted) {
      setState(() => _seen = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _seen
        ? const HomeScreen()
        : OnboardingScreen(onDone: _markSeen);
  }
}

// ==========================================
// Ошибка запуска
// ==========================================

class _StartupError extends StatelessWidget {
  const _StartupError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _brandBackground,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Не удалось запустить приложение.\n$error',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white70,
            ),
          ),
        ),
      ),
    );
  }
}
