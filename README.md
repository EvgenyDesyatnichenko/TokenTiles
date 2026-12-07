# Token Tiles

Две карточки на рабочем столе Mac: сколько токенов за день потратили локальные сессии **Codex** (карточка ChatGPT) и **Claude Code** (карточка Claude), и какая доля подписочной квоты использована сейчас.

![Карточки ChatGPT и Claude на синтетических данных](docs/cards@2x.png)

macOS 26 · Apple Silicon · версия 1.7 · bundle ID `studio.tokentiles.desktop` · [веб-просмотр](https://evgenydesyatnichenko.github.io/TokenTiles/)

## Установка

1. Скачайте `TokenTiles-Mac.zip` со страницы [Releases](../../releases/latest).
2. Проверьте контрольную сумму (необязательно):
   ```sh
   cd ~/Downloads && shasum -a 256 TokenTiles-Mac.zip
   ```
   Значение должно совпасть с `TokenTiles-Mac.zip.sha256` из того же выпуска.
3. Распакуйте архив двойным щелчком и перетащите **TokenTiles.app** в «Программы». Если там уже есть прежняя версия, сначала завершите её (значок ▦ в строке меню → «Завершить Token Tiles»), затем замените файл.
4. Запустите Token Tiles из Finder.

**Первый запуск.** Выпуск подписан ad-hoc (личная сборка без Developer ID и notarization), поэтому macOS при первом запуске скачанного архива предупредит, что не может проверить разработчика. Откройте «Системные настройки → Конфиденциальность и безопасность» и нажмите «Всё равно открыть» напротив Token Tiles. Это нужно сделать один раз. Альтернатива в Терминале:
```sh
xattr -dr com.apple.quarantine /Applications/TokenTiles.app
```

**Обновления.** Установленное приложение само ставит новые выпуски из GitHub Releases — при запуске, раз в 6 часов или по пункту меню «Проверить обновления» (выключается пунктом «Обновлять автоматически»). Архив проверяется по SHA-256, bundle ID и подписи, после замены приложение перезапускается.

**Обновление с 1.5.** Положение и видимость карточек (`TokenTilesCard0/1`, `hide0/1`), автозапуск и подключение лимитов Claude сохраняются. При первом запуске новая версия сама обновит helper `TokenTilesMeter` в `~/Library/Application Support/TokenTiles/`.

## Как пользоваться

**Где виджет.** Карточки живут на рабочем столе, под обычными окнами. Чтобы увидеть их, откройте Token Tiles ещё раз (из «Программ» или Spotlight) — карточки на 5 секунд выйдут поверх окон; или щёлкните по обоям / нажмите F11, чтобы показать рабочий стол; или выберите ▦ → «Показать карточки».


- Карточки показывают 13 недель: понедельник сверху, текущая неделя справа. Наведите курсор на день — подсказка с итогом, основными сессиями, подагентами и «Без метки». Наведите на полосу внизу — использованный процент, время снимка и время сброса (МСК).
- Перетаскивание — за заголовок карточки. Меню в строке меню (▦): видимость каждой карточки, «Обновить сейчас», «Открывать при входе», «Подключить / Отключить лимиты Claude», «Вернуть карточки на место», «Завершить».
- **Лимиты Claude.** Пункт «Подключить лимиты Claude» добавляет `statusLine` в `~/.claude/settings.json` (прочие настройки и чужая строка состояния не трогаются). Показания появятся после ответа в интерактивной сессии Claude Code. Карточка сверяет историю значка и сохранённые на Mac HTTP-ответы Claude Desktop о лимитах текущей организации. Для каждого окна берётся последний замер. Через 30 минут без свежего замера или после сброса окна процент скрывается.
- Если часть журналов прочитать не удалось, в заголовке карточки появляется предупреждение, а пустые дни не выдаются за подтверждённый ноль.

### Шкала дневного расхода

Девять непрозрачных sRGB-цветов на сервис; уровень — по рангу дня среди уникальных положительных сумм видимых 13 недель: `1 + floor(7·r/(n−1))`. Единственная сумма — уровень 1; ноль при полном чтении журналов — уровень 0.

| Уровень | ChatGPT · Codex | Claude · Claude Code |
|---|---|---|
| 0 | `#080808` | `#080808` |
| 1 | `#101819` | `#1B1513` |
| 2 | `#17292A` | `#2E2320` |
| 3 | `#1E3E40` | `#43332C` |
| 4 | `#265556` | `#5A463B` |
| 5 | `#326E6B` | `#74594B` |
| 6 | `#458780` | `#916F5D` |
| 7 | `#62A398` | `#AD8670` |
| 8 | `#83BFB0` | `#CBA089` |

![Суммы 0…8 и повтор 2 при обычном масштабе](docs/levels-chatgpt@1x.png) ![](docs/levels-claude@1x.png)

## Данные и приватность

Приложение читает только локальные файлы этого Mac: `~/.codex/sessions`, `~/.codex/archived_sessions`, `~/.claude/projects`, кэш `~/Library/Caches/studio.tokentiles.desktop/claude.json` и (при подключённых лимитах) историю и записи кэша ответов о квотах в `~/Library/Application Support/Claude`. Журналы и квоты никуда не отправляются, сервер не нужен; единственный сетевой запрос — проверка обновлений на GitHub (api.github.com и файлы выпуска), её можно выключить в меню. В репозитории только синтетические тестовые журналы.

## Сборка из исходников

Нужны Xcode или Command Line Tools с macOS SDK 26 и новее. Homebrew не нужен: декодер Zstandard 1.5.7 лежит в `third_party/` и связывается статически.

```sh
git clone https://github.com/EvgenyDesyatnichenko/TokenTiles.git && cd TokenTiles
bash scripts/test.sh                                   # 01–05: подсчёт, шкала, квоты, интеграция statusLine
bash scripts/build.sh                                  # build/TokenTiles.app, TokenTiles-Mac.zip и .sha256
bash scripts/verify.sh build/TokenTiles-Mac.zip        # подпись, arm64, minos 26.0, зависимости, снимки и сверка цветов
```

Или двойной щелчок по `build.command` в Finder — то же самое в чистой временной копии, с журналом `build-log.txt`.

Подпись по умолчанию — ad-hoc. Для Developer ID: `SIGN_IDENTITY="Developer ID Application: …" bash scripts/build.sh`, затем notarization (`xcrun notarytool submit … --wait`, `xcrun stapler staple`). В workflow выпуска это включается секретами `DEVELOPER_ID_P12`, `DEVELOPER_ID_P12_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`.

## Доработка: push в main — сразу в прод

| Что изменили | Что происходит после `git push` в `main` | Где появится |
|---|---|---|
| `site/**` | workflow **Pages**: тесты сайта → публикация | https://evgenydesyatnichenko.github.io/TokenTiles/ через ~1 мин |
| `TokenTiles/**`, `scripts/**`, `VERSION`, `BUILD_NUMBER`, `CHANGELOG.md` | workflow **Release** на `macos-26`: тесты → сборка из чистого checkout → проверка архива → GitHub Release `v<VERSION>-<сборка>` (latest) | на Mac — автообновлением (до 6 ч) или сразу через «Проверить обновления» |

- Номер сборки ставится сам: `<BUILD_NUMBER>.<номер запуска>`. `VERSION` меняйте, когда хотите новую видимую версию, и добавляйте раздел `## v<VERSION>` в `CHANGELOG.md`.
- Pull request проверяет workflow **CI** (тесты приложения и сайта, сборка, проверка архива) без выпуска.
- Очередь macOS-раннеров GitHub иногда занимает до 15 минут; если раннер так и не нашёлся, перезапустите workflow Release (Actions → Re-run).

## Устройство

| Файл | Назначение |
|---|---|
| `TokenTiles/main.swift` | окна NSPanel, меню, отрисовка карточек, режимы `--check` и `--snapshot` |
| `TokenTiles/Usage.swift` | чтение журналов, подсчёт и защита от повторов, календарь, шкала |
| `TokenTiles/Quotas.swift` | квоты Codex и Claude, statusLine, кэш под блокировкой |
| `TokenTiles/helper/main.swift` | точка входа `TokenTilesMeter --claude-meter` |
| `TokenTiles/Update.swift` | автообновление из GitHub Releases |
| `TokenTiles/zreader.c/.h` | потоковое чтение `.jsonl.zst` |
| `site/` | веб-просмотр для GitHub Pages и его тесты |
| `TokenTiles/fixture/`, `TokenTiles/quota-tests/` | изолированные тесты на синтетических данных |
| `scripts/` | сборка, тесты, проверка архива |

## Веб-просмотр

[evgenydesyatnichenko.github.io/TokenTiles](https://evgenydesyatnichenko.github.io/TokenTiles/) — статический сайт из `site/`: демо на синтетических данных и открытие своего снимка. Снимок делается в приложении («Экспорт для веб-просмотра…» или `TokenTiles --export файл.json`) и открывается кнопкой «Открыть снимок…». Файл обрабатывается только в браузере: политика безопасности страницы (`connect-src 'none'`) запрещает сетевые запросы. Формат — `schemaVersion: 1`, `timezone`, `generatedAt`, `providers[{id, coverage, days[{date, main, subagents, unknown, total}]}]`. Квоты и обновление журналов остаются в приложении.

## Лицензия

MIT, см. `LICENSE`. Zstandard — BSD, см. `third_party/Zstandard-LICENSE.txt`.
