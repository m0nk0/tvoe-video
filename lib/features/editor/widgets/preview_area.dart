
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/license/license_config.dart';
import '../../../core/theme/colors.dart';
import '../../../core/utils/cinematic_render.dart';
import '../../../core/utils/live_motion.dart';
import '../../../core/utils/overlay_render.dart';
import '../../../core/utils/photo_fit.dart';
import '../../../data/models/keyframe.dart';
import '../../../data/models/photo_layer.dart';
import '../../../data/models/text_layer.dart';
import '../../../data/models/video_project.dart';
import '../../../data/providers/project_provider.dart';
import '../../../data/providers/selection_provider.dart';
import '../playback.dart';
import '../text_tools.dart' hide frameIndexForMs;
import 'transitions_render.dart';

class EditorPreviewArea extends ConsumerStatefulWidget {
  final bool scaleTextToExport;

  const EditorPreviewArea({
    super.key,
    this.scaleTextToExport = false,
  });

  @override
  ConsumerState<EditorPreviewArea> createState() =>
      _EditorPreviewAreaState();
}

class _EditorPreviewAreaState extends ConsumerState<EditorPreviewArea>
    with SingleTickerProviderStateMixin {
  bool _showControls = false;
  Timer? _hideTimer;
  int? _selText;
  int _lastFrameIdx = -1;

  late AnimationController _entranceController;

  ui.Size _imageSize = ui.Size.zero;
  String _loadedPath = '';

  final ValueNotifier<int> _overlayTimeMs = ValueNotifier<int>(0);

  // Границы видеокадра.
  final GlobalKey _previewBoundsKey = GlobalKey();

  // Границы всей рабочей области редактора.
  final GlobalKey _editorBoundsKey = GlobalKey();

  // Ключ панели нужен для измерения её фактического размера
  // после завершения layout.
  final GlobalKey _toolbarKey = GlobalKey();

  // Положение панели относительно рабочей области редактора.
  Offset _toolbarPos = const Offset(12, 12);

  @override
  void initState() {
    super.initState();

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final photos = ref.read(currentProjectProvider).photos;
      if (photos.isEmpty) return;

      final idx = frameIndexForMs(
        photos,
        ref.read(playheadMsProvider).round(),
      ).clamp(0, photos.length - 1);

      _lastFrameIdx = idx;

      _entranceController.duration = Duration(
        milliseconds: photos[idx].entranceDurationMs,
      );

      _entranceController.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _entranceController.dispose();
    _overlayTimeMs.dispose();
    super.dispose();
  }

  Future<void> _loadSize(String path) async {
    try {
      final bytes = await File(path).readAsBytes();

      final completer = Completer<ui.Size>();

      ui.decodeImageFromList(bytes, (img) {
        final decodedSize = ui.Size(
          img.width.toDouble(),
          img.height.toDouble(),
        );

        img.dispose();

        if (!completer.isCompleted) {
          completer.complete(decodedSize);
        }
      });

      final size = await completer.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => const ui.Size(1, 1),
      );

      if (mounted && _loadedPath == path) {
        setState(() => _imageSize = size);
      }
    } catch (e) {
      debugPrint('⚠️ Превью: не удалось прочитать размер фото: $e');
    }
  }

  void _ensureSize(String path) {
    if (_loadedPath == path) return;

    _loadedPath = path;
    _imageSize = ui.Size.zero;

    _loadSize(path);
  }

  // Вызывается после построения и layout.
  // Здесь безопасно получать реальные размеры RenderBox.
  void _placeToolbarNearPreview() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selText == null) return;

      final editorContext = _editorBoundsKey.currentContext;
      final previewContext = _previewBoundsKey.currentContext;

      if (editorContext == null || previewContext == null) return;

      final editorObject = editorContext.findRenderObject();
      final previewObject = previewContext.findRenderObject();

      if (editorObject is! RenderBox ||
          previewObject is! RenderBox ||
          !editorObject.hasSize ||
          !previewObject.hasSize) {
        return;
      }

      final previewTopLeft = previewObject.localToGlobal(
        Offset.zero,
        ancestor: editorObject,
      );

      final panelContext = _toolbarKey.currentContext;
      final panelObject = panelContext?.findRenderObject();

      final panelSize = panelObject is RenderBox && panelObject.hasSize
          ? panelObject.size
          : const Size(280, 60);

      final maxLeft = (editorObject.size.width - panelSize.width)
          .clamp(0.0, double.infinity)
          .toDouble();

      final maxTop = (editorObject.size.height - panelSize.height)
          .clamp(0.0, double.infinity)
          .toDouble();

      // Ставим панель около верхнего левого угла кадра.
      // При необходимости пользователь может перетащить её
      // в любую точку рабочей области.
      final nextPosition = Offset(
        (previewTopLeft.dx + 12).clamp(0.0, maxLeft).toDouble(),
        (previewTopLeft.dy + 12).clamp(0.0, maxTop).toDouble(),
      );

      if (mounted) {
        setState(() => _toolbarPos = nextPosition);
      }
    });
  }

  void _showControlsTemporarily() {
    setState(() {
      _showControls = true;
    });

    _hideTimer?.cancel();

    _hideTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _showControls = false);
      }
    });
  }

  void _togglePlay() {
    setState(() => _selText = null);
    togglePlayback(ref);
    _showControlsTemporarily();
  }

  void _onStep(int delta) {
    final project = ref.read(currentProjectProvider);

    if (project.photos.isEmpty) return;

    final currentMs = ref.read(playheadMsProvider);

    int acc = 0;
    int idx = 0;

    for (int i = 0; i < project.photos.length; i++) {
      idx = i;
      acc += project.photos[i].durationMilliseconds;

      if (currentMs < acc) break;
    }

    final next = (idx + delta).clamp(
      0,
      project.photos.length - 1,
    );

    int startMs = 0;

    for (int i = 0; i < next; i++) {
      startMs += project.photos[i].durationMilliseconds;
    }

    ref.read(playheadMsProvider.notifier).state = startMs.toDouble();

    _showControlsTemporarily();
  }

  List<int> _visibleTextIndices(
    VideoProject project,
    double playheadMs,
  ) {
    final out = <int>[];
    final ms = playheadMs.round();

    for (int i = 0; i < project.texts.length; i++) {
      final t = project.texts[i];

      if (ms >= t.startTimeMilliseconds &&
          ms <= t.endTimeMilliseconds) {
        out.add(i);
      }
    }

    return out;
  }

  void _selectText(int index) {
    setState(() => _selText = index);
    _placeToolbarNearPreview();
  }

  void _toggleTextSelection() {
    final project = ref.read(currentProjectProvider);

    final visible = _visibleTextIndices(
      project,
      ref.read(playheadMsProvider),
    );

    if (_selText != null) {
      setState(() => _selText = null);
    } else if (visible.isNotEmpty) {
      _selectText(visible.first);
    } else {
      setState(() => _selText = null);
    }

    if (_selText == null && visible.isEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'В этом моменте нет текста. Перемотай туда, где он виден.',
          ),
          backgroundColor: Colors.orange,
          duration: Duration(seconds: 2),
        ),
      );
    }

    _showControlsTemporarily();
  }

  void _deleteSelectedText() {
    if (_selText == null) return;

    ref.read(currentProjectProvider.notifier).removeText(_selText!);

    setState(() => _selText = null);

    HapticFeedback.lightImpact();
  }

  void _editSelectedText() {
    if (_selText == null) return;

    final idx = _selText!;

    ref.read(selectedTextIndexProvider.notifier).state = idx;

    setState(() => _selText = null);

    final project = ref.read(currentProjectProvider);

    final boundsKey = project.format.aspectRatio > 1.0
        ? _editorBoundsKey
        : _previewBoundsKey;

    showTextEditorDialog(
      context,
      ref,
      idx,
      boundsKey: boundsKey,
    );
  }

  void _updateTextPosition(int index, double x, double y) {
    final project = ref.read(currentProjectProvider);

    if (index >= project.texts.length) return;

    final text = project.texts[index];

    final updated = TextLayer(
      text: text.text,
      fontFamily: text.fontFamily,
      fontSize: text.fontSize,
      colorValue: text.colorValue,
      startTimeMilliseconds: text.startTimeMilliseconds,
      endTimeMilliseconds: text.endTimeMilliseconds,
      animation: text.animation,
      positionX: x,
      positionY: y,
    );

    ref.read(currentProjectProvider.notifier).updateText(index, updated);
  }

  Widget _buildBlurBackground(PhotoLayer photo) {
    return Stack(
      children: [
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 24,
              sigmaY: 24,
            ),
            child: Image.file(
              File(photo.imagePath),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        ),
        Positioned.fill(
          child: Container(
            color: Colors.black.withValues(alpha: 0.25),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final project = ref.watch(currentProjectProvider);
    final isPlaying = ref.watch(isPlayingProvider);

    final hasPhotos = project.photos.isNotEmpty;
    final playheadMs = ref.watch(playheadMsProvider);

    final safeIndex = hasPhotos
        ? frameIndexForMs(
            project.photos,
            playheadMs.round(),
          ).clamp(0, project.photos.length - 1)
        : 0;

    final currentPhoto = hasPhotos ? project.photos[safeIndex] : null;

    final currentTransition =
        currentPhoto?.transition ?? TransitionType.none;

    final currentFilter = currentPhoto?.filter;
    final liveMotion = currentPhoto?.liveMotion ?? LiveMotion.none;

    final cinematicIntensity = project.cinematicIntensity;

    final hasFrameOverlay = currentPhoto != null &&
        currentPhoto.overlayType != OverlayType.none;

    final frameOverlay =
        hasFrameOverlay ? currentPhoto.overlayType : project.overlayType;

    final frameOverlayIntensity = hasFrameOverlay
        ? currentPhoto.overlayIntensity
        : project.overlayIntensity;

    if (currentPhoto != null) {
      _ensureSize(currentPhoto.imagePath);
    }

    ref.listen<double>(playheadMsProvider, (prev, ms) {
      final newMs = ms.toInt();

      if (_overlayTimeMs.value != newMs) {
        _overlayTimeMs.value = newMs;
      }

      if (_selText != null &&
          !_visibleTextIndices(project, ms).contains(_selText)) {
        setState(() => _selText = null);
      }

      if (hasPhotos) {
        final idx = frameIndexForMs(
          project.photos,
          ms.round(),
        );

        if (idx != _lastFrameIdx) {
          _lastFrameIdx = idx;

          _entranceController.duration = Duration(
            milliseconds: project.photos[idx].entranceDurationMs,
          );

          _entranceController.forward(from: 0);
        }
      }
    });

    final frameDurationMs =
        currentPhoto?.durationMilliseconds ?? 3000;

    final segmentStartMs = hasPhotos
        ? project.photos
            .sublist(0, safeIndex)
            .fold<int>(0, (s, p) => s + p.durationMilliseconds)
        : 0;

    final elapsedInSegment = (playheadMs - segmentStartMs)
        .clamp(0.0, frameDurationMs.toDouble());

    final liveT =
        (elapsedInSegment / frameDurationMs).clamp(0.0, 1.0);

    final visibleTextIdx =
        _visibleTextIndices(project, playheadMs);

    // Повторяем расчёт фактической высоты экспортного кадра
    // из ExportService, включая ограничение по тарифу.
    final maxExportSide = LicenseConfig.maxExportSide;
    final exportScale = (
      maxExportSide /
      math.max(project.format.width, project.format.height)
    ).clamp(0.0, 1.0);

    final exportHeight =
        (project.format.height * exportScale).round().toDouble();

    final rawOverlays = buildTextOverlays(
      project,
      safeIndex,
      isEditing: _selText != null,
      onPositionChanged: _updateTextPosition,
      exportHeight:
          widget.scaleTextToExport ? exportHeight : null,
    );

    final wrappedOverlays = <Widget>[
      for (int k = 0;
          k < rawOverlays.length && k < visibleTextIdx.length;
          k++)
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectText(visibleTextIdx[k]),
            child: rawOverlays[k],
          ),
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final editorWidth = constraints.maxWidth;
        final editorHeight = constraints.maxHeight;

        // Не читаем RenderBox.size во время build.
        // Для первичного ограничения используем консервативную
        // оценку ширины панели. Точное положение выставляется
        // после layout в _placeToolbarNearPreview().
        const estimatedToolbarWidth = 280.0;
        const estimatedToolbarHeight = 60.0;

        final maxToolbarLeft =
            (editorWidth - estimatedToolbarWidth)
                .clamp(0.0, double.infinity)
                .toDouble();

        final maxToolbarTop =
            (editorHeight - estimatedToolbarHeight)
                .clamp(0.0, double.infinity)
                .toDouble();

        final toolbarLeft =
            _toolbarPos.dx.clamp(0.0, maxToolbarLeft).toDouble();

        final toolbarTop =
            _toolbarPos.dy.clamp(0.0, maxToolbarTop).toDouble();

        return Center(
          child: SizedBox.expand(
            key: _editorBoundsKey,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Превью остаётся на прежнем месте.
                Row(
                  children: [
                    _PreviewArrow(
                      icon: Icons.chevron_left,
                      enabled: hasPhotos && safeIndex > 0,
                      onTap: () => _onStep(-1),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: AspectRatio(
                          aspectRatio: project.format.aspectRatio,
                          child: Container(
                            key: _previewBoundsKey,
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.primary.withValues(alpha: 0.3),
                                width: 2,
                              ),
                            ),
                            child: !hasPhotos
                                ? const Center(
                                    child: Icon(
                                      Icons.crop_portrait,
                                      size: 64,
                                      color: AppColors.textMuted,
                                    ),
                                  )
                                : GestureDetector(
                                    onTap: () =>
                                        setState(() => _selText = null),
                                    onDoubleTap: _showControlsTemporarily,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(14),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Positioned.fill(
                                            child: AnimatedSwitcher(
                                              duration: const Duration(
                                                milliseconds: 450,
                                              ),
                                              switchInCurve: Curves.easeOut,
                                              switchOutCurve: Curves.easeIn,
                                              transitionBuilder:
                                                  (child, animation) =>
                                                      buildTransition(
                                                child,
                                                animation,
                                                currentTransition,
                                              ),
                                              child: SizedBox.expand(
                                                key: ValueKey(
                                                  '${currentPhoto!.imagePath}_$safeIndex',
                                                ),
                                                child: AnimatedBuilder(
                                                  animation: _entranceController,
                                                  builder: (context, child) =>
                                                      applyEntranceAnimation(
                                                    currentPhoto
                                                        .entranceAnimation,
                                                    _entranceController,
                                                    child!,
                                                  ),
                                                  child: ColorFiltered(
                                                    colorFilter:
                                                        ColorFilter.matrix(
                                                      FilterPresets
                                                          .matrixScaled(
                                                        currentFilter,
                                                        currentPhoto
                                                            .filterIntensity,
                                                      ),
                                                    ),
                                                    child: LayoutBuilder(
                                                      builder: (
                                                        context,
                                                        constraints,
                                                      ) {
                                                        final canvas = Size(
                                                          constraints.maxWidth,
                                                          constraints.maxHeight,
                                                        );

                                                        final dst = _imageSize ==
                                                                ui.Size.zero
                                                            ? null
                                                            : PhotoFitCalculator
                                                                .dstRect(
                                                                image:
                                                                    _imageSize,
                                                                canvas: canvas,
                                                                fitMode:
                                                                    currentPhoto
                                                                        .fitMode,
                                                                scale:
                                                                    currentPhoto
                                                                        .scale,
                                                                offsetX:
                                                                    currentPhoto
                                                                        .offsetX,
                                                                offsetY:
                                                                    currentPhoto
                                                                        .offsetY,
                                                              );

                                                        if (dst == null) {
                                                          return const SizedBox
                                                              .expand();
                                                        }

                                                        final cinematicResult =
                                                            applyLiveMotionWithCinematic(
                                                          dst,
                                                          liveMotion,
                                                          liveT,
                                                          intensity:
                                                              cinematicIntensity,
                                                        );

                                                        final liveDst =
                                                            cinematicResult
                                                                .rect;

                                                        final cinematicParams =
                                                            cinematicResult
                                                                .params;

                                                        final kt = sampleKeyframes(
                                                          currentPhoto.keyframes,
                                                          elapsedInSegment,
                                                        );

                                                        return Transform
                                                            .translate(
                                                          offset: Offset(
                                                            kt.offsetX *
                                                                canvas.width,
                                                            kt.offsetY *
                                                                canvas.height,
                                                          ),
                                                          child: Transform
                                                              .rotate(
                                                            angle: kt.rotation,
                                                            child: Transform
                                                                .scale(
                                                              scale: kt.scale,
                                                              child: Stack(
                                                                children: [
                                                                  if (currentPhoto
                                                                          .fitMode ==
                                                                      FitMode
                                                                          .contain)
                                                                    Positioned
                                                                        .fill(
                                                                      child: currentPhoto.backgroundType ==
                                                                              BackgroundType
                                                                                  .blur
                                                                          ? _buildBlurBackground(
                                                                              currentPhoto,
                                                                            )
                                                                          : Container(
                                                                              color: Color(
                                                                                currentPhoto.backgroundColor,
                                                                              ),
                                                                            ),
                                                                    ),
                                                                  Positioned(
                                                                    left: liveDst
                                                                        .left,
                                                                    top: liveDst
                                                                        .top,
                                                                    width: liveDst
                                                                        .width,
                                                                    height:
                                                                        liveDst
                                                                            .height,
                                                                    child:
                                                                        Opacity(
                                                                      opacity: kt
                                                                          .opacity
                                                                          .clamp(
                                                                        0.0,
                                                                        1.0,
                                                                      ),
                                                                      child: currentPhoto.harmonizationMatrix !=
                                                                              null
                                                                          ? ColorFiltered(
                                                                              colorFilter: ColorFilter.matrix(
                                                                                currentPhoto.harmonizationMatrix!,
                                                                              ),
                                                                              child: Image.file(
                                                                                File(currentPhoto.imagePath),
                                                                                fit: BoxFit.fill,
                                                                                errorBuilder: (
                                                                                  _,
                                                                                  __,
                                                                                  ___,
                                                                                ) =>
                                                                                    const Center(
                                                                                  child: Icon(
                                                                                    Icons.broken_image,
                                                                                    color: AppColors.error,
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                            )
                                                                          : Image.file(
                                                                              File(currentPhoto.imagePath),
                                                                              fit: BoxFit.fill,
                                                                              errorBuilder: (
                                                                                _,
                                                                                __,
                                                                                ___,
                                                                              ) =>
                                                                                  const Center(
                                                                                child: Icon(
                                                                                  Icons.broken_image,
                                                                                  color: AppColors.error,
                                                                                ),
                                                                              ),
                                                                            ),
                                                                    ),
                                                                  ),
                                                                  if (cinematicIntensity >
                                                                      0.01)
                                                                    Positioned
                                                                        .fill(
                                                                      child:
                                                                          IgnorePointer(
                                                                        child:
                                                                            CustomPaint(
                                                                          painter:
                                                                              _CinematicPainter(
                                                                            params:
                                                                                cinematicParams,
                                                                          ),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),

                                          ...wrappedOverlays,

                                          if (frameOverlay !=
                                              OverlayType.none)
                                            Positioned.fill(
                                              child: IgnorePointer(
                                                child:
                                                    ValueListenableBuilder<int>(
                                                  valueListenable:
                                                      _overlayTimeMs,
                                                  builder: (
                                                    context,
                                                    timeMs,
                                                    _,
                                                  ) =>
                                                      CustomPaint(
                                                    painter: _OverlayPainter(
                                                      type: frameOverlay,
                                                      timeMs: timeMs,
                                                      intensity:
                                                          frameOverlayIntensity,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),

                                          if (_showControls)
                                            Center(
                                              child: AnimatedOpacity(
                                                opacity:
                                                    _showControls ? 1.0 : 0.0,
                                                duration: const Duration(
                                                  milliseconds: 200,
                                                ),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 8,
                                                    vertical: 4,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black
                                                        .withValues(
                                                      alpha: 0.45,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      40,
                                                    ),
                                                  ),
                                                  child: FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        IconButton(
                                                          icon: const Icon(
                                                            Icons.skip_previous,
                                                            color: Colors.white,
                                                            size: 28,
                                                          ),
                                                          disabledColor:
                                                              AppColors
                                                                  .textMuted
                                                                  .withValues(
                                                            alpha: 0.3,
                                                          ),
                                                          onPressed: safeIndex >
                                                                  0
                                                              ? () =>
                                                                  _onStep(-1)
                                                              : null,
                                                        ),
                                                        IconButton(
                                                          icon: Icon(
                                                            isPlaying
                                                                ? Icons.pause
                                                                : Icons
                                                                    .play_arrow,
                                                            color: Colors.white,
                                                            size: 36,
                                                          ),
                                                          onPressed:
                                                              _togglePlay,
                                                        ),
                                                        IconButton(
                                                          icon: const Icon(
                                                            Icons.skip_next,
                                                            color: Colors.white,
                                                            size: 28,
                                                          ),
                                                          disabledColor:
                                                              AppColors
                                                                  .textMuted
                                                                  .withValues(
                                                            alpha: 0.3,
                                                          ),
                                                          onPressed: safeIndex <
                                                                  project.photos
                                                                          .length -
                                                                      1
                                                              ? () =>
                                                                  _onStep(1)
                                                              : null,
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        IconButton(
                                                          icon: Icon(
                                                            _selText != null
                                                                ? Icons.check
                                                                : Icons
                                                                    .text_fields,
                                                            color: _selText !=
                                                                    null
                                                                ? Colors.yellow
                                                                : Colors.white,
                                                            size: 28,
                                                          ),
                                                          onPressed:
                                                              _toggleTextSelection,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    _PreviewArrow(
                      icon: Icons.chevron_right,
                      enabled: hasPhotos &&
                          safeIndex < project.photos.length - 1,
                      onTap: () => _onStep(1),
                    ),
                  ],
                ),

                // Панель расположена вне ClipRRect.
                if (_selText != null)
                  Positioned(
                    left: toolbarLeft,
                    top: toolbarTop,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (details) {
                        // Чтение размера здесь допустимо:
                        // это обработчик пользовательского жеста.
                        final panelObject =
                            _toolbarKey.currentContext?.findRenderObject();

                        final panelSize =
                            panelObject is RenderBox && panelObject.hasSize
                                ? panelObject.size
                                : const Size(280, 60);

                        final maxLeft =
                            (editorWidth - panelSize.width)
                                .clamp(0.0, double.infinity)
                                .toDouble();

                        final maxTop =
                            (editorHeight - panelSize.height)
                                .clamp(0.0, double.infinity)
                                .toDouble();

                        setState(() {
                          _toolbarPos = Offset(
                            (toolbarLeft + details.delta.dx)
                                .clamp(0.0, maxLeft)
                                .toDouble(),
                            (toolbarTop + details.delta.dy)
                                .clamp(0.0, maxTop)
                                .toDouble(),
                          );
                        });
                      },
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          key: _toolbarKey,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.yellow.withOpacity(0.95),
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.2),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.drag_indicator,
                                size: 20,
                                color: Colors.black87,
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'Тяни текст',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.black87,
                                ),
                              ),
                              const SizedBox(width: 12),
                              _ToolbarBtn(
                                icon: Icons.delete_outline,
                                onTap: _deleteSelectedText,
                              ),
                              const SizedBox(width: 4),
                              _ToolbarBtn(
                                icon: Icons.edit_outlined,
                                onTap: _editSelectedText,
                              ),
                              const SizedBox(width: 4),
                              _ToolbarBtn(
                                icon: Icons.check,
                                onTap: () =>
                                    setState(() => _selText = null),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ToolbarBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _ToolbarBtn({
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.08),
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: 22,
          color: Colors.black87,
        ),
      ),
    );
  }
}

class _PreviewArrow extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _PreviewArrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: enabled
                  ? AppColors.primary.withValues(alpha: 0.4)
                  : AppColors.primary.withValues(alpha: 0.1),
            ),
          ),
          child: Icon(
            icon,
            color: enabled
                ? AppColors.primary
                : AppColors.textMuted.withValues(alpha: 0.3),
            size: 28,
          ),
        ),
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  final OverlayType type;
  final int timeMs;
  final double intensity;

  _OverlayPainter({
    required this.type,
    required this.timeMs,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintOverlay(
      canvas,
      type,
      timeMs,
      size.width.toInt(),
      size.height.toInt(),
      intensity,
    );
  }

  @override
  bool shouldRepaint(covariant _OverlayPainter old) =>
      old.type != type ||
      old.timeMs != timeMs ||
      old.intensity != intensity;
}

class _CinematicPainter extends CustomPainter {
  final CinematicParams params;

  _CinematicPainter({
    required this.params,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintCinematicEffects(
      canvas,
      params,
      size.width.toInt(),
      size.height.toInt(),
    );
  }

  @override
  bool shouldRepaint(covariant _CinematicPainter old) =>
      old.params != params;
}
