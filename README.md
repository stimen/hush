# Hush

Нативный macOS-плеер для локальной музыки (`FLAC`, `ALAC`, `WAV`, `AIFF`, `MP3`, `AAC`) в контрастной журнальной эстетике **Editorial Vinyl** (`#141311` / `#F4F1EA`).

Без подписок, облаков и рекомендательных алгоритмов.

---

## Возможности

- **Local-first библиотека и lossless-воспроизведение:** сканирование локальных папок без изменения исходных файлов, поддержка `FLAC`, `ALAC`, `WAV`, `AIFF`, `MP3`, `AAC`, Pure Mode и CoreAudio Exclusive / Hog Mode.
- **Editorial Vinyl UI:** светлая и тёмная темы (`#F4F1EA` / `#141311`), модульная сетка без визуального шума, русская и английская локализация (`EN` / `RU`).
- **Клавиатурная навигация (`⌘1–⌘6`):** быстрое переключение между разделами `Archive` (`⌘1`), `Album` (`⌘2`), `Now Playing` (`⌘3`), `Lyrics` (`⌘4`), `Queue` (`⌘5`) и `Soulseek` (`⌘6`).
- **Опциональная интеграция с Soulseek:** локальный Unix-socket мост (`nicotine-plugin/hush_bridge`) для Nicotine+ — поиск, ранжирование, staging-импорт и проверка дублей без обязательной настройки при чистом запуске.
- **Тексты песен через LRCLIB:** автоматическая загрузка синхронизированных текстов (с поддержкой локальных `.lrc`, встроенных тегов и кэша).

<!-- Скриншоты (раскомментируйте при публикации)
## Скриншоты

| Archive | Album | Now Playing |
| --- | --- | --- |
| ![Archive](docs/assets/archive.png) | ![Album](docs/assets/album.png) | ![Now Playing](docs/assets/player.png) |
-->

---

## Установка (macOS v1.0.0)

1. Скачайте образ `Hush-1.0.0-macOS.dmg` со страницы релизов:
   https://github.com/stimen/hush/releases/latest
2. Откройте `.dmg` и перетащите **Hush.app** в папку **Applications**.

### Требования

- macOS 15+ (Apple Silicon)

### Первый запуск (ad-hoc подпись)

Сборка подписана **ad-hoc**, без платной подписи Apple Developer ID и notarization. При первом запуске Gatekeeper может показать предупреждение:

- Откройте приложение через **ПКМ → Открыть** (правый клик в Finder → «Открыть»), **либо**
- Выполните в терминале:

```bash
xattr -cr /Applications/Hush.app
```

### Контрольная сумма (SHA-256)

Для опубликованного `Hush-1.0.0-macOS.dmg` из релиза `v1.0.0`:

```text
4b3cf9452768dc076c6866ef762f8d5a33361b7b165279e610ee8f8b9dc94716  Hush-1.0.0-macOS.dmg
```

Проверить локально:

```bash
shasum -a 256 -c Hush-1.0.0-macOS.dmg.sha256
```

---

## Сборка из исходников

Требуется Xcode 16+ / Swift 6+ на macOS 15+:

```bash
# Сборка
swift build

# Тесты
swift test

# Запуск из терминала
swift run Hush

# Сборка Release-бандла build/Hush.app
./scripts/build-app.sh
```

---

## Структура проекта

```text
Hush/
├── README.md
├── Package.swift
├── Sources/Hush/
│   ├── App/             # Точка входа, навигация, локализация, шорткаты
│   ├── Audio/           # AVAudioEngine, Pure Mode, CoreAudio HAL, resampling
│   ├── Library/         # Сканер, модели, FLAC-метаданные, кэш
│   ├── Album/           # Страница альбома и треклист
│   ├── Player/          # Воспроизведение, прогресс, аудио-поповер
│   ├── Queue/           # Очередь воспроизведения
│   ├── Lyrics/          # Локальные .lrc, LRCLIB, кэш и WhisperKit
│   ├── Soulseek/        # Клиент моста Nicotine+, ранжирование, импортёр
│   ├── Themes/          # Editorial Vinyl тема, шрифты и настройки
│   ├── DesignSystem/    # Базовые токены, обложки и компоненты
│   └── Persistence/     # Bookmarks, кэш индекса и обложек
├── Tests/HushTests/     # Юнит-тесты
├── nicotine-plugin/     # Плагин hush_bridge для Nicotine+
├── scripts/             # Скрипты сборки и генерации иконки
├── docs/                # Статический сайт (GitHub Pages)
└── internal-docs/       # Внутренняя документация разработки
```

---

## Внутренняя документация

- [internal-docs/SPEC.md](internal-docs/SPEC.md) — дизайн-спецификация.
- [internal-docs/DECISIONS.md](internal-docs/DECISIONS.md) — зафиксированные продуктовые решения и границы этапов.
- [internal-docs/CHECKLIST.md](internal-docs/CHECKLIST.md) — чеклист разработки и критерии приёмки.
- [internal-docs/ARCHITECTURE.md](internal-docs/ARCHITECTURE.md) — модульная структура и владение состоянием.
- [internal-docs/SOULSEEK_CHECKLIST.md](internal-docs/SOULSEEK_CHECKLIST.md) — чеклист проверки интеграции Soulseek.
