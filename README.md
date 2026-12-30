# dotfiles-macos

Минималистичная, воспроизводимая настройка macOS (Apple Silicon): `Brewfile`, идемпотентный `bootstrap.sh`, `macos/settings.sh` и переносимые конфиги `zsh`, `git` и `mise`.

Никаких секретов, токенов и сторонних шрифтов.

## Быстрый старт на чистой macOS

1. Установите Xcode Command Line Tools (дождитесь завершения в GUI-окне macOS):

   ```bash
   xcode-select --install
   ```

2. Клонируйте репозиторий (с HTTP/1.1 и увеличенным буфером на случай нестабильной сети) и поставьте базу до включения VPN (`--base` линкует `git/gitconfig`, один раз запрашивает `sudo` если Homebrew ещё не установлен, и ставит Homebrew + `Clash Verge` + `Obsidian` по HTTP/1.1 с живым прогрессом):

   ```bash
   git -c http.version=HTTP/1.1 -c http.postBuffer=524288000 clone https://github.com/pxnomar/dotfiles-macos.git ~/.dotfiles
   ~/.dotfiles/bootstrap.sh --base
   ```

3. Откройте `Obsidian` и `Clash Verge`, включите **TUN Mode** *(нужно, чтобы `brew`, `uv`, `mise`, `gh` и `pnpm` ходили через VPN — системный прокси macOS часть CLI игнорирует)*, затем запустите полную установку:

   ```bash
   ~/.dotfiles/bootstrap.sh
   ```

4. Один раз откройте `DeepSeek Harness`, полностью закройте (`Cmd+Q`) и доставьте плагины:

   ```bash
   ~/.dotfiles/bootstrap.sh --dsh
   ```

## Флаги `bootstrap.sh`

Без флагов выполняются все шесть шагов подряд (`--dsh` аккуратно пропускается, если профиль Desktop ещё не инициализирован). Можно запускать выборочно или комбинировать:

```bash
~/.dotfiles/bootstrap.sh --base      # Этап 1 (до VPN): git HTTP/1.1, Homebrew (sudo при установке), Brewfile.base с живым прогрессом
~/.dotfiles/bootstrap.sh --brew      # Xcode CLT check, Homebrew, Brewfile.base + Brewfile с живым прогрессом
~/.dotfiles/bootstrap.sh --links     # Симлинки конфигов (с бэкапом *.bak.<ts>)
~/.dotfiles/bootstrap.sh --runtimes  # mise install + uv Python 3.14 + markitdown[all]
~/.dotfiles/bootstrap.sh --ide       # 18 расширений Antigravity IDE из ide/extensions.txt
~/.dotfiles/bootstrap.sh --dsh       # 9 плагинов DeepSeek Harness Desktop из dsh/plugins.txt
~/.dotfiles/bootstrap.sh --macos     # Настройки macOS (Дисплеи, Аккумулятор, Обновления, Оформление, Dock, Меню, Spotlight, Экран, Клавиатура, Трекпад)
~/.dotfiles/bootstrap.sh --help      # Справка
```

> На шаге `--base` скрипт один раз запрашивает `sudo`, только если Homebrew ещё не установлен; на шаге `--brew` — для `.pkg`-касков (`openvpn-connect`, `windows-app`).

## Плагины DeepSeek Harness Desktop (`--dsh`)

Используется встроенный CLI внутри `DeepSeek Harness.app` (со своим изолированным Node 24 / pnpm 11) — отдельный Node `dsh` не ставится.

1. Один раз откройте `DeepSeek Harness`, чтобы он инициализировал `~/.dsh/profiles/desktop/package.json`.
2. Полностью закройте приложение (`Cmd+Q`).
3. Запустите:

   ```bash
   ~/.dotfiles/bootstrap.sh --dsh
   ```

Скрипт ставит 9 плагинов из [dsh/plugins.txt](dsh/plugins.txt) без фиксации версий: сначала одним быстрым батчем, а при конфликте совместимости — по одному с отчётом по неудавшимся. Файл `cordis.patch.yml` не переносится — язык, модель и настройки плагинов выставляются вручную в GUI.

## Симлинки

| Файл в репозитории | Целевой путь |
|---|---|
| `zsh/zshenv` | `~/.zshenv` |
| `zsh/zprofile` | `~/.zprofile` |
| `zsh/zshrc` | `~/.zshrc` |
| `git/gitconfig` | `~/.gitconfig` |
| `mise/config.toml` | `~/.config/mise/config.toml` |

## Интерактивные алиасы `zsh`

Работают только в интерактивном терминале (скрипты и агенты видят системные бинарники) и полностью совместимы со встроенным `Terminal.app`:

- `ls` → `eza --group-directories-first`
- `ll` → `eza -la --git --group-directories-first`
- `lt` → `eza --tree --level=2 --git-ignore`
- `cat` → `bat --paging=never --theme=ansi --style=plain`
- `tw` → `typst watch`, `tc` → `typst compile`, `md` → `markitdown`
- `find` и `grep` **не переопределены** — используйте `fd` и `rg` напрямую.

Временный откат к системной утилите: `\ls`, `\cat` (или `command ls`, `command cat`).

## Antigravity IDE и App

- **Расширения Antigravity IDE (`--ide`):** список из 18 расширений хранится в [ide/extensions.txt](ide/extensions.txt) и ставится автоматически через `antigravity-ide --install-extension` (включено в дефолтный прогон `bootstrap.sh`). Настройки `settings.json` остаются ручными в GUI.
- **Плагины Antigravity App / CLI (шпаргалка для Plugins Manager):**
  `figma`, `gsheets` и `wordpress` требуют OAuth-входа в браузере, поэтому ставятся вручную из Marketplace после входа в аккаунт:
  - `chrome-devtools-plugin`
  - `context7`
  - `figma`
  - `gemini-api`
  - `gsheets`
  - `modern-web-guidance-plugin`
  - `wordpress`

## Настройки macOS (`--macos`)

Скрипт [macos/settings.sh](macos/settings.sh) идемпотентно закрывает «Системные настройки», применяет параметры и перезапускает `Dock`, `Finder`, `SystemUIServer`, `ControlCenter` и `Spotlight`:

- **Дисплеи** *(через встроенный `swift` + `DisplayServices` / `CoreBrightness`, без `sudo`)*: автояркость выключена на встроенном экране, **Night Shift** включён 24/7 (`00:00–23:59`, `mode = 2`) на максимальной теплоте (`1.0`).
- **Аккумулятор** *(`PowerUISmartChargeClient` + `pmset` + `optimizeVideoStreamingOnBattery`)*: лимит зарядки `90%`, оптимизированная зарядка включена, энергосбережение выключено, без затемнения экрана от батареи, без автосна от сети при выключенном экране, пробуждение для сети только от адаптера, оптимизация стриминга HDR→SDR от батареи. `sudo` запрашивается только если системные значения отличаются от целевых.
- **Основные → Обновление ПО**: автозагрузка и автоустановка обновлений macOS выключены, установка системных файлов и обновлений безопасности включена.
- **Оформление** (`NSGlobalDomain`): тёмная тема, `Liquid Glass` на максимум (`NSGlassTintAmount = 1`), оранжевый акцент (`AppleAccentColor = 1`), автоцвет выделения текста, крупные значки в боковом меню (`NSTableViewDefaultSizeMode = 3`), оттенение фона окон цветом обоев (`AppleReduceDesktopTinting = false`).
- **Рабочий стол и Dock**: размер Dock `55`, без увеличения, внизу, анимация `scale`, сворачивание в значок, без недавних; Stage Manager включён, виджеты на рабочем столе и в Постановщике (всегда затемнены — `com.apple.widgets widgetAppearance = 0`), плитки окон без полей (`EnableTiledWindowMargins = false`), Mission Control и отдельные Spaces на дисплеях, все 4 активных угла выключены (`1`). Если установлен **Google Chrome** и он ещё не браузер по умолчанию — запрашивает смену (одно подтверждение в диалоге macOS).
- **Строка меню** *(`SkyLight` + `com.apple.controlcenter` / `ByHost` + `TextInputMenu` + `Spotlight`)*: фон строки меню выключен (`SLSSetMenuBarUseBlurredAppearance(false)`), автоскрытие только в полном экране, недавние `0`, предложения в Галерее включены, Эфир активности («Исполняется») включён; видимость всех 15 элементов строки меню выставлена по списку (вкл: Wi-Fi, Аккумулятор, Дисплей, Звук, Ввод текста; выкл: Spotlight, Bluetooth, AirDrop, Фокусирование, Повтор экрана, Быстрое переключение, Time Machine, Яркость клавиш, Погода).
- **Spotlight**: «Помочь Apple улучшить Поиск» выключено, связанный контент включён, история буфера обмена включена (8 часов), исключения категорий (`iPhone Apps`, `Другие`, `Музыка`, `Фильмы`) и скрытые расширения (`.tmp`, `.dmg`, `.pkg`, `.log`).
- **Экран блокировки**: выключение дисплея через 10 мин (батарея и сеть), пароль сразу, имя/фото пользователя вкл, подсказки паролей выкл, сообщение выкл, Эфир активности на экране блокировки вкл, список пользователей и кнопки сна/перезагрузки/выключения вкл.
- **Клавиатура**: максимальная скорость автоповтора (`KeyRepeat = 2`, `InitialKeyRepeat = 15`), автояркость подсветки вкл + выключение подсветки «Никогда» (`KeyboardBrightnessClient`), клавиша `🌐` переключает источник ввода, клавиатурная навигация вкл, Диктовка выкл; **источники ввода**: только `Русская` и `ABC` (раскладка `US` удаляется через Carbon TIS).
- **Трекпад**: все 3 вкладки (`tracking = 0.875`, лёгкое нажатие, Force Click вкл, вспомогательное нажатие двумя пальцами, касание для нажатия выкл, естественная прокрутка выкл, масштабирование/смарт-зум/поворот вкл, смахивания 2/3 пальцами, Центр уведомлений выкл, Приложения и Показ Рабочего стола вкл) — записано во встроенный, Bluetooth и `ByHost` домены.
- **Закреплённые приложения в Dock** *(выполняется последним шагом)*: остаются только `Finder`, `Clash Verge`, `Antigravity`, `DeepSeek Harness`, `Antigravity IDE` и `Google Chrome` (и Корзина справа), `persistent-others` очищается.

В конце скрипт делает read-back проверку всех применённых настроек.

> Часть глобальных параметров (оранжевый акцент, размер значков бокового меню, `Liquid Glass`, отдельные Spaces) полностью вступает в силу во всех приложениях после выхода из учётки или перезагрузки macOS.

## После установки (вручную)

1. Перезапустите шелл: `exec zsh`
2. Авторизуйтесь в GitHub CLI: `gh auth login`
3. Проверьте окружение: `git config --list`, `mise ls`, `uv python list`, `markitdown --help`
4. Настройте схему `Terminal.app`, оставшиеся разделы macOS System Settings и нужные GUI-приложения.
