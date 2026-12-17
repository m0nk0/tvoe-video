
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/colors.dart';
import '../../../core/utils/beat_detector.dart';
import '../../../core/utils/overlay_render.dart';
import '../../../core/utils/photo_fit.dart';
import '../../../data/models/photo_layer.dart';
import '../../../data/models/video_project.dart';
import '../../../data/providers/project_provider.dart';
import '../../../data/providers/selection_provider.dart';
import '../playback.dart';
import '../sheets/photo_settings_sheet.dart';

// ==========================================
// Таймлайн: непрерывный плейхед (в мс)
// Режим мультивыбора кадров
// Миниатюры: фильтр → гармонизация → оверлей кадра
// Long-press меню кадра
// Кнопка «В конец» = total − 33мс
// Маркеры битов + тумблер graphic_eq
// Всплывающий ползунок зума 0.5×–2.5×
// Исправлено: Overflow всплывающего окна зума
// ==========================================

class EditorTimeline extends ConsumerStatefulWidget {
  final double zoom;
  final ValueChanged<double> onZoomChanged;

  const EditorTimeline({
    super.key,
    required this.zoom,
    required this.onZoomChanged,
  });

  @override
  ConsumerState<EditorTimeline> createState() =>
      _EditorTimelineState();
}

class _EditorTimelineState extends ConsumerState<EditorTimeline> {
  final ScrollController _controller = ScrollController();

  bool _scrubbing = false;

  bool _showBeats = true;
  BeatAnalysis? _beats;
  String? _lastTrackPath;
  double _lastDurationMs = 0;

  bool _zoomOverlayOpen = false;

  static const double _padLeft = 40.0;

  double get _pxPerMs => (80 / 3000) * widget.zoom;

  @override
  void initState() {
    super.initState();

    _controller.addListener(() {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadBeats();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadBeats() async {
    final project = ref.read(currentProjectProvider);
    final track = project.audioTrack;

    if (track == null) {
      if (!mounted) return;

      setState(() {
        _beats = null;
        _lastTrackPath = null;
      });

      return;
    }

    final totalMs = project.totalDurationMs.toDouble();

    if (track.filePath == _lastTrackPath &&
        totalMs == _lastDurationMs) {
      return;
    }

    _lastTrackPath = track.filePath;
    _lastDurationMs = totalMs;

    try {
      final analysis =
          await BeatDetector.detectBeats(track.filePath);

      if (mounted) {
        setState(() => _beats = analysis);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _beats = null);
      }
    }
  }

  double _widthOf(PhotoLayer p) =>
      (p.durationMilliseconds * _pxPerMs).clamp(48.0, 400.0);

  double _xForMs(List<PhotoLayer> photos, double ms) {
    double x = _padLeft;

    for (int i = 0; i < photos.length; i++) {
      final w = _widthOf(photos[i]);
      final d =
          photos[i].durationMilliseconds.toDouble();

      if (ms <= d) {
        return x + (d > 0 ? (ms / d) * w : 0);
      }

      x += w;
      ms -= d;
    }

    return x;
  }

  double _msPerPxAt(List<PhotoLayer> photos, double ms) {
    if (photos.isEmpty) return 0;

    final idx = frameIndexForMs(photos, ms.round());
    final p = photos[idx];
    final w = _widthOf(p);

    if (w <= 0) return 0;

    return p.durationMilliseconds / w;
  }

  void _followPlayhead(double xContent, bool active) {
    if (!active || !_controller.hasClients) return;

    final vp = _controller.position.viewportDimension;
    final max = _controller.position.maxScrollExtent;
    final xs = xContent - _controller.offset;

    if (xs > vp - 24) {
      _controller.jumpTo(
        (_controller.offset + (xs - (vp - 24)))
            .clamp(0.0, max),
      );
    } else if (xs < 24 && _controller.offset > 0) {
      _controller.jumpTo(
        (_controller.offset + (xs - 24)).clamp(0.0, max),
      );
    }
  }

  void _goStart() {
    ref.read(isPlayingProvider.notifier).state = false;
    ref.read(playheadMsProvider.notifier).state = 0;

    if (_controller.hasClients) {
      _controller.jumpTo(0);
    }

    setState(() {});
  }

  void _goEnd() {
    ref.read(isPlayingProvider.notifier).state = false;

    final photos = ref.read(currentProjectProvider).photos;

    final total = photos
        .fold<int>(
          0,
          (s, p) => s + p.durationMilliseconds,
        )
        .toDouble();

    ref.read(playheadMsProvider.notifier).state =
        (total - 33).clamp(0.0, total);

    if (_controller.hasClients) {
      _controller.jumpTo(
        _controller.position.maxScrollExtent,
      );
    }

    setState(() {});
  }

  void _openZoomOverlay() {
    setState(() => _zoomOverlayOpen = true);
  }

  void _showFrameMenu(int index) {
    final photos = ref.read(currentProjectProvider).photos;

    if (index < 0 || index >= photos.length) return;

    final photo = photos[index];
    final halfDur = photo.durationMilliseconds ~/ 2;

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(16),
        ),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: AppColors.error,
              ),
              title: const Text('Удалить кадр'),
              onTap: () {
                Navigator.pop(ctx);

                ref
                    .read(currentProjectProvider.notifier)
                    .removePhoto(index);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.copy,
                color: AppColors.primary,
              ),
              title: const Text('Дублировать'),
              onTap: () {
                Navigator.pop(ctx);

                ref
                    .read(currentProjectProvider.notifier)
                    .duplicatePhoto(index);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.cut,
                color: AppColors.primary,
              ),
              title: const Text('Разделить пополам'),
              enabled: photo.durationMilliseconds >= 200,
              onTap: () {
                Navigator.pop(ctx);

                ref
                    .read(currentProjectProvider.notifier)
                    .splitPhoto(index, halfDur);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.settings,
                color: AppColors.textSecondary,
              ),
              title: const Text('Настройки кадра'),
              onTap: () {
                Navigator.pop(ctx);

                showPhotoSettingsSheet(context, ref, index);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<double>(playheadMsProvider, (prev, ms) {
      final photos = ref.read(currentProjectProvider).photos;

      if (photos.isEmpty) return;

      final idx = frameIndexForMs(photos, ms.round());

      if (idx != ref.read(selectedPhotoIndexProvider)) {
        ref.read(selectedPhotoIndexProvider.notifier).state =
            idx;
      }

      _followPlayhead(
        _xForMs(photos, ms),
        ref.read(isPlayingProvider) || _scrubbing,
      );

      setState(() {});
    });

    ref.listen(currentProjectProvider, (prev, next) {
      if (prev?.audioTrack?.filePath !=
              next.audioTrack?.filePath ||
          prev?.totalDurationMs != next.totalDurationMs) {
        _loadBeats();
      }
    });

    final project = ref.watch(currentProjectProvider);
    final selectedIndex = ref.watch(selectedPhotoIndexProvider);
    final playheadMs = ref.watch(playheadMsProvider);
    final isPlaying = ref.watch(isPlayingProvider);
    final isSelection = ref.watch(isSelectionModeProvider);
    final selectedFrames = ref.watch(selectedFramesProvider);

    final totalMs = project.photos.fold<int>(
      0,
      (sum, p) => sum + p.durationMilliseconds,
    );

    final offset =
        _controller.hasClients ? _controller.offset : 0.0;

    final xScreen =
        _xForMs(project.photos, playheadMs) - offset;

    return Column(
      children: [
        SizedBox(
          height: 32,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: isSelection
                ? Row(
                    children: [
                      _EdgeButton(
                        icon: Icons.close,
                        onTap: () =>
                            SelectionController(ref).exit(),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Center(
                          child: Text(
                            'Выбрано: ${selectedFrames.length}',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message:
                            'Длительность выбранных кадров',
                        child: _EdgeButton(
                          icon: Icons.timer_outlined,
                          onTap: () {
                            if (selectedFrames.isEmpty) return;

                            final sorted =
                                selectedFrames.toList()..sort();

                            showPhotoSettingsSheet(
                              context,
                              ref,
                              sorted.first,
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () =>
                            SelectionController(ref).selectAll(
                          project.photos.length,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppColors.primary
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            'Все',
                            style: GoogleFonts.manrope(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () =>
                            SelectionController(ref).clear(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppColors.primary
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                          child: Text(
                            'Сброс',
                            style: GoogleFonts.manrope(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      _EdgeButton(
                        icon: Icons.first_page,
                        onTap: _goStart,
                      ),
                      Expanded(
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GestureDetector(
                                onTap: () => togglePlayback(ref),
                                child: Container(
                                  width: 34,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: AppColors.primary,
                                    borderRadius:
                                        BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    isPlaying
                                        ? Icons.pause
                                        : Icons.play_arrow,
                                    size: 18,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${_fmtMs(playheadMs.round())} / ${_fmtMs(totalMs)}',
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Выбрать несколько кадров',
                        child: GestureDetector(
                          onTap: () {
                            if (project.photos.isEmpty) return;

                            SelectionController(ref)
                                .enter(selectedIndex);

                            ScaffoldMessenger.of(context)
                                .showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Отмечайте кадры тапом. ⏱ — длительность для всех, ✕ — выход',
                                ),
                                duration: Duration(seconds: 3),
                              ),
                            );
                          },
                          child: Container(
                            width: 40,
                            height: 28,
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius:
                                  BorderRadius.circular(8),
                              border: Border.all(
                                color: AppColors.primary
                                    .withValues(alpha: 0.3),
                              ),
                            ),
                            child: const Icon(
                              Icons.checklist,
                              size: 16,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (project.audioTrack != null &&
                          _beats != null)
                        Tooltip(
                          message: _showBeats
                              ? 'Скрыть маркеры битов'
                              : 'Показать маркеры битов',
                          child: GestureDetector(
                            onTap: () => setState(
                              () => _showBeats = !_showBeats,
                            ),
                            child: Container(
                              width: 40,
                              height: 28,
                              decoration: BoxDecoration(
                                color: _showBeats
                                    ? AppColors.primary
                                    : AppColors.surface,
                                borderRadius:
                                    BorderRadius.circular(8),
                                border: Border.all(
                                  color: AppColors.primary
                                      .withValues(alpha: 0.3),
                                ),
                              ),
                              child: Icon(
                                Icons.graphic_eq,
                                size: 16,
                                color: _showBeats
                                    ? Colors.white
                                    : AppColors.primary,
                              ),
                            ),
                          ),
                        ),
                      if (project.audioTrack != null &&
                          _beats != null)
                        const SizedBox(width: 8),
                      Tooltip(
                        message: 'Масштаб таймлайна',
                        child: GestureDetector(
                          onTap: _openZoomOverlay,
                          child: Container(
                            width: 40,
                            height: 28,
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius:
                                  BorderRadius.circular(8),
                              border: Border.all(
                                color: AppColors.primary
                                    .withValues(alpha: 0.3),
                              ),
                            ),
                            child: const Icon(
                              Icons.zoom_in,
                              size: 16,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _EdgeButton(
                        icon: Icons.last_page,
                        onTap: _goEnd,
                      ),
                    ],
                  ),
          ),
        ),

        Expanded(
          child: Stack(
            children: [
              ReorderableListView.builder(
                scrollDirection: Axis.horizontal,
                scrollController: _controller,
                padding: const EdgeInsets.symmetric(
                  horizontal: 40,
                  vertical: 12,
                ),
                itemCount: project.photos.length,
                onReorder: (oldIndex, newIndex) => ref
                    .read(currentProjectProvider.notifier)
                    .reorderPhotos(oldIndex, newIndex),
                itemBuilder: (context, index) {
                  final photo = project.photos[index];

                  return _TimelineItem(
                    key: ValueKey(
                      '${photo.imagePath}_$index',
                    ),
                    photo: photo,
                    isSelected: index == selectedIndex,
                    selectionMode: isSelection,
                    isChecked: selectedFrames.contains(index),
                    width: _widthOf(photo),
                    onTap: () {
                      if (isSelection) {
                        SelectionController(ref).toggle(index);
                      } else {
                        ref
                            .read(selectedPhotoIndexProvider.notifier)
                            .state = index;

                        ref
                            .read(playheadMsProvider.notifier)
                            .state = frameStartMs(
                          project.photos,
                          index,
                        ).toDouble();

                        showPhotoSettingsSheet(
                          context,
                          ref,
                          index,
                        );
                      }
                    },
                    onLongPress: () => _showFrameMenu(index),
                  );
                },
              ),

              if (_showBeats &&
                  _beats != null &&
                  project.audioTrack != null &&
                  !isSelection)
                ..._buildBeatMarkers(
                  project,
                  totalMs,
                  offset,
                ),

              if (project.photos.isNotEmpty && !isSelection)
                Positioned(
                  left: xScreen - 12,
                  width: 24,
                  top: 0,
                  bottom: 0,
                  child: GestureDetector(
                    onHorizontalDragStart: (_) {
                      _scrubbing = true;
                    },
                    onHorizontalDragUpdate: (details) {
                      final photos =
                          ref.read(currentProjectProvider).photos;

                      if (photos.isEmpty) return;

                      final ms = ref.read(playheadMsProvider);

                      final deltaMs =
                          details.delta.dx *
                              _msPerPxAt(photos, ms);

                      ref
                          .read(playheadMsProvider.notifier)
                          .state = (ms + deltaMs)
                              .clamp(0.0, totalMs.toDouble());
                    },
                    onHorizontalDragEnd: (_) {
                      _scrubbing = false;
                    },
                    child: Container(
                      color: Colors.transparent,
                      child: Column(
                        children: [
                          CustomPaint(
                            size: const Size(16, 12),
                            painter: _TrianglePainter(
                              color: AppColors.primary,
                            ),
                          ),
                          Expanded(
                            child: Container(
                              width: 2,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // ======================================
              // ВСПЛЫВАЮЩЕЕ ОКНО ЗУМА
              // Исправлено переполнение по высоте
              // ======================================

              if (_zoomOverlayOpen)
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _zoomOverlayOpen = false;
                      });
                    },
                    child: Container(
                      color: Colors.black.withOpacity(0.55),
                      child: SafeArea(
                        bottom: true,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return Align(
                              alignment: Alignment.bottomCenter,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  bottom: 12,
                                  left: 12,
                                  right: 12,
                                ),
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight:
                                        constraints.maxHeight * 0.9,
                                  ),
                                  child: SingleChildScrollView(
                                    physics:
                                        const ClampingScrollPhysics(),
                                    child: GestureDetector(
                                      onTap: () {},
                                      child: Container(
                                        width:
                                            MediaQuery.of(context)
                                                    .size
                                                    .width *
                                                0.85,
                                        padding:
                                            const EdgeInsets.fromLTRB(
                                          16,
                                          20,
                                          16,
                                          16,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.surface,
                                          borderRadius:
                                              BorderRadius.circular(16),
                                          border: Border.all(
                                            color: AppColors.primary
                                                .withValues(alpha: 0.4),
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black
                                                  .withOpacity(0.4),
                                              blurRadius: 20,
                                              offset:
                                                  const Offset(0, 10),
                                            ),
                                          ],
                                        ),
                                        child: Column(
                                          mainAxisSize:
                                              MainAxisSize.min,
                                          children: [
                                            Row(
                                              children: [
                                                const Icon(
                                                  Icons.zoom_in,
                                                  color:
                                                      AppColors.primary,
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    'Масштаб таймлайна',
                                                    style: GoogleFonts
                                                        .unbounded(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: AppColors
                                                          .textPrimary,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  '×${widget.zoom.toStringAsFixed(2)}',
                                                  style: GoogleFonts
                                                      .jetBrainsMono(
                                                    fontSize: 13,
                                                    color:
                                                        AppColors.primary,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                GestureDetector(
                                                  onTap: () {
                                                    setState(() {
                                                      _zoomOverlayOpen =
                                                          false;
                                                    });
                                                  },
                                                  child: Container(
                                                    width: 28,
                                                    height: 28,
                                                    decoration:
                                                        BoxDecoration(
                                                      color: AppColors
                                                          .surfaceLight,
                                                      shape:
                                                          BoxShape.circle,
                                                    ),
                                                    child: const Icon(
                                                      Icons.close,
                                                      size: 16,
                                                      color: AppColors
                                                          .textMuted,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),

                                            const SizedBox(height: 16),

                                            SliderTheme(
                                              data: SliderThemeData(
                                                trackHeight: 6,
                                                thumbShape:
                                                    const RoundSliderThumbShape(
                                                  enabledThumbRadius: 10,
                                                ),
                                                activeTrackColor:
                                                    AppColors.primary,
                                                inactiveTrackColor:
                                                    AppColors.surfaceLight,
                                                thumbColor:
                                                    AppColors.primary,
                                                overlayColor: AppColors
                                                    .primary
                                                    .withValues(
                                                  alpha: 0.2,
                                                ),
                                              ),
                                              child: Slider(
                                                value: widget.zoom,
                                                min: 0.5,
                                                max: 2.5,
                                                divisions: 40,
                                                onChanged:
                                                    widget.onZoomChanged,
                                              ),
                                            ),

                                            Padding(
                                              padding:
                                                  const EdgeInsets
                                                      .symmetric(
                                                horizontal: 4,
                                              ),
                                              child: Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment
                                                        .spaceBetween,
                                                children: [
                                                  Text(
                                                    '0.5× • обзор',
                                                    style: GoogleFonts
                                                        .manrope(
                                                      fontSize: 10,
                                                      color: AppColors
                                                          .textMuted,
                                                    ),
                                                  ),
                                                  Text(
                                                    '2.5× • детально',
                                                    style: GoogleFonts
                                                        .manrope(
                                                      fontSize: 10,
                                                      color: AppColors
                                                          .textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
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
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildBeatMarkers(
    VideoProject project,
    int totalMs,
    double offset,
  ) {
    if (_beats == null || totalMs <= 0) return [];

    final markers = <Widget>[];
    final track = project.audioTrack!;
    final trackStartMs = track.startTime * 1000;

    for (final beatSec in _beats!.beats) {
      final beatMs = trackStartMs + (beatSec * 1000);

      if (beatMs < 0 || beatMs > totalMs) continue;

      final photos = project.photos;

      double x = _padLeft;
      double acc = 0;

      for (int i = 0; i < photos.length; i++) {
        final w = _widthOf(photos[i]);
        final d =
            photos[i].durationMilliseconds.toDouble();

        if (beatMs <= acc + d) {
          final local = beatMs - acc;

          x += d > 0 ? (local / d) * w : 0;
          break;
        }

        x += w;
        acc += d;
      }

      final screenX = x - offset;

      if (screenX < -50 || screenX > 5000) continue;

      markers.add(
        Positioned(
          left: screenX,
          top: 52,
          bottom: 48,
          child: Container(
            width: 1,
            color: AppColors.primary.withValues(alpha: 0.4),
          ),
        ),
      );
    }

    return markers;
  }
}

// ==========================================
// КНОПКИ КРАЁВ ТАЙМЛАЙНА
// ==========================================

class _EdgeButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _EdgeButton({
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 28,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppColors.primary.withValues(alpha: 0.3),
          ),
        ),
        child: Icon(
          icon,
          size: 18,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

// ==========================================
// ФОРМАТИРОВАНИЕ ВРЕМЕНИ
// ==========================================

String _fmtMs(int ms) {
  final d = Duration(milliseconds: ms);
  final m = d.inMinutes;
  final s = d.inSeconds % 60;

  return '$m:${s.toString().padLeft(2, '0')}';
}

// ==========================================
// ЭЛЕМЕНТ ТАЙМЛАЙНА
// ==========================================

class _TimelineItem extends StatelessWidget {
  final PhotoLayer photo;
  final bool isSelected;
  final bool selectionMode;
  final bool isChecked;
  final double width;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _TimelineItem({
    super.key,
    required this.photo,
    required this.isSelected,
    required this.selectionMode,
    required this.isChecked,
    required this.width,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: width,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.surfaceLight,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: selectionMode
                      ? (isChecked
                          ? AppColors.primary
                          : Colors.transparent)
                      : (isSelected
                          ? AppColors.primary
                          : Colors.transparent),
                  width: 2,
                ),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Opacity(
                      opacity:
                          selectionMode && !isChecked ? 0.45 : 1.0,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: _FittedThumb(photo: photo),
                      ),
                    ),
                  ),
                  if (selectionMode)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: isChecked
                              ? AppColors.primary
                              : Colors.black54,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white,
                            width: 1.5,
                          ),
                        ),
                        child: isChecked
                            ? const Icon(
                                Icons.check,
                                size: 14,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${(photo.durationMilliseconds / 1000).toStringAsFixed(1)}s',
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: isSelected && !selectionMode
                    ? AppColors.primary
                    : AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// МИНИАТЮРА КАДРА
// ==========================================

class _FittedThumb extends StatefulWidget {
  final PhotoLayer photo;

  const _FittedThumb({
    required this.photo,
  });

  @override
  State<_FittedThumb> createState() => _FittedThumbState();
}

class _FittedThumbState extends State<_FittedThumb> {
  ui.Size _size = ui.Size.zero;
  String _loadedPath = '';

  @override
  void initState() {
    super.initState();
    _load(widget.photo.imagePath);
  }

  @override
  void didUpdateWidget(covariant _FittedThumb oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.photo.imagePath !=
        widget.photo.imagePath) {
      _load(widget.photo.imagePath);
    }
  }

  Future<void> _load(String path) async {
    _loadedPath = path;

    try {
      final bytes = await File(path).readAsBytes();

      final completer = Completer<ui.Size>();

      ui.decodeImageFromList(bytes, (img) {
        if (!completer.isCompleted) {
          completer.complete(
            ui.Size(
              img.width.toDouble(),
              img.height.toDouble(),
            ),
          );
        }
      });

      final size = await completer.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => const ui.Size(1, 1),
      );

      if (mounted && _loadedPath == path) {
        setState(() => _size = size);
      }
    } catch (_) {}
  }

  Widget _graded(PhotoLayer photo, Widget child) {
    if (photo.harmonizationMatrix == null) {
      return child;
    }

    return ColorFiltered(
      colorFilter: ColorFilter.matrix(
        photo.harmonizationMatrix!,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;

    return ColorFiltered(
      colorFilter: ColorFilter.matrix(
        FilterPresets.matrixScaled(
          photo.filter,
          photo.filterIntensity,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final canvas = Size(
            constraints.maxWidth,
            constraints.maxHeight,
          );

          if (_size == ui.Size.zero) {
            return _graded(
              photo,
              Image.file(
                File(photo.imagePath),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(
                  Icons.broken_image,
                  color: AppColors.error,
                ),
              ),
            );
          }

          final dst = PhotoFitCalculator.dstRect(
            image: _size,
            canvas: canvas,
            fitMode: photo.fitMode,
            scale: photo.scale,
            offsetX: photo.offsetX,
            offsetY: photo.offsetY,
          );

          return Stack(
            children: [
              if (photo.fitMode == FitMode.contain)
                Positioned.fill(
                  child: Container(
                    color:
                        photo.backgroundType == BackgroundType.color
                            ? Color(photo.backgroundColor)
                            : AppColors.surface,
                  ),
                ),
              Positioned(
                left: dst.left,
                top: dst.top,
                width: dst.width,
                height: dst.height,
                child: _graded(
                  photo,
                  Image.file(
                    File(photo.imagePath),
                    fit: BoxFit.fill,
                    errorBuilder: (_, __, ___) =>
                        const Icon(
                      Icons.broken_image,
                      color: AppColors.error,
                    ),
                  ),
                ),
              ),
              if (photo.overlayType != OverlayType.none)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ThumbOverlayPainter(
                        type: photo.overlayType,
                        intensity: photo.overlayIntensity,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ==========================================
// УКАЗАТЕЛЬ ПЛЕЙХЕДА
// ==========================================

class _TrianglePainter extends CustomPainter {
  final Color color;

  _TrianglePainter({
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(
    covariant CustomPainter oldDelegate,
  ) =>
      false;
}

// ==========================================
// ОВЕРЛЕЙ МИНИАТЮРЫ
// ==========================================

class _ThumbOverlayPainter extends CustomPainter {
  final OverlayType type;
  final double intensity;

  _ThumbOverlayPainter({
    required this.type,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintOverlay(
      canvas,
      type,
      0,
      size.width.toInt(),
      size.height.toInt(),
      intensity,
    );
  }

  @override
  bool shouldRepaint(
    covariant _ThumbOverlayPainter old,
  ) =>
      old.type != type || old.intensity != intensity;
}
