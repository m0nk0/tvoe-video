import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'license_config.dart';

// ==========================================
// 💳 Riverpod-статус лицензии для реактивного UI.
// UI слушает licenseTierProvider; бизнес-логика читает LicenseConfig.
// ==========================================

final licenseTierProvider = StateProvider<LicenseTier>((ref) => LicenseConfig.tier);

/// Переключить тариф (вызывать после покупки / при восстановлении покупки).
void setLicenseTier(WidgetRef ref, LicenseTier tier) {
  LicenseConfig.tier = tier;
  ref.read(licenseTierProvider.notifier).state = tier;
}