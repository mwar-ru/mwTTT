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

  /// Сколько раз вызывался [prime] — для лога диагностики.
  int _primeCalls = 0;

  /// Контроллеры из последнего [prime]: диспоуним перед новым опросом,
  /// иначе каждый polling каждые 2 с создаёт новую подписку и течёт память.
  List<gp.GamepadController> _knownPads = <gp.GamepadController>[];

  /// Счётчик сырых событий: по heartbeat-логам видно, жив ли поток вообще.
  int _rawEventCount = 0;

  /// Счётчик нормализованных событий: видно, доходит ли поток до UI.
  int _normalizedEventCount = 0;

  /// Диагностика плагина выполнена (один раз за запуск).
  bool _diagnosed = false;

  /// Контроллеры уже найдены: после первого успешного list() не перепрашиваем
  /// каждые 2 с — каждый новый GamepadController при создании подписывается на
  /// нативные события, и старые подписки конфликтуют, убивая поток событий.
  /// Полагаемся на onConnected/onDisconnected после первого успеха.
  bool _foundPads = false;

  /// Время последнего принятого события (в мс от DateTime.now()).
  ///
  /// Нужно для watchdog'а: на Windows нативный слушатель Windows.Gaming.Input
  /// умирает после первого события (лог 0.6.8–0.7.3: одно сырое событие и
  /// тишина). По молчанию потока мы отличаем «игрок не трогает контроллер»
  /// от «поток умер», хотя надёжнее всегда держать активный слушатель.
  ///
  /// Обновляется на ЛЮБОМ событии (включая дрейф осей внутри мёртвой зоны):
  /// если единственное событие — дрейф 0.0117, метка всё равно ставится,
  /// иначе watchdog счёл поток мёртвым при null и пересоздавал контроллеры
  /// каждые 2 с (лог 0.7.14).
  int? _lastEventMs;

  /// Время находки контроллера (в мс от DateTime.now()).
  ///
  /// Пока событий ещё не было, молчание watchdog'а отсчитывается от находки:
  /// сразу после подключения поток ещё не успел завёлся, и пересоздавать
  /// контроллеры нельзя.
  int? _foundAtMs;

  /// Порог молчания потока, после которого контроллер пересоздаётся.
  ///
  /// Windows.Gaming.Input не отправляет событий, пока контроллер в покое
  /// (исключение — периодический дрейф осей, как leftThumbstickX=0.0196 в
  /// логе 0.7.3). 10 с — заведомо больше любого реального простоя игрока,
  /// поэтому пересоздание не сработает на живом контроллере зря.
  static const int _streamSilenceMs = 10000;

  /// Сколько раз подряд пересоздавались контроллеры по watchdog'у.
  ///
  /// Ограничитель нужен, чтобы при по-настоящему мёртвом устройстве не
  /// зациклить list() каждые 2 с (это и убивало поток в 0.7.0).
  int _respawnCount = 0;

  /// Максимум пересозданий: дальше поток считается невосстановимым.
  static const int _maxRespawns = 3;

  /// Идёт ли сейчас [prime] с обращением к [gp.Gamepads.list].
  ///
  /// Каждый [gp.Gamepads.list] создаёт НОВЫЙ GamepadController, который при
  /// создании подписывается на нативные события Windows.Gaming.Input. Два
  /// вызова подряд — два контроллера с конфликтующими подписками, и поток
  /// событий умирает после первого события (лог 0.7.3: prime() #12 и #13
  /// через 8 мс при возврате фокуса). Флаг не пускает второй prime внутрь,
  /// пока первый ещё не завершился.
  bool _primeInFlight = false;

  /// Производитель последнего найденного контроллера (USB VID).
  ///
  /// [gp.GamepadConnectionEvent] не несёт vendorId, а раскладка подсказок
  /// выводится именно из него: без запоминания каждое событие подключения
  /// сбрасывало PlayStation-раскладку обратно на Xbox.
  int? _knownVendorId;

  /// Подписка на сырые события — для диагностики «события не доходят».
  StreamSubscription<gp.GamepadEvent>? _rawSub;

  StreamController<GamepadStatus> get _status =>
      _statusController ??= StreamController<GamepadStatus>.broadcast();

  @override
  Stream<GamepadInputKind> get inputs => _inputs ??= _bindNormalized();

  /// Подписка на нормализованные события с учётом таймера молчания.
  ///
  /// [gp.Gamepads.normalizedEvents] — ленивый поток: нативная часть
  /// включается только когда есть активный подписчик. Поэтому нормализацию
  /// нужно задать ДО первой подписки (см. [_diagnosePluginOnce]), иначе
  /// поток закеширует нормализатор по умолчанию и события не дойдут.
  Stream<GamepadInputKind> _bindNormalized() {
    _diagnosePluginOnce();
    return gp.Gamepads.normalizedEvents.map(_normalize);
  }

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
      // Сбрасываем счётчик пустых ответов и флаг найденных контроллеров:
      // окно стало активным, устройства должны появиться, и нужно перепрашивать
      // список (старые GamepadController могли умереть при потере фокуса).
      _emptyStreak = 0;
      _foundPads = false;
      unawaited(prime());
    }
  }

  /// Одноразовая диагностика нативной части плагина.
  ///
  /// Нужна, чтобы отличить «плагин не загружен» от «устройство не видно»:
  /// при пустом list() это два разных диагноза и чинятся они по-разному.
  /// Выполняется один раз, а не на каждом опросе.
  void _diagnosePluginOnce() {
    if (_diagnosed) return;
    _diagnosed = true;
    try {
      AppLog.stage('gamepad: normalizer = ${gp.Gamepads.normalizer}');
      // Плагин определяет платформу автоматически, но нормализация
      // ленивая: без активного слушателя событий не создаётся. Явно
      // задаём Windows, чтобы исключить «не угаданную» платформу.
      try {
        gp.Gamepads.normalizer =
            gp.GamepadNormalizer.forPlatform(gp.GamepadPlatform.windows);
        AppLog.stage('gamepad: normalizer задан принудительно (windows)');
      } catch (error) {
        AppLog.warn('gamepad: не удалось задать normalizer ($error)');
      }
    } catch (error) {
      AppLog.warn('gamepad: диагностика плагина не удалась ($error)');
    }
  }

  @override
  Future<void> prime({bool focused = true}) async {
    _focused = focused;
    _primeCalls++;
    // Защита от параллельных вызовов: setFocused() при возврате окна в фокус
    // вызывает prime() сам, а _onAppResumed() в main.dart — дополнительно.
    // Два list() подряд создают два GamepadController с конфликтующими
    // подписками, и поток событий умирает после первого события.
    if (_primeInFlight) {
      AppLog.trace('gamepad: prime() пропущен (предыдущий ещё идёт)');
      return;
    }
    _primeInFlight = true;
    try {
      AppLog.trace('gamepad: prime() #$_primeCalls, фокус окна: $_focused');
      _diagnosePluginOnce();

      // Если контроллеры уже найдены — не вызываем list() снова.
      // gp.Gamepads.list() создаёт НОВЫЕ GamepadController каждый раз,
      // и каждый при создании подписывается на нативные события.
      // Старые подписки конфликтуют, убивая поток событий после первого.
      //
      // Но «не перепрашивать» не значит «никогда»: нативный слушатель
      // Windows.Gaming.Input умирает после первого события (логи 0.6.8–0.7.3:
      // одно сырое событие и полная тишина). Поэтому здесь работает
      // watchdog по молчанию потока: если событий не было дольше
      // [_streamSilenceMs], пересоздаём контроллеры — единственный способ
      // вернуть живой поток событий.
      if (_foundPads) {
        final now = DateTime.now().millisecondsSinceEpoch;
        // Нет ни одного события ни разу — молчание отсчитывается от находки
        // контроллера (_foundAtMs): сразу после подключения поток ещё не
        // завёлся, и пересоздавать нельзя. Есть события, но давно — поток
        // умер после них.
        if (!shouldRespawnGamepads(
          lastEventMs: _lastEventMs,
          nowMs: now,
          respawnCount: _respawnCount,
          maxRespawns: _maxRespawns,
          silenceMs: _streamSilenceMs,
          foundAtMs: _foundAtMs,
        )) {
          final lastEventMs = _lastEventMs ?? _foundAtMs;
          if (lastEventMs != null && now - lastEventMs <= _streamSilenceMs) {
            AppLog.trace('gamepad: prime() пропущен (поток событий жив)');
          } else {
            AppLog.warn(
              'gamepad: поток событий молчит >${_streamSilenceMs}ms, '
              'пересозданий уже $_respawnCount — больше не трогаем',
            );
          }
          return;
        }
        _respawnCount++;
        AppLog.warn(
          'gamepad: поток событий молчит >${_streamSilenceMs}ms '
          '($_respawnCount/$_maxRespawns) — пересоздаём контроллеры',
        );
        _foundPads = false;
      }

      // Старые контроллеры освобождаем ДО list(): gp.Gamepads.list()
      // создаёт НОВЫЕ GamepadController, которые при создании подписываются
      // на нативные события Windows.Gaming.Input. Старый объект при этом
      // ещё жив — две подписки конфликтуют и поток событий нового умирает
      // после первого события (лог 0.7.11). Поэтому сначала диспоуним все
      // известные, потом запрашиваем список заново.
      for (final pad in _knownPads) {
        try {
          pad.dispose();
        } catch (error) {
          AppLog.trace('gamepad: старый контроллер не диспоунулся ($error)');
        }
      }
      _knownPads = <gp.GamepadController>[];

      final pads = await gp.Gamepads.list();
      AppLog.trace('gamepad: list() вернул ${pads.length} контроллер(ов)');
      for (final pad in pads) {
        AppLog.trace(
          'gamepad:   -> "${pad.name}" id=${pad.id} '
          'vendor=${pad.vendorId} product=${pad.productId}',
        );
      }

      // Запоминаем найденные контроллеры, чтобы dispose() мог их освободить.
      // Старые уже диспоунуты выше, ДО list() — merge по id не нужен.
      _knownPads.addAll(pads);

      if (pads.isEmpty) {
        _emptyStreak++;
        // Пустой список сам по себе не ошибка, но при фокусе окна это
        // сигнал: устройство должно быть видно. Логируем редко, чтобы не
        // забивать файл, но при фокусе — всегда подробно.
        if (focused || _emptyStreak <= 3 || _emptyStreak % 15 == 0) {
          AppLog.trace(
            'gamepad: list() ПУСТ (подряд $_emptyStreak, '
            'фокус окна: $_focused)',
          );
        }
        _publish(
          GamepadStatus(
            note: focused
                ? 'list() не нашёл устройств (Windows.Gaming.Input не видит '
                    'контроллер: для DualSense по USB нужен Steam Input, '
                    'DS4Windows или reWASD)'
                : 'окно не в фокусе — устройства не видны',
          ),
        );
        return;
      }

      _emptyStreak = 0;
      _foundPads = true;
      // Момент находки: пока событий ещё не было, молчание watchdog'а
      // отсчитывается от него (поток после подключения ещё не завёлся).
      // Лимит пересозданий здесь НЕ сбрасываем: иначе каждый успешный
      // list() обнулял счётчик, и watchdog пересоздавал контроллеры
      // бесконечно (лог 0.7.14). Сброс — только при реальном вводе.
      _foundAtMs = DateTime.now().millisecondsSinceEpoch;
      final first = pads.first;
      final name = first.name;
      // Производитель узнаётся только из list(): события подключения его не
      // несут, а без него подсказки всегда рисуются Xbox-раскладкой.
      _knownVendorId = first.vendorId;
      AppLog.stage('gamepad: list() НАШЁЛ ${pads.length} -> "$name"');
      _publish(GamepadStatus(
        connected: true,
        name: name,
        vendorId: first.vendorId,
      ));
    } catch (error, stack) {
      // Платформы без реализации или сбой плагина — не фатально,
      // но причину показываем и логируем, иначе «геймпад не работает»
      // остаётся необъяснимым.
      AppLog.error('gamepad: list() упал', error, stack);
      _publish(GamepadStatus(note: 'плагин недоступен: $error'));
    } finally {
      // Флаг снимаем всегда: иначе после исключения guard заблокировал бы
      // prime() навсегда и контроллер перестал бы находиться.
      _primeInFlight = false;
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
      AppLog.stage('gamepad: подписка на Gamepads.connectionEvents');
      gp.Gamepads.connectionEvents.listen(
        (event) {
          AppLog.stage(
            'gamepad: ${event.type.name} ${event.name} (${event.gamepadId})',
          );
          final connected =
              event.type == gp.GamepadConnectionEventType.connected;
          if (!connected) {
            _knownVendorId = null;
            _foundPads = false;
          }
          // Событие подключения не несёт производителя, а раскладка
          // подсказок (Xbox/PlayStation) выводится именно из vendorId.
          // Без подстановки последнего известного значения DualSense
          // терял PlayStation-раскладку на каждом событии подключения.
          _publish(
            GamepadStatus(
              connected: connected,
              name: event.name,
              vendorId: connected ? _knownVendorId : null,
            ),
          );
        },
        onError: (error) => AppLog.error('gamepad: ошибка connectionEvents', error),
      );
      // onConnected/onDisconnected — отдельные потоки: на Windows могут
      // срабатывать, даже если connectionEvents молчит. Отключение
      // обязательно гасит статус: иначе UI навсегда оставался бы
      // «геймпад подключён» после физического отключения.
      gp.Gamepads.onConnected.listen(
        (event) => AppLog.stage('gamepad: onConnected ${event.name}'),
        onError: (error) => AppLog.error('gamepad: ошибка onConnected', error),
      );
      gp.Gamepads.onDisconnected.listen(
        (event) {
          AppLog.stage('gamepad: onDisconnected ${event.name}');
          _knownVendorId = null;
          _foundPads = false;
          _publish(const GamepadStatus());
        },
        onError: (error) => AppLog.error('gamepad: ошибка onDisconnected', error),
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
      AppLog.stage('gamepad: подписка на Gamepads.events (сырые)');
      _rawSub = gp.Gamepads.events.listen(
        (event) {
          _rawEventCount++;
          // Метка последнего события — на любом событии, включая дрейф
          // осей: если единственное событие — дрейф 0.0117, поток жив, и
          // watchdog не должен пересоздавать контроллеры (лог 0.7.14).
          // Лимит пересозданий сбрасывает только значимый ввод: нажатая
          // кнопка (value > 0) или ось за мёртвой зоной.
          _lastEventMs = DateTime.now().millisecondsSinceEpoch;
          final significant = event.type == gp.KeyType.button
              ? event.value > 0.0
              : event.value.abs() > kGamepadDeadZone;
          if (significant) {
            _respawnCount = 0;
          }
          // ПЕРВОЕ событие любого типа — главный сигнал, что поток жив.
          // Дальше только не-нулевые кнопки: оси при удержании стика идут
          // тысячами в секунду и забиют файл.
          if (_rawEventCount == 1) {
            AppLog.trace(
              'gamepad: ПЕРВОЕ сырое событие: ${event.type.name} '
              '${event.key} = ${event.value}',
            );
          } else if (_rawEventCount % 200 == 0) {
            AppLog.trace(
              'gamepad: сырых событий $_rawEventCount (поток жив)',
            );
          }
          if (event.type == gp.KeyType.button && event.value > 0.0) {
            AppLog.trace('gamepad: raw button ${event.key} = ${event.value}');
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
  GamepadInputKind _normalize(gp.NormalizedGamepadEvent event) {
    _normalizedEventCount++;
    final kind = parseGamepadInput(
      button: event.button?.name,
      axis: event.axis?.name,
      value: event.value,
      deadZone: kGamepadDeadZone,
    );
    // Метка последнего события — на любом событии, включая дрейф осей
    // внутри мёртвой зоны (stickNeutral) и unknown: если единственное
    // событие — дрейф 0.0117, поток жив, и watchdog не должен
    // пересоздавать контроллеры (лог 0.7.14). Лимит пересозданий
    // сбрасывает только значимый ввод.
    _lastEventMs = DateTime.now().millisecondsSinceEpoch;
    if (isSignificantGamepadInput(kind)) {
      // Поток ожил: лимит пересозданий для следующего простоя с нуля.
      _respawnCount = 0;
    }
    final button = event.button?.name;
    // ПЕРВОЕ нормализованное событие — главный сигнал, что поток доходит
    // до UI. Дальше только кнопки; оси при удержании стика — тысячи в секунду.
    if (_normalizedEventCount == 1) {
      AppLog.trace(
        'gamepad: ПЕРВОЕ нормализованное событие: '
        '${event.button?.name ?? event.axis?.name} = ${event.value}',
      );
    } else if (_normalizedEventCount % 200 == 0) {
      AppLog.trace(
        'gamepad: нормализованных событий $_normalizedEventCount (поток жив)',
      );
    }
    if (button != null) {
      AppLog.trace('gamepad: кнопка $button = ${event.value}');
    }
    return kind;
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _rawSub?.cancel();
    _rawSub = null;
    _inputs = null;
    _bound = false;
    // Диспоуним контроллеры и при закрытии источника: dispose() убивает
    // нативный слушатель событий Windows.Gaming.Input, поэтому в prime()
    // их диспоуним ТОЛЬКО до gp.Gamepads.list(), а не после создания
    // новых — иначе поток событий нового контроллера обрывается
    // (лог 0.7.11). Вне prime() — только здесь.
    for (final pad in _knownPads) {
      try {
        pad.dispose();
      } catch (_) {}
    }
    _knownPads = <gp.GamepadController>[];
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
