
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
const _brandMint = Color(0xFF39E2B2);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const BootstrapApp());
}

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

    Widget home;

    if (_error != null) {
      home = _StartupError(error: _error!);
    } else if (services == null) {
      home = const _StartupLoading();
    } else {
      home = ProviderScope(
        overrides: [
          projectRepositoryProvider.overrideWithValue(
            services.projectRepository,
          ),
          mediaStorageProvider.overrideWithValue(
            services.mediaStorage,
          ),
        ],
        child: const MyApp(),
      );
    }

    return MaterialApp(
      title: 'Твой Клип',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme.copyWith(
        scaffoldBackgroundColor: _brandBackground,
      ),
      home: home,
    );
  }
}

// ==========================================
// Минимальный экран загрузки без анимации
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
  });

  final ProjectRepository projectRepository;
  final MediaStorageService mediaStorage;
}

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

  final prefs = await SharedPreferences.getInstance();
  final isFirstLaunch = prefs.getBool('isFirstLaunch') ?? true;

  if (isFirstLaunch) {
    print('🚀 Первый запуск! Создаем демо-проект...');

    try {
      await _createDemoProject();
      await prefs.setBool('isFirstLaunch', false);
      print('✅ Демо-проект успешно создан!');
    } catch (e) {
      print('⚠️ Ошибка создания демо-проекта (не критично): $e');
    }
  }

  final projectRepo = ProjectRepository();
  await projectRepo.init();

  final mediaStorage = MediaStorageService();
  await mediaStorage.init();

  final bundledMusic = BundledMusicService(mediaStorage);
  await bundledMusic.initialize();

  return AppServices(
    projectRepository: projectRepo,
    mediaStorage: mediaStorage,
  );
}

// ==========================================
// Создание демо-проекта: Тематический Showcase
// ==========================================

Future<void> _createDemoProject() async {
  final mediaStorage = MediaStorageService();
  await mediaStorage.init();

  final projectRepo = ProjectRepository();
  await projectRepo.init();

  final demoImageNames = [
    'demo_1.jpg',
    'demo_2.jpg',
    'demo_3.jpg',
    'demo_4.jpg',
    'demo_5.jpg',
    'demo_6.jpg',
  ];

  final photoLayers = <PhotoLayer>[];

  // ПАРА 1: Кинематографичный стиль
  for (int i = 0; i < 2; i++) {
    final assetName = 'assets/demo/${demoImageNames[i]}';

    try {
      final byteData = await rootBundle.load(assetName);
      final bytes = byteData.buffer.asUint8List();

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/demo_temp_$i.jpg');
      await tempFile.writeAsBytes(bytes);

      final localPath = await mediaStorage.importPhoto(tempFile.path);
      if (localPath == null) continue;

      photoLayers.add(
        PhotoLayer(
          imagePath: localPath,
          durationMilliseconds: 3000,
          transition: i == 0
              ? TransitionType.none
              : TransitionType.fade,
          filter: FilterType.film,
          filterIntensity: 0.85,
          liveMotion: LiveMotion.zoomIn,
          entranceAnimation: EntranceAnimation.fadeIn,
          entranceDurationMs: 700,
          overlayType: OverlayType.cinema,
          overlayIntensity: 0.6,
        ),
      );

      if (tempFile.existsSync()) tempFile.deleteSync();
    } catch (e) {
      print('⚠️ Ошибка демо-фото $assetName: $e');
    }
  }

  // ПАРА 2: Ретро/VHS стиль
  for (int i = 2; i < 4; i++) {
    final assetName = 'assets/demo/${demoImageNames[i]}';

    try {
      final byteData = await rootBundle.load(assetName);
      final bytes = byteData.buffer.asUint8List();

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/demo_temp_$i.jpg');
      await tempFile.writeAsBytes(bytes);

      final localPath = await mediaStorage.importPhoto(tempFile.path);
      if (localPath == null) continue;

      photoLayers.add(
        PhotoLayer(
          imagePath: localPath,
          durationMilliseconds: 2500,
          transition: i == 2
              ? TransitionType.whipPan
              : TransitionType.glitch,
          filter: FilterType.vintage,
          filterIntensity: 0.7,
          liveMotion: LiveMotion.panRight,
          overlayType: OverlayType.vhs,
          overlayIntensity: 0.8,
        ),
      );

      if (tempFile.existsSync()) tempFile.deleteSync();
    } catch (e) {
      print('⚠️ Ошибка демо-фото $assetName: $e');
    }
  }

  // ПАРА 3: Современный/Кибер стиль
  for (int i = 4; i < 6; i++) {
    final assetName = 'assets/demo/${demoImageNames[i]}';

    try {
      final byteData = await rootBundle.load(assetName);
      final bytes = byteData.buffer.asUint8List();

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/demo_temp_$i.jpg');
      await tempFile.writeAsBytes(bytes);

      final localPath = await mediaStorage.importPhoto(tempFile.path);
      if (localPath == null) continue;

      photoLayers.add(
        PhotoLayer(
          imagePath: localPath,
          durationMilliseconds: 2800,
          transition: i == 4
              ? TransitionType.crossZoom
              : TransitionType.circleReveal,
          filter: FilterType.vivid,
          filterIntensity: 0.9,
          liveMotion: LiveMotion.breathe,
          overlayType: OverlayType.cyber,
          overlayIntensity: 0.7,
        ),
      );

      if (tempFile.existsSync()) tempFile.deleteSync();
    } catch (e) {
      print('⚠️ Ошибка демо-фото $assetName: $e');
    }
  }

  // Музыка
  final bundledMusic = BundledMusicService(mediaStorage);
  await bundledMusic.initialize();

  final musicFile = bundledMusic.pickForStyle('family') ??
      (await mediaStorage.listMusic()).firstOrNull;

  AudioTrack? audioTrack;

  if (musicFile != null) {
    audioTrack = AudioTrack(
      filePath: musicFile.path,
      title: MediaStorageService.displayName(musicFile),
      isFromInternet: false,
    );
  }

  // Текстовые пояснения
  final texts = [
    TextLayer(
      text: 'КИНЕМАТОГРАФИЧНЫЙ',
      startTimeMilliseconds: 0,
      endTimeMilliseconds: 3000,
      animation: AnimationType.fadeIn,
      fontSize: 32,
      positionX: 0.5,
      positionY: 0.15,
    ),
    TextLayer(
      text: 'Film + Cinema Overlay',
      startTimeMilliseconds: 1000,
      endTimeMilliseconds: 3000,
      animation: AnimationType.slideUp,
      fontSize: 18,
      positionX: 0.5,
      positionY: 0.22,
    ),
    TextLayer(
      text: 'РЕТРО / VHS',
      startTimeMilliseconds: 6000,
      endTimeMilliseconds: 9000,
      animation: AnimationType.typewriter,
      fontSize: 32,
      positionX: 0.5,
      positionY: 0.15,
    ),
    TextLayer(
      text: 'WhipPan + Glitch Transitions',
      startTimeMilliseconds: 7000,
      endTimeMilliseconds: 9000,
      animation: AnimationType.slideUp,
      fontSize: 18,
      positionX: 0.5,
      positionY: 0.22,
    ),
    TextLayer(
      text: 'КИБЕР / СОВРЕМЕННЫЙ',
      startTimeMilliseconds: 11000,
      endTimeMilliseconds: 14000,
      animation: AnimationType.fadeIn,
      fontSize: 32,
      positionX: 0.5,
      positionY: 0.15,
    ),
    TextLayer(
      text: 'CrossZoom + Cyber Overlay',
      startTimeMilliseconds: 12000,
      endTimeMilliseconds: 14000,
      animation: AnimationType.slideDown,
      fontSize: 18,
      positionX: 0.5,
      positionY: 0.22,
    ),
    TextLayer(
      text: 'Попробуй создать свой стиль!',
      startTimeMilliseconds: 15000,
      endTimeMilliseconds: 17500,
      animation: AnimationType.fadeIn,
      fontSize: 24,
      positionX: 0.5,
      positionY: 0.5,
    ),
  ];

  final demoProject = VideoProject(
    id: const Uuid().v4(),
    name: 'Демо: 3 Стиля',
    photos: photoLayers,
    texts: texts,
    audioTrack: audioTrack,
    formatId: 0,
    overlayType: OverlayType.none,
    overlayIntensity: 0.0,
    cinematicIntensity: 0.5,
  );

  await projectRepo.saveProject(demoProject);
}

// ==========================================
// Основное приложение
// ==========================================

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const _OnboardingGate();
  }
}

class _OnboardingGate extends StatefulWidget {
  const _OnboardingGate();

  @override
  State<_OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<_OnboardingGate> {
  Future<bool>? _seen;

  @override
  void initState() {
    super.initState();
    _seen = _load();
  }

  Future<bool> _load() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool('onboardingSeen') ?? false;
  }

  Future<void> _markSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('onboardingSeen', true);

    if (mounted) {
      setState(() {
        _seen = Future.value(true);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _seen,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            backgroundColor: _brandBackground,
            body: Center(
              child: CircularProgressIndicator(
                color: _brandMint,
              ),
            ),
          );
        }

        return (snap.data ?? false)
            ? const HomeScreen()
            : OnboardingScreen(onDone: _markSeen);
      },
    );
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
