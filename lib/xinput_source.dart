/// Источник геймпада на Windows поверх XInput (xinput*.dll).
///
/// XInput — нативный API Microsoft: Steam виртуализирует DualSense именно
/// через XInput, поэтому это единственный канал, по которому виртуальный
/// Xbox отдаёт актуальный ввод. Windows.Gaming.Input (плагин gamepads)
/// такой ввод не получает: поток молчит после первого события (логи
/// 0.6.8–0.7.16).
///
/// Опрос идёт через [Timer.periodic] каждые 8 мс по всем 4 слотам:
/// XInput не имеет событий подключения, поэтому единственное, что
/// отличает «подключён» от «не подключён», — успех [XInputBackend.getState].
library;

import 'dart:async';

import 'gamepad.dart';
import 'gamepad_source.dart';
import 'logger.dart';
import 'xinput.dart';
import 'xinput_native.dart';

/// [GamepadSource] на Windows поверх XInput через FFI.
///
/// [backend] инъектируется для тестов: на Linux/CI DLL нет, но опрос
/// слота и разбор состояния проверяются на фейке.
class XInputGamepadSource implements GamepadSource {
  XInputGamepadSource({
    XInputBackend? backend,
    this.pollInterval = const Duration(milliseconds: 8),
  }) : _backend = backend;

  /// Период опроса XInputGetState по всем слотам.
  final Duration pollInterval;

  XInputBackend? _backend;

  final StreamController<GamepadInputKind> _inputs =
      StreamController<GamepadInputKind>.broadcast();
  final StreamController<GamepadStatus> _status =
      StreamController<GamepadStatus>.broadcast();

  Timer? _pollTimer;
  bool _disposed = false;
  bool _polling = false;

  /// Счётчик опросов: heartbeat в лог раз в 5 с.
  int _pollCount = 0;

  /// Сколько опросов подряд слот молчит (нет ни одного изменения состояния).
  int _silentPolls = 0;

  /// Последнее состояние слота: база для [diffXInputState].
  final Map<int, XInputRawState> _previous = <int, XInputRawState>{};

  /// Последний опубликованный статус: не спамим UI одинаковыми значениями.
  GamepadStatus _last = const GamepadStatus();

  /// Первый слот с контроллером (или null).
  int? _activeSlot;

  /// Создать источник на Windows, либо null, если XInput недоступен.
  ///
  /// Вызывается только на Windows: на остальных платформах
  /// [XInputNative.tryCreate] вернёт null (нет DLL), и вызывающий код
  /// откатывается на [PluginGamepadSource].
  static XInputGamepadSource? tryCreate() {
    final native = XInputNative.tryCreate();
    if (native == null) {
      AppLog.stage('XInput: DLL не загружена, откат на плагин gamepads');
      return null;
    }
    AppLog.stage('XInput: источник готов');
    return XInputGamepadSource(backend: native);
  }

  @override
  Stream<GamepadInputKind> get inputs => _inputs.stream;

  @override
  Stream<GamepadStatus> get status => _status.stream;

  @override
  Future<void> prime({bool focused = true}) async {
    if (_disposed) return;
    // XInput не зависит от фокуса окна (в отличие от Windows.Gaming.Input),
    // поэтому сразу запускаем опрос и делаем первый проход вручную.
    _startPolling();
    pollOnce();
  }

  void _startPolling() {
    if (_polling || _disposed) return;
    _polling = true;
    _pollTimer = Timer.periodic(pollInterval, (_) => pollOnce());
  }

  /// Один проход опроса всех слотов: подключение, ввод, отключение.
  ///
  /// Публичный, чтобы тесты гоняли опрос без таймера.
  void pollOnce() {
    if (_disposed) return;
    final backend = _backend;
    if (backend == null) {
      // Без бэкенда (не-Windows) опрос невозможен — статус «не найден».
      _publish(const GamepadStatus(note: 'XInput недоступен на этой платформе'));
      return;
    }
    int? firstConnected;
    var changed = false;
    for (var slot = 0; slot < xInputMaxSlots; slot++) {
      final state = backend.getState(slot);
      if (state == null) {
        _previous.remove(slot);
        continue;
      }
      firstConnected ??= slot;
      final previous = _previous[slot];
      if (previous != state) {
        changed = true;
        // Сырое состояние при любом изменении: видно, доходят ли данные
        // от контроллера до опроса (кнопки/стики/триггеры).
        AppLog.trace('XInput: слот $slot сырое состояние: $state');
      }
      final kinds = diffXInputState(previous, state);
      _previous[slot] = state;
      for (final kind in kinds) {
        if (!_inputs.isClosed) _inputs.add(kind);
      }
    }
    _pollCount++;
    if (changed) {
      _silentPolls = 0;
    } else {
      _silentPolls++;
    }
    if (_pollCount % 625 == 0) {
      AppLog.info(
        'XInput: heartbeat — опросов $_pollCount, активный слот $_activeSlot, '
        'молчание подряд: $_silentPolls опрос(ов), '
        'последнее состояние: ${_previous[_activeSlot] ?? 'нет'}',
      );
    }
    if (firstConnected == null) {
      _activeSlot = null;
      _publish(const GamepadStatus(note: 'XInput: контроллер не найден'));
      return;
    }
    if (_activeSlot != firstConnected) {
      _activeSlot = firstConnected;
      AppLog.stage('XInput: слот подключён: $firstConnected');
    }
    final caps = backend.getCapabilities(firstConnected);
    _publish(
      GamepadStatus(
        connected: true,
        name: 'XInput слот $firstConnected',
        vendorId: caps?.subtype == 1 ? 0x045E : null,
      ),
    );
  }

  void _publish(GamepadStatus status) {
    if (status.connected == _last.connected &&
        status.name == _last.name &&
        status.note == _last.note &&
        status.vendorId == _last.vendorId) {
      return;
    }
    _last = status;
    if (!_status.isClosed) _status.add(status);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    _polling = false;
    _previous.clear();
    _backend?.dispose();
    _backend = null;
    _inputs.close();
    _status.close();
  }
}
