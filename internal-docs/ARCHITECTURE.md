# Hush — Архитектура приложения

Документ описывает модульную структуру, зависимости, владение состоянием и ключевые инженерные контракты для нативного macOS-приложения **Hush** (SwiftUI + AppKit/CoreAudio/AVFoundation).

## 1. Платформа и стек

- **Язык и UI:** Swift 6 / SwiftUI для macOS (минимум macOS 15+, целевая сборка на текущем SDK Xcode / Swift 6.4).
- **AppKit-мосты (точечно, где этого требует HIG):**
  - `NSOpenPanel` + Security-Scoped Bookmarks для выбора и запоминания локальных папок.
  - Нативный sidebar vibrancy (`NSVisualEffectView` / `.sidebar` material) и overlay-скроллбары с инерцией `NSScrollView`.
  - Отслеживание движения указателя (`NSTrackingArea` / `NSEvent` local monitor) для точного `Idle Fade` в Focus Mode (`> 4px` порог пробуждения) и перехват `Esc` / `Space` / хоткеев без конфликта с полями ввода.
- **Аудио:** `AVAudioEngine` + `AVAudioPlayerNode` + `AVAudioFile` (нативная поддержка FLAC, ALAC, WAV, AIFF, MP3, AAC на macOS) + `CoreAudio` (`AudioObjectGetPropertyData`) для чтения актуального имени активного устройства вывода (например, *Moondrop Dawn Pro 2*) и реакции на смену устройства.
- **Сборка:** Swift Package Manager (`Package.swift`) с исполняемым таргетом `Hush` и юнит-тестами `HushTests`, открывается напрямую в Xcode (`open Package.swift`) и собирается из терминала (`swift build` / `swift test`). При необходимости полноценного `.app`-бандла (иконка, `Info.plist`, Dock, Fullscreen, Security-Scoped Bookmarks) используется лёгкий скрипт упаковки в `build/Hush.app` поверх `swift build` без хрупкого ручного `.pbxproj`.

---

## 2. Модули и карта зависимостей

Все исходники приложения располагаются в `Sources/Hush/` в 9 чётко разделённых директориях. Зависимости строго ацикличны (сверху вниз):

```text
                       ┌─────────────────────┐
                       │         App         │  (точка входа, Shell, окна, хоткеи,
                       │                     │   координация маршрутов Focus Mode)
                       └──────────┬──────────┘
          ┌────────────┬──────────┼──────────┬────────────┐
          ▼            ▼          ▼          ▼            ▼
    ┌──────────┐ ┌──────────┐ ┌────────┐ ┌─────────┐ ┌─────────┐
    │ Library  │ │  Album   │ │ Player │ │FocusMode│ │  Queue  │
    └────┬─────┘ └────┬─────┘ └───┬────┘ └────┬────┘ └────┬────┘
         │            │           │           │           │
         └────────────┴─────┬─────┴─────┬─────┴───────────┘
                            ▼           ▼
                   ┌──────────────┐ ┌──────────────┐
                   │    Audio     │ │ Persistence  │
                   └──────────────┘ └──────────────┘
                            │           │
                            └─────┬─────┘
                                  ▼
                         ┌────────────────┐
                         │  DesignSystem  │  (ноль бизнес-логики,
                         └────────────────┘   только токены, шрифты, обложки, кривые)
```

### Ответственность каждого модуля

| Папка | Ответственность | Что НЕ должно попадать сюда |
| :--- | :--- | :--- |
| `DesignSystem` | Цветовые токены Quiet Room v2 (структура под Dark и будущую Light/Daylight Room), типографика SF Pro + SF Mono (`tabular-nums`), формула радиусов обложек (`6/8/10/12`, `.continuous`), тени, inner hairline `1px`, кривые `ease-settle`/`ease-exit`/`ease-ambient`, базовые компоненты (`ArtworkView`, `QuietButton`, `StaticPlayingMarker`). | Бизнес-логика, аудио, состояние экранов. |
| `Persistence` | Хранение Security-Scoped Bookmarks для выбранных папок, сохранение кэша индекса библиотеки (JSON/SQLite в `Application Support/Hush`), дисковый кэш уменьшенных обложек, настройки поведения очереди и флага «подсказка в Focus Mode уже показана». | UI-код, воспроизведение. |
| `Audio` | Аудиодвижок (`AudioEngine`): декодирование и воспроизведение локальных файлов (`AVAudioEngine` + `AVAudioPlayerNode`), точное чтение позиции по sample time без 1-секундных рывков, перемотка (`seek`), управление громкостью, мониторинг активного CoreAudio-устройства вывода, обработка недоступных/битых файлов. | Состояние очереди, UI-компоненты. |
| `Library` | Доменные модели (`Track`, `Album`, `Artist`), асинхронный сканер локальной папки (actor `LibraryScanner`), чтение метаданных (FLAC Vorbis Comments / PICTURE block + `AVAsset` fallback + `cover.jpg`/`folder.jpg`), `LibraryStore`, экраны `EmptyLibraryView`, `LibraryAlbumsView` (адаптивная сетка + маленькое окно `< 860px`). | Аудиодвижок, Focus Mode. |
| `Album` | Экран `AlbumDetailView` (`max-width: 920px`), шапка с обложкой `240×240` (`10px` радиус), кнопки Play/Shuffle, треклист (`44px` строки, статичный маркер активного трека, иконка warning для битого файла), технический футер и секция `More by Artist`. | Управление аудиодвижком напрямую (идёт через `PlayerStore`/`QueueStore`). |
| `Queue` | Доменная машина состояний честной очереди (`QueueStore`): раздельные сегменты `nowPlaying`, `manualUpNext`, `sourceContext` + `sourceRemaining`, `QueueEndBehavior` (`stop` по умолчанию, `repeat`, `nextAlbum`); UI-панель `QueueSlideOverView` (`340px`, стекло `bg.chromeGlass`, drag-reorder ручной очереди). | Декодирование файлов, сканирование диска. |
| `Player` | `PlayerStore` — единый координатор между `AudioEngine` и `QueueStore`; 60 fps интерполяция прогресса (GPU `scaleX`), обработка `playAlbum`, `playTrack`, `next`, `previous`, `seek`, пропуск битых файлов с тихим баннером (`5s`), UI-компонент `MiniPlayerBar` (`76px`, компактный режим для `< 860px`). | Навигация по экранам, рендер градиента Focus Mode. |
| `FocusMode` | `FocusModeStore`, экстрактор доминантной 3-цветовой палитры из обложки (actor `ArtworkPaletteExtractor` с жёстким clamp `S ≤ 35%`, `L ∈ [8%, 18%]`), рендер медленного 3-узлового градиента (`30 fps`, замирание на Pause за `400 мс`, статичный monochrome noise `opacity: 0.02`), таймер `Idle Fade` (`4000 мс`), `FocusModeView` с плавной сменой трека и crossfade только при смене арта. | Сканирование файлов, сайдбар. |
| `App` | `HushApp`, `AppShellView` (окно `1200×780`, минимум `760×540`), нативный сайдбар (`220px`, сворачивается при `< 860px` и по `⌘⌥S`), единый тулбар (`52px` со стеклом при `scrollTop > 8px`), глобальный `@Namespace` для `matchedGeometryEffect`, роутинг двух маршрутов входа/выхода Focus Mode, глобальные хоткеи (`Space`, `Esc`, `⌘U`, `⌘⌥S`, `⌘1`). | Тяжёлая бизнес-логика и парсинг. |

---

## 3. Где живёт состояние (Single Source of Truth)

Все UI-сторы работают на `@MainActor` с Swift Observation (`@Observable`), а тяжёлые операции (сканирование диска, декодирование обложек, извлечение палитры, аудиопоток) выполняются вне главного потока.

1. **Состояние библиотеки — `LibraryStore` (`Sources/Hush/Library/`)**
   - `folderURL: URL?` — активная отслеживаемая папка.
   - `scanState: ScanState` — `.empty`, `.scanning(processed: Int, total: Int)`, `.ready`, `.error(String)`.
   - `albums: [Album]`, `tracksByID: [Track.ID: Track]` — неизменяемые снимки для быстрого рендера сетки без пересчётов.
   - `artworkCache: ArtworkCache` — двухуровневый кэш (RAM `NSCache` + диск) с декодированием нужного размера (`0 мс` из RAM, `140 мс` fade-in с диска).

2. **Состояние очереди — `QueueStore` (`Sources/Hush/Queue/`)**
   - `nowPlaying: Track?`
   - `history: [Track]` — для честного `Previous` без потери контекста.
   - `manualUpNext: [Track]` — строго треки, добавленные пользователем вручную (`Play Next` / `Add to Queue`).
   - `source: QueueSource?` — `.album(id, title)`, `.artist(name)`, `.shuffledAlbum(id, title)` и т. п.
   - `sourceUpcoming: [Track]` — оставшиеся треки строго из `source`. Инвариант: под заголовком `FROM «ALBUM»` физически не может появиться трек другого альбома.
   - `endBehavior: QueueEndBehavior = .stop` (по умолчанию — тишина после завершения источника).

3. **Состояние плеера — `PlayerStore` (`Sources/Hush/Player/`)**
   - Держит ссылки на `AudioEngine` и `QueueStore`.
   - `isPlaying: Bool`, `duration: TimeInterval`, `volume: Float`, `outputDeviceName: String`.
   - `playbackAnchor: PlaybackAnchor?` (время старта + смещение в треке) для 60 fps расчёта прогресса на GPU без 1-секундных тиков и без лишних перерисовок всего дерева View.
   - `isScrubbing: Bool`, `scrubTime: TimeInterval` — мгновенный (`0 мс`) отклик при перетаскивании ползунка.
   - `skippedFileBanner: SkippedFileNotice?` — тихий 5-секундный баннер при пропуске битого/удалённого файла.

4. **Состояние Focus Mode — `FocusModeStore` (`Sources/Hush/FocusMode/`)**
   - `isPresented: Bool`
   - `entryRoute: FocusEntryRoute` — `.albumCell(albumID: Album.ID)` (Маршрут A) или `.miniPlayer` (Маршрут B).
   - `currentArtworkKey: String?` — ключ текущего арта (хэш/идентификатор обложки).
   - `activePalette: AmbientPalette` — 3 узла цвета, обновляемые **только** когда `newTrack.artworkKey != currentArtworkKey`.
   - `isIdle: Bool` — переходит в `true` через `4000 мс` без движения мыши/ввода во время воспроизведения; сбрасывается при движении указателя `> 4px` или клавише.
   - `showFirstTimeHint: Bool` — `true` ровно до первого `Space` или `Esc` (сохраняется в `Persistence`).

5. **Состояние оболочки и навигации — `AppNavigationStore` (`Sources/Hush/App/`)**
   - `selectedSection: SidebarSection` (`.albums` в Этапе 1).
   - `selectedAlbumID: Album.ID?` (переход на Album Page и возврат).
   - `isSidebarVisible: Bool` (автоматически сворачивается при ширине окна `< 860px`).
   - `isQueueVisible: Bool` (`⌘U`, работает и в Library/Album, и в Focus Mode со сдвигом обложки на `110px`).
   - `visibleAlbumIDs: Set<Album.ID>` — отслеживается сеткой, чтобы `Esc` из Focus Mode честно решил: вернуть обложку в видимую ячейку (Маршрут A) или в `44×44` мини-плеера (Маршрут B), если трек сменился на другой альбом или ячейка вне экрана.

---

## 4. Ключевые инженерные инварианты

1. **Обложка и градиент при смене трека:**
   - Каждый `Track` несёт `artworkKey` (для треков одного альбома с общей обложкой ключ идентичен).
   - При переходе трек → трек с тем же `artworkKey`: контейнер обложки не меняется (`0 мс`), `AmbientPalette` не пересчитывается, меняется только заголовок (`90 мс` out + `130 мс` in) и сбрасывается прогресс (`180 мс`).
   - При изменении `artworkKey`: запускается crossfade двух слоёв обложки (`650 мс ease-ambient`) и интерполяция 3 узлов градиента (`2500 мс ease-ambient`).
2. **Читаемость FLAC-метаданных:**
   - На macOS `AVAudioFile` стабильно декодирует FLAC, но `AVAsset` иногда не отдаёт Vorbis-теги (`TRACKNUMBER`, `DISCNUMBER`, `ALBUMARTIST`, `PICTURE`).
   - Поэтому `Library` использует собственный быстрый парсер заголовков FLAC (`METADATA_BLOCK_VORBIS_COMMENT` и `METADATA_BLOCK_PICTURE`) + fallback на `AVAsset` для MP3/AAC/ALAC/WAV и поиск `cover.*` / `folder.*` в папке альбома.
3. **Тишина и `Reduce Motion`:**
   - Никаких `TimelineView` / таймеров в Library и Album Page, когда ничего не двигается.
   - В `FocusMode` дрейф градиента ограничен `30 fps`, плавно замедляется до полной остановки за `400 мс` на `Pause` и полностью статичен при `accessibilityReduceMotion == true`.
4. **Изоляция перерисовок:**
   - Тикающий прогресс живёт в изолированном листовом view (`ProgressBarView` / `TimecodeView`), чтобы 60 fps обновление полосы никогда не вызывало перерисовку сетки альбомов, сайдбара или градиента.

---

## 5. План нарезки Этапа 1 на задачи для исполнителей

После утверждения структуры Этап 1 разбивается на последовательно-параллельные модульные задачи (каждая со сборкой и проверкой):

1. **Каркас сборки + `DesignSystem`:** `Package.swift`, токены Quiet Room v2, шрифты SF Pro / SF Mono, `ArtworkView` (`6/8/10/12`, `.continuous`, inner hairline), тени, кривые, `StaticPlayingMarker`.
2. **`Persistence` + `Library` (ядро):** модели, парсер FLAC/AVAsset, `LibraryScanner`, кэш обложек, `LibraryStore` + юнит-тесты сканера.
3. **`Queue` (ядро) + `Audio` (движок):** `QueueStore` с инвариантами честной очереди (+ юнит-тесты), `AudioEngine` (`AVAudioEngine` + CoreAudio device name + seek/volume).
4. **`Player` (координатор + `MiniPlayerBar`):** `PlayerStore`, плавный прогресс без рывков, компактный режим `< 860px`, тихий баннер битых файлов.
5. **UI библиотеки и альбома (`Library` + `Album`):** `EmptyLibraryView`, `LibraryAlbumsView` (скролл, `1200×780` и `760×540`), `AlbumDetailView` (`max-width: 920px`, Play/Shuffle, футер, More by Artist).
6. **UI очереди (`QueueSlideOverView`) + `FocusMode`:** slide-over `340px`, `ArtworkPaletteExtractor`, 3-узловой градиент + шум-зерно, `Idle Fade` (`4s`), crossfade только при смене арта.
7. **Сборка `App` (Shell + два маршрута Focus Mode + хоткеи):** сайдбар vibrancy, адаптивный тулбар, matched geometry Маршрут A / Маршрут B, честный `Esc`, сквозная проверка по всем критериям приёмки.
