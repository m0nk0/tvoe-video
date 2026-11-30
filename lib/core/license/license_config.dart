// ==========================================
// 💳 Модуль лицензирования: единая точка free/pro.
// Переключение tier = разблокировка ВСЕХ ограничений.
// Экспорт и UI читают только отсюда — больше нигде хардкода.
// ==========================================

enum LicenseTier { free, pro }

class LicenseConfig {
  LicenseConfig._();

  /// ⬅️ ЕДИНСТВЕННЫЙ ПЕРЕКЛЮЧАТЕЛЬ.
  /// free  = водяной знак + 720p.
  /// pro   = всё разблокировано (после покупки/подписки).
  static LicenseTier tier = LicenseTier.free;

  static bool get isPro => tier == LicenseTier.pro;

  // ---- Ограничения free (все читаются отсюда) ----

  /// Водяной знак на экспорте
  static bool get watermarkEnabled => !isPro;

  /// Максимальная сторона кадра на экспорте (720p free / без лимита pro)
  static int get maxExportSide => isPro ? 4096 : 1280;

  /// Текст водяного знака
  static String get watermarkText => 'Твоё Видео';

  /// Показывать ли плашку "Free" в UI экспорта
  static bool get showFreeBadge => !isPro;

  // ---- Будущие pro-фичи (сейчас всегда open, чтобы не ломать free-опыт) ----
  static bool get premiumStylesEnabled => true; // включим платными позже
  static bool get aiUnlimited => true; // AI без лимита в free (наше решение)

  /// Человекочитаемое описание текущего тарифа (для UI)
  static String describe() => isPro
      ? 'Pro: без водяного знака, до 4K'
      : 'Free: 720p + водяной знак. Pro убирает оба.';
}