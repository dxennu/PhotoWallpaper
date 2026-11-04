# Проверки версии 0.1

Дата: 29 октября 2026 года.

## Выполнено

- Free Pascal 3.2.2: **43 проверки основной логики прошли** на macOS ARM64.
  Включены проверки границ, переполнения, ввода-вывода, стека и учёт памяти.
  Heaptrc после тестов: **0 неосвобождённых блоков**.
- Проверены EXIF little-endian / big-endian, все восемь значений Orientation
  в метаданных, невалидные даты, выход указателя за APP1 и отсутствие
  DateTimeOriginal. Наличие только CreateDate не считается датой съёмки.
- Проверены календарь с 29 февраля, переход через Новый год, равное расстояние
  до дат, исключение предыдущего фото, сохранение и чтение JSON.
- Проверены рекурсивный обход, пересечение корней, фильтрация расширений,
  счётчики, отмена и сохранение старого индекса при недоступной папке.
- Проверены ежедневный и трёхчасовой режимы, возврат из сна до истечения
  интервала, повторные уведомления, гонка с разблокировкой и перевод часов назад.
- Сгенерированные XML для Session, Check/daily и Check/three-hours проверены
  `xmllint` по [официальной XSD Microsoft](https://learn.microsoft.com/en-us/windows/win32/taskschd/task-scheduler-schema).
  Все три документа валидны, включая пути с пробелами и `&`, UTF-16 и ссылки
  на принципал текущего пользователя.
- **Весь проект `PhotoWallpaper.lpi` собран через Lazarus 4.8 `lazbuild`**
  для Windows x64 в режимах **Debug и Release**. В итоговой сборке проекта
  нет ошибок или предупреждений; остаются подсказки о неиспользуемых
  параметрах обработчиков событий.
- `bin/PhotoWallpaper.exe` — итоговая Release-сборка, PE32+ GUI x86-64,
  около 3.2 МиБ. Все проектные пути в `.lpi` относительные.

Компилятор, исходники FPC и Lazarus для этой проверки размещались во временной
папке на Mac. Системная установка Lazarus или FPC не выполнялась. Папка проекта
не зависит от этих временных путей.

## Что требует домашнего Windows 10

Фактический запуск EXE, внешний вид формы и её масштабирование, вывод подписи
через GDI+, визуальный поворот/обрезка JPEG, установка обоев через COM,
регистрация через `schtasks.exe`, права текущего пользователя, реальные события
сна/гибернации и трёхчасовой цикл здесь **не проверены исполнением**.

Сборка `.lfm` в ресурс прошла. Это не заменяет визуального запуска формы
в Windows. Headless-окружение Lazarus на Mac для этого подтверждения не используется.

Проверка XML подтверждает формат задания, но не доказывает наличие системного
события Power-Troubleshooter/1 на конкретном компьютере. Шаги проверки приведены
в `WINDOWS-CHECKLIST.md`.

Исходники тестов находятся в `tests/core_tests.lpr`; запуск на Windows —
`tests/run-tests.cmd`. Экспорт образцов XML для отдельной проверки схемы —
`tests/export_scheduler_xml.lpr` (один аргумент: каталог для трёх XML-файлов).

## Использованные системные интерфейсы

- [IDesktopWallpaper::SetWallpaper](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nf-shobjidl_core-idesktopwallpaper-setwallpaper)
- [schtasks /Create и импорт XML](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/schtasks-create)
- [EventTrigger](https://learn.microsoft.com/en-us/windows/win32/taskschd/taskschedulerschema-eventtrigger-triggergroup-element)
- [SessionStateChangeTrigger](https://learn.microsoft.com/en-us/windows/win32/taskschd/taskschedulerschema-sessionstatechangetrigger-triggergroup-element)
- [Периодическое повторение задания](https://learn.microsoft.com/en-us/windows/win32/taskschd/taskschedulerschema-repetition-triggerbasetype-element)
