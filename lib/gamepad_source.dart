/// Источник событий геймпада для UI.
///
/// Реальная реализация ([PluginGamepadSource]) оборачивает пакет gamepads,
/// но UI зависит только от абстракции [GamepadSource] — в виджет-тестах
/// подставляется [FakeGamepadSource], поэтому тесты не требуют плагина
/// и реального контроллера.
library;

import 'dart:async';

import 'package:gamepads/gamepads.dart' as gp;

import 'gamepad.dart';
import 'logger.dart';

/// Поток событий геймпада и его состояния подключения.
abstract class GamepadSource {
  /// Нейтрализованные нажатия кнопок и отклонения стиков.
  Stream<GamepadInputKind> get inputs;

  /// Подключение/отключение контроллеров (для диагностики в UI).
  Stream<GamepadStatus> get status;

  /// Запросить уже подключённые контроллеры.
  ///
  /// Плагин сообщает об устройствах, подключённых ПОСЛЕ старта приложения;
  /// те, что были включены раньше, нужно получить методом list.
  ///
  /// [focused] — есть ли у окна приложения фокус. На Windows
  /// Windows.Gaming.Input отдаёт устройства и события только при фокусе,
  /// поэтому без него список закономерно пуст.
  Future<void> prime({bool focused = true});

  void dispose();
}

/// [GamepadSource] поверх пакета gamepads (Windows/Linux/Android и др.).
///
/// Что известно из документации пакета и подтверждено логом:
///
/// 1. `Gamepads.list()` сообщает об устройствах, подключённых ДО старта;
///    подключённые позже приходят через `onConnected`.
/// 2. На Windows источником служит Windows.Gaming.Input, который отдаёт
///    устройства и события **только пока окно приложения в фокусе**.
/// 3. `normalizedEvents` — ленивый поток: нормализация работает лишь пока
///    есть активный подписчик. Подписываться нужно один раз и держать.
///
/// Отсюда два требования к реализации: перепрашивать список (в том числе
/// при возврате окна в фокус) и не считать пустой `list()` ошибкой.
class PluginGamepadSource implements GamepadSource {
  PluginGamepadSource({this.pollInterval = const Duration(seconds: 2)});

  /// Интервал перепрашивания списка контроллеров.
  final Duration pollInterval;

  Stream<GamepadInputKind>? _inputs;
  StreamController<GamepadStatus>? _statusController;
  Timer? _pollTimer;
  bool _bound = false;

  /// Есть ли у окна фокус: на Windows от него зависит всё остальное.
  bool _focused = true;

  /// Последнее опубликованное состояние: не спамим UI одинаковыми значениями.
  GamepadStatus _last = const GamepadStatus();

  /// Сколько раз подряд `list()` вернул пустой список.
  int _emptyStreak = 0;

  /// Подписка на сырые события — для диагностики «события не доходят».
  StreamSubscription<gp.GamepadEvent>? _rawSub;

  StreamController<GamepadStatus> get _status =>
      _statusController ??= StreamController<GamepadStatus>.broadcast();

  @override
  Stream<GamepadInputKind> get inputs =>
      _inputs ??= gp.Gamepads.normalizedEvents.map(_normalize);

  @override
  Stream<GamepadStatus> get status {
    _bindConnectionEvents();
    _bindRawEvents();
    return _status.stream;
  }

  /// Сообщить источнику о состоянии фокуса окна.
  ///
  /// На Windows это единственный способ понять, можно ли вообще ждать
  /// устройств: без фокуса `list()` пуст, а кнопки читаются отпущенными.
  void setFocused(bool focused) {
    if (_focused == focused) return;
    _focused = focused;
    AppLog.stage('gamepad: фокус окна = $focused');
    if (focused) {
      // Сбрасываем счётчик пустых ответов и сразу перепрашиваем: окно
      // стало активным, устройства должны появиться.
      _emptyStreak = 0;
      unawaited(prime());
    }
  }

  @override
  Future<void> prime({bool focused = true}) async {
    _focused = focused;
    try {
      final pads = await gp.Gamepads.list();
      if (pads.isEmpty) {
        _emptyStreak++;
        // Пустой список на Windows без фокуса — норма, а не ошибка.
        // Логируем подробно только первые ответы и затем редко: иначе
        // лог забивается строками каждые 2 секунды и реальные события
        // в нём не найти.
        if (_emptyStreak <= 3 || _emptyStreak % 15 == 0) {
          AppLog.trace(
            'gamepad: list() пуст (подряд $_emptyStreak, '
            'фокус окна: $_focused)',
          );
        }
        _publish(
          GamepadStatus(
            note: focused
                ? 'list() не нашёл устройств'
                : 'окно не в фокусе — устройства не видны',
          ),
        );
        return;
      }

      _emptyStreak = 0;
      final name = pads.first.name;
      AppLog.stage('gamepad: list() нашёл ${pads.length} -> $name');
      _publish(GamepadStatus(connected: true, name: name));
    } catch (error) {
      // Платформы без реализации или сбой плагина — не фатально,
      // но причину показываем и логируем, иначе «геймпад не работает»
      // остаётся необъяснимым.
      AppLog.error('gamepad: list() упал', error);
      _publish(GamepadStatus(note: 'плагин недоступен: $error'));
    }
  }

  /// Периодически перепрашивать список контроллеров.
  ///
  /// Решает случай «окно было не в фокусе на старте» (Windows):
  /// после активации окна следующий опрос подхватывает контроллер.
  void startPolling() {
    if (_pollTimer != null) return;
    AppLog.stage('gamepad: запущен опрос списка каждые $pollInterval');
    _pollTimer = Timer.periodic(pollInterval, (_) => prime(focused: _focused));
  }

  /// События подключения плагина -> единый поток статуса.
  void _bindConnectionEvents() {
    if (_bound) return;
    _bound = true;
    try {
      gp.Gamepads.connectionEvents.listen(
        (event) {
          AppLog.stage(
            'gamepad: ${event.type.name} ${event.name} (${event.gamepadId})',
          );
          _publish(
            GamepadStatus(
              connected:
                  event.type == gp.GamepadConnectionEventType.connected,
              name: event.name,
            ),
          );
        },
        onError: (error) => AppLog.error('gamepad: ошибка connectionEvents', error),
      );
    } catch (error) {
      // На платформах без реализации событий подключения нет.
      AppLog.stage('gamepad: connectionEvents недоступны ($error)');
    }
  }

  /// Сырые события плагина — только для лога.
  ///
  /// Нужны, чтобы отличить три разных случая «геймпад мёртвый»:
  /// сырые события идут, но нормализатор их не узнал; сырых событий нет
  /// вовсе (устройство не видит Windows); или события есть, но UI их
  /// не применил.
  void _bindRawEvents() {
    if (_rawSub != null) return;
    try {
      _rawSub = gp.Gamepads.events.listen(
        (event) {
          // Кнопок на контроллере немного, а вот оси при удержании стика
          // идут тысячами в секунду — логируем только не-нулевые значения
          // кнопок и первые отклонения оси.
          if (event.type == gp.KeyType.button && event.value > 0.0) {
            AppLog.trace('gamepad: raw button ${event.key} = ${event.value}');
          } else if (event.type == gp.KeyType.analog && _emptyStreak == 0) {
            AppLog.trace('gamepad: raw axis ${event.key} = ${event.value}');
          }
        },
        onError: (error) => AppLog.error('gamepad: ошибка events', error),
      );
    } catch (error) {
      AppLog.stage('gamepad: сырые события недоступны ($error)');
    }
  }

  void _publish(GamepadStatus status) {
    if (status.connected == _last.connected &&
        status.name == _last.name &&
        status.note == _last.note) {
      return;
    }
    _last = status;
    _status.add(status);
  }

  /// Нормализовное событие плагина -> нейтральный [GamepadInputKind].
  static GamepadInputKind _normalize(gp.NormalizedGamepadEvent event) {
    final button = event.button?.name;
    // События кнопок редки (реальные нажатия) — логируем их, чтобы по файлу
    // было видно, доходят ли события от контроллера вообще. Оси не логируем:
    // при удержании стика это тысячи событий в секунду.
    if (button != null) {
      AppLog.trace('gamepad: кнопка $button = ${event.value}');
    }
    return parseGamepadInput(
      button: button,
      axis: event.axis?.name,
      value: event.value,
      deadZone: kGamepadDeadZone,
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _rawSub?.cancel();
    _rawSub = null;
    _inputs = null;
    _bound = false;
    _statusController?.close();
    _statusController = null;
  }
}

/// [GamepadSource] для тестов: события подаются вручную.
class FakeGamepadSource implements GamepadSource {
  final StreamController<GamepadInputKind> _controller =
      StreamController<GamepadInputKind>.broadcast();

  final StreamController<GamepadStatus> _statusController =
      StreamController<GamepadStatus>.broadcast();

  /// Фокус, переданный последнему вызову [prime].
  bool lastFocused = true;

  /// Сколько раз вызывался [prime].
  int primeCalls = 0;

  /// Смоделировать нажатие (например, GamepadInputKind.confirm).
  void emit(GamepadInputKind kind) => _controller.add(kind);

  /// Смоделировать подключение контроллера.
  void emitStatus(GamepadStatus status) => _statusController.add(status);

  @override
  Stream<GamepadInputKind> get inputs => _controller.stream;

  @override
  Stream<GamepadStatus> get status => _statusController.stream;

  @override
  Future<void> prime({bool focused = true}) async {
    lastFocused = focused;
    primeCalls++;
  }

  @override
  void dispose() {
    _controller.close();
    _statusController.close();
  }
}
