import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;

// ==========================================
// Детектор битов через нативный MediaCodec (без FFmpeg)
// ✅ Кэш + waveform + октавная нормализация BPM
// ✅ onsets = реальные акценты музыки (неритмичные)
// ✅ beats  = равномерная сетка 60/BPM (маркеры/заполнитель)
// ✅ frameCuts = границы кадров по реальным онсетам:
//    плотные онсеты группируем в кадры 2–4с, редкие дыры дробим ≤3с
// ==========================================

const bool kBeatDebug = !kReleaseMode;

class BeatAnalysis {
  final List<double> beats;      // равномерная сетка (маркеры)
  final List<double> onsets;     // реальные акценты из натива
  final double bpm;
  final List<double> waveform;
  final double durationSec;

  const BeatAnalysis({
    required this.beats,
    this.onsets = const [],
    required this.bpm,
    this.waveform = const [],
    this.durationSec = 0,
  });

  bool get isValid => beats.length >= 4 && bpm > 0;
  bool get hasWaveform => waveform.isNotEmpty;

  /// Точки реза: реальные онсеты + сетка (для маркеров/снапа).
  List<double> get cutBeats {
    if (onsets.isEmpty) return beats;
    final merged = <double>{...beats, ...onsets}.toList()..sort();
    return merged;
  }

  /// ✅ Границы кадров по РЕАЛЬНЫм онсетам (неровные интервалы).
  /// Плотные онсеты группируем так, чтобы кадр длился 2–4с (цель случайная,
  /// но детерминированная). Дыры > 4.5с дробим на куски ≤ 3с.
  List<double> get frameCuts {
    final src = onsets.isNotEmpty ? onsets : beats;
    if (src.length < 2) return beats;
    final pts = <double>[0.0, ...src];
    final out = <double>[];

    final rnd = math.Random(42); // детерминированная случайность
    int i = 1;

    while (i < pts.length) {
      final targetDur = 2.0 + rnd.nextDouble() * 2.0; // цель: 2–4 секунды
      final start = out.isEmpty ? 0.0 : out.last;

      // накапливаем интервалы, пока не наберём targetDur
      int j = i;
      while (j < pts.length && (pts[j] - start) < targetDur) {
        j++;
      }

      if (j > i) {
        // набрали достаточно онсетов — граница кадра на последнем из них
        out.add(pts[j - 1]);
        i = j;
      } else {
        // дырка больше цели: дробим её, если совсем большая
                final gap = pts[i] - start;
        if (gap > 4.5) {
          final n = (gap / 3.0).ceil();
          // ✅ детерминированный джиттер: куски дыры разной длины
          final weights = <double>[];
          double wsum = 0;
          for (int k = 0; k < n; k++) {
            final w = 0.75 + rnd.nextDouble() * 0.5; // 0.75..1.25
            weights.add(w);
            wsum += w;
          }
          double acc = start;
          for (int k = 0; k < n; k++) {
            acc += gap * weights[k] / wsum;
            out.add(double.parse(acc.toStringAsFixed(4)));
          }
        } else {
          out.add(pts[i]);
        }
        i++;
      }
    }

    return out;
  }

  double get medianInterval {
    if (beats.length < 2) return 0;
    final d = <double>[];
    for (int i = 1; i < beats.length; i++) {
      d.add(beats[i] - beats[i - 1]);
    }
    d.sort();
    return d[d.length ~/ 2];
  }
}

class BeatDetector {
  static const MethodChannel _channel =
      MethodChannel('com.tvoymagazine.tvoe_video/exporter');

  static final Map<String, BeatAnalysis> _cache = {};
  static final Map<String, Future<BeatAnalysis>> _inFlight = {};

  static Future<String> _cacheKey(String path) async {
    try {
      final stat = await File(path).stat();
      return '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}';
    } catch (_) {
      return '$path|unknown';
    }
  }

  static Future<BeatAnalysis> detectBeats(String audioPath) async {
    final key = await _cacheKey(audioPath);

    final cached = _cache[key];
    if (cached != null) {
      if (kBeatDebug) {
        print('⚡ BeatDetector: кэш ${audioPath.split('/').last} '
            '(${cached.beats.length} сетка / ${cached.onsets.length} онсетов, BPM ~${cached.bpm.round()})');
      }
      return cached;
    }

    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _detectBeatsInternal(audioPath).then((result) {
      _inFlight.remove(key);
      _cache[key] = result;
      return result;
    }).catchError((Object e) {
      _inFlight.remove(key);
      throw e;
    });

    _inFlight[key] = future;
    return future;
  }

  static Future<void> overrideBeats(String audioPath, List<double> newBeats) async {
    final key = await _cacheKey(audioPath);
    final cur = _cache[key];
    if (cur != null) {
      _cache[key] = BeatAnalysis(
        beats: newBeats,
        onsets: newBeats,
        bpm: cur.bpm,
        waveform: cur.waveform,
        durationSec: cur.durationSec,
      );
      if (kBeatDebug) {
        print('✏️ BeatDetector: биты отредактированы вручную (${newBeats.length})');
      }
    }
  }

  static void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  static Future<BeatAnalysis> _detectBeatsInternal(String audioPath) async {
    try {
      final file = File(audioPath);
      if (!file.existsSync()) {
        print('⚠️ BeatDetector: файл не найден: $audioPath');
        return const BeatAnalysis(beats: [], bpm: 0);
      }

      final result = await _channel.invokeMethod('analyzeBeats', {
        'audioPath': audioPath,
      });

      if (result is! Map) {
        print('⚠️ BeatDetector: неожиданный ответ от натива: $result');
        return const BeatAnalysis(beats: [], bpm: 0);
      }

      final beatsRaw = result['beats'];
      final bpmRaw = result['bpm'];
      final waveRaw = result['waveform'];
      final durRaw = result['durationSec'];

      final onsets = <double>[];
      if (beatsRaw is List) {
        for (final v in beatsRaw) {
          if (v is num) onsets.add(v.toDouble());
        }
      }

      final rawBpm = bpmRaw is num ? bpmRaw.toDouble() : 0.0;

      double bpm = rawBpm;
      if (bpm > 0) {
        while (bpm < 70) bpm *= 2;
        while (bpm > 180) bpm /= 2;
      }

      final waveform = <double>[];
      if (waveRaw is List) {
        for (final v in waveRaw) {
          if (v is num) waveform.add(v.toDouble());
        }
      }

      final durationSec = durRaw is num ? durRaw.toDouble() : 0.0;

      // равномерная сетка-заполнитель (маркеры)
      var beats = <double>[];
      if (bpm > 0 && durationSec > 0) {
        final step = 60.0 / bpm;
        final phase = onsets.isNotEmpty ? (onsets.first % step) : 0.0;
        for (double t = phase; t < durationSec; t += step) {
          beats.add(double.parse(t.toStringAsFixed(4)));
        }
      } else {
        beats = onsets;
      }

      if (kBeatDebug) {
        final interval = beats.length >= 2 ? beats[1] - beats[0] : 0.0;
        print('🎵 BeatDetector: онсетов=${onsets.length}, '
            'BPM raw=${rawBpm.toStringAsFixed(1)} → norm=${bpm.toStringAsFixed(1)}, '
            'сетка=${beats.length}, шаг≈${interval.toStringAsFixed(2)}с, '
            'длительность=${durationSec.toStringAsFixed(1)}с');
      }

      return BeatAnalysis(
        beats: beats,
        onsets: onsets,
        bpm: bpm,
        waveform: waveform,
        durationSec: durationSec,
      );
    } catch (e) {
      print('⚠️ BeatDetector: $e');
      return const BeatAnalysis(beats: [], bpm: 0);
    }
  }
}