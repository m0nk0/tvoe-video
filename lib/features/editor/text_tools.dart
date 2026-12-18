
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/theme/colors.dart';
import '../../data/models/photo_layer.dart';
import '../../data/models/text_layer.dart';
import '../../data/models/video_project.dart';
import '../../data/providers/project_provider.dart';

// ==========================================
// Хелперы таймлайна
// ==========================================
int frameStartMs(List<PhotoLayer> photos, int index) {
  int sum = 0;
  for (int i = 0; i < index && i < photos.length; i++) {
    sum += photos[i].durationMilliseconds;
  }
  return sum;
}

int frameIndexForMs(List<PhotoLayer> photos, int ms) {
  int sum = 0;
  for (int i = 0; i < photos.length; i++) {
    sum += photos[i].durationMilliseconds;
    if (ms < sum) return i;
  }
  return photos.isEmpty ? 0 : photos.length - 1;
}

List<int> visibleTextIndices(VideoProject project, int frameIndex) {
  if (project.photos.isEmpty || frameIndex >= project.photos.length) {
    return [];
  }

  final start = frameStartMs(project.photos, frameIndex);
  final end = start + project.photos[frameIndex].durationMilliseconds;

  final result = <int>[];

  for (int i = 0; i < project.texts.length; i++) {
    final t = project.texts[i];

    if (t.startTimeMilliseconds < end &&
        t.endTimeMilliseconds > start) {
      result.add(i);
    }
  }

  return result;
}

/// Список виджет-оверлеев текста для превью.
///
/// exportHeight — фактическая высота экспортируемого кадра.
/// Если null, используется прежний масштаб текста.
List<Widget> buildTextOverlays(
  VideoProject project,
  int frameIndex, {
  bool isEditing = false,
  Function(int index, double x, double y)? onPositionChanged,
  double? exportHeight,
}) {
  return visibleTextIndices(project, frameIndex)
      .map(
        (i) => TextOverlayWidget(
          text: project.texts[i],
          frameIndex: frameIndex,
          isEditing: isEditing,
          exportHeight: exportHeight,
          onPositionChanged: (x, y) {
            onPositionChanged?.call(i, x, y);
          },
        ),
      )
      .toList();
}

// ==========================================
// Оверлей текста на превью (с перетаскиванием)
// ==========================================
class TextOverlayWidget extends StatefulWidget {
  final TextLayer text;
  final int frameIndex;
  final bool isEditing;
  final double? exportHeight;
  final Function(double x, double y)? onPositionChanged;

  const TextOverlayWidget({
    super.key,
    required this.text,
    required this.frameIndex,
    this.isEditing = false,
    this.exportHeight,
    this.onPositionChanged,
  });

  @override
  State<TextOverlayWidget> createState() => _TextOverlayWidgetState();
}

class _TextOverlayWidgetState extends State<TextOverlayWidget> {
  late double _currentX;
  late double _currentY;

  @override
  void initState() {
    super.initState();
    _currentX = widget.text.positionX;
    _currentY = widget.text.positionY;
  }

  @override
  void didUpdateWidget(covariant TextOverlayWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.text != widget.text) {
      _currentX = widget.text.positionX;
      _currentY = widget.text.positionY;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final previewSize = constraints.biggest;
        final previewHeight = previewSize.height;

        // По умолчанию сохраняем прежний размер текста.
        double fontScale = 1.0;

        // Повторяем формулу масштабирования ExportService:
        // exportFontScale = clamp(exportHeight / 600, 0.8, 3.0)
        //
        // Затем переводим экспортный размер шрифта
        // в логические пиксели текущего превью.
        if (widget.exportHeight != null &&
            widget.exportHeight!.isFinite &&
            widget.exportHeight! > 0 &&
            previewHeight.isFinite &&
            previewHeight > 0) {
          final exportFontScale =
              (widget.exportHeight! / 600.0).clamp(0.8, 3.0);

          fontScale =
              exportFontScale * previewHeight / widget.exportHeight!;
        }

        return SizedBox.expand(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: widget.isEditing
                ? (details) {
                    if (previewSize.width <= 0 ||
                        previewSize.height <= 0) {
                      return;
                    }

                    setState(() {
                      _currentX = (
                        _currentX + details.delta.dx / previewSize.width
                      ).clamp(0.0, 1.0);

                      _currentY = (
                        _currentY + details.delta.dy / previewSize.height
                      ).clamp(0.0, 1.0);
                    });

                    widget.onPositionChanged?.call(
                      _currentX,
                      _currentY,
                    );
                  }
                : null,
            child: Align(
              alignment: Alignment(
                _currentX * 2 - 1,
                _currentY * 2 - 1,
              ),
              child: TweenAnimationBuilder<double>(
                key: ValueKey(
                  '${widget.text.text}_${widget.text.startTimeMilliseconds}_${widget.frameIndex}',
                ),
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOut,
                builder: (context, t, _) {
                  Widget content = _buildContent(t, fontScale);

                  if (widget.isEditing) {
                    content = Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.yellow,
                          width: 2,
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: content,
                    );
                  }

                  switch (widget.text.animation) {
                    case AnimationType.none:
                      return content;

                    case AnimationType.fadeIn:
                      return Opacity(
                        opacity: t.clamp(0.0, 1.0),
                        child: content,
                      );

                    case AnimationType.slideUp:
                      return Transform.translate(
                        offset: Offset(0, (1 - t) * 40),
                        child: Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: content,
                        ),
                      );

                    case AnimationType.slideDown:
                      return Transform.translate(
                        offset: Offset(0, -(1 - t) * 40),
                        child: Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: content,
                        ),
                      );

                    case AnimationType.typewriter:
                      return content;
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(double t, double fontScale) {
    final color = Color(widget.text.colorValue);
    final isTitle = widget.text.fontFamily == 'Unbounded';

    final shownText = widget.text.animation == AnimationType.typewriter
        ? widget.text.text.substring(
            0,
            (widget.text.text.length * t.clamp(0.0, 1.0)).round(),
          )
        : widget.text.text;

    final textStyle = isTitle
        ? GoogleFonts.unbounded(
            fontSize: widget.text.fontSize * fontScale,
            fontWeight: FontWeight.w800,
            color: color,
            shadows: [
              Shadow(
                color: Colors.black.withOpacity(0.7),
                blurRadius: 8 * fontScale,
              ),
            ],
          )
        : GoogleFonts.manrope(
            fontSize: widget.text.fontSize * fontScale,
            fontWeight: FontWeight.w600,
            color: color,
          );

    if (isTitle) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          shownText,
          textAlign: TextAlign.center,
          style: textStyle,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        shownText,
        textAlign: TextAlign.center,
        style: textStyle.copyWith(
          shadows: [
            Shadow(
              color: Colors.black.withOpacity(0.85),
              blurRadius: 6 * fontScale,
            ),
            Shadow(
              color: Colors.black.withOpacity(0.5),
              blurRadius: 2 * fontScale,
            ),
          ],
        ),
      ),
    );
  }
}

// ==========================================
// Менеджер текстов (bottom sheet)
// ==========================================
void showTextManagerSheet(BuildContext context, WidgetRef ref) {
  final project = ref.read(currentProjectProvider);

  if (project.photos.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Сначала добавьте фото'),
        backgroundColor: AppColors.surface,
        behavior: SnackBarBehavior.floating,
      ),
    );
    return;
  }

  showModalBottomSheet(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(20),
      ),
    ),
    builder: (sheetContext) {
      final systemBottomInset =
          MediaQuery.of(sheetContext).padding.bottom;

      return SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: systemBottomInset),
        child: StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final texts = ref.read(currentProjectProvider).texts;
            final photos = ref.read(currentProjectProvider).photos;

            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Text(
                    'Текст на видео',
                    style: GoogleFonts.unbounded(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (texts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Пока нет текста. Добавьте заголовок или субтитры.',
                        style: GoogleFonts.manrope(
                          fontSize: 14,
                          color: AppColors.textMuted,
                        ),
                      ),
                    )
                  else
                    ...List.generate(texts.length, (index) {
                      final t = texts[index];
                      final frame = frameIndexForMs(
                        photos,
                        t.startTimeMilliseconds,
                      );
                      final isTitle = t.fontFamily == 'Unbounded';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.primary.withOpacity(0.2),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isTitle
                                  ? Icons.title
                                  : Icons.subtitles_outlined,
                              color: AppColors.primary,
                              size: 20,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t.text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.manrope(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    '${isTitle ? 'Заголовок' : 'Субтитры'} • кадр ${frame + 1}',
                                    style: GoogleFonts.manrope(
                                      fontSize: 11,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.edit_outlined,
                                color: AppColors.textSecondary,
                                size: 20,
                              ),
                              onPressed: () {
                                Navigator.pop(sheetContext);
                                showTextEditorDialog(
                                  context,
                                  ref,
                                  index,
                                );
                              },
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: AppColors.error,
                                size: 20,
                              ),
                              onPressed: () {
                                ref
                                    .read(currentProjectProvider.notifier)
                                    .removeText(index);
                                setSheetState(() {});
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        showTextEditorDialog(context, ref, null);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.add),
                      label: Text(
                        'Добавить текст',
                        style: GoogleFonts.manrope(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

// ==========================================
// Перемещаемая панель редактирования текста
// ==========================================
void showTextEditorDialog(
  BuildContext context,
  WidgetRef ref,
  int? editIndex, {
  GlobalKey? boundsKey,
}) {
  final overlay = Overlay.of(context);
  late OverlayEntry entry;

  entry = OverlayEntry(
    builder: (_) => _DraggableTextEditor(
      ref: ref,
      editIndex: editIndex,
      boundsKey: boundsKey,
      onClose: () => entry.remove(),
    ),
  );

  overlay.insert(entry);
}

class _DraggableTextEditor extends StatefulWidget {
  final WidgetRef ref;
  final int? editIndex;
  final GlobalKey? boundsKey;
  final VoidCallback onClose;

  const _DraggableTextEditor({
    required this.ref,
    required this.editIndex,
    required this.onClose,
    this.boundsKey,
  });

  @override
  State<_DraggableTextEditor> createState() =>
      _DraggableTextEditorState();
}

class _DraggableTextEditorState extends State<_DraggableTextEditor> {
  Offset _pos = const Offset(12, 12);

  final GlobalKey _panelKey = GlobalKey();

  late TextEditingController _controller;
  late String _style;
  late AnimationType _animation;
  late int _colorValue;
  late double _fontSize;
  late double _positionX;

  static const _swatches = <int>[
    0xFFFFFFFF,
    0xFF000000,
    0xFFD946EF,
    0xFFF59E0B,
    0xFFEF4444,
    0xFF10B981,
    0xFF3B82F6,
    0xFFEC4899,
    0xFF8B5CF6,
    0xFF14B8A6,
  ];

  @override
  void initState() {
    super.initState();

    final project = widget.ref.read(currentProjectProvider);

    final existing = widget.editIndex != null &&
            widget.editIndex! < project.texts.length
        ? project.texts[widget.editIndex!]
        : null;

    _controller = TextEditingController(
      text: existing?.text ?? '',
    );

    _style = existing?.fontFamily ?? 'Unbounded';
    _animation = existing?.animation ?? AnimationType.fadeIn;
    _colorValue = existing?.colorValue ?? 0xFFFFFFFF;
    _fontSize = existing?.fontSize ??
        (_style == 'Unbounded' ? 28.0 : 16.0);
    _positionX = existing?.positionX ?? 0.5;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Возвращает границы превью в координатах Overlay.
  /// Если boundsKey не передан или область ещё не готова,
  /// используется весь экран.
  Rect _resolveBounds(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;

    final fallback = Rect.fromLTWH(
      0,
      0,
      screenSize.width,
      screenSize.height,
    );

    final boundsContext = widget.boundsKey?.currentContext;
    if (boundsContext == null) return fallback;

    final boundsObject = boundsContext.findRenderObject();
    final overlayObject =
        Overlay.of(context).context.findRenderObject();

    if (boundsObject is! RenderBox ||
        overlayObject is! RenderBox ||
        !boundsObject.hasSize ||
        !overlayObject.hasSize) {
      return fallback;
    }

    final topLeft = boundsObject.localToGlobal(
      Offset.zero,
      ancestor: overlayObject,
    );

    return topLeft & boundsObject.size;
  }

  /// Перемещение панели с ограничением её границами превью.
  void _movePanel(Offset delta, Rect bounds) {
    final panelObject =
        _panelKey.currentContext?.findRenderObject();

    final panelSize =
        panelObject is RenderBox && panelObject.hasSize
            ? panelObject.size
            : Size(
                math.min(360.0, math.max(1.0, bounds.width - 16)),
                math.min(200.0, math.max(1.0, bounds.height - 16)),
              );

    final maxX = math.max(0.0, bounds.width - panelSize.width);
    final maxY = math.max(0.0, bounds.height - panelSize.height);

    setState(() {
      _pos = Offset(
        (_pos.dx + delta.dx).clamp(0.0, maxX),
        (_pos.dy + delta.dy).clamp(0.0, maxY),
      );
    });
  }

  void _save() {
    final trimmed = _controller.text.trim();

    if (trimmed.isEmpty) {
      widget.onClose();
      return;
    }

    final photos = widget.ref.read(currentProjectProvider).photos;

    final frameIndex = widget.ref
        .read(selectedPhotoIndexProvider)
        .clamp(0, photos.isEmpty ? 0 : photos.length - 1);

    int start;
    int end;

    final project = widget.ref.read(currentProjectProvider);

    final existing = widget.editIndex != null &&
            widget.editIndex! < project.texts.length
        ? project.texts[widget.editIndex!]
        : null;

    if (existing != null) {
      start = existing.startTimeMilliseconds;
      end = existing.endTimeMilliseconds;
    } else {
      start = photos.isEmpty ? 0 : frameStartMs(photos, frameIndex);
      end = start +
          (photos.isEmpty
              ? 3000
              : photos[frameIndex].durationMilliseconds);
    }

    final layer = TextLayer(
      text: trimmed,
      fontFamily: _style,
      fontSize: _fontSize,
      colorValue: _colorValue,
      startTimeMilliseconds: start,
      endTimeMilliseconds: end,
      animation: _animation,
      positionX: _positionX,
      positionY: _style == 'Unbounded' ? 0.15 : 0.85,
    );

    if (widget.editIndex != null) {
      widget.ref
          .read(currentProjectProvider.notifier)
          .updateText(widget.editIndex!, layer);
    } else {
      widget.ref
          .read(currentProjectProvider.notifier)
          .addText(layer);
    }

    widget.ref.read(selectedTextIndexProvider.notifier).state = null;
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final bounds = _resolveBounds(context);

    final panelW = math.min(
      360.0,
      math.max(1.0, bounds.width - 16),
    );

    final maxPanelHeight = math.max(1.0, bounds.height - 16);

    return Positioned(
      left: bounds.left + _pos.dx,
      top: bounds.top + _pos.dy,
      child: Material(
        color: Colors.transparent,
        child: Container(
          key: _panelKey,
          width: panelW,
          constraints: BoxConstraints(
            maxHeight: maxPanelHeight,
          ),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.4),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.4),
                blurRadius: 16,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Шапка — единственная область для перетаскивания панели.
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  _movePanel(details.delta, bounds);
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(16),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.drag_indicator,
                        color: AppColors.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.editIndex == null
                              ? 'Новый текст'
                              : 'Редактировать текст',
                          style: GoogleFonts.unbounded(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.close,
                          size: 20,
                          color: AppColors.textMuted,
                        ),
                        onPressed: widget.onClose,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _controller,
                        maxLines: 3,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Введите текст…',
                          hintStyle: TextStyle(
                            color: AppColors.textMuted.withOpacity(0.6),
                          ),
                          filled: true,
                          fillColor: AppColors.surfaceLight,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Стиль',
                        style: GoogleFonts.manrope(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          _chip(
                            'Заголовок',
                            _style == 'Unbounded',
                            () {
                              setState(() {
                                _style = 'Unbounded';
                                _fontSize = 28.0;
                              });
                            },
                          ),
                          _chip(
                            'Субтитры',
                            _style == 'Manrope',
                            () {
                              setState(() {
                                _style = 'Manrope';
                                _fontSize = 16.0;
                              });
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Анимация',
                        style: GoogleFonts.manrope(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: AnimationType.values
                            .map(
                              (t) => _chip(
                                _animationLabel(t),
                                _animation == t,
                                () => setState(() => _animation = t),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Цвет',
                        style: GoogleFonts.manrope(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: _swatches.map((v) {
                          final sel = _colorValue == v;

                          return GestureDetector(
                            onTap: () {
                              setState(() => _colorValue = v);
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: Color(v),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: sel
                                      ? AppColors.primary
                                      : Colors.white24,
                                  width: sel ? 3 : 1,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment:
                            MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Размер шрифта',
                            style: GoogleFonts.manrope(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            '${_fontSize.toInt()}',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 12,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderThemeData(
                          trackHeight: 3,
                          thumbShape:
                              const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                          activeTrackColor: AppColors.primary,
                          inactiveTrackColor: AppColors.surfaceLight,
                          thumbColor: AppColors.primary,
                        ),
                        child: Slider(
                          value: _fontSize,
                          min: 12,
                          max: 72,
                          divisions: 60,
                          onChanged: (v) {
                            setState(() => _fontSize = v);
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Выравнивание',
                        style: GoogleFonts.manrope(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: _chip(
                              'Лево',
                              _positionX == 0.25,
                              () {
                                setState(() => _positionX = 0.25);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _chip(
                              'Центр',
                              _positionX == 0.5,
                              () {
                                setState(() => _positionX = 0.5);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _chip(
                              'Право',
                              _positionX == 0.75,
                              () {
                                setState(() => _positionX = 0.75);
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.onClose,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textMuted,
                          side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.3),
                          ),
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                        ),
                        child: Text(
                          'Отмена',
                          style: GoogleFonts.manrope(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: _save,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.check, size: 18),
                        label: Text(
                          'Сохранить',
                          style: GoogleFonts.manrope(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary
              : AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AppColors.primary
                : AppColors.primary.withOpacity(0.3),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.manrope(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected
                ? Colors.white
                : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

String _animationLabel(AnimationType type) {
  switch (type) {
    case AnimationType.none:
      return 'Нет';
    case AnimationType.fadeIn:
      return 'Фейд';
    case AnimationType.slideUp:
      return 'Снизу';
    case AnimationType.slideDown:
      return 'Сверху';
    case AnimationType.typewriter:
      return 'Печать';
  }
}
