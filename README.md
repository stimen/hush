# Hush

Нативный macOS-плеер для локальной музыки (FLAC, ALAC, WAV, AIFF, MP3, AAC), построенный по дизайн-системе **Quiet Room v2**.

> Библиотека — чтобы выбрать. Focus Mode — чтобы слушать.

---

## Документация

- [docs/SPEC.md](docs/SPEC.md) — полная дизайн-спецификация «Quiet Room v2» (принципы, токены, типографика, экраны, анимации, компромиссы).
- [docs/DECISIONS.md](docs/DECISIONS.md) — зафиксированные продуктовые решения и границы этапов (MVP v2 vs Вторая волна).
- [docs/CHECKLIST.md](docs/CHECKLIST.md) — чеклист разработки и критерии приёмки по этапам.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — модульная структура, граф зависимостей, владение состоянием и план нарезки Этапа 1.

---

## Структура проекта

```text
Hush/
├── README.md
├── docs/
│   ├── SPEC.md
│   ├── DECISIONS.md
│   ├── CHECKLIST.md
│   └── ARCHITECTURE.md
├── Sources/
│   └── Hush/
│       ├── App/           # Точка входа, оболочка окна, сайдбар, хоткеи, маршруты Focus Mode
│       ├── Library/       # Модели треков/альбомов, FLAC/AVAsset сканер, сетка Albums, Empty state
│       ├── Album/         # Album Page (max-width 920px), треклист, Play/Shuffle, футер
│       ├── Player/        # PlayerStore, плавный прогресс 60 fps, MiniPlayerBar
│       ├── FocusMode/     # Focus Mode, 3-узловой градиент + шум, Idle Fade 4s, crossfade арта
│       ├── Queue/         # Честная очередь (Now Playing / Play Next / From Source) и slide-over
│       ├── DesignSystem/  # Токены Quiet Room v2, SF Pro / SF Mono, ArtworkView (6/8/10/12), кривые
│       ├── Audio/         # AVAudioEngine-движок, CoreAudio output device, seek/volume
│       └── Persistence/   # Bookmarks папок, кэш индекса и обложек, локальные настройки
└── Tests/
    └── HushTests/         # Юнит-тесты очереди, сканера и доменной логики
```

---

## Сборка и запуск

> **Статус:** собран **Этап 1 (Первый срез MVP)** — приложение компилируется, проходит 38 юнит-тестов и готово к ручной приёмке на локальных FLAC-файлах.

### Требования

- macOS 15+ (Apple Silicon / Intel), Xcode 16+ / Swift 6+ (в текущем окружении проверено: Xcode 27.2, Swift 6.4.2).

### Команды

```bash
# Сборка из терминала
swift build

# Запуск тестов (38 тестов в 6 наборах)
swift test

# Запуск приложения напрямую
swift run Hush

# Сборка Release-бандла build/Hush.app с иконкой AppIcon.icns
./scripts/build-app.sh
open build/Hush.app

# Или открыть и запустить в Xcode (⌘R)
open Package.swift
```
