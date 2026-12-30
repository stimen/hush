# Hush

Нативный macOS-плеер для локальной музыки (`FLAC`, `ALAC`, `WAV`, `AIFF`, `MP3`, `AAC`) в контрастной журнальной эстетике **Editorial Vinyl** (`#141311` / `#F4F1EA`).

Без подписок, облаков и рекомендательных алгоритмов.

---

## Возможности

- **Local-first библиотека и автообновление:** сканирование локальных папок без изменения исходных файлов, фоновое отслеживание новых и изменённых файлов через macOS `FSEvents`, поддержка `FLAC`, `ALAC`, `WAV`, `AIFF`, `MP3`, `AAC`.
- **Аудиодвижок Pure Audio & CoreAudio Exclusive:** честный bit-perfect тракт с автоматическим переключением частоты дискретизации, Hog Mode, защитой от рассинхронизации при горячем отключении ЦАП и нижним регулятором громкости с индикатором прямого уровня `100%` (Unity Gain).
- **Параметрический эквалайзер и аппаратный PEQ:** 10-полосный и полный параметрический эквалайзер в настройках (`⌘,`), импорт пресетов **AutoEQ**, опциональный RTA-анализатор и прямая поддержка аппаратного PEQ для **Moondrop Dawn Pro 2**. При активном DSP плеер честно переключает статус с `Bit-perfect` на `DSP / EQ Active`.
- **Проверка качества Lossless (Fake-Lossless Detector):** локальный спектральный анализ на транскоды (`MP3/AAC → FLAC`), апсемплинг Hi-Res и «пустые» биты (`16-bit` в `24-bit` контейнере) без отправки файлов в облако.
- **Editorial Vinyl UI, поиск и навигация:** светлая и тёмная темы (`#F4F1EA` / `#141311`), переключение видов **Albums / Artists / Songs**, мгновенный поиск (`⌘F`), русская и английская локализация (`EN` / `RU`), быстрые клавиши `⌘1–⌘6` (`Archive`, `Album`, `Now Playing`, `Lyrics`, `Queue`, `Soulseek`).
- **Опциональная интеграция с Soulseek:** локальный Unix-socket мост (`nicotine-plugin/hush_bridge`) для Nicotine+ — фильтры по частоте дискретизации, типу издания и свободным слотам, детекция дублей треков, умное ранжирование и staging-импорт.
- **Тексты песен через LRCLIB:** автоматическая загрузка синхронизированных текстов (с поддержкой локальных `.lrc`, встроенных тегов и кэша).

<!-- Скриншоты (раскомментируйте при публикации)
## Скриншоты

| Archive | Album | Now Playing |
| --- | --- | --- |
| ![Archive](docs/assets/archive.png) | ![Album](docs/assets/album.png) | ![Now Playing](docs/assets/player.png) |
-->

---

## Установка (macOS)

1. Скачайте последний образ `.dmg` со страницы релизов:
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
│   ├── Audio/           # AVAudioEngine, Pure Mode, CoreAudio HAL, PEQ/DSP и инспектор качества
│   ├── Library/         # Сканер, FSEvents-наблюдатель, поиск, модели, FLAC-метаданные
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
└── docs/                # Статический сайт (GitHub Pages)
```
