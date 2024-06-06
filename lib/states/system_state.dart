import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../injection.dart';
import '../tool/battery.dart';

part 'system_state.freezed.dart';
part 'system_state.g.dart';

@freezed
class IBattery with _$IBattery {
  const factory IBattery({
    int? level,
  }) = _IBattery;
}

@freezed
class SystemState with _$SystemState {
  const factory SystemState({
    required IBattery battery,
  }) = _SystemState;
}

@riverpod
class SystemStateNotifier extends _$SystemStateNotifier {
  @override
  FutureOr<SystemState?> build() async {
    try {
      final batteryLevel = await Battery.level;
      return SystemState(battery: IBattery(level: batteryLevel));
    } catch (e) {
      logger.e(e);
      return null;
    }
  }
}

@riverpod
IBattery? systemBatteryState(SystemBatteryStateRef ref) {
  final state = ref.watch(systemStateNotifierProvider).valueOrNull;
  return state?.battery;
}
